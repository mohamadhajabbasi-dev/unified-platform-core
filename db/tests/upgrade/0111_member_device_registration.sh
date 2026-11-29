#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 60s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
for migration in db/migrations/*.sql; do
 [[ "$migration" == db/migrations/0111_member_device_registration.sql ]] && break
 psql_ci < "$migration"
done
psql_ci < db/tests/0110_synthetic_session_revocation.sql
psql_ci <<'SQL'
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1100000-0000-0000-0000-000000000101','device-reg-upgrade-a','Synthetic A'),
 ('a1100000-0000-0000-0000-000000000102','device-reg-upgrade-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1100000-0000-0000-0000-000000000101','test','device-reg-upgrade-a'),
 ('b1100000-0000-0000-0000-000000000102','test','device-reg-upgrade-b');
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
 FROM (SELECT schemaname,tablename,CASE WHEN (schemaname,tablename)=('iam','user_auth_sessions') THEN 'to_jsonb(t)-''device_registration_id''' ELSE 'to_jsonb(t)' END AS expr FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' AND (schemaname,tablename)<>('iam','member_device_registrations')) q ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f'
 
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' AND (n.nspname,c.relname)<>('iam','member_device_registrations') ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0111_member_device_registration.sql
[[ "$(psql_ci -c "SELECT count(*) FROM iam.user_auth_sessions WHERE device_registration_id IS NOT NULL")" == 0 ]]
psql_ci < db/tests/0111_member_device_registration.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed pre-0111 upgrade: previous rows/columns, functions and ACL/RLS unchanged; no device binding backfill'
a='a1100000-0000-0000-0000-000000000101'; b='a1100000-0000-0000-0000-000000000102'
ua='b1100000-0000-0000-0000-000000000101'; ub='b1100000-0000-0000-0000-000000000102'
for outcome in COMMIT ROLLBACK; do
 if [[ "$outcome" == COMMIT ]]; then d='d1111000-0000-0000-0000-000000000101'; else d='d1111000-0000-0000-0000-000000000102'; fi
 psql_ci > "$tmp/first-$outcome" 2>&1 <<SQL &
SET application_name='upc_device_first';
BEGIN;
SET LOCAL statement_timeout='40s';
INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES('$a','$ua','$d');
SELECT pg_sleep(10);
$outcome;
SQL
 first=$!
 ready=0
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_device_first' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.member_device_registrations WHERE tenant_id='$a' AND user_id='$ua' AND registration_id='$d'")" == 0 ]]
 psql_ci > "$tmp/second-$outcome" 2>&1 <<SQL &
SET application_name='upc_device_second';
SET statement_timeout='35s';
WITH inserted AS (INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES('$a','$ua','$d') ON CONFLICT DO NOTHING RETURNING 1) SELECT count(*) FROM inserted;
SQL
 second=$!
 blocked=0
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_device_second' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_device_first' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]; then blocked=1; break; fi
  sleep 0.1
 done
 [[ "$blocked" == 1 ]]
 psql_ci -c "SET statement_timeout='3s'; INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES('$b','$ub','$d')"
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_device_second' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_device_first' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]
 wait "$first" || { cat "$tmp/first-$outcome"; exit 1; }
 wait "$second" || { cat "$tmp/second-$outcome"; exit 1; }
 if [[ "$outcome" == COMMIT ]]; then grep -qx 0 "$tmp/second-$outcome"; else grep -qx 1 "$tmp/second-$outcome"; fi
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.member_device_registrations WHERE registration_id='$d'")" == 2 ]]
 echo "PASS synthetic device association $outcome: observed unique-key blocker, invisible uncommitted registration and independent tenant"
done
snapshot > "$tmp/final"
cmp "$tmp/before" "$tmp/final"
echo 'PASS synthetic device association upgrade: four scoped registrations and all preexisting facts/functions/ACL/RLS preserved'
