#!/usr/bin/env bash
# Synthetic PG16 only. Actual definition lock waits and committed business effects.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('catalog.retire_attribute_option(text,text)') IS NOT NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tenant=d1340000-0000-4000-8000-000000000002
v=d1350000-0000-4000-8000-000000000002
v2=d1380000-0000-4000-8000-000000000003
p <<SQL
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,'$v2',product_id,'retirement-race-new','New variant'
 FROM catalog.variants WHERE tenant_id='$tenant' AND variant_id='$v';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.register_attribute_definition('retirement-race','Race retirement','option',ARRAY['X','Y','Z']) AS a \gset
SELECT catalog.set_variant_attribute_value('$v',:'a','X');
RESET SESSION AUTHORIZATION;
SQL
a=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_key='retirement-race'")
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$tenant' AND role_key='typed-upgrader'")
[[ "$a" =~ ^[0-9a-f-]{36}$ && "$role" =~ ^[0-9a-f-]{36}$ ]]
audit() { p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$tenant' AND entity_type='catalog.attribute_definitions' AND entity_id='$a' AND event_type='update'"; }
state() { p -c "SELECT retired_options FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_id='$a'"; }
original() { p -c "SELECT to_jsonb(x) FROM catalog.variant_attribute_values x WHERE tenant_id='$tenant' AND variant_id='$v' AND attribute_id='$a'"; }
original >"$tmp/original"
wait_holder() { for i in {1..100}; do
 [[ "$(p -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='retirement_holder' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
 sleep .1; done; echo 'FAIL retirement holder not observed'; return 1; }
wait_blocked() { for i in {1..100}; do
 [[ "$(p -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='retirement_waiter' AND h.application_name='retirement_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]] && return 0
 sleep .1; done; echo 'FAIL retirement waiter not blocked'; return 1; }
race() {
 local first_sql="$1" second_sql="$2" expected="$3" first second
 p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='retirement_holder';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
BEGIN; SET LOCAL statement_timeout='40s';
$first_sql
SELECT pg_sleep(5);
COMMIT;
SQL
 first=$!; wait_holder
 p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='retirement_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
$second_sql
SQL
 second=$!; wait_blocked
 wait "$first" || { cat "$tmp/holder"; return 1; }
 if [[ "$expected" == success ]]; then
  wait "$second" || { cat "$tmp/waiter"; return 1; }
 else
  if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL retired assignment admitted'; return 1; fi
  grep -q "$expected:" "$tmp/waiter"
 fi
}
race "SELECT catalog.retire_attribute_option('retirement-race','X');" "SELECT catalog.set_variant_attribute_value('$v2','$a','X');" 22023
[[ "$(state)" == '{X}' && "$(audit)" == 1 ]]
[[ "$(p -c "SELECT count(*) FROM catalog.variant_attribute_values WHERE tenant_id='$tenant' AND variant_id='$v2' AND attribute_id='$a'")" == 0 ]]
original >"$tmp/after"; cmp "$tmp/original" "$tmp/after"
echo 'PASS actual retirement before new assignment, rejected and prior value preserved'
race "SELECT catalog.set_variant_attribute_value('$v2','$a','Y');" "SELECT catalog.retire_attribute_option('retirement-race','Y');" success
[[ "$(state)" == '{X,Y}' && "$(audit)" == 2 ]]
[[ "$(p -c "SELECT value_text FROM catalog.variant_attribute_values WHERE tenant_id='$tenant' AND variant_id='$v2' AND attribute_id='$a'")" == Y ]]
echo 'PASS actual assignment before retirement, committed historical value preserved'
race "SELECT catalog.retire_attribute_option('retirement-race','Z');" "SELECT catalog.retire_attribute_option('retirement-race','Z');" success
[[ "$(state)" == '{X,Y,Z}' && "$(audit)" == 3 ]]
echo 'PASS actual retirement replay, one audit'
race "SELECT catalog.extend_attribute_options('retirement-race',ARRAY['X','Y','Z'],ARRAY['X','Y','Z','Q']);" "SELECT catalog.retire_attribute_option('retirement-race','Q');" success
[[ "$(state)" == '{X,Y,Z,Q}' && "$(audit)" == 5 ]]
echo 'PASS actual extension then retirement, both committed without lost metadata'
p <<SQL
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.extend_attribute_options('retirement-race',ARRAY['X','Y','Z','Q'],ARRAY['X','Y','Z','Q','R']);
RESET SESSION AUTHORIZATION;
SQL
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='retirement_holder';
BEGIN; SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition','$tenant'::uuid,'retirement-race')::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='catalog.write';
SELECT pg_sleep(5);
COMMIT;
SQL
first=$!; wait_holder
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='retirement_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
SELECT catalog.retire_attribute_option('retirement-race','R');
SQL
second=$!; wait_blocked
wait "$first" || { cat "$tmp/holder"; exit 1; }
if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL retirement after revoked grant'; exit 1; fi
grep -q '42501:' "$tmp/waiter"
[[ "$(state)" == '{X,Y,Z,Q}' && "$(audit)" == 6 ]]
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$tenant','$role','catalog.write')"
p <<SQL
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.retire_attribute_option('retirement-race','R');
RESET SESSION AUTHORIZATION;
SQL
[[ "$(state)" == '{X,Y,Z,Q,R}' && "$(audit)" == 7 ]]
echo 'PASS actual retirement post-lock committed revoke and authorized retry'

# Revocation while a *changed assignment* is blocked on the new definition lock.
p <<SQL
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.extend_attribute_options('retirement-race',ARRAY['X','Y','Z','Q','R'],ARRAY['X','Y','Z','Q','R','S']);
RESET SESSION AUTHORIZATION;
SQL
assignment() { p -c "SELECT to_jsonb(x) FROM catalog.variant_attribute_values x WHERE tenant_id='$tenant' AND variant_id='$v2' AND attribute_id='$a'"; }
assignment >"$tmp/assignment-before"
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='retirement_holder';
BEGIN; SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition','$tenant'::uuid,'retirement-race')::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='catalog.write';
SELECT pg_sleep(5);
COMMIT;
SQL
first=$!; wait_holder
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='retirement_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
SELECT catalog.set_variant_attribute_value('$v2','$a','S');
SQL
second=$!; wait_blocked
wait "$first" || { cat "$tmp/holder"; exit 1; }
if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL assignment after revoked grant'; exit 1; fi
grep -q '42501:' "$tmp/waiter"
assignment >"$tmp/assignment-after"
cmp "$tmp/assignment-before" "$tmp/assignment-after"
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$tenant','$role','catalog.write')"
p <<SQL
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.set_variant_attribute_value('$v2','$a','S');
RESET SESSION AUTHORIZATION;
SQL
[[ "$(p -c "SELECT value_text FROM catalog.variant_attribute_values WHERE tenant_id='$tenant' AND variant_id='$v2' AND attribute_id='$a'")" == S ]]
echo 'PASS actual assignment definition-lock revoke, preserved old value and authorized retry'
