#!/usr/bin/env bash
# Committed populated predecessor and actual serialized requests, disposable CI only.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
t=d1320000-0000-4000-8000-000000000002
v=d1330000-0000-4000-8000-000000000002
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('catalog.identity_variant_request_receipts') IS NULL")" == t ]]
python3 - "$tmp/fixture.sql" <<'PY'
from pathlib import Path
import sys
s=Path("db/tests/0139_variant_combination_identity.sql").read_text()
assert s.rstrip().endswith("ROLLBACK;")
i=s.rfind("ROLLBACK;")
Path(sys.argv[1]).write_text(s[:i]+"COMMIT;"+s[i+len("ROLLBACK;"):])
PY
p < "$tmp/fixture.sql"
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND NOT(schemaname='catalog' AND tablename='identity_variant_request_receipts') ORDER BY schemaname,tablename
\gexec
SQL
}
metadata() {
 p -c "SELECT n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') AND NOT(n.nspname='catalog' AND c.relname='identity_variant_request_receipts') ORDER BY 1,2,3"
 p -c "SELECT * FROM pg_policies WHERE NOT(schemaname='catalog' AND tablename='identity_variant_request_receipts') ORDER BY schemaname,tablename,policyname"
 p -c "SELECT * FROM pg_roles ORDER BY rolname"
 p -c "SELECT pg_get_functiondef('catalog.create_identity_variant(uuid,text,text,jsonb)'::regprocedure)"
}
snapshot >"$tmp/before"
metadata >"$tmp/meta-before"
p < db/migrations/0141_identity_variant_request_replay.sql
snapshot >"$tmp/after"
metadata >"$tmp/meta-after"
cmp "$tmp/before" "$tmp/after"
cmp "$tmp/meta-before" "$tmp/meta-after"
[[ "$(p -c "SELECT count(*) FROM catalog.identity_variant_request_receipts")" == 0 ]]
echo 'PASS populated identity receipt upgrade preserves prior domain rows, relation ACL/RLS, policies, roles and canonical writer'
product=$(p -c "SELECT product_id FROM catalog.variants WHERE tenant_id='$t' AND variant_id='$v'")
color=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$t' AND attribute_key='color'")
weight=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$t' AND attribute_key='weight'")
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$t' AND role_key='master-writer'")
for id in "$product" "$color" "$weight" "$role"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
req=a1410000-0000-4000-8000-000000000011
req2=a1410000-0000-4000-8000-000000000012
call="catalog.create_identity_variant('$req','$product','receipt-race','Synthetic receipt',jsonb_build_object('$color','White','$weight','4.00'))"
call2="catalog.create_identity_variant('$req2','$product','revoked-receipt','Revoked',jsonb_build_object('$color','White','$weight','5.00'))"
wait_condition() {
 local sql="$1" n
 for n in {1..100}; do
  [[ "$(p -c "$sql")" == t ]] && return 0
  sleep .1
 done
 echo 'FAIL expected actual request advisory lock'; return 1
}
holder_ready() { wait_condition "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='receipt_holder' AND l.locktype='advisory' AND l.granted)"; }
waiter_blocked() { wait_condition "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='receipt_waiter' AND h.application_name='receipt_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted))"; }
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='receipt_holder';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SELECT $call;
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
SET application_name='receipt_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
SET statement_timeout='40s';
SELECT $call;
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
wait "$waiter" || { cat "$tmp/waiter"; exit 1; }
result=$(p -c "SELECT variant_id FROM catalog.identity_variant_request_receipts WHERE tenant_id='$t' AND request_id='$req'")
[[ "$result" =~ ^[0-9a-f-]{36}$ ]]
grep -Fxq "$result" "$tmp/holder"
grep -Fxq "$result" "$tmp/waiter"
[[ "$(p -c "SELECT count(*) FROM catalog.variants WHERE tenant_id='$t' AND sku='receipt-race'")" == 1 ]]
[[ "$(p -c "SELECT count(*) FROM catalog.variant_attribute_values WHERE tenant_id='$t' AND variant_id='$result'")" == 2 ]]
snapshot >"$tmp/replay-before"
[[ "$(p -c "SET SESSION AUTHORIZATION upc_master_write_b; SELECT $call")" == "$result" ]]
snapshot >"$tmp/replay-after"
cmp "$tmp/replay-before" "$tmp/replay-after"
echo 'PASS actual competing exact requests return one committed variant, one receipt and two assignments; reconnect replay changes no prior facts'
# A committed authorization revocation before release of the actual request lock.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='receipt_holder';
BEGIN;
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-identity-request','$t'::uuid,'$req2'::uuid)::text,0));
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='receipt_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
SET statement_timeout='40s';
SELECT $call2;
SQL
waiter=$!; waiter_blocked
p -c "DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.write'"
snapshot >"$tmp/revoked-before"
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL revoked request admitted'; exit 1; fi
grep -q '42501:.*Identity request access denied after lock' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
snapshot >"$tmp/revoked-after"
cmp "$tmp/revoked-before" "$tmp/revoked-after"
[[ "$(p -c "SELECT count(*) FROM catalog.identity_variant_request_receipts WHERE tenant_id='$t'")" == 1 ]]
echo 'PASS real advisory wait and committed write revocation deny new request without new variant/receipt or other facts'

# Revoked replay must not disclose an existing receipt, even after an actual wait.
receipts() {
 p -c "SELECT to_jsonb(x) FROM catalog.identity_variant_request_receipts x ORDER BY tenant_id,request_id"
}
receipts >"$tmp/receipts-before"
if p -c "SET SESSION AUTHORIZATION upc_master_write_b; SELECT $call" >"$tmp/denied-replay" 2>&1; then
 echo 'FAIL revoked replay admitted'; exit 1
fi
grep -q 'Identity request access denied' "$tmp/denied-replay"
receipts >"$tmp/receipts-after"
cmp "$tmp/receipts-before" "$tmp/receipts-after"
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','catalog.write')"
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='receipt_holder';
BEGIN;
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-identity-request','$t'::uuid,'$req'::uuid)::text,0));
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='receipt_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
SET statement_timeout='40s';
SELECT $call;
SQL
waiter=$!; waiter_blocked
p -c "DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.write'"
snapshot >"$tmp/revoked-replay-before"
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL revoked receipt replay admitted'; exit 1; fi
grep -q '42501:.*Identity request access denied after lock' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
snapshot >"$tmp/revoked-replay-after"
cmp "$tmp/revoked-replay-before" "$tmp/revoked-replay-after"
receipts >"$tmp/receipts-after"
cmp "$tmp/receipts-before" "$tmp/receipts-after"
echo 'PASS existing receipt replay denied before and after real wait with committed revocation; no facts or receipts changed'
# Independent tenant A has its own paid catalog entitlement and uses exactly
# the same request UUID and SKU. A must never obtain tenant B's result.
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_admin;
DO $seed$
DECLARE t uuid:='d1320000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid;
BEGIN
 s:=platform.create_subscription(t,'identity-replay-renew',d,d+30,'Synthetic renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','identity-replay-renew-paid',1000,'IRR',clock_timestamp());
END $seed$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $seed$
DECLARE p uuid; c uuid; v uuid:='d1330000-0000-4000-8000-000000000001';
BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id=v;
 c:=catalog.register_attribute_definition('color','Color','option',ARRAY['Black','White']);
 PERFORM catalog.set_variant_attribute_value(v,c,'Black');
 PERFORM catalog.configure_product_identity(p,ARRAY[c]);
END $seed$;
RESET SESSION AUTHORIZATION;
SQL
ta=d1320000-0000-4000-8000-000000000001
pa=$(p -c "SELECT product_id FROM catalog.variants WHERE tenant_id='$ta' AND variant_id='d1330000-0000-4000-8000-000000000001'")
ca=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$ta' AND attribute_key='color'")
for id in "$pa" "$ca"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
# Foreign product requested before A has any receipt for this key.
if p -c "SET SESSION AUTHORIZATION upc_master_write_a; SELECT $call" >"$tmp/foreign" 2>&1; then
 echo 'FAIL foreign result disclosed'; exit 1
fi
grep -q 'Identity product unavailable' "$tmp/foreign"
receipts >"$tmp/receipts-after"
cmp "$tmp/receipts-before" "$tmp/receipts-after"
calla="catalog.create_identity_variant('$req','$pa','receipt-race','Synthetic receipt',jsonb_build_object('$ca','White'))"
ra=$(p -c "SET SESSION AUTHORIZATION upc_master_write_a; SELECT $calla")
[[ "$ra" =~ ^[0-9a-f-]{36}$ && "$ra" != "$result" ]]
snapshot >"$tmp/tenant-replay-before"
receipts >"$tmp/tenant-receipts-before"
[[ "$(p -c "SET SESSION AUTHORIZATION upc_master_write_a; SELECT $calla")" == "$ra" ]]
snapshot >"$tmp/tenant-replay-after"
receipts >"$tmp/tenant-receipts-after"
cmp "$tmp/tenant-replay-before" "$tmp/tenant-replay-after"
cmp "$tmp/tenant-receipts-before" "$tmp/tenant-receipts-after"
[[ "$(p -c "SELECT count(*) FROM catalog.identity_variant_request_receipts WHERE request_id='$req'")" == 2 ]]
[[ "$(p -c "SELECT variant_id FROM catalog.identity_variant_request_receipts WHERE tenant_id='$t' AND request_id='$req'")" == "$result" ]]
[[ "$(p -c "SELECT count(*) FROM catalog.variant_attribute_values WHERE tenant_id='$ta' AND variant_id='$ra'")" == 1 ]]
# B authorized again: both exact results remain independent.
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','catalog.write')"
snapshot >"$tmp/both-before"
[[ "$(p -c "SET SESSION AUTHORIZATION upc_master_write_b; SELECT $call")" == "$result" ]]
[[ "$(p -c "SET SESSION AUTHORIZATION upc_master_write_a; SELECT $calla")" == "$ra" ]]
snapshot >"$tmp/both-after"
receipts >"$tmp/both-receipts"
cmp "$tmp/both-before" "$tmp/both-after"
cmp "$tmp/tenant-receipts-before" "$tmp/both-receipts"
echo 'PASS two paid tenants share one request UUID and SKU with distinct canonical results, foreign product denied, both exact replays preserve all facts'
