#!/usr/bin/env bash
# Synthetic PostgreSQL diagnostic ONLY: no runtime or historical SQL changes.
set -euo pipefail
export LC_ALL=C
: "${PG_CONTAINER:?Disposable CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0122_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 121 ]]
psql_ci <<'SQL'
SELECT pg_get_functiondef('procurement.issue_purchase(text,uuid,uuid,text,jsonb)'::regprocedure);
SELECT pg_get_functiondef('procurement.require_access(text)'::regprocedure);
SELECT pg_get_functiondef('iam.has_permission(text)'::regprocedure);
SELECT pg_get_functiondef('platform.module_enabled(text)'::regprocedure);
SELECT proname,proowner,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE oid='procurement.issue_purchase(text,uuid,uuid,text,jsonb)'::regprocedure;
SELECT schemaname,tablename,policyname,roles,cmd,qual,with_check FROM pg_policies
 WHERE (schemaname,tablename) IN (('procurement','purchase_orders'),('procurement','purchase_items'),('procurement','counterparties'),('catalog','products'),('catalog','variants'),('inventory','warehouses')) ORDER BY schemaname,tablename,policyname;
CREATE ROLE upc_buy_auth_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_buy_auth_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_buy_auth_a,upc_buy_auth_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a9500000-0000-0000-0000-000000000001','buy-auth-a','Synthetic A'),
 ('a9500000-0000-0000-0000-000000000002','buy-auth-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b9500000-0000-0000-0000-000000000001','test','buy-auth-a'),
 ('b9500000-0000-0000-0000-000000000002','test','buy-auth-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a9500000-0000-0000-0000-000000000001','b9500000-0000-0000-0000-000000000001'),
 ('a9500000-0000-0000-0000-000000000002','b9500000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_buy_auth_a','a9500000-0000-0000-0000-000000000001','b9500000-0000-0000-0000-000000000001'),
 ('upc_buy_auth_b','a9500000-0000-0000-0000-000000000002','b9500000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'buy-auth-editor' FROM core.tenants WHERE tenant_key IN ('buy-auth-a','buy-auth-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='buy-auth-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','procurement.order.write','catalog.read','inventory.read');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='buy-auth-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic purchase authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a9500000-0000-0000-0000-000000000001','a9500000-0000-0000-0000-000000000002') AND p.module_key IN ('procurement','catalog','inventory');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a9500000-0000-0000-0000-000000000001','c9500000-0000-0000-0000-000000000001','Synthetic physical A','physical'),
 ('a9500000-0000-0000-0000-000000000002','c9500000-0000-0000-0000-000000000002','Synthetic physical B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a9500000-0000-0000-0000-000000000001','d9500000-0000-0000-0000-000000000001','c9500000-0000-0000-0000-000000000001','synthetic-a','A'),
 ('a9500000-0000-0000-0000-000000000002','d9500000-0000-0000-0000-000000000002','c9500000-0000-0000-0000-000000000002','synthetic-b','B');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('a9500000-0000-0000-0000-000000000001','e9500000-0000-0000-0000-000000000001','main','A'),
 ('a9500000-0000-0000-0000-000000000002','e9500000-0000-0000-0000-000000000002','main','B');
SET SESSION AUTHORIZATION upc_buy_auth_a;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic A supplier');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_buy_auth_b;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic B supplier');
RESET SESSION AUTHORIZATION;
SQL
a=a9500000-0000-0000-0000-000000000001
b=a9500000-0000-0000-0000-000000000002
actor=b9500000-0000-0000-0000-000000000001
sa=$(psql_ci -c "SELECT counterparty_id FROM procurement.counterparties WHERE tenant_id='$a' AND party_key='supplier'")
sb=$(psql_ci -c "SELECT counterparty_id FROM procurement.counterparties WHERE tenant_id='$b' AND party_key='supplier'")
[[ "$sa" =~ ^[0-9a-f-]{36}$ && "$sb" =~ ^[0-9a-f-]{36}$ && "$sa" != "$sb" ]]
runtime() {
 local role="$1" stmt="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION $role;
SET statement_timeout='55s';
$stmt
SQL
}
issue() {
 local key="$1" side="$2" sid suffix
 if [[ "$side" == a ]]; then sid="$sa"; suffix=1; else sid="$sb"; suffix=2; fi
 printf "SELECT procurement.issue_purchase('%s','%s','e9500000-0000-0000-0000-00000000000%s','IRR',jsonb_build_array(jsonb_build_object('variant_id','d9500000-0000-0000-0000-00000000000%s','quantity',2,'unit_cost',100)));" "$key" "$sid" "$suffix" "$suffix"
}
authorized() {
 runtime upc_buy_auth_a "SELECT iam.has_permission('procurement.order.write') AND platform.module_enabled('procurement') AND iam.has_permission('catalog.read') AND platform.module_enabled('catalog') AND iam.has_permission('inventory.read') AND platform.module_enabled('inventory');"
}
set_gate() {
 local kind="$1" target="$2" enabled="$3"
 if [[ "$kind" == permission ]]; then
  if [[ "$enabled" == false ]]; then
   psql_ci -c "DELETE FROM iam.role_grants WHERE tenant_id='$a' AND permission_key='$target' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='$a' AND role_key='buy-auth-editor')"
  else
   psql_ci -c "INSERT INTO iam.role_grants SELECT tenant_id,role_id,'$target' FROM iam.roles WHERE tenant_id='$a' AND role_key='buy-auth-editor'"
  fi
 else
  psql_ci -c "INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$enabled,'$actor','Synthetic purchase authorization race' FROM platform.modules WHERE module_key='$target'"
 fi
}
facts() {
 local rel
 for rel in procurement.counterparties procurement.purchase_orders procurement.purchase_items procurement.goods_receipts procurement.receipt_items inventory.stock_ledger inventory.reservations inventory.reservation_allocations finance.supplier_invoices finance.supplier_settlements finance.journal_entries finance.journal_lines ops.audit_events ops.outbox_events; do
  psql_ci -c "SELECT '$rel',COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),'[]'::jsonb) FROM $rel t WHERE tenant_id='$a'"
 done
}
[[ "$(authorized)" == t ]]
replay_sql=$(issue auth-replay a)
replay=$(runtime upc_buy_auth_a "$replay_sql")
[[ "$replay" =~ ^[0-9a-f-]{36}$ ]]
[[ "$(runtime upc_buy_auth_a "$replay_sql")" == "$replay" ]]
facts > "$tmp/rollback.before"
runtime upc_buy_auth_a "BEGIN; $(issue auth-rollback a) ROLLBACK;" >/dev/null
facts > "$tmp/rollback.after"
cmp "$tmp/rollback.before" "$tmp/rollback.after"
echo 'PASS purchase authorization positive controls: exact replay and rollback under ordinary runtime'

# Apply the forward-only correction over committed, nonempty 0121 facts.
# Preserve original diagnostic assertions below verbatim.
b_before=$(runtime upc_buy_auth_b "$(issue auth-upgrade-b b)")
[[ "$b_before" =~ ^[0-9a-f-]{36}$ ]]
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id IN ('$a','$b')")" == 2 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.purchase_items WHERE tenant_id IN ('$a','$b')")" == 2 ]]
snapshot_upgrade() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,p.prosecdef,p.provolatile,p.proconfig,p.prorettype,
 CASE WHEN p.oid='procurement.issue_purchase(text,uuid,uuid,text,jsonb)'::regprocedure THEN '[target body]' ELSE pg_get_functiondef(p.oid) END
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relacl,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND c.relkind IN ('r','p','v','m')
 ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SELECT n.nspname,c.relname,k.conname,pg_get_constraintdef(k.oid) FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY n.nspname,c.relname,k.conname;
SELECT schemaname,tablename,indexname,indexdef FROM pg_indexes WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY schemaname,tablename,indexname;
SELECT n.nspname,c.relname,t.tgname,pg_get_triggerdef(t.oid),t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE NOT t.tgisinternal AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY n.nspname,c.relname,t.tgname;
SQL
}
snapshot_upgrade > "$tmp/upgrade.before"
psql_ci < db/migrations/0122_purchase_post_lock_authorization.sql
snapshot_upgrade > "$tmp/upgrade.after"
cmp "$tmp/upgrade.before" "$tmp/upgrade.after"
psql_ci -c "SELECT pg_get_functiondef('procurement.issue_purchase(text,uuid,uuid,text,jsonb)'::regprocedure)"
[[ "$(runtime upc_buy_auth_a "$replay_sql")" == "$replay" ]]
[[ "$(runtime upc_buy_auth_b "$(issue auth-upgrade-b b)")" == "$b_before" ]]
echo 'PASS committed 0122 upgrade: two existing purchases/items/parties, previous rows, constraints/indexes/triggers, other functions, target identity/ACL and RLS preserved'
failures=0
completed=0
race() {
 local label="$1" kind="$2" target="$3" key="$4" h w ready=0 blocked=0 stmt hash result
 stmt=$(issue "$key" a)
 [[ "$(authorized)" == t ]]
 if [[ "$key" != auth-replay ]]; then
  [[ "$(psql_ci -c "SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id='$a' AND request_key='$key'")" == 0 ]]
 else
  [[ "$(runtime upc_buy_auth_a "$stmt")" == "$replay" ]]
 fi
 hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('procurement-request','$a'::uuid,'$key')::text,0)")
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_buy_$label-holder';
BEGIN;
SET LOCAL statement_timeout='45s';
SELECT pg_advisory_xact_lock($hash);
SELECT pg_sleep(20);
COMMIT;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_buy_$label-holder' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; echo "INVALID FIXTURE: holder ($label)"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_buy_$label-waiter';
SET SESSION AUTHORIZATION upc_buy_auth_a;
SET statement_timeout='55s';
$stmt
SQL
 w=$!
 waiting() {
  psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_buy_$label-waiter' AND h.application_name='upc_buy_$label-holder' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1"
 }
 for i in $(seq 1 100); do
  if [[ "$(waiting)" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; echo "INVALID FIXTURE: waiter ($label)"; return 1; }
 set_gate "$kind" "$target" false
 [[ "$(authorized)" == f ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: revocation not committed during wait ($label)"; return 1; }
 facts > "$tmp/$label.before"
 [[ "$(runtime upc_buy_auth_b "$(issue "independent-$label" b)")" =~ ^[0-9a-f-]{36}$ ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: tenant B did not complete during wait ($label)"; return 1; }
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if wait "$w"; then
  echo "FAIL authorization race $label: purchase returned after committed revocation"
  cat "$tmp/$label.w"
  failures=$((failures+1))
 elif grep -Fq '42501:' "$tmp/$label.w"; then
  echo "PASS authorization race $label: committed revocation rejected after actual advisory wait"
 else
  cat "$tmp/$label.w"
  echo "INVALID FIXTURE: unexpected SQLSTATE ($label)"
  return 1
 fi
 facts > "$tmp/$label.after"
 if ! cmp -s "$tmp/$label.before" "$tmp/$label.after"; then
  echo "FAIL rejected-admission invariant $label: tenant A business facts changed"
  failures=$((failures+1))
 fi
 set_gate "$kind" "$target" true
 [[ "$(authorized)" == t ]]
 result=$(runtime upc_buy_auth_a "$stmt")
 [[ "$result" =~ ^[0-9a-f-]{36}$ ]]
 [[ "$(runtime upc_buy_auth_a "$stmt")" == "$result" ]]
 if [[ "$key" == auth-replay ]]; then [[ "$result" == "$replay" ]]; fi
 completed=$((completed+1))
 echo "OBSERVED purchase race $label: exact blocker, committed revoke, independent tenant and authorized retry"
}
for mode in new replay; do
 for gate in procurement-perm procurement-module catalog-perm catalog-module inventory-perm inventory-module; do
  label="$gate-$mode"
  key="auth-$label"
  if [[ "$mode" == replay ]]; then key=auth-replay; fi
  case "$gate" in
   procurement-perm) race "$label" permission procurement.order.write "$key";;
   procurement-module) race "$label" module procurement "$key";;
   catalog-perm) race "$label" permission catalog.read "$key";;
   catalog-module) race "$label" module catalog "$key";;
   inventory-perm) race "$label" permission inventory.read "$key";;
   inventory-module) race "$label" module inventory "$key";;
  esac
 done
done
[[ "$completed" == 12 ]]
echo "PURCHASE_AUTH_DIAGNOSTIC completed=$completed failures=$failures"
[[ "$failures" == 0 ]]
echo 'PASS all twelve actual purchase authorization races; independent tenant, unchanged facts and exact replay preserved'
