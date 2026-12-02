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
 [[ "$(basename "$migration")" == 0119_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 118 ]]
awk '/^-- 0119 TEST START$/{exit} {print}' db/tests/0119_dormant_workflow_structure.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND NOT (schemaname='ops' AND tablename IN ('workflow_versions','workflow_steps')) ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('core','ops','iam','platform','catalog','inventory','procurement','finance','sales','crm','content','analytics','hr','web') AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','ops','iam','platform','catalog','inventory','procurement','finance','sales','crm','content','analytics','hr','web') AND c.relkind='r'
 AND NOT (n.nspname='ops' AND c.relname IN ('workflow_versions','workflow_steps')) ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
[[ "$(psql_ci -c "SELECT count(*) FROM ops.workflow_definitions")" == 3 ]]
snapshot > "$tmp/before"
psql_ci < db/migrations/0119_dormant_workflow_structure.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
[[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT 1 FROM ops.workflow_versions) AND NOT EXISTS(SELECT 1 FROM ops.workflow_steps)")" == t ]]
echo 'PASS committed 0119 upgrade: existing workflow identities, previous rows, functions, ACLs and RLS preserved; no backfill'
a=a1190000-0000-0000-0000-000000000001
b=a1190000-0000-0000-0000-000000000002
w=d1190000-0000-0000-0000-000000000001
psql_ci -c "INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES('$a','$w',1),('$a','$w',2),('$b','$w',1),('$b','$w',2)"
race() {
 local label="$1" first_sql="$2" second_sql="$3" finish="$4" independent_sql="$5" visibility="$6" h s ready=0 blocked=0
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_flowstruct_holder';
BEGIN;
SET LOCAL statement_timeout='40s';
$first_sql;
SELECT pg_sleep(15);
$finish;
SQL
 h=$!
 for i in {1..70}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_flowstruct_holder' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; return 1; }
 [[ "$(psql_ci -c "$visibility")" == 0 ]]
 psql_ci >"$tmp/$label.s" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_flowstruct_waiter';
SET statement_timeout='40s';
$second_sql;
SQL
 s=$!
 for i in {1..70}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity a JOIN pg_stat_activity b ON b.pid=ANY(pg_blocking_pids(a.pid)) WHERE a.application_name='upc_flowstruct_waiter' AND b.application_name='upc_flowstruct_holder'")" == 1 ]]; then blocked=1; break; fi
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
version() { echo "INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES('$1','$w',$2)"; }
step() { echo "INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES('$1','$w',$2,'$3',$4)"; }
race version_commit "$(version "$a" 3)" "$(version "$a" 3)" COMMIT "$(version "$b" 3)" "SELECT count(*) FROM ops.workflow_versions WHERE tenant_id='$a' AND version_no=3"
race version_rollback "$(version "$a" 4)" "$(version "$a" 4)" ROLLBACK "$(version "$b" 4)" "SELECT count(*) FROM ops.workflow_versions WHERE tenant_id='$a' AND version_no=4"
race step_key_commit "$(step "$a" 1 review 1)" "$(step "$a" 1 review 2)" COMMIT "$(step "$a" 2 review 1); $(step "$b" 1 review 1)" "SELECT count(*) FROM ops.workflow_steps WHERE tenant_id='$a' AND version_no=1"
race ordinal_rollback "$(step "$a" 1 discarded 2)" "$(step "$a" 1 accepted 2)" ROLLBACK "$(step "$a" 2 independent 2); $(step "$b" 1 independent 2)" "SELECT count(*) FROM ops.workflow_steps WHERE tenant_id='$a' AND version_no=1 AND layout_ordinal=2"
[[ "$(psql_ci -c "SELECT count(*) FROM ops.workflow_versions")" == 8 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.workflow_steps")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*)=2 AND count(*) FILTER(WHERE step_key='accepted' AND layout_ordinal=2)=1 AND count(*) FILTER(WHERE step_key='review' AND layout_ordinal=1)=1 FROM ops.workflow_steps WHERE tenant_id='$a' AND version_no=1")" == t ]]
snapshot > "$tmp/after_races"
cmp "$tmp/before" "$tmp/after_races"
echo 'PASS four actual workflow structure contention races: version and step uniqueness, commit/rollback, independent version/tenant and unchanged prior facts'
