#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
t=d1320000-0000-4000-8000-000000000002
v=d1330000-0000-4000-8000-000000000002
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND (SELECT count(*) FROM catalog.product_identity_attributes WHERE tenant_id='$t')=4")" == t ]]
product=$(p -c "SELECT product_id FROM catalog.variants WHERE tenant_id='$t' AND variant_id='$v'")
color=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$t' AND attribute_key='color'")
weight=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$t' AND attribute_key='weight'")
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$t' AND role_key='master-writer'")
fresh=$(p -c "SET SESSION AUTHORIZATION upc_master_write_b; INSERT INTO catalog.products(tenant_id,name,kind) VALUES('$t','Race fixture','physical') RETURNING product_id")
for id in "$product" "$color" "$weight" "$role" "$fresh"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
wait_condition() {
 local sql="$1" n
 for n in {1..100}; do
  [[ "$(p -c "$sql")" == t ]] && return 0
  sleep .1
 done
 echo 'FAIL expected actual identity advisory lock'; return 1
}
holder_ready() {
 wait_condition "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='identity_holder' AND l.locktype='advisory' AND l.granted)"
}
waiter_blocked() {
 wait_condition "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='identity_waiter' AND h.application_name='identity_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted))"
}
facts() {
 p -c "SELECT k,row FROM (SELECT 'variant' k,to_jsonb(x) row FROM catalog.variants x UNION ALL SELECT 'attribute',to_jsonb(x) FROM catalog.variant_attribute_values x UNION ALL SELECT 'identity',to_jsonb(x) FROM catalog.product_identity_attributes x UNION ALL SELECT 'audit',to_jsonb(x) FROM ops.audit_events x UNION ALL SELECT 'outbox',to_jsonb(x) FROM ops.outbox_events x) q ORDER BY k,row::text"
}
# Configuration wins over a direct insert that was legal before the opt-in.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='identity_holder';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SELECT catalog.configure_product_identity('$fresh',ARRAY['$color'::uuid,'$weight'::uuid]);
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='identity_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SET LOCAL statement_timeout='40s';
INSERT INTO catalog.variants(tenant_id,product_id,sku,name) VALUES('$t','$fresh','race-direct','Bypass');
COMMIT;
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL direct insert admitted'; exit 1; fi
grep -q '42501:.*Configured identity requires' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT count(*) FROM catalog.variants WHERE tenant_id='$t' AND sku='race-direct'")" == 0 ]]
echo 'PASS actual opt-in vs direct variant insert, committed configuration observed after advisory wait'
# Two independent creators compete with numerically equivalent combinations.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='identity_holder';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SELECT catalog.create_identity_variant('$product','race-winner','Winner',jsonb_build_object('$color','White','$weight','3.0'));
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='identity_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT catalog.create_identity_variant('$product','race-loser','Loser',jsonb_build_object('$color','White','$weight','3.000'));
COMMIT;
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL duplicate admitted'; exit 1; fi
grep -q '23505:.*Duplicate variant combination' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT count(*) FROM catalog.variants WHERE tenant_id='$t' AND sku IN ('race-winner','race-loser')")" == 1 ]]
[[ "$(p -c "SELECT count(*) FROM catalog.variant_attribute_values x JOIN catalog.variants v USING(tenant_id,variant_id) WHERE x.tenant_id='$t' AND v.sku='race-winner'")" == 2 ]]
echo 'PASS actual duplicate combination race, exactly one committed variant and two canonical assignments'
# Committed revoke while a guarded creator is blocked.
facts >"$tmp/before"
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='identity_holder';
BEGIN;
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity','$t'::uuid,'$product'::uuid)::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.write';
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='identity_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT catalog.create_identity_variant('$product','race-revoked','Revoked',jsonb_build_object('$color','White','$weight','4'));
COMMIT;
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL revoked creator admitted'; exit 1; fi
grep -q '42501:.*Identity access denied after lock' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
facts >"$tmp/after"; cmp "$tmp/before" "$tmp/after"
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','catalog.write')"
echo 'PASS actual permission revoke vs identity creation; all variant, assignment, mapping, audit and outbox facts unchanged'
# Stale-snapshot direct creation must fail rather than bypass product lock visibility.
if p >"$tmp/isolation" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN ISOLATION LEVEL REPEATABLE READ;
INSERT INTO catalog.variants(tenant_id,product_id,sku,name) VALUES('$t','$fresh','race-stale','Stale');
COMMIT;
SQL
then cat "$tmp/isolation"; echo 'FAIL stale snapshot direct variant insert'; exit 1; fi
grep -q '25000:.*READ COMMITTED required' "$tmp/isolation" || { cat "$tmp/isolation"; exit 1; }
[[ "$(p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$t' AND entity_type='catalog.product_identity_attributes' AND entity_id='$product'")" == 2 ]]
echo 'PASS stale snapshot rejected; identity audit anchored to canonical product'

# Parent deactivation wins over variant creation. The creator must see the
# committed inactive product, not the snapshot at request entry.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='identity_holder';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
UPDATE catalog.products SET is_active=false WHERE product_id='$product';
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='identity_waiter';
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT catalog.create_identity_variant('$product','race-inactive','Inactive',jsonb_build_object('$color','White','$weight','4'));
COMMIT;
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL inactive parent creator admitted'; exit 1; fi
grep -q '23503:.*Identity product unavailable' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT count(*) FROM catalog.variants WHERE tenant_id='$t' AND sku='race-inactive'")" == 0 ]]
p -c "SET SESSION AUTHORIZATION upc_master_write_b; UPDATE catalog.products SET is_active=true WHERE product_id='$product'"
echo 'PASS actual parent deactivation vs creation; committed inactive state enforced without new variant'
# Revocation of paid entitlement for already configured product is not an
# exemption for the pre-existing direct mutable-column writer.
p <<SQL
BEGIN;
SET SESSION AUTHORIZATION upc_master_write_admin;
SELECT platform.record_module_decision('$t','catalog',false,NULL,'Synthetic revoke after configured identity');
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
facts >"$tmp/denied-before"
if p >"$tmp/denied" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION upc_master_write_b;
UPDATE catalog.variants SET name='Denied change' WHERE variant_id='$v';
SQL
then
 # Existing RLS may hide the row instead of raising; either way no mutation.
 facts >"$tmp/denied-after"; cmp "$tmp/denied-before" "$tmp/denied-after"
else
 grep -q '42501:' "$tmp/denied" || { cat "$tmp/denied"; exit 1; }
fi
facts >"$tmp/denied-after"; cmp "$tmp/denied-before" "$tmp/denied-after"
echo 'PASS direct configured variant mutation denied after module revoke'
