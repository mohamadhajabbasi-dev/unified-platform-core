#!/usr/bin/env bash
# Independent diagnostic; synthetic PostgreSQL CI only. No schema or runtime changes.
set -euo pipefail
: "$PG_CONTAINER"
export LC_ALL=C
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0120_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 119 ]]
psql_ci -c "SELECT pg_get_functiondef('sales.create_checkout(text,uuid,uuid,uuid,text,timestamptz,jsonb)'::regprocedure)"
psql_ci -c "SELECT pg_get_functiondef('sales.require_access(text)'::regprocedure)"
# Reuse the already verified committed historical sales fixture and its assertions.
bash db/tests/concurrency/sales.sh
a=a0000000-0000-0000-0000-000000000001
b=a0000000-0000-0000-0000-000000000002
actor=a1000000-0000-0000-0000-000000000001
psql_ci <<'SQL'
GRANT upc_checkout_offline TO upc_sale_b;
INSERT INTO catalog.price_lists(tenant_id,price_list_id,list_key,currency,name)
 VALUES('a0000000-0000-0000-0000-000000000002','a6000000-0000-0000-0000-000000000002','original','IRR','Synthetic B retail');
INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during)
 VALUES('a0000000-0000-0000-0000-000000000002','a3000000-0000-0000-0000-000000000002','a6000000-0000-0000-0000-000000000002',1000,tstzrange('2020-01-01 00:00+00',NULL,'[)'));
SET SESSION AUTHORIZATION upc_sale_b;
SELECT inventory.adjust_stock('a4000000-0000-0000-0000-000000000002','a3000000-0000-0000-0000-000000000002',20,'checkout-auth-b-receipt','Synthetic independent stock');
RESET SESSION AUTHORIZATION;
SQL
# Commit-preserving upgrade: original 119 migrations and historical sales fixture
# are already populated. Compare all previous rows, ACLs, RLS and function metadata.
snapshot_upgrade() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,p.prosecdef,p.provolatile,p.proconfig,p.prorettype,
 CASE WHEN p.oid='sales.create_checkout(text,uuid,uuid,uuid,text,timestamptz,jsonb)'::regprocedure THEN '[target body]' ELSE pg_get_functiondef(p.oid) END
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relacl,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND c.relkind IN ('r','p','v','m')
 ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
[[ "$(psql_ci -c "SELECT count(*) FROM sales.orders WHERE tenant_id='$a'")" == 3 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM inventory.reservations WHERE tenant_id='$a'")" == 3 ]]
snapshot_upgrade > "$tmp/upgrade.before"
psql_ci < db/migrations/0120_checkout_post_lock_authorization.sql
snapshot_upgrade > "$tmp/upgrade.after"
cmp "$tmp/upgrade.before" "$tmp/upgrade.after"
psql_ci -c "SELECT pg_get_functiondef('sales.create_checkout(text,uuid,uuid,uuid,text,timestamptz,jsonb)'::regprocedure)"
echo 'PASS committed 0120 upgrade: populated orders, reservations, payments, returns, previous rows, other functions, ACLs, target identity and RLS preserved'

deadline=$(psql_ci -c "SELECT clock_timestamp()+interval '1 hour'")
runtime() {
 local role="$1" stmt="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION $role;
SET statement_timeout='55s';
$stmt
SQL
}
checkout() {
 local key="$1" side="$2" suffix
 if [[ "$side" == a ]]; then suffix=1; else suffix=2; fi
 printf "SELECT sales.create_checkout('%s','a5000000-0000-0000-0000-00000000000%s','a4000000-0000-0000-0000-00000000000%s','a6000000-0000-0000-0000-00000000000%s','in_person','%s',jsonb_build_array(jsonb_build_object('variant_id','a3000000-0000-0000-0000-00000000000%s','quantity',1,'expected_unit_price',1000)));" "$key" "$suffix" "$suffix" "$suffix" "$deadline" "$suffix"
}
facts() {
 local rel
 for rel in sales.orders sales.order_items sales.payments sales.returns sales.return_items sales.refunds inventory.reservations inventory.reservation_allocations inventory.stock_ledger ops.audit_events ops.outbox_events; do
  psql_ci -c "SELECT '$rel',COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),'[]'::jsonb) FROM $rel t WHERE tenant_id='$a'"
 done
}
permission() {
 if [[ "$1" == false ]]; then
  psql_ci -c "DELETE FROM iam.role_grants WHERE tenant_id='$a' AND permission_key='sales.checkout' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='$a' AND role_key='sales-race-editor')"
 else
  psql_ci -c "INSERT INTO iam.role_grants SELECT tenant_id,role_id,'sales.checkout' FROM iam.roles WHERE tenant_id='$a' AND role_key='sales-race-editor'"
 fi
}
module() {
 psql_ci -c "INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$1,'$actor','Synthetic checkout authorization race' FROM platform.modules WHERE module_key='sales'"
}
authorized() {
 runtime upc_sale_a "SELECT iam.has_permission('sales.checkout') AND platform.module_enabled('sales');"
}
replay_sql=$(checkout auth-replay a)
replay=$(runtime upc_sale_a "$replay_sql")
[[ "$replay" =~ ^[0-9a-f-]{36}$ ]]
[[ "$(runtime upc_sale_a "$replay_sql")" == "$replay" ]]
facts > "$tmp/rollback.before"
runtime upc_sale_a "BEGIN; $(checkout auth-rollback a) ROLLBACK;" >/dev/null
facts > "$tmp/rollback.after"
cmp "$tmp/rollback.before" "$tmp/rollback.after"
[[ "$(authorized)" == t ]]
echo 'PASS checkout authorization positive controls: exact replay and rollback with ordinary runtime'
failures=0
race() {
 local label="$1" kind="$2" lock_kind="$3" key="$4" h w ready=0 blocked=0 stmt hash
 stmt=$(checkout "$key" a)
 [[ "$(authorized)" == t ]]
 if [[ "$lock_kind" == checkout ]]; then
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('sales-checkout','$a'::uuid,'$key')::text,0)")
 else
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('catalog-pricing','$a'::uuid)::text,0)")
 fi
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_checkout_auth_$label-holder';
BEGIN;
SET LOCAL statement_timeout='45s';
SELECT pg_advisory_xact_lock($hash);
SELECT pg_sleep(20);
COMMIT;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_checkout_auth_$label-holder' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_checkout_auth_$label-waiter';
SET SESSION AUTHORIZATION upc_sale_a;
SET statement_timeout='55s';
$stmt
SQL
 w=$!
 waiting() {
  psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_checkout_auth_$label-waiter' AND h.application_name='upc_checkout_auth_$label-holder' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1"
 }
 for i in $(seq 1 100); do
  if [[ "$(waiting)" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; return 1; }
 "$kind" false
 [[ "$(authorized)" == f ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: revocation not committed during wait ($label)"; return 1; }
 facts > "$tmp/$label.before"
 [[ "$(runtime upc_sale_b "$(checkout "independent-$label" b)")" =~ ^[0-9a-f-]{36}$ ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: independent checkout did not complete during wait ($label)"; return 1; }
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if wait "$w"; then
  echo "FAIL authorization race $label: checkout succeeded after committed revocation"
  cat "$tmp/$label.w"
  failures=$((failures+1))
 elif grep -Fq '42501:' "$tmp/$label.w"; then
  echo "PASS authorization race $label: committed revocation rejected after actual advisory wait"
 else
  cat "$tmp/$label.w"
  echo "FAIL unexpected SQLSTATE ($label)"
  failures=$((failures+1))
 fi
 facts > "$tmp/$label.after"
 if ! cmp -s "$tmp/$label.before" "$tmp/$label.after"; then
  echo "FAIL rejected-admission invariant $label: tenant A order, stock, audit or outbox facts changed"
  failures=$((failures+1))
 fi
 "$kind" true
 [[ "$(authorized)" == t ]]
}
race key-perm-new permission checkout auth-key-perm-new
race key-module-new module checkout auth-key-module-new
race key-perm-replay permission checkout auth-replay
race key-module-replay module checkout auth-replay
race price-perm-new permission price auth-price-perm-new
race price-module-new module price auth-price-module-new
[[ "$(runtime upc_sale_a "$replay_sql")" == "$replay" ]]
[[ "$(psql_ci -c "SELECT count(*) FROM sales.orders WHERE tenant_id='$b' AND checkout_key LIKE 'independent-%'")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM sales.order_items WHERE tenant_id='$b'")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM inventory.reservations WHERE tenant_id='$b'")" == 6 ]]
[[ "$failures" == 0 ]] || { echo "FAIL checkout authorization: $failures observed violations; no promotion"; exit 1; }
echo 'PASS six actual checkout authorization races; independent tenant, unchanged facts and exact replay preserved'
