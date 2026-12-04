#!/usr/bin/env bash
# CI-only signed artifact boundary; no production keys, restore loader or grants.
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
# Ephemeral OpenSSL Ed25519 test keypairs. No key bytes logged or committed.
# Public trust anchor is pinned by the fixture outside all incoming bundles.
openssl genpkey -algorithm ED25519 -out "$tmp/trusted/signer.pem"
openssl pkey -in "$tmp/trusted/signer.pem" -pubout -out "$tmp/trusted/pinned.pub"
openssl genpkey -algorithm ED25519 -out "$tmp/trusted/untrusted.pem"
python3 - "$tmp" <<'PY'
import copy
import csv
import hashlib
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(sys.argv[1])
trust = root / 'trusted'
pin = trust / 'pinned.pub'
signer = trust / 'signer.pem'
attacker = trust / 'untrusted.pem'
names = ('lines.csv', 'audit.csv')
fmt = 'upc-signed-bank-evidence-fixture-v1'
fields = {'format','tenant_id','job_id','snapshot_id','restore_request_id','payloads'}
identity_fields = fields - {'format','payloads'}
def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(',', ':'), ensure_ascii=True, allow_nan=False).encode('ascii')
def strict_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('duplicate key')
        result[key] = value
    return result
def load(raw):
    return json.loads(raw.decode('ascii'), object_pairs_hook=strict_pairs)
def rows(raw):
    return list(csv.reader(io.StringIO(raw.decode('utf-8'), newline=''), strict=True))
def digest(raw):
    return hashlib.sha256(raw).hexdigest()
def descriptor(raw):
    return {'bytes':len(raw),'sha256':digest(raw),'rows':len(rows(raw))}
def context(item):
    result = load((trust / (item+'.json')).read_bytes())
    assert set(result)==identity_fields and all(isinstance(v,str) for v in result.values())
    return result
def signed_manifest(folder, expected):
    return dict(expected, format=fmt, payloads={name:descriptor((folder/name).read_bytes()) for name in names})
def sign(folder, obj=None, key=signer, raw=None):
    if raw is None:
        raw = canonical(obj)
    (folder/'manifest.json').write_bytes(raw)
    subprocess.run(['openssl','pkeyutl','-sign','-inkey',str(key),'-rawin','-in',str(folder/'manifest.json'),
                    '-out',str(folder/'manifest.sig')],check=True,capture_output=True)
class Rejected(Exception):
    pass
def require(condition, reason):
    if not condition:
        raise Rejected(reason)
def verify(folder, expected):
    # Fixed allowlist, no bundle-supplied key or path resolution.
    require({p.name for p in folder.iterdir()}==set(names)|{'manifest.json','manifest.sig'}, 'file set')
    files = {}
    for name in (*names, 'manifest.json','manifest.sig'):
        p = folder / name
        require(p.is_file() and not p.is_symlink() and 0 < p.stat().st_size <= 65536, 'file type or size')
        files[name] = p.read_bytes()
    raw, sig = files['manifest.json'], files['manifest.sig']
    require(len(sig)==64, 'signature')
    # Authenticate the exact bytes read, then return those verified bytes.
    # No claim about hostile concurrent filesystem replacement or KMS.
    with tempfile.TemporaryDirectory(dir=root) as work:
        work = Path(work)
        (work/'manifest').write_bytes(raw)
        (work/'signature').write_bytes(sig)
        check = subprocess.run(['openssl','pkeyutl','-verify','-pubin','-inkey',str(pin),'-rawin',
                               '-in',str(work/'manifest'),'-sigfile',str(work/'signature')],capture_output=True)
        require(check.returncode==0, 'signature')
    try:
        obj = load(raw)
        require(type(obj) is dict and set(obj)==fields and raw==canonical(obj), 'manifest shape')
    except (ValueError,TypeError,UnicodeError) as e:
        raise Rejected('manifest shape') from e
    require(obj['format']==fmt, 'format')
    require(all(type(obj[k]) is str and obj[k]==expected[k] for k in identity_fields), 'scope identity')
    payloads = obj['payloads']
    require(type(payloads) is dict and set(payloads)==set(names), 'payload allowlist')
    for name in names:
        spec = payloads[name]
        require(type(spec) is dict and set(spec)=={'bytes','sha256','rows'}, 'payload descriptor')
        require(type(spec['bytes']) is int and type(spec['rows']) is int and type(spec['sha256']) is str, 'payload descriptor')
        require(re.fullmatch(r'[0-9a-f]{64}',spec['sha256']) is not None, 'payload descriptor')
        require(spec==descriptor(files[name]), 'payload bytes')
    lines, audit = rows(files['lines.csv']), rows(files['audit.csv'])
    tenant = expected['tenant_id']
    require(len(lines)>0 and len(lines)==len(audit), 'row count')
    require(all(len(row)==8 and row[0]==tenant for row in lines) and
            all(len(row)==7 and row[0]==tenant and row[3]=='synthetic_bank_statement_line_registered'
                and row[4]=='finance.bank_statement_lines' for row in audit), 'payload scope')
    require(len({row[1] for row in lines})==len(lines) and len({row[1] for row in audit})==len(audit) and
            len({(row[5],row[2]) for row in audit})==len(audit) and
            {(row[1],row[6]) for row in lines}=={(row[5],row[2]) for row in audit}, 'audit bijection')
    return {name:files[name] for name in names}
a, b, c = (context(item) for item in ('a','b','c'))
assert a['tenant_id']==c['tenant_id'] and a['snapshot_id']!=c['snapshot_id'] and a['tenant_id']!=b['tenant_id']
valid_a, valid_b = (root/'input'/item for item in ('a','b'))
ma, mb = signed_manifest(valid_a,a), signed_manifest(valid_b,b)
sign(valid_a, ma)
sign(valid_b, mb)
for folder, expected in ((valid_a,a),(valid_b,b)):
    verified = verify(folder,expected)
    assert all(verified[name]==(folder/name).read_bytes() for name in names)
print('PASS pinned Ed25519 signature and strict manifest binding to actual synthetic CSV and independent metadata identity')
def clone(label, src=valid_a):
    return Path(shutil.copytree(src,root/label))
def reject(folder, expected, reason):
    try:
        verify(folder,expected)
    except Rejected as exc:
        assert str(exc)==reason, (folder.name, str(exc), reason)
    else:
        raise AssertionError('unexpected acceptance '+folder.name)
tamper=clone('tamper')
data=rows((tamper/'lines.csv').read_bytes())
data[0][4]='321.0000'
with (tamper/'lines.csv').open('w',newline='') as f:
    csv.writer(f,lineterminator='\n').writerows(data)
reject(tamper,a,'payload bytes')
# Recomputed checksum alone is insufficient; an untrusted signer also fails.
unsigned_manifest=signed_manifest(tamper,a)
(tamper/'manifest.json').write_bytes(canonical(unsigned_manifest))
reject(tamper,a,'signature')
sign(tamper,unsigned_manifest,key=attacker)
reject(tamper,a,'signature')
extra=clone('bundle-key')
shutil.copyfile(pin,extra/'public.pem')
reject(extra,a,'file set')
broken=clone('broken-signature')
sig=bytearray((broken/'manifest.sig').read_bytes()); sig[0]^=1
(broken/'manifest.sig').write_bytes(sig)
reject(broken,a,'signature')
print('PASS modified payload, rehashed manifest, substituted signer, bundle key and damaged signature rejected')
reject(valid_b,a,'scope identity')
reject(valid_a,c,'scope identity')
for field in ('job_id','restore_request_id','snapshot_id'):
    mismatch=clone('wrong-'+field)
    changed=copy.deepcopy(ma)
    changed[field]=b[field]
    sign(mismatch,changed)
    reject(mismatch,a,'scope identity')
cross=clone('signed-cross-tenant')
for name in names:
    shutil.copyfile(valid_b/name,cross/name)
sign(cross,signed_manifest(cross,a))
reject(cross,a,'payload scope')
print('PASS authentic wrong tenant/job/snapshot/restore intent and signed foreign payload rejected')
duplicate=clone('duplicate-key')
sign(duplicate,raw=b'{"format":"duplicate",'+canonical(ma)[1:])
reject(duplicate,a,'manifest shape')
wrongfmt=clone('wrong-format')
changed=copy.deepcopy(ma); changed['format']='unknown-v2'; sign(wrongfmt,changed)
reject(wrongfmt,a,'format')
extra_payload=clone('extra-payload')
changed=copy.deepcopy(ma); changed['payloads']['../escape.csv']=changed['payloads']['lines.csv']
sign(extra_payload,changed)
reject(extra_payload,a,'payload allowlist')
missing=clone('missing-file'); (missing/'audit.csv').unlink()
reject(missing,a,'file set')
badcount=clone('wrong-count')
changed=copy.deepcopy(ma); changed['payloads']['lines.csv']['rows']+=1; sign(badcount,changed)
reject(badcount,a,'payload bytes')
badbool=clone('bool-count')
changed=copy.deepcopy(ma); changed['payloads']['lines.csv']['rows']=True; sign(badbool,changed)
reject(badbool,a,'payload descriptor')
bad_audit=clone('wrong-audit')
data=rows((bad_audit/'audit.csv').read_bytes())
data[0][5]='f1120000-0000-0000-0000-000000000009'
with (bad_audit/'audit.csv').open('w',newline='') as f:
    csv.writer(f,lineterminator='\n').writerows(data)
sign(bad_audit,signed_manifest(bad_audit,a))
reject(bad_audit,a,'audit bijection')
symlink=clone('symlink')
(symlink/'lines.csv').unlink(); (symlink/'lines.csv').symlink_to(valid_a/'lines.csv')
reject(symlink,a,'file type or size')
assert verify(valid_a,a)=={name:(valid_a/name).read_bytes() for name in names}
print('PASS signed malformed manifests, invalid payload count/audit, path escape and symlink rejected; original still accepted')
PY
snapshot_rows "$src" > "$tmp/rows-after"
schema_snapshot "$src" > "$tmp/schema-after"
cmp "$tmp/rows-before" "$tmp/rows-after"
cmp "$tmp/schema-before" "$tmp/schema-after"
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM ops.backup_snapshots)=3 AND (SELECT count(*) FROM ops.restore_requests)=3 AND NOT has_table_privilege('upc_runtime','ops.backup_snapshots','SELECT,INSERT,UPDATE,DELETE') AND NOT has_table_privilege('upc_runtime','ops.restore_requests','SELECT,INSERT,UPDATE,DELETE')")" == t ]]
echo 'PASS unchanged database rows, schema and dormant metadata access boundary; no restore or success state'
echo 'Scope: synthetic ephemeral pinned-key authenticity test only, not production key management, signer authorization, encrypted storage, actual restore approval, freshness policy, or full AC-10.'
