#!/usr/bin/env bash
# CI-only authenticated encryption boundary; no production keys, restore loader or grants.
set -euo pipefail
export LC_ALL=C
umask 077
[[ "$GITHUB_ACTIONS" == true && "$PG_CONTAINER" =~ ^[0-9a-f]{12,64}$ ]]
src=upc_greenfield_test
psql_db() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$db" -v ON_ERROR_STOP=1 "$@"; }
psql_ci() { psql_db "$src" "$@"; }
dump() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" pg_dump -U postgres -d "$db" "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for migration in db/migrations/*.sql; do psql_ci < "$migration"; done
# Reuse the already verified 0126 fixture, without changing historical tests.
awk '/^-- 0126 TEST START$/{exit} {print}' db/tests/0126_synthetic_bank_statement_evidence.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
a=a1260000-0000-0000-0000-000000000001
b=a1260000-0000-0000-0000-000000000002
bank=e1260000-0000-0000-0000-000000000001
line1=f1260000-0000-0000-0000-000000000001
line2=f1260000-0000-0000-0000-000000000002
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date")
lines_cols=tenant_id,line_id,bank_account_id,booked_on,amount,evidence_digest,recorded_by,recorded_at
audit_cols=tenant_id,event_id,actor_user_id,event_type,entity_type,entity_id,occurred_at
audit_filter="entity_type='finance.bank_statement_lines' AND event_type='synthetic_bank_statement_line_registered'"
psql_ci <<SQL
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.bank_statements.read','finance.bank_statements.write');
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_statement_line('$line1','$bank','$d',30,'IRR',decode(repeat('ab',32),'hex'));
SELECT finance.register_synthetic_bank_statement_line('$line2','$bank','$d',-10,'IRR',decode(repeat('cd',32),'hex'));
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_statement_line('$line1','$bank','$d',99,'IRR',decode(repeat('ef',32),'hex'));
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*)=5 FROM finance.journal_entries")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=11 FROM finance.journal_lines")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=3 FROM finance.bank_statement_lines")" == t ]]
export_lines() { psql_db "$1" -c "COPY (SELECT $lines_cols FROM finance.bank_statement_lines WHERE $2 ORDER BY tenant_id,line_id) TO STDOUT WITH (FORMAT csv)"; }
export_audit() { psql_db "$1" -c "COPY (SELECT $audit_cols FROM ops.audit_events WHERE $2 ORDER BY tenant_id,event_id) TO STDOUT WITH (FORMAT csv)"; }
snapshot_rows() {
  psql_db "$1" <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
schema_snapshot() { dump "$1" --schema-only | sed '/^\\restrict /d;/^\\unrestrict /d'; }

# Existing dormant metadata identities only: synthetic seed by test owner.
# This is not a request approval or backup-success claim.
ja=aa112000-0000-0000-0000-000000000001
jb=aa112000-0000-0000-0000-000000000002
sa=bb112000-0000-0000-0000-000000000001
sb=bb112000-0000-0000-0000-000000000002
sc=bb112000-0000-0000-0000-000000000003
ra=cc112000-0000-0000-0000-000000000001
rb=cc112000-0000-0000-0000-000000000002
rc=cc112000-0000-0000-0000-000000000003
psql_ci <<SQL
BEGIN;
INSERT INTO ops.tenant_backup_jobs(tenant_id,job_id,request_key,requested_by)
SELECT tenant_id,CASE WHEN tenant_id='$a' THEN '$ja'::uuid ELSE '$jb'::uuid END,
 gen_random_uuid(),recorded_by FROM finance.bank_statement_lines WHERE line_id='$line1';
INSERT INTO ops.backup_snapshots(tenant_id,snapshot_id,job_id) VALUES('$a','$sa','$ja'),('$b','$sb','$jb'),('$a','$sc','$ja');
INSERT INTO ops.restore_requests(tenant_id,restore_request_id,request_key,snapshot_id) VALUES
 ('$a','$ra',gen_random_uuid(),'$sa'),('$b','$rb',gen_random_uuid(),'$sb'),('$a','$rc',gen_random_uuid(),'$sc');
COMMIT;
SQL
mkdir "$tmp/trusted" "$tmp/input"
# Trusted selection is obtained outside the incoming bundle from existing
# composite tenant/job/snapshot/restore identities. No new durable registry.
for item in a b c; do
 case "$item" in a) request="$ra";; b) request="$rb";; c) request="$rc";; esac
 psql_ci -c "SELECT jsonb_build_object('tenant_id',r.tenant_id,'job_id',j.job_id,'snapshot_id',s.snapshot_id,'restore_request_id',r.restore_request_id)
 FROM ops.restore_requests r JOIN ops.backup_snapshots s USING(tenant_id,snapshot_id)
 JOIN ops.tenant_backup_jobs j USING(tenant_id,job_id) WHERE r.restore_request_id='$request'" > "$tmp/trusted/$item.json"
done
for item in a b; do
 if [[ "$item" == a ]]; then tenant="$a"; else tenant="$b"; fi
 mkdir "$tmp/input/$item"
 export_lines "$src" "tenant_id='$tenant'" > "$tmp/input/$item/lines.csv"
 export_audit "$src" "tenant_id='$tenant' AND $audit_filter" > "$tmp/input/$item/audit.csv"
done
snapshot_rows "$src" > "$tmp/rows-before"
schema_snapshot "$src" > "$tmp/schema-before"
# Node standard crypto (OpenSSL-backed); no installed package or network dependency.
# Signed artifact bytes are encrypted together, no plaintext published on failed auth.
node - "$tmp" <<'JS'
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {
  randomBytes, generateKeyPairSync, sign, verify,
  createHash, createCipheriv, createDecipheriv
} = require('node:crypto');
const root = process.argv[2];
const names = ['audit.csv','lines.csv'];
const identity = ['job_id','restore_request_id','snapshot_id','tenant_id'];
const format = 'upc-signed-bank-evidence-fixture-v1';
const encFormat = 'upc-encrypted-bank-evidence-fixture-v1';
const magic = Buffer.from('UPC1');
const maxBytes = 256 * 1024;
function canonical(obj) {
  function sorted(v) {
    if (Array.isArray(v)) return v.map(sorted);
    if (v !== null && typeof v === 'object')
      return Object.fromEntries(Object.keys(v).sort().map(k => [k, sorted(v[k])]));
    return v;
  }
  return Buffer.from(JSON.stringify(sorted(obj)), 'utf8');
}
function readContext(label) {
  const x = JSON.parse(fs.readFileSync(path.join(root,'trusted',label+'.json'),'utf8'));
  assert.deepEqual(Object.keys(x).sort(), identity);
  for (const k of identity) assert.match(x[k], /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/);
  return x;
}
const a = readContext('a'), b = readContext('b'), c = readContext('c');
assert.notEqual(a.tenant_id,b.tenant_id);
assert.equal(a.tenant_id,c.tenant_id);
assert.notEqual(a.snapshot_id,c.snapshot_id);
// Ephemeral distinct tenant keys and one independently pinned test signer.
// Trust context is never obtained from the encrypted envelope.
const keys = new Map([[a.tenant_id,randomBytes(32)],[b.tenant_id,randomBytes(32)]]);
assert.notDeepEqual(keys.get(a.tenant_id),keys.get(b.tenant_id));
const {privateKey,publicKey} = generateKeyPairSync('ed25519');
const otherSigner = generateKeyPairSync('ed25519');
function requireOk(ok, reason) {
  if (!ok) throw new Error(reason);
}
function decodeCanonical(raw) {
  const parsed = JSON.parse(raw.toString('utf8'));
  requireOk(canonical(parsed).equals(raw),'noncanonical');
  return parsed;
}
function exactKeys(obj, expected) {
  return obj !== null && typeof obj === 'object' && !Array.isArray(obj) &&
    JSON.stringify(Object.keys(obj).sort()) === JSON.stringify([...expected].sort());
}
function b64(raw) { return raw.toString('base64'); }
function from64(text) {
  requireOk(typeof text === 'string' && text.length <= maxBytes*2,'encoding');
  const raw = Buffer.from(text,'base64');
  requireOk(b64(raw) === text,'encoding');
  return raw;
}
function descriptor(raw) {
  // Fixed fixture CSV columns contain no embedded LF; not a general CSV parser.
  requireOk(raw.length > 0 && raw[raw.length-1] === 10,'fixture CSV');
  return {bytes:raw.length,sha256:createHash('sha256').update(raw).digest('hex'),
    rows:raw.reduce((n,x)=>n+(x===10?1:0),0)};
}
function capture(label) {
  return Object.fromEntries(names.map(n=>[n,fs.readFileSync(path.join(root,'input',label,n))]));
}
const pa = capture('a'), pb = capture('b');
assert.equal(descriptor(pa['lines.csv']).rows,2);
assert.equal(descriptor(pb['lines.csv']).rows,1);
function signedBundle(ctx,payloads,key=privateKey) {
  const manifest = canonical({...ctx,format,
    payloads:Object.fromEntries(names.map(n=>[n,descriptor(payloads[n])]))});
  return canonical({manifest:b64(manifest),signature:b64(sign(null,manifest,key)),
    payloads:Object.fromEntries(names.map(n=>[n,b64(payloads[n])]))});
}
function verifyBundle(raw,ctx) {
  const x = decodeCanonical(raw);
  requireOk(exactKeys(x,['manifest','signature','payloads']) && exactKeys(x.payloads,names),'bundle shape');
  const manifest = from64(x.manifest), signature = from64(x.signature);
  requireOk(signature.length === 64 && verify(null,manifest,publicKey,signature),'signature');
  const payloads = Object.fromEntries(names.map(n=>[n,from64(x.payloads[n])]));
  // Compare exact canonical manifest bytes against trusted identity and the
  // decrypted payload descriptors; no identity or path selected from the bundle.
  requireOk(manifest.equals(canonical({...ctx,format,
    payloads:Object.fromEntries(names.map(n=>[n,descriptor(payloads[n])]))})),'manifest binding');
  // Detailed CSV/audit semantic validation remains the prior authenticity job.
  // This encryption test additionally verifies fixed per-tenant row scope.
  for (const n of names)
    requireOk(payloads[n].toString('utf8').trimEnd().split('\n').every(row=>row.startsWith(ctx.tenant_id+',')),'payload scope');
  return payloads;
}
function aad(ctx) { return canonical({...ctx,format:encFormat}); }
function keyFor(ctx) {
  const key = keys.get(ctx.tenant_id);
  requireOk(Buffer.isBuffer(key) && key.length === 32,'unknown tenant key');
  return key;
}
const used = new Set();
function seal(raw,ctx,key=keyFor(ctx),associated=aad(ctx)) {
  requireOk(Buffer.isBuffer(raw) && raw.length>0 && raw.length<=maxBytes,'plaintext size');
  const nonce = randomBytes(12);
  const nonceId = nonce.toString('hex');
  requireOk(!used.has(nonceId),'fixture nonce reuse');
  used.add(nonceId);
  const cipher = createCipheriv('aes-256-gcm',key,nonce,{authTagLength:16});
  cipher.setAAD(associated);
  const ciphertext = Buffer.concat([cipher.update(raw),cipher.final()]);
  return Buffer.concat([magic,nonce,cipher.getAuthTag(),ciphertext]);
}
let accepted=0;
function open(envelope,ctx) {
  requireOk(Buffer.isBuffer(envelope) && envelope.length>32 &&
    envelope.length<=maxBytes+32 && envelope.subarray(0,4).equals(magic),'envelope framing');
  const key = keyFor(ctx);
  const decipher = createDecipheriv('aes-256-gcm',key,envelope.subarray(4,16),{authTagLength:16});
  decipher.setAAD(aad(ctx));
  decipher.setAuthTag(envelope.subarray(16,32));
  let partial, raw;
  try {
    partial = decipher.update(envelope.subarray(32));
    raw = Buffer.concat([partial,decipher.final()]);
  } catch {
    // No plaintext output or downstream call before GCM final succeeds.
    throw new Error('authentication');
  } finally {
    if (partial) partial.fill(0);
  }
  try {
    const verified = verifyBundle(raw,ctx);
    accepted++;
    return verified;
  } finally { raw.fill(0); }
}
function reject(envelope,ctx,reason) {
  const before=accepted;
  assert.throws(()=>open(envelope,ctx),err=>err.message===reason);
  assert.equal(accepted,before);
}
const signedA = signedBundle(a,pa), signedB = signedBundle(b,pb);
const ea = seal(signedA,a), eb = seal(signedB,b), ea2 = seal(signedA,a);
assert.notDeepEqual(ea,ea2);
assert.deepEqual(open(ea,a),pa);
assert.deepEqual(open(eb,b),pb);
assert.deepEqual(open(ea2,a),pa);
const out=path.join(root,'encrypted');
fs.mkdirSync(out,{mode:0o700});
fs.writeFileSync(path.join(out,'a.bin'),ea,{mode:0o600});
fs.writeFileSync(path.join(out,'b.bin'),eb,{mode:0o600});
assert.deepEqual(fs.readdirSync(out).sort(),['a.bin','b.bin']);
assert.deepEqual(open(fs.readFileSync(path.join(out,'a.bin')),a),pa);
assert.deepEqual(open(fs.readFileSync(path.join(out,'b.bin')),b),pb);
for (const [envelope,plain] of [[ea,pa],[eb,pb]])
  for (const n of names) assert.equal(envelope.includes(plain[n]),false);
console.log('PASS distinct tenant keys and nonces; signed synthetic artifact AES-256-GCM round-trip, encrypted-only test output');
function flip(raw,offset) {
  const altered=Buffer.from(raw); altered[offset]^=1; return altered;
}
for (const offset of [4,16,32,ea.length-1]) reject(flip(ea,offset),a,'authentication');
reject(flip(ea,0),a,'envelope framing');
reject(ea.subarray(0,32),a,'envelope framing');
reject(ea.subarray(0,ea.length-1),a,'authentication');
reject(Buffer.concat([ea,Buffer.from([1])]),a,'authentication');
reject(seal(signedA,a,randomBytes(32)),a,'authentication');
reject(seal(signedA,a,keyFor(a),aad({...a,snapshot_id:c.snapshot_id})),a,'authentication');
reject(ea,b,'authentication');
reject(eb,a,'authentication');
reject(ea,c,'authentication');
reject(ea,{...a,job_id:b.job_id},'authentication');
reject(ea,{...a,restore_request_id:c.restore_request_id},'authentication');
reject(ea,{...a,tenant_id:'00000000-0000-0000-0000-000000000001'},'unknown tenant key');
console.log('PASS wrong key, nonce/tag/ciphertext, truncation/append, scope/AAD and unknown tenant rejected before plaintext acceptance');
// Even a correctly encrypted envelope is not a trusted signed backup by itself.
reject(seal(signedBundle(a,pa,otherSigner.privateKey),a),a,'signature');
reject(seal(signedB,a),a,'manifest binding');
reject(seal(signedBundle(c,pa),a),a,'manifest binding');
reject(seal(signedBundle(a,pb),a),a,'payload scope');
const changed=decodeCanonical(signedA);
changed.payloads['lines.csv']=b64(pb['lines.csv']);
reject(seal(canonical(changed),a),a,'manifest binding');
const badSig=decodeCanonical(signedA);
badSig.signature=b64(flip(from64(badSig.signature),0));
reject(seal(canonical(badSig),a),a,'signature');
assert.deepEqual(open(ea,a),pa);
assert.deepEqual(open(eb,b),pb);
assert.equal(accepted,7);
console.log('PASS correctly encrypted but unauthentic or misbound signed bundle rejected; original still accepted');
JS
snapshot_rows "$src" > "$tmp/rows-after"
schema_snapshot "$src" > "$tmp/schema-after"
cmp "$tmp/rows-before" "$tmp/rows-after"
cmp "$tmp/schema-before" "$tmp/schema-after"
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM ops.backup_snapshots)=3 AND (SELECT count(*) FROM ops.restore_requests)=3 AND NOT has_table_privilege('upc_runtime','ops.backup_snapshots','SELECT,INSERT,UPDATE,DELETE') AND NOT has_table_privilege('upc_runtime','ops.restore_requests','SELECT,INSERT,UPDATE,DELETE')")" == t ]]
echo 'PASS unchanged database rows, schema and dormant metadata access boundary; no restore or success state'
echo 'Scope: fixed synthetic signed/encrypted artifact in CI; not production KMS, key lifecycle or custody, secure erasure, filesystem attack resistance, encrypted storage service, restore authorization, or full AC-10.'
