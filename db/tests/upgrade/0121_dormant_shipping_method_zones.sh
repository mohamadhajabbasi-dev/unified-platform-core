#!/usr/bin/env bash
set -euo pipefail
: "$PG_CONTAINER"
export LC_ALL=C
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0121_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 120 ]]
awk '/^-- 0121 TEST START$/{exit} {print}' db/tests/0121_dormant_shipping_method_zones.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND NOT (schemaname='sales' AND tablename='shipping_method_zones') ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('core','ops','iam','platform','catalog','inventory','procurement','finance','sales','crm','content','analytics','hr','web') AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','ops','iam','platform','catalog','inventory','procurement','finance','sales','crm','content','analytics','hr','web') AND c.relkind='r'
 AND NOT (n.nspname='sales' AND c.relname='shipping_method_zones') ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
[[ "$(psql_ci -c "SELECT count(*) FROM sales.shipping_methods WHERE tenant_id IN ('a1210000-0000-0000-0000-000000000001','a1210000-0000-0000-0000-000000000002')")" == 4 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM sales.shipping_zones WHERE tenant_id IN ('a1210000-0000-0000-0000-000000000001','a1210000-0000-0000-0000-000000000002')")" == 4 ]]
[[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT conrelid FROM pg_constraint WHERE contype='f' AND confrelid IN ('sales.shipping_methods'::regclass,'sales.shipping_zones'::regclass) GROUP BY conrelid HAVING count(DISTINCT confrelid)=2)")" == t ]]
snapshot > "$tmp/before"
psql_ci < db/migrations/0121_dormant_shipping_method_zones.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
[[ "$(psql_ci -c "SELECT count(*) FROM sales.shipping_method_zones")" == 0 ]]
echo 'PASS committed 0121 upgrade: four existing methods, four zones, previous rows, functions, ACLs and RLS preserved; no overlapping FK relation or backfill'
a=a1210000-0000-0000-0000-000000000001
b=a1210000-0000-0000-0000-000000000002
race() {
 local label="$1" first_sql="$2" second_sql="$3" finish="$4" independent_sql="$5" visibility="$6" h s ready=0 blocked=0
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_shiplink_holder';
BEGIN;
SET LOCAL statement_timeout='40s';
$first_sql;
SELECT pg_sleep(15);
$finish;
SQL
 h=$!
 for i in {1..70}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_shiplink_holder' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; return 1; }
 [[ "$(psql_ci -c "$visibility")" == 0 ]]
 psql_ci >"$tmp/$label.s" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_shiplink_waiter';
SET statement_timeout='40s';
$second_sql;
SQL
 s=$!
 for i in {1..70}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity a JOIN pg_stat_activity b ON b.pid=ANY(pg_blocking_pids(a.pid)) WHERE a.application_name='upc_shiplink_waiter' AND b.application_name='upc_shiplink_holder'")" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.s"; return 1; }
 psql_ci -c "SET statement_timeout='3s'; $independent_sql"
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if [[ "$finish" == COMMIT ]]; then
  if wait "$s"; then echo "FAIL duplicate accepted: $label"; return 1; fi
  grep -F '23505:' "$tmp/$label.s"
 else
  wait "$s" || { cat "$tmp/$label.s"; return 1; }
 fi
}
pair() {
 printf "INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) SELECT m.tenant_id,m.method_id,z.zone_id FROM sales.shipping_methods m JOIN sales.shipping_zones z USING(tenant_id) WHERE m.tenant_id='%s' AND m.method_key='%s' AND z.zone_key='%s'" "$1" "$2" "$3"
}
visibility() {
 printf "SELECT count(*) FROM sales.shipping_method_zones l JOIN sales.shipping_methods m USING(tenant_id,method_id) JOIN sales.shipping_zones z USING(tenant_id,zone_id) WHERE l.tenant_id='%s' AND m.method_key='%s' AND z.zone_key='%s'" "$1" "$2" "$3"
}
race pair_commit "$(pair "$a" method-1 zone-1)" "$(pair "$a" method-1 zone-1)" COMMIT "$(pair "$b" method-1 zone-1); $(pair "$a" method-2 zone-1)" "$(visibility "$a" method-1 zone-1)"
race pair_rollback "$(pair "$a" method-1 zone-2)" "$(pair "$a" method-1 zone-2)" ROLLBACK "$(pair "$b" method-1 zone-2); $(pair "$a" method-2 zone-2)" "$(visibility "$a" method-1 zone-2)"
[[ "$(psql_ci -c "SELECT count(*) FROM sales.shipping_method_zones")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM sales.shipping_method_zones WHERE tenant_id='$a'")" == 4 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM sales.shipping_method_zones WHERE tenant_id='$b'")" == 2 ]]
[[ "$(psql_ci -c "$(visibility "$a" method-1 zone-2)")" == 1 ]]
snapshot > "$tmp/after_races"
cmp "$tmp/before" "$tmp/after_races"
echo 'PASS two actual shipping association contention races: committed duplicate rejected, rollback waiter succeeds, independent pair/tenant and unchanged prior facts'
