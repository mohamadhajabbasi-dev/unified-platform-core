#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 60s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
for migration in db/migrations/*.sql; do
 [[ "$migration" == db/migrations/0108_atomic_inbound_mapping.sql ]] && break
 psql_ci < "$migration"
done
psql_ci < db/tests/0107_atomic_notification_effect.sql
psql_ci <<'SQL'
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1080000-0000-0000-0000-000000000101','inbound-upgrade-a','Synthetic A'),('a1080000-0000-0000-0000-000000000102','inbound-upgrade-b','Synthetic B');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1080000-0000-0000-0000-000000000101','b1080000-0000-0000-0000-000000000101','Synthetic A','physical'),('a1080000-0000-0000-0000-000000000102','b1080000-0000-0000-0000-000000000102','Synthetic B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1080000-0000-0000-0000-000000000101','e1080000-0000-0000-0000-000000000101','b1080000-0000-0000-0000-000000000101','inbound-1','Synthetic'),('a1080000-0000-0000-0000-000000000101','e1080000-0000-0000-0000-000000000102','b1080000-0000-0000-0000-000000000101','inbound-2','Synthetic'),('a1080000-0000-0000-0000-000000000102','e1080000-0000-0000-0000-000000000103','b1080000-0000-0000-0000-000000000102','inbound-1','Synthetic');
INSERT INTO ops.integration_connections(tenant_id,connection_id,connection_key,adapter_key) VALUES
 ('a1080000-0000-0000-0000-000000000101','c1080000-0000-0000-0000-000000000101','one','synthetic-inbound-mapping'),('a1080000-0000-0000-0000-000000000101','c1080000-0000-0000-0000-000000000102','two','synthetic-inbound-mapping'),
 ('a1080000-0000-0000-0000-000000000102','c1080000-0000-0000-0000-000000000103','one','synthetic-inbound-mapping'),('a1080000-0000-0000-0000-000000000101','c1080000-0000-0000-0000-000000000104','other','synthetic');

SELECT ops.record_synthetic_inbound_identity('a1080000-0000-0000-0000-000000000101','c1080000-0000-0000-0000-000000000101','d1080000-0000-0000-0000-000000000100');
SELECT ops.record_synthetic_external_variant_mapping('a1080000-0000-0000-0000-000000000101','c1080000-0000-0000-0000-000000000101','f1080000-0000-0000-0000-000000000100','e1080000-0000-0000-0000-000000000101');
SQL
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('ops','iam','catalog','inventory','procurement','finance','sales') AND p.prokind='f'
 AND NOT(n.nspname='ops' AND p.proname='process_synthetic_inbound_variant')
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('ops','iam','catalog','inventory','procurement','finance','sales') AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0108_atomic_inbound_mapping.sql
psql_ci < db/tests/0108_atomic_inbound_mapping.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed pre-0108 upgrade: prior rows including inbox/mapping, functions, ACL/RLS unchanged'
a='a1080000-0000-0000-0000-000000000101'; b='a1080000-0000-0000-0000-000000000102'; c='c1080000-0000-0000-0000-000000000101'; c2='c1080000-0000-0000-0000-000000000102'; cb='c1080000-0000-0000-0000-000000000103'
v='e1080000-0000-0000-0000-000000000101'; v2='e1080000-0000-0000-0000-000000000102'; vb='e1080000-0000-0000-0000-000000000103'
facts() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND (schemaname,tablename) NOT IN (('ops','inbound_inbox'),('ops','external_variant_mappings')) ORDER BY schemaname,tablename
\gexec
SQL
}
facts > "$tmp/facts_before"
for scenario in rollback replay conflict; do
 case "$scenario" in
 rollback) ev='d1080000-0000-0000-0000-000000000101'; evb="$ev"; ext='f1080000-0000-0000-0000-000000000101'; extb="$ext"; outcome=ROLLBACK; expected="$v2";;
 replay) ev='d1080000-0000-0000-0000-000000000102'; evb="$ev"; ext='f1080000-0000-0000-0000-000000000102'; extb='f1080000-0000-0000-0000-000000000199'; outcome=COMMIT; expected="$v";;
 conflict) ev='d1080000-0000-0000-0000-000000000103'; evb='d1080000-0000-0000-0000-000000000104'; ext='f1080000-0000-0000-0000-000000000103'; extb="$ext"; outcome=COMMIT; expected="$v";;
 esac
 call1="SELECT ops.process_synthetic_inbound_variant('$a','$c','$ev','$ext','$v')"
 call2="SELECT ops.process_synthetic_inbound_variant('$a','$c','$evb','$extb','$v2')"
 psql_ci > "$tmp/first-$scenario" 2>&1 <<SQL &
SET application_name='upc_inbound_first';
BEGIN;
SET LOCAL statement_timeout='45s';
$call1;
SELECT pg_sleep(12);
$outcome;
SQL
 first=$!
 ready=0
 for i in {1..80}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_inbound_first' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM ops.inbound_inbox WHERE tenant_id='$a' AND connection_id='$c' AND source_event_id='$ev'")" == 0 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id='$a' AND connection_id='$c' AND external_variant_id='$ext'")" == 0 ]]
 psql_ci > "$tmp/second-$scenario" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_inbound_second';
SET statement_timeout='45s';
$call2;
SQL
 second=$!
 blocked=0
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity x JOIN pg_stat_activity y ON y.pid=ANY(pg_blocking_pids(x.pid)) WHERE x.application_name='upc_inbound_second' AND y.application_name='upc_inbound_first'")" == 1 ]]; then blocked=1; break; fi
  sleep 0.1
 done
 [[ "$blocked" == 1 ]]
 if [[ "$scenario" == replay ]]; then
  [[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT ops.process_synthetic_inbound_variant('$a','$c2','$ev','$ext','$v2')")" == t ]]
  [[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT ops.process_synthetic_inbound_variant('$b','$cb','$ev','$ext','$vb')")" == t ]]
 fi
 wait "$first" || { cat "$tmp/first-$scenario"; exit 1; }
 grep -qx t "$tmp/first-$scenario"
 if [[ "$scenario" == conflict ]]; then
  if wait "$second"; then echo 'FAIL conflicting inbound mapping accepted'; exit 1; fi
  grep -q '23505: Conflicting canonical variant' "$tmp/second-$scenario"
  [[ "$(psql_ci -c "SELECT count(*) FROM ops.inbound_inbox WHERE tenant_id='$a' AND connection_id='$c' AND source_event_id='$evb'")" == 0 ]]
 else
  wait "$second" || { cat "$tmp/second-$scenario"; exit 1; }
  if [[ "$scenario" == rollback ]]; then grep -qx t "$tmp/second-$scenario"; else grep -qx f "$tmp/second-$scenario"; fi
 fi
 [[ "$(psql_ci -c "SELECT count(*) FROM ops.inbound_inbox WHERE tenant_id='$a' AND connection_id='$c' AND source_event_id='$ev'")" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id='$a' AND connection_id='$c' AND external_variant_id='$ext' AND variant_id='$expected'")" == 1 ]]
 [[ "$(psql_ci -c "$call1")" == f ]]
 echo "PASS actual inbound blocker: $scenario, committed identity and mapping converge"
done
[[ "$(psql_ci -c "SELECT count(*) FROM ops.inbound_inbox WHERE tenant_id IN('$a','$b')")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id IN('$a','$b')")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id='$a' AND connection_id='$c' AND external_variant_id='f1080000-0000-0000-0000-000000000199'")" == 0 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id='$a' AND connection_id='$c2' AND variant_id='$v2'")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id='$b' AND connection_id='$cb' AND variant_id='$vb'")" == 1 ]]
facts > "$tmp/facts_after"
cmp "$tmp/facts_before" "$tmp/facts_after"
echo 'PASS independent tenant/connection and all other canonical rows unchanged'
