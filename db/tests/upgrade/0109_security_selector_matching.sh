#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 60s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
for migration in db/migrations/*.sql; do
 [[ "$migration" == db/migrations/0109_security_selector_matching.sql ]] && break
 psql_ci < "$migration"
done
psql_ci < db/tests/0108_atomic_inbound_mapping.sql
psql_ci <<'SQL'
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1090000-0000-0000-0000-000000000101','selector-upgrade-a','Synthetic A'),('a1090000-0000-0000-0000-000000000102','selector-upgrade-b','Synthetic B'),('a1090000-0000-0000-0000-000000000103','selector-upgrade-empty','Synthetic empty');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network) VALUES
 ('a1090000-0000-0000-0000-000000000101','b1090000-0000-0000-0000-000000000101','192.0.2.0/24'),
 ('a1090000-0000-0000-0000-000000000101','b1090000-0000-0000-0000-000000000102','192.0.2.128/25'),
 ('a1090000-0000-0000-0000-000000000101','b1090000-0000-0000-0000-000000000103','2001:db8::/32'),
 ('a1090000-0000-0000-0000-000000000101','b1090000-0000-0000-0000-000000000104','2001:db8::1/128'),
 ('a1090000-0000-0000-0000-000000000102','b1090000-0000-0000-0000-000000000101','192.0.2.0/24');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES
 ('a1090000-0000-0000-0000-000000000101','b1090000-0000-0000-0000-000000000105','ZZ'),('a1090000-0000-0000-0000-000000000102','b1090000-0000-0000-0000-000000000106','ZZ');
SQL
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('ops','iam','catalog','inventory','procurement','finance','sales') AND p.prokind='f'
 AND NOT(n.nspname='iam' AND p.proname='match_synthetic_source_selectors')
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('ops','iam','catalog','inventory','procurement','finance','sales') AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0109_security_selector_matching.sql
psql_ci < db/tests/0109_security_selector_matching.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed pre-0109 upgrade: previous rows, functions, ACL/RLS unchanged'
a='a1090000-0000-0000-0000-000000000101'; b='a1090000-0000-0000-0000-000000000102'; p='b1090000-0000-0000-0000-000000000101'; pc='b1090000-0000-0000-0000-000000000105'; pcb='b1090000-0000-0000-0000-000000000106'
# A real writer changes both selectors within one transaction. A separate reader
# must see old committed state without blocking, then see all or none after exit.
for scenario in rollback commit; do
 if [[ "$scenario" == rollback ]]; then outcome=ROLLBACK; else outcome=COMMIT; fi
 psql_ci > "$tmp/writer-$scenario" 2>&1 <<SQL &
SET application_name='upc_selector_writer_109';
BEGIN;
SET LOCAL statement_timeout='40s';
UPDATE iam.security_policies SET source_network='198.51.100.0/24' WHERE tenant_id='$a' AND policy_id='$p';
UPDATE iam.security_policies SET source_country='XY' WHERE tenant_id='$a' AND policy_id='$pc';
SELECT pg_sleep(8);
$outcome;
SQL
 writer=$!
 ready=0
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_selector_writer_109' AND wait_event='PgSleep' AND datname=current_database()")" == 1 ]]; then ready=1; break; fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]]
 [[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT count(*) FROM iam.match_synthetic_source_selectors('$a','192.0.2.1','ZZ')")" == 2 ]]
 [[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT count(*) FROM iam.match_synthetic_source_selectors('$a','198.51.100.1','XY')")" == 0 ]]
 [[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT count(*) FROM iam.match_synthetic_source_selectors('$b','192.0.2.1','ZZ')")" == 2 ]]
 wait "$writer" || { cat "$tmp/writer-$scenario"; exit 1; }
 if [[ "$scenario" == rollback ]]; then old=2; new=0; else old=0; new=2; fi
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.match_synthetic_source_selectors('$a','192.0.2.1','ZZ')")" == "$old" ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.match_synthetic_source_selectors('$a','198.51.100.1','XY')")" == "$new" ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.match_synthetic_source_selectors('$b','192.0.2.1','ZZ')")" == 2 ]]
 echo "PASS source selector snapshot: uncommitted edits invisible, $scenario outcome, independent tenant"
done
# Restore exactly the fixture values, then verify every prior row and definition.
psql_ci -c "BEGIN; UPDATE iam.security_policies SET source_network='192.0.2.0/24' WHERE tenant_id='$a' AND policy_id='$p'; UPDATE iam.security_policies SET source_country='ZZ' WHERE tenant_id='$a' AND policy_id='$pc'; COMMIT;"
snapshot > "$tmp/restored"
cmp "$tmp/before" "$tmp/restored"
echo 'PASS read-only matcher and fixture restore: all prior rows/functions/ACL/RLS unchanged'
