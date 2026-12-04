#!/usr/bin/env bash
# AC-10 integrated synthetic fenced capture -> signed manifest -> authenticated encryption
# -> verified payload -> typed staging -> sealed reconstruction / reconciliation.
# Test-only composition of verified historical bank, encryption and statement-restore fixtures.
# No production loader, no trigger disabling, no in-place tenant recovery.
set -euo pipefail
export LC_ALL=C
umask 077
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
src=upc_greenfield_test
dst=upc_integrated_bank_fixture
psql_db() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$db" -v ON_ERROR_STOP=1 "$@"; }
psql_ci() { psql_db "$src" "$@"; }
dump() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" pg_dump -U postgres -d "$db" "$@"; }
tmp=$(mktemp -d)
created=0
cleanup() {
  if [[ "$created" == 1 ]]; then psql_ci -c "DROP DATABASE $dst WITH (FORCE)" >/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL AND NOT EXISTS(SELECT 1 FROM pg_database WHERE datname='$dst')")" == t ]]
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

line3=f1260000-0000-0000-0000-000000000003
old_scope="tenant_id='$a' AND line_id IN ('$line1','$line2')"
old_audit_scope="tenant_id='$a' AND $audit_filter AND entity_id IN ('$line1','$line2')"
schema_snapshot "$src" > "$tmp/schema-original"
export_lines "$src" "$old_scope" > "$tmp/expected-lines"
export_audit "$src" "$old_audit_scope" > "$tmp/expected-audit"
psql_ci <<'SQL'
CREATE FUNCTION finance.fixture_bank_evidence_guard() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE scope_id uuid;
BEGIN
 IF TG_OP='DELETE' THEN scope_id:=OLD.tenant_id;
 ELSE scope_id:=NEW.tenant_id; END IF;
 IF TG_OP='UPDATE' AND NEW.tenant_id IS DISTINCT FROM OLD.tenant_id THEN
  RAISE EXCEPTION 'fixture bank tenant immutable' USING ERRCODE='23514';
 END IF;
 IF NOT pg_try_advisory_xact_lock_shared(hashtextextended(jsonb_build_array('upc-fixture-required-guard',scope_id)::text,0)) THEN
  RAISE EXCEPTION 'fixture bank evidence barrier active' USING ERRCODE='55P03';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION finance.fixture_bank_evidence_guard() FROM PUBLIC;
CREATE TRIGGER fixture_bank_evidence_guard BEFORE INSERT OR UPDATE OR DELETE ON finance.bank_accounts
 FOR EACH ROW EXECUTE FUNCTION finance.fixture_bank_evidence_guard();
CREATE TRIGGER fixture_bank_evidence_guard BEFORE INSERT OR UPDATE OR DELETE ON finance.bank_statement_lines
 FOR EACH ROW EXECUTE FUNCTION finance.fixture_bank_evidence_guard();
ALTER TABLE finance.bank_accounts ENABLE ALWAYS TRIGGER fixture_bank_evidence_guard;
ALTER TABLE finance.bank_statement_lines ENABLE ALWAYS TRIGGER fixture_bank_evidence_guard;
SQL
lock_sql() { printf "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('upc-fixture-required-guard','%s'::uuid)::text,0));\n" "$1"; }
wait_sleep() {
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='$1' AND wait_event='PgSleep'")" == 1 ]] && return 0
  sleep 0.1
 done
 return 1
}

# Two separate COPY statements in the same READ COMMITTED transaction,
# protected by the established same-tenant exclusive capture fence.
# Other tenant commits between these statements; its rows must not leak.
{
 printf "SET application_name='upc_bank_history_capture';\nBEGIN;\nSET LOCAL statement_timeout='45s';\n"
 lock_sql "$a"
 printf '\\echo BEGIN_LINES\n'
 printf "COPY (SELECT %s FROM finance.bank_statement_lines WHERE %s ORDER BY tenant_id,line_id) TO STDOUT WITH (FORMAT csv);\n" "$lines_cols" "$old_scope"
 printf '\\echo END_LINES\nSELECT pg_sleep(18);\n\\echo BEGIN_AUDIT\n'
 printf "COPY (SELECT %s FROM ops.audit_events WHERE %s ORDER BY tenant_id,event_id) TO STDOUT WITH (FORMAT csv);\n" "$audit_cols" "$old_audit_scope"
 printf '\\echo END_AUDIT\nCOMMIT;\n'
} | psql_ci > "$tmp/capture.raw" 2> "$tmp/capture.err" &
holder=$!
wait_sleep upc_bank_history_capture
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_a126;
SET statement_timeout='5s';
DO \$guard\$ BEGIN
 BEGIN
  PERFORM finance.register_synthetic_bank_statement_line('$line3','$bank','$d',50,'IRR',decode(repeat('50',32),'hex'));
  RAISE EXCEPTION 'FAIL capture ordinary writer bypass';
 EXCEPTION WHEN lock_not_available THEN
  IF SQLERRM<>'fixture bank evidence barrier active' THEN RAISE; END IF;
 END;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_statement_line('$line2','$bank','$d',101,'IRR',decode(repeat('12',32),'hex'));
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_bank_history_capture' AND wait_event='PgSleep'")" == 1 ]]
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id='$b' AND line_id='$line2')=1 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$b' AND $audit_filter AND entity_id='$line2')=1 AND NOT EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id='$a' AND line_id='$line3')")" == t ]]
wait "$holder" || { cat "$tmp/capture.err"; exit 1; }
for marker in BEGIN_LINES END_LINES BEGIN_AUDIT END_AUDIT; do [[ "$(grep -cx "$marker" "$tmp/capture.raw")" == 1 ]]; done
awk '/^BEGIN_LINES$/{inside=1;next}/^END_LINES$/{inside=0}inside' "$tmp/capture.raw" > "$tmp/a-lines.csv"
awk '/^BEGIN_AUDIT$/{inside=1;next}/^END_AUDIT$/{inside=0}inside' "$tmp/capture.raw" > "$tmp/a-audit.csv"
cmp "$tmp/expected-lines" "$tmp/a-lines.csv"
cmp "$tmp/expected-audit" "$tmp/a-audit.csv"
[[ "$(wc -l < "$tmp/a-lines.csv")" == 2 && "$(wc -l < "$tmp/a-audit.csv")" == 2 ]]
echo 'PASS actual fenced two-part artifact: A rejected and B committed between COPY statements, exact original evidence and audit captured'
# Later A evidence is admitted through the original runtime path, and must
# remain intact in reconstruction. Historical evidence is not a deletion plan.
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_statement_line('$line3','$bank','$d',50,'IRR',decode(repeat('50',32),'hex'));
RESET SESSION AUTHORIZATION;
DROP TRIGGER fixture_bank_evidence_guard ON finance.bank_statement_lines;
DROP TRIGGER fixture_bank_evidence_guard ON finance.bank_accounts;
DROP FUNCTION finance.fixture_bank_evidence_guard();
SQL
schema_snapshot "$src" > "$tmp/schema-clean"
cmp "$tmp/schema-original" "$tmp/schema-clean"
export_lines "$src" "NOT ($old_scope)" > "$tmp/current-lines.csv"
export_audit "$src" "NOT ($old_audit_scope)" > "$tmp/current-audit.csv"
[[ "$(wc -l < "$tmp/current-lines.csv")" == 3 ]]
export_lines "$src" "tenant_id='$a' AND line_id='$line3'" > "$tmp/a-newer.csv"
export_audit "$src" "tenant_id='$a' AND $audit_filter AND entity_id='$line3'" > "$tmp/a-newer-audit.csv"
export_lines "$src" "tenant_id='$b'" > "$tmp/b-current.csv"
export_audit "$src" "tenant_id='$b'" > "$tmp/b-current-audit.csv"

# A well-formed but conflicting historical identity has matching audit actor
# and entity; collision must be rejected even if a checksum is recomputed.
python3 - "$tmp" "$line1" "$line3" <<'PY'
import csv, sys
from pathlib import Path
p, old, newer = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
for source, target, idx in [('a-lines.csv','conflict-lines.csv',1),('a-audit.csv','conflict-audit.csv',5)]:
    with (p/source).open(newline='') as f:
        rows=list(csv.reader(f))
    assert sum(row[idx]==old for row in rows)==1
    for row in rows:
        if row[idx]==old:
            row[idx]=newer
    with (p/target).open('w',newline='') as f:
        csv.writer(f,lineterminator='\n').writerows(rows)
PY
mkdir "$tmp/input/a" "$tmp/input/b"
cp "$tmp/a-lines.csv" "$tmp/input/a/lines.csv"
cp "$tmp/a-audit.csv" "$tmp/input/a/audit.csv"
cp "$tmp/b-current.csv" "$tmp/input/b/lines.csv"
# B artifact contains only statement evidence audit, while b-current-audit.csv
# remains the complete tenant audit snapshot for downstream reconciliation.
export_audit "$src" "tenant_id='$b' AND $audit_filter" > "$tmp/input/b/audit.csv"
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
assert.equal(descriptor(pb['lines.csv']).rows,2);
assert.equal(descriptor(pa['audit.csv']).rows,2);
assert.equal(descriptor(pb['audit.csv']).rows,2);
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

const signedA=signedBundle(a,pa), signedB=signedBundle(b,pb);
const ea=seal(signedA,a), eb=seal(signedB,b);
const out=path.join(root,'encrypted');
fs.mkdirSync(out,{mode:0o700});
function persist(label,envelope) {
  const name=path.join(out,label+'.bin');
  fs.writeFileSync(name,envelope,{mode:0o600});
  return fs.readFileSync(name);
}
const storedA=persist('a',ea), storedB=persist('b',eb);
function flip(raw,offset) {
  const altered=Buffer.from(raw); altered[offset]^=1; return altered;
}
for (const offset of [4,16,32,storedA.length-1]) reject(flip(storedA,offset),a,'authentication');
reject(storedA.subarray(0,storedA.length-1),a,'authentication');
reject(Buffer.concat([storedA,Buffer.from([1])]),a,'authentication');
reject(seal(signedA,a,randomBytes(32)),a,'authentication');
reject(storedA,b,'authentication');
reject(storedB,a,'authentication');
reject(storedA,c,'authentication');
reject(storedA,{...a,tenant_id:'00000000-0000-0000-0000-000000000001'},'unknown tenant key');
reject(seal(signedBundle(a,pa,otherSigner.privateKey),a),a,'signature');
reject(seal(signedBundle(a,pb),a),a,'payload scope');
reject(seal(signedBundle(c,pa),a),a,'manifest binding');
const missing=decodeCanonical(signedA);
delete missing.payloads['audit.csv'];
reject(seal(canonical(missing),a),a,'bundle shape');
assert.equal(accepted,0);
assert.equal(fs.existsSync(path.join(root,'verified')),false);
console.log('PASS integrated authentication and trusted scope reject corrupt, wrong-key, incomplete, unauthentic and cross-tenant envelopes before staging');
// Only authenticated, signature-verified payloads reach the isolated SQL loader.
// Negative semantic controls are genuinely signed/encrypted by the synthetic fixture signer.
const pc={
  'lines.csv':fs.readFileSync(path.join(root,'conflict-lines.csv')),
  'audit.csv':fs.readFileSync(path.join(root,'conflict-audit.csv'))
};
const pi={...pa,'lines.csv':Buffer.from(pa['lines.csv'].toString('utf8').split('\n')[0]+'\n')};
const ec=persist('conflict',seal(signedBundle(a,pc),a));
const ei=persist('incomplete',seal(signedBundle(a,pi),a));
fs.mkdirSync(path.join(root,'verified'),{mode:0o700});
function publishVerified(label,envelope,ctx,expected) {
  const payloads=open(envelope,ctx);
  assert.deepEqual(payloads,expected);
  const target=path.join(root,'verified',label);
  fs.mkdirSync(target,{mode:0o700});
  for (const n of names) fs.writeFileSync(path.join(target,n),payloads[n],{mode:0o600});
}
publishVerified('a',storedA,a,pa);
publishVerified('b',storedB,b,pb);
publishVerified('conflict',ec,a,pc);
publishVerified('incomplete',ei,a,pi);
assert.equal(accepted,4);
assert.deepEqual(fs.readdirSync(out).sort(),['a.bin','b.bin','conflict.bin','incomplete.bin']);
console.log('PASS exact signed/encrypted fenced capture roundtrip; only verified bytes supplied to isolated reconstruction');
JS
cmp "$tmp/expected-lines" "$tmp/verified/a/lines.csv"
cmp "$tmp/expected-audit" "$tmp/verified/a/audit.csv"
rm -rf "$tmp/input"
rm "$tmp/a-lines.csv" "$tmp/a-audit.csv" "$tmp/conflict-lines.csv" "$tmp/conflict-audit.csv"
# Other plaintext fixture snapshots remain temporary; cleanup is not secure erasure.
snapshot_rows "$src" > "$tmp/source-rows"
# Native reconstruction only, reuse pre/data/post separation from verified
# statement rehearsal. Load current complement first into a sealed empty DB.
dump "$src" --section=pre-data > "$tmp/pre.sql"
dump "$src" --section=data --exclude-table-data=finance.bank_statement_lines --exclude-table-data=ops.audit_events > "$tmp/data.sql"
dump "$src" --section=post-data > "$tmp/post.sql"
psql_ci -c "CREATE DATABASE $dst TEMPLATE template0"
created=1
psql_ci -c "REVOKE CONNECT ON DATABASE $dst FROM PUBLIC"
psql_db "$dst" < "$tmp/pre.sql"
psql_db "$dst" < "$tmp/data.sql"
copy_input() { printf 'COPY %s(%s) FROM STDIN WITH (FORMAT csv);\n' "$1" "$2"; cat "$3"; printf '\\.\n'; }
{
 printf 'BEGIN;\n'
 copy_input finance.bank_statement_lines "$lines_cols" "$tmp/current-lines.csv"
 copy_input ops.audit_events "$audit_cols" "$tmp/current-audit.csv"
 printf 'COMMIT;\n'
} | psql_db "$dst"
snapshot_rows "$dst" > "$tmp/current-before"
# Validate in typed staging BEFORE any canonical inserts, including immutable
# identity overlap against the current complement. No upsert or overwrite.
apply_artifact() {
 {
  printf 'BEGIN;\nCREATE TEMP TABLE stage_lines (LIKE finance.bank_statement_lines INCLUDING ALL) ON COMMIT DROP;\nCREATE TEMP TABLE stage_audit (LIKE ops.audit_events INCLUDING ALL) ON COMMIT DROP;\n'
  copy_input stage_lines "$lines_cols" "$1"
  copy_input stage_audit "$audit_cols" "$2"
  cat <<SQL
DO \$validate\$ BEGIN
 IF (SELECT count(*) FROM stage_lines)<>2 OR (SELECT count(*) FROM stage_audit)<>2
 OR (SELECT count(DISTINCT (tenant_id,line_id)) FROM stage_lines)<>2
 OR (SELECT count(DISTINCT (tenant_id,event_id)) FROM stage_audit)<>2
 OR EXISTS(SELECT 1 FROM stage_lines WHERE tenant_id<>'$a')
 OR EXISTS(SELECT 1 FROM stage_audit WHERE tenant_id<>'$a' OR NOT ($audit_filter))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE NOT EXISTS(SELECT 1 FROM finance.bank_accounts b WHERE (s.tenant_id,s.bank_account_id)=(b.tenant_id,b.bank_account_id)))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE NOT EXISTS(SELECT 1 FROM core.users u WHERE u.user_id=s.recorded_by))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE (SELECT count(*) FROM stage_audit e WHERE (e.tenant_id,e.entity_id,e.actor_user_id)=(s.tenant_id,s.line_id,s.recorded_by))<>1)
 OR EXISTS(SELECT 1 FROM stage_audit e WHERE NOT EXISTS(SELECT 1 FROM stage_lines s WHERE (e.tenant_id,e.entity_id,e.actor_user_id)=(s.tenant_id,s.line_id,s.recorded_by)))
 THEN RAISE EXCEPTION 'historical fixture scope/dependency invalid' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM stage_lines s JOIN finance.bank_statement_lines c USING(tenant_id,line_id))
 OR EXISTS(SELECT 1 FROM stage_audit s JOIN ops.audit_events c USING(tenant_id,event_id))
 OR EXISTS(SELECT 1 FROM stage_audit s JOIN ops.audit_events c ON (s.tenant_id,s.entity_type,s.event_type,s.entity_id)=(c.tenant_id,c.entity_type,c.event_type,c.entity_id))
 THEN RAISE EXCEPTION 'historical fixture immutable overlap' USING ERRCODE='23505'; END IF;
 IF EXISTS(SELECT 1 FROM stage_lines WHERE line_id NOT IN ('$line1','$line2'))
 THEN RAISE EXCEPTION 'historical fixture unexpected identity' USING ERRCODE='22023'; END IF;
END \$validate\$;
INSERT INTO finance.bank_statement_lines($lines_cols) SELECT $lines_cols FROM stage_lines;
INSERT INTO ops.audit_events($audit_cols) SELECT $audit_cols FROM stage_audit;
$3;
SQL
 } | psql_db "$dst" -v VERBOSITY=verbose
}
# Authenticated but semantically conflicting and incomplete artifacts must fail staging.
if apply_artifact "$tmp/verified/conflict/lines.csv" "$tmp/verified/conflict/audit.csv" COMMIT > "$tmp/conflict.log" 2>&1; then echo 'FAIL newer immutable overlap accepted'; exit 1; fi
grep -q '23505: historical fixture immutable overlap' "$tmp/conflict.log" || { cat "$tmp/conflict.log"; exit 1; }
if apply_artifact "$tmp/verified/b/lines.csv" "$tmp/verified/a/audit.csv" COMMIT > "$tmp/wrong.log" 2>&1; then echo 'FAIL wrong tenant accepted'; exit 1; fi
grep -q '22023: historical fixture scope/dependency invalid' "$tmp/wrong.log" || { cat "$tmp/wrong.log"; exit 1; }
if apply_artifact "$tmp/verified/incomplete/lines.csv" "$tmp/verified/incomplete/audit.csv" COMMIT > "$tmp/incomplete.log" 2>&1; then echo 'FAIL authenticated incomplete artifact accepted'; exit 1; fi
grep -q '22023: historical fixture scope/dependency invalid' "$tmp/incomplete.log" || { cat "$tmp/incomplete.log"; exit 1; }
snapshot_rows "$dst" > "$tmp/current-rejected"
cmp "$tmp/current-before" "$tmp/current-rejected"
echo 'PASS authenticated semantic conflict/incomplete and defense-in-depth wrong tenant denied before insert; current complement unchanged'
apply_artifact "$tmp/verified/a/lines.csv" "$tmp/verified/a/audit.csv" ROLLBACK
snapshot_rows "$dst" > "$tmp/current-rollback"
cmp "$tmp/current-before" "$tmp/current-rollback"
apply_artifact "$tmp/verified/a/lines.csv" "$tmp/verified/a/audit.csv" COMMIT
psql_db "$dst" < "$tmp/post.sql"
snapshot_rows "$dst" > "$tmp/reconstructed"
cmp "$tmp/source-rows" "$tmp/reconstructed"
export_lines "$dst" "$old_scope" > "$tmp/old-restored"
export_audit "$dst" "$old_audit_scope" > "$tmp/old-audit-restored"
cmp "$tmp/verified/a/lines.csv" "$tmp/old-restored"
cmp "$tmp/verified/a/audit.csv" "$tmp/old-audit-restored"
export_lines "$dst" "tenant_id='$a' AND line_id='$line3'" > "$tmp/a-newer-restored"
export_audit "$dst" "tenant_id='$a' AND $audit_filter AND entity_id='$line3'" > "$tmp/a-newer-audit-restored"
export_lines "$dst" "tenant_id='$b'" > "$tmp/b-restored"
export_audit "$dst" "tenant_id='$b'" > "$tmp/b-audit-restored"
cmp "$tmp/a-newer.csv" "$tmp/a-newer-restored"
cmp "$tmp/a-newer-audit.csv" "$tmp/a-newer-audit-restored"
cmp "$tmp/b-current.csv" "$tmp/b-restored"
cmp "$tmp/b-current-audit.csv" "$tmp/b-audit-restored"
schema_snapshot "$dst" > "$tmp/target-schema"
# PostgreSQL 16 dump/reparse flattens nested AND for these nine exact historical CHECK
# expressions. Preserve raw dumps/diff; require every exact source line once and
# permit only the observed parenthesis-only rewrite, not arbitrary normalization.
if ! cmp "$tmp/schema-original" "$tmp/target-schema"; then
  diff -u "$tmp/schema-original" "$tmp/target-schema" || true
fi
python3 - "$tmp/schema-original" "$tmp/target-schema" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines(keepends=True)
target = Path(sys.argv[2]).read_text(encoding="utf-8").splitlines(keepends=True)
pairs = [
  [
    "    CONSTRAINT attribute_definitions_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 120)) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text)))",
    "    CONSTRAINT attribute_definitions_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 120) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text)))"
  ],
  [
    "    CONSTRAINT variant_attribute_values_value_text_check CHECK ((((length(value_text) >= 1) AND (length(value_text) <= 512)) AND (value_text ~ '[^[:space:]]'::text) AND (value_text !~ '[[:cntrl:]]'::text)))",
    "    CONSTRAINT variant_attribute_values_value_text_check CHECK (((length(value_text) >= 1) AND (length(value_text) <= 512) AND (value_text ~ '[^[:space:]]'::text) AND (value_text !~ '[[:cntrl:]]'::text)))"
  ],
  [
    "    CONSTRAINT business_locations_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT business_locations_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT sites_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT sites_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT tenant_stakeholders_roles_check CHECK ((((cardinality(roles) >= 1) AND (cardinality(roles) <= 6)) AND (array_position(roles, NULL::text) IS NULL) AND (roles <@ ARRAY['partner'::text, 'shareholder'::text, 'beneficial_owner'::text, 'representative'::text, 'signatory'::text, 'manager'::text]))),",
    "    CONSTRAINT tenant_stakeholders_roles_check CHECK (((cardinality(roles) >= 1) AND (cardinality(roles) <= 6) AND (array_position(roles, NULL::text) IS NULL) AND (roles <@ ARRAY['partner'::text, 'shareholder'::text, 'beneficial_owner'::text, 'representative'::text, 'signatory'::text, 'manager'::text]))),"
  ],
  [
    "    CONSTRAINT customer_tags_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 120)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT customer_tags_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 120) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT service_queues_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 120)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT service_queues_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 120) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT shipping_methods_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),",
    "    CONSTRAINT shipping_methods_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),"
  ],
  [
    "    CONSTRAINT shipping_zones_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),",
    "    CONSTRAINT shipping_zones_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),"
  ]
]
for before, after in pairs:
    before += "\n"
    after += "\n"
    if source.count(before) != 1 or target.count(after) != 1:
        raise SystemExit("FAIL exact historical CHECK expression occurrence: " + before)
    # Associativity only: the inner AND pair becomes part of the outer AND.
    source[source.index(before)] = after
if source != target:
    raise SystemExit("FAIL schema delta outside nine observed exact CHECK rewrites")
print("PASS exact schema comparison after nine specifically evidenced associative AND regroupings; no other delta")
PY
echo 'PASS historical artifact rollback and committed sealed reconstruction: exact original and newer A/B evidence, audit and all domain rows'
psql_db "$dst" <<SQL
DO \$guard\$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='finance.bank_statement_lines'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='finance.bank_statement_lines'::regclass AND tgname='bank_statement_line_audit' AND tgenabled='O')
 OR has_table_privilege('upc_runtime','finance.bank_statement_lines','INSERT,UPDATE,DELETE,TRUNCATE')
 THEN RAISE EXCEPTION 'FAIL restored protections'; END IF;
END \$guard\$;
SET SESSION AUTHORIZATION upc_account_a126;
DO \$guard\$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>3 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id<>'$a')
 OR finance.register_synthetic_bank_statement_line('$line3','$bank','$d',50,'IRR',decode(repeat('50',32),'hex')) IS DISTINCT FROM '$line3'::uuid
 THEN RAISE EXCEPTION 'FAIL newer evidence replay'; END IF;
 BEGIN
  PERFORM finance.register_synthetic_bank_statement_line('$line3','$bank','$d',51,'IRR',decode(repeat('50',32),'hex'));
  RAISE EXCEPTION 'FAIL immutable conflict replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
DO \$guard\$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>2 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id<>'$b')
 OR finance.register_synthetic_bank_statement_line('$line2','$bank','$d',101,'IRR',decode(repeat('12',32),'hex')) IS DISTINCT FROM '$line2'::uuid
 THEN RAISE EXCEPTION 'FAIL independent B replay'; END IF;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SQL
snapshot_rows "$dst" > "$tmp/target-after-replay"
snapshot_rows "$src" > "$tmp/source-after"
cmp "$tmp/source-rows" "$tmp/target-after-replay"
cmp "$tmp/source-rows" "$tmp/source-after"
echo 'PASS restored RLS and no direct writes, exact newer replay/conflict denial and zero extra audit, source unchanged by reconstruction'
schema_snapshot "$src" > "$tmp/schema-final"
cmp "$tmp/schema-original" "$tmp/schema-final"
for db in "$src" "$dst"; do
 [[ "$(psql_db "$db" -c "SELECT (SELECT count(*) FROM ops.backup_snapshots)=3 AND (SELECT count(*) FROM ops.restore_requests)=3 AND NOT has_table_privilege('upc_runtime','ops.backup_snapshots','SELECT,INSERT,UPDATE,DELETE') AND NOT has_table_privilege('upc_runtime','ops.restore_requests','SELECT,INSERT,UPDATE,DELETE')")" == t ]]
done
echo 'PASS integrated source/schema/dormant metadata ACL preserved; no durable success state or production restore'
echo 'Scope: fixed synthetic integrated encrypted historical bank subset and sealed append-only reconstruction; not in-place or full tenant restore, operational authorization, privileged guard, production KMS, key lifecycle, secure erasure, RPO/RTO, WAL/PITR or complete AC-10.'
