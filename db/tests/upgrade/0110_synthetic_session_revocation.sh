#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 60s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
for migration in db/migrations/*.sql; do
 [[ "$migration" == db/migrations/0110_synthetic_session_revocation.sql ]] && break
 psql_ci < "$migration"
done
psql_ci < db/tests/0109_security_selector_matching.sql
psql_ci <<'SQL'
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1100000-0000-0000-0000-000000000101','session-revoke-upgrade-a','Synthetic A'),
 ('a1100000-0000-0000-0000-000000000102','session-revoke-upgrade-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1100000-0000-0000-0000-000000000101','test','session-revoke-upgrade-a'),
 ('b1100000-0000-0000-0000-000000000102','test','session-revoke-upgrade-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1100000-0000-0000-0000-000000000101','b1100000-0000-0000-0000-000000000101'),
 ('a1100000-0000-0000-0000-000000000102','b1100000-0000-0000-0000-000000000102');
INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id) VALUES
 ('a1100000-0000-0000-0000-000000000101','b1100000-0000-0000-0000-000000000101','c1100000-0000-0000-0000-000000000101'),
 ('a1100000-0000-0000-0000-000000000101','b1100000-0000-0000-0000-000000000101','c1100000-0000-0000-0000-000000000102'),
 ('a1100000-0000-0000-0000-000000000102','b1100000-0000-0000-0000-000000000102','c1100000-0000-0000-0000-000000000101'),
 ('a1100000-0000-0000-0000-000000000102','b1100000-0000-0000-0000-000000000102','c1100000-0000-0000-0000-000000000102');
SQL
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(%s ORDER BY (%s)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,expr,expr,schemaname,tablename)
 FROM (SELECT schemaname,tablename,CASE WHEN (schemaname,tablename)=('iam','user_auth_sessions') THEN 'to_jsonb(t)-''revocation_recorded_at''' ELSE 'to_jsonb(t)' END AS expr FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%') q ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f'
 AND NOT(n.nspname='iam' AND p.proname='record_synthetic_session_revocation')
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0110_synthetic_session_revocation.sql
[[ "$(psql_ci -c "SELECT count(*) FROM iam.user_auth_sessions WHERE revocation_recorded_at IS NOT NULL")" == 0 ]]
psql_ci < db/tests/0110_synthetic_session_revocation.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed pre-0110 upgrade: previous rows/columns, functions and ACL/RLS unchanged; no marker backfill'
a='a1100000-0000-0000-0000-000000000101'; b='a1100000-0000-0000-0000-000000000102'
ua='b1100000-0000-0000-0000-000000000101'; ub='b1100000-0000-0000-0000-000000000102'
for scenario in commit rollback; do
 if [[ "$scenario" == commit ]]; then outcome=COMMIT; sid='c1100000-0000-0000-0000-000000000101'; expected=f; else outcome=ROLLBACK; sid='c1100000-0000-0000-0000-000000000102'; expected=t; fi
 psql_ci > "$tmp/first-$scenario" 2>&1 <<SQL &
SET application_name='upc_session_revocation_first';
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT iam.record_synthetic_session_revocation('$a','$ua','$sid');
SELECT pg_sleep(9);
$outcome;
SQL
 first=$!
 ready=0
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_session_revocation_first' AND wait_event='PgSleep' AND datname=current_database()")" == 1 ]]; then ready=1; break; fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]]
 [[ "$(psql_ci -c "SELECT revocation_recorded_at IS NULL FROM iam.user_auth_sessions WHERE tenant_id='$a' AND session_id='$sid'")" == t ]]
 psql_ci > "$tmp/second-$scenario" 2>&1 <<SQL &
SET application_name='upc_session_revocation_second';
SET statement_timeout='35s';
SELECT iam.record_synthetic_session_revocation('$a','$ua','$sid');
SQL
 second=$!
 blocked=0
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_session_revocation_second' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_session_revocation_first' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]; then blocked=1; break; fi
  sleep 0.1
 done
 [[ "$blocked" == 1 ]]
 [[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT iam.record_synthetic_session_revocation('$b','$ub','$sid')")" == t ]]
 wait "$first" || { cat "$tmp/first-$scenario"; exit 1; }
 wait "$second" || { cat "$tmp/second-$scenario"; exit 1; }
 grep -qx t "$tmp/first-$scenario"
 grep -qx "$expected" "$tmp/second-$scenario"
 marker="$(psql_ci -c "SELECT revocation_recorded_at FROM iam.user_auth_sessions WHERE tenant_id='$a' AND session_id='$sid'")"
 [[ -n "$marker" ]]
 [[ "$(psql_ci -c "SELECT iam.record_synthetic_session_revocation('$a','$ua','$sid')")" == f ]]
 [[ "$(psql_ci -c "SELECT revocation_recorded_at FROM iam.user_auth_sessions WHERE tenant_id='$a' AND session_id='$sid'")" == "$marker" ]]
 echo "PASS synthetic session revocation contention: observed blocker, $scenario outcome, independent tenant and stable marker"
done
[[ "$(psql_ci -c "SELECT count(*) FROM iam.user_auth_sessions WHERE revocation_recorded_at IS NOT NULL")" == 4 ]]
snapshot > "$tmp/final"
cmp "$tmp/before" "$tmp/final"
echo 'PASS synthetic session revocation: four scoped markers, all prior facts/functions/ACL/RLS unchanged'
