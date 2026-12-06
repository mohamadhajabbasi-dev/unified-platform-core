#!/usr/bin/env bash
# Security-only integration after committed 0128; original source 0130 labels retained.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL")" == t ]]
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('platform.current_paid_module_status()') IS NOT NULL AND count(*)=3 FROM platform.subscriptions")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
a=b0000000-0000-0000-0000-000000000001
b=b0000000-0000-0000-0000-000000000002
mid=$(psql_ci -c "SELECT module_id FROM platform.modules WHERE module_key='commerce'")
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date+100")
e=$(psql_ci -c "SELECT '$d'::date+30")
sid=$(psql_ci -c "SET SESSION AUTHORIZATION upc_paid_menu_admin; SELECT platform.create_subscription('$a','diagnostic-new','$d','$e','Synthetic diagnostic',100,'IRR');")
old_sid=$(psql_ci -c "SELECT subscription_id FROM platform.subscriptions WHERE tenant_id='$a' AND request_key='menu-a'")
[[ "$sid" =~ ^[0-9a-f-]{36}$ && "$old_sid" =~ ^[0-9a-f-]{36}$ ]]
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
metadata() {
 psql_ci <<'SQL'
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,p.prosecdef,p.proconfig,p.provolatile,
 CASE WHEN p.oid IN ('platform.record_module_decision(uuid,text,boolean,timestamptz,text)'::regprocedure,'platform.specify_purchased_module(uuid,uuid,text)'::regprocedure)
 THEN '[body under test]' ELSE pg_get_functiondef(p.oid) END
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('platform','iam') AND p.prokind='f' ORDER BY 1,2,3;
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relrowsecurity,c.relforcerowsecurity,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('platform','iam','ops') AND c.relkind IN ('r','v','S') ORDER BY 1,2;
SELECT * FROM pg_policies WHERE schemaname IN ('platform','iam','ops') ORDER BY schemaname,tablename,policyname;
SQL
}
wait_lock() {
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='$1' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
  sleep 0.1
 done
 echo 'FAIL expected holder not observed'; return 1
}
wait_blocked() {
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='$1' AND h.application_name='$2' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]] && return 0
  sleep 0.1
 done
 echo 'FAIL expected waiter not observed'; return 1
}
race() {
 local phase="$1" kind="$2" lock_sql call_sql first second
 case "$kind" in
  approval) lock_sql="SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('module','$a'::uuid,'$mid'::uuid)::text,0));"
    call_sql="SELECT platform.record_module_decision('$a','commerce',false,NULL,'Synthetic blocked approval');";;
  purchase_new) lock_sql="SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-invoice','$a'::uuid,'$sid'::uuid)::text,0));"
    call_sql="SELECT platform.specify_purchased_module('$a','$sid','catalog');";;
  purchase_replay) lock_sql="SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-invoice','$a'::uuid,'$old_sid'::uuid)::text,0));"
    call_sql="SELECT platform.specify_purchased_module('$a','$old_sid','commerce');";;
  *) return 1;;
 esac
 snapshot >"$tmp/before"
 psql_ci >"$tmp/$phase-holder" 2>&1 <<SQL &
SET application_name='mod_${phase}_holder';
BEGIN;
SET LOCAL statement_timeout='40s';
$lock_sql
UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_paid_menu_admin';
SELECT pg_sleep(8);
COMMIT;
SQL
 first=$!
 wait_lock "mod_${phase}_holder"
 psql_ci >"$tmp/$phase-waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='mod_${phase}_waiter';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
BEGIN;
SET LOCAL statement_timeout='40s';
$call_sql
ROLLBACK;
SQL
 second=$!
 wait_blocked "mod_${phase}_waiter" "mod_${phase}_holder"
 wait "$first" || { cat "$tmp/$phase-holder"; return 1; }
 if wait "$second"; then cat "$tmp/$phase-waiter"; echo 'FAIL revoked actor admitted'; return 1; fi
 grep -q '42501:' "$tmp/$phase-waiter" || { cat "$tmp/$phase-waiter"; return 1; }
 echo "PASS 0130 corrected post-lock denial: $kind"
 [[ "$(psql_ci -c "SELECT revoked_at IS NOT NULL FROM iam.platform_staff_assignments WHERE login_role='upc_paid_menu_admin'")" == t ]]
 psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_paid_menu_admin'"
 snapshot >"$tmp/after"
 cmp "$tmp/before" "$tmp/after"
}
metadata >"$tmp/metadata-before"
snapshot >"$tmp/original"
psql_ci < db/migrations/0129_module_post_lock_authorization.sql
metadata >"$tmp/metadata-after"
cmp "$tmp/metadata-before" "$tmp/metadata-after"
snapshot >"$tmp/patched"
cmp "$tmp/original" "$tmp/patched"
for kind in approval purchase_new purchase_replay; do race "fixed_$kind" "$kind"; done
# Authorized controls, including current status separation and immutable invoiced scope.
psql_ci <<SQL
BEGIN;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('$a','commerce',false,NULL,'Authorized synthetic');
SELECT platform.specify_purchased_module('$a','$sid','catalog');
SELECT platform.specify_purchased_module('$a','$old_sid','commerce');
RESET SESSION AUTHORIZATION;
DO \$control\$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM platform.subscription_modules WHERE tenant_id='$a' AND subscription_id='$sid')
 OR (SELECT enabled FROM platform.tenant_module_grants WHERE tenant_id='$a' AND module_id='$mid' ORDER BY decision_id DESC LIMIT 1) IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'FAIL authorized controls'; END IF;
END \$control\$;
ROLLBACK;
SQL
snapshot >"$tmp/controls-after"
cmp "$tmp/original" "$tmp/controls-after"
echo 'PASS authorized controls, identical prior rows and function ownership/ACL/RLS'
# Reject stale transaction snapshots; both writers must use READ COMMITTED.
for call in "SELECT platform.record_module_decision('$a','commerce',true,NULL,'Isolation test');" "SELECT platform.specify_purchased_module('$a','$sid','catalog');"; do
 if psql_ci >"$tmp/isolation" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION upc_paid_menu_admin;
BEGIN ISOLATION LEVEL REPEATABLE READ;
$call
ROLLBACK;
SQL
 then cat "$tmp/isolation"; echo 'FAIL repeatable read accepted'; exit 1; fi
 grep -q '25000:' "$tmp/isolation" || { cat "$tmp/isolation"; exit 1; }
done
echo 'PASS both module writers reject stale transaction isolation'
# Paired 0130 fixture includes employee scope checks. Re-run the exact employee
# portion against the committed prior data, preserving all 0129 price versions.
{ printf 'BEGIN;\n'; sed -n '/^CREATE ROLE upc_module_employee_a /,/^ROLLBACK;$/p' db/tests/0129_module_post_lock_authorization.sql; } | psql_ci
snapshot >"$tmp/employee-after"
cmp "$tmp/original" "$tmp/employee-after"
echo 'PASS 0130 employee scope rehearsal rolled back; prior domain and pricing rows unchanged'
