#!/usr/bin/env bash
# Synthetic PostgreSQL only. Test observed lock waits, committed effects and revocation.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
dir=docs/candidates/catalog_attribute_lifecycle
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('catalog.extend_attribute_options(text,text[],text[])') IS NOT NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tenant=d1340000-0000-4000-8000-000000000002
v=d1350000-0000-4000-8000-000000000002
p <<'SQL'
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.register_attribute_definition('extension-race','Race option','option',ARRAY['X']) AS a \gset
SELECT catalog.set_variant_attribute_value('d1350000-0000-4000-8000-000000000002',:'a','X');
RESET SESSION AUTHORIZATION;
SQL
a=$(p -c "SELECT attribute_id FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_key='extension-race'")
[[ "$a" =~ ^[0-9a-f-]{36}$ ]]
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$tenant' AND role_key='typed-upgrader'")
[[ "$role" =~ ^[0-9a-f-]{36}$ ]]
snapshot() { p -c "SELECT to_jsonb(x) FROM catalog.variant_attribute_values x WHERE tenant_id='$tenant' AND attribute_id='$a'"; }
snapshot > "$tmp/prior"
audit() { p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$tenant' AND entity_type='catalog.attribute_definitions' AND entity_id='$a' AND event_type='update'"; }
options() { p -c "SELECT allowed_options FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_id='$a'"; }
[[ "$(audit)" == 0 && "$(options)" == '{X}' ]]
wait_holder() { for i in {1..100}; do
 [[ "$(p -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='extension_holder' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
 sleep .1; done; echo 'FAIL extension holder not observed'; return 1; }
wait_blocked() { for i in {1..100}; do
 [[ "$(p -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='extension_waiter' AND h.application_name='extension_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]] && return 0
 sleep .1; done; echo 'FAIL extension waiter not blocked'; return 1; }
race() {
 local first_sql="$1" second_sql="$2" expected="$3" first second
 p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='extension_holder';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
BEGIN; SET LOCAL statement_timeout='40s';
$first_sql
SELECT pg_sleep(5);
COMMIT;
SQL
 first=$!; wait_holder
 p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='extension_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
$second_sql
SQL
 second=$!; wait_blocked
 wait "$first" || { cat "$tmp/holder"; return 1; }
 if [[ "$expected" == replay ]]; then
  wait "$second" || { cat "$tmp/waiter"; return 1; }
  [[ "$(head -n1 "$tmp/holder")" == "$a" && "$(head -n1 "$tmp/waiter")" == "$a" ]]
 else
  if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL stale option writer succeeded'; return 1; fi
  grep -q '23505:' "$tmp/waiter"
 fi
}
race "SELECT catalog.extend_attribute_options('extension-race',ARRAY['X'],ARRAY['X','Y']);" "SELECT catalog.extend_attribute_options('extension-race',ARRAY['X'],ARRAY['X','Y']);" replay
[[ "$(options)" == '{X,Y}' && "$(audit)" == 1 ]]
echo 'PASS actual simultaneous option extension replay, one audit'
race "SELECT catalog.extend_attribute_options('extension-race',ARRAY['X','Y'],ARRAY['X','Y','Z']);" "SELECT catalog.extend_attribute_options('extension-race',ARRAY['X','Y'],ARRAY['X','Y','W']);" conflict
[[ "$(options)" == '{X,Y,Z}' && "$(audit)" == 2 ]]
echo 'PASS actual conflicting option extension, no lost update'
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='extension_holder';
BEGIN; SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition','$tenant'::uuid,'extension-race')::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='catalog.write';
SELECT pg_sleep(5);
COMMIT;
SQL
first=$!; wait_holder
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='extension_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
SELECT catalog.extend_attribute_options('extension-race',ARRAY['X','Y','Z'],ARRAY['X','Y','Z','Q']);
SQL
second=$!; wait_blocked
wait "$first" || { cat "$tmp/holder"; exit 1; }
if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL post-lock revoke admitted'; exit 1; fi
grep -q '42501:' "$tmp/waiter"
[[ "$(options)" == '{X,Y,Z}' && "$(audit)" == 2 ]]
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$tenant','$role','catalog.write')"
p <<'SQL'
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.extend_attribute_options('extension-race',ARRAY['X','Y','Z'],ARRAY['X','Y','Z','Q']);
RESET SESSION AUTHORIZATION;
SQL
[[ "$(options)" == '{X,Y,Z,Q}' && "$(audit)" == 3 ]]
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
echo 'PASS actual committed permission revoke after lock, authorized retry and unchanged assigned value'
