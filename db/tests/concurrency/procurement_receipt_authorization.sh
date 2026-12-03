#!/usr/bin/env bash
# Synthetic purchase receipt/cancellation lock-wait diagnostic; no migration or runtime changes.
set -euo pipefail
export LC_ALL=C
: "${PG_CONTAINER:?Disposable CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0124_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 123 ]]
# Compare actual deployed bodies against the last source definition across ALL migrations.
source_check() {
python3 - "$PG_CONTAINER" "$1" <<'PY'
import pathlib, re, subprocess, sys
targets = {
 "cancel_purchase": "procurement.cancel_purchase(uuid)",
 "receive_purchase_allocated": "procurement.receive_purchase_allocated(uuid,text,text,jsonb)",
 "receive_purchase": "procurement.receive_purchase(uuid,text,text)",
}
def query(sql):
    return subprocess.check_output(["docker","exec",sys.argv[1],"psql","-X","-qAt","-U","postgres","-d","upc_greenfield_test","-v","ON_ERROR_STOP=1","-c",sql], text=True).strip()
for name, signature in targets.items():
    pattern = re.compile(r"\bCREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+procurement\."+name+r"\s*\(.*?\bAS\s+(\$[A-Za-z_0-9]*\$)(.*?)\1", re.I|re.S)
    matches = [(p.name,m.group(2)) for p in sorted(pathlib.Path("db/migrations").glob("*.sql")) if int(p.name[:4]) <= int(sys.argv[2]) for m in pattern.finditer(p.read_text())]
    assert matches, name
    body = bytes.fromhex(query("SELECT encode(convert_to(prosrc,'UTF8'),'hex') FROM pg_proc WHERE oid='"+signature+"'::regprocedure")).decode()
    assert body.strip() == matches[-1][1].strip(), (name,"deployed body differs from final matched source")
    assert query("SELECT count(*) FROM pg_proc WHERE pronamespace='procurement'::regnamespace AND proname='"+name+"'") == "1", (name,"unexpected overload")
    print("SOURCE CHECK", signature, [p for p,_ in matches])
PY

}
source_check 123
psql_ci <<'SQL'
SELECT pg_get_functiondef(oid),proowner::regrole,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE oid IN (
 'procurement.cancel_purchase(uuid)'::regprocedure,
 'procurement.receive_purchase_allocated(uuid,text,text,jsonb)'::regprocedure,
 'procurement.receive_purchase(uuid,text,text)'::regprocedure,
 'procurement.require_access(text)'::regprocedure,
 'procurement.lock_order(uuid,uuid)'::regprocedure,
 'inventory.post_allocated_receipt(uuid,uuid,uuid,uuid,bigint,text)'::regprocedure,
 'inventory.require_access(text)'::regprocedure,
 'iam.has_permission(text)'::regprocedure,
 'platform.module_enabled(text)'::regprocedure);
SELECT schemaname,tablename,policyname,roles,cmd,qual,with_check FROM pg_policies
 WHERE schemaname IN ('procurement','inventory','finance','ops') ORDER BY schemaname,tablename,policyname;
CREATE ROLE upc_rec_auth_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_rec_auth_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_rec_auth_a,upc_rec_auth_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a9500000-0000-0000-0000-000000000001','rec-auth-a','Synthetic A'),
 ('a9500000-0000-0000-0000-000000000002','rec-auth-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b9500000-0000-0000-0000-000000000001','test','rec-auth-a'),
 ('b9500000-0000-0000-0000-000000000002','test','rec-auth-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a9500000-0000-0000-0000-000000000001','b9500000-0000-0000-0000-000000000001'),
 ('a9500000-0000-0000-0000-000000000002','b9500000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_rec_auth_a','a9500000-0000-0000-0000-000000000001','b9500000-0000-0000-0000-000000000001'),
 ('upc_rec_auth_b','a9500000-0000-0000-0000-000000000002','b9500000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'rec-auth-editor' FROM core.tenants WHERE tenant_key IN ('rec-auth-a','rec-auth-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='rec-auth-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','procurement.order.write','procurement.receive','catalog.read','inventory.read','inventory.receive');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='rec-auth-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic procurement receipt/cancellation authorization' FROM iam.memberships m CROSS JOIN platform.modules p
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
SET SESSION AUTHORIZATION upc_rec_auth_a;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic A supplier');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_rec_auth_b;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic B supplier');
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('upc_rec_auth_a','upc_rec_auth_b') AND (rolsuper OR rolbypassrls))
 OR NOT has_function_privilege('upc_rec_auth_a','procurement.cancel_purchase(uuid)','EXECUTE')
 OR NOT has_function_privilege('upc_rec_auth_a','procurement.receive_purchase_allocated(uuid,text,text,jsonb)','EXECUTE')
 OR NOT has_function_privilege('upc_rec_auth_a','procurement.receive_purchase(uuid,text,text)','EXECUTE')
 OR has_function_privilege('upc_rec_auth_a','inventory.post_allocated_receipt(uuid,uuid,uuid,uuid,bigint,text)','EXECUTE')
 THEN RAISE EXCEPTION 'INVALID FIXTURE: ordinary runtime ACL boundary'; END IF;
END $$;
SQL
a=a9500000-0000-0000-0000-000000000001
b=a9500000-0000-0000-0000-000000000002
actor=b9500000-0000-0000-0000-000000000001
runtime() {
 local role="$1" stmt="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION $role;
SET statement_timeout='55s';
$stmt
SQL
}
purchase() {
 local side="$1" key="$2" tenant suffix sid po
 if [[ "$side" == a ]]; then tenant="$a"; suffix=1; else tenant="$b"; suffix=2; fi
 sid=$(psql_ci -c "SELECT counterparty_id FROM procurement.counterparties WHERE tenant_id='$tenant' AND party_key='supplier'")
 po=$(runtime "upc_rec_auth_$side" "SELECT procurement.issue_purchase('$key','$sid','e9500000-0000-0000-0000-00000000000$suffix','IRR',jsonb_build_array(jsonb_build_object('variant_id','d9500000-0000-0000-0000-00000000000$suffix','quantity',2,'unit_cost',100)));")
 [[ "$po" =~ ^[0-9a-f-]{36}$ ]]
 printf '%s\n' "$po"
}
set_gate() {
 local kind="$1" target="$2" enabled="$3"
 if [[ "$kind" == permission ]]; then
  if [[ "$enabled" == false ]]; then
   psql_ci -c "DELETE FROM iam.role_grants WHERE tenant_id='$a' AND permission_key='$target' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='$a' AND role_key='rec-auth-editor')"
  else
   psql_ci -c "INSERT INTO iam.role_grants SELECT tenant_id,role_id,'$target' FROM iam.roles WHERE tenant_id='$a' AND role_key='rec-auth-editor'"
  fi
 else
  psql_ci -c "INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$enabled,'$actor','Synthetic procurement receipt/cancellation authorization race' FROM platform.modules WHERE module_key='$target'"
 fi
}
facts() {
 local tenant="$1"
 psql_ci <<SQL
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t WHERE tenant_id=%L;',schemaname||'.'||tablename,schemaname,tablename,'$tenant')
 FROM pg_tables WHERE schemaname IN ('procurement','inventory','finance','ops')
 AND EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema=schemaname AND c.table_name=tablename AND c.column_name='tenant_id')
 ORDER BY schemaname,tablename
\gexec
SQL
}
receipt_sql() {
 local side="$1" po="$2" key="$3" suffix
 if [[ "$side" == a ]]; then suffix=1; else suffix=2; fi
 printf "SELECT procurement.receive_purchase_allocated('%s','receipt-%s','delivery-%s',jsonb_build_array(jsonb_build_object('variant_id','d9500000-0000-0000-0000-00000000000%s','quantity',2)));" "$po" "$key" "$key" "$suffix"
}
authorized() {
 local op="$1"
 if [[ "$op" == cancel ]]; then
  runtime upc_rec_auth_a "SELECT iam.has_permission('procurement.order.write') AND platform.module_enabled('procurement');"
 else
  runtime upc_rec_auth_a "SELECT iam.has_permission('procurement.receive') AND platform.module_enabled('procurement') AND iam.has_permission('inventory.receive') AND platform.module_enabled('inventory');"
 fi
}
verify_purchase() {
 local side="$1" op="$2" id="$3" po="$4" tenant
 if [[ "$side" == a ]]; then tenant="$a"; else tenant="$b"; fi
 if [[ "$op" == cancel ]]; then
  [[ "$id" == "$po" ]]
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM procurement.purchase_orders WHERE tenant_id='$tenant' AND purchase_id='$po' AND cancelled_at IS NOT NULL AND cancelled_by IS NOT NULL")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*) FROM procurement.goods_receipts WHERE tenant_id='$tenant' AND purchase_id='$po'")" == 0 ]]
 else
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM procurement.goods_receipts WHERE tenant_id='$tenant' AND purchase_id='$po' AND receipt_id='$id'")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*)=1 AND sum(i.quantity)=2 AND sum(l.quantity_delta)=2 FROM procurement.receipt_items i JOIN inventory.stock_ledger l USING(tenant_id,movement_id) WHERE i.tenant_id='$tenant' AND i.purchase_id='$po' AND i.receipt_id='$id'")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*) FROM inventory.stock_ledger WHERE tenant_id='$tenant' AND adjustment_key LIKE 'purchase-receipt:$id:%'")" == 1 ]]
 fi
}
# Positive controls: real committed purchase, rollback, exact replay, wrapper delegation and mutual exclusion.
for op in cancel receipt; do
 po=$(purchase a "positive-$op")
 if [[ "$op" == cancel ]]; then stmt="SELECT procurement.cancel_purchase('$po');"; else stmt=$(receipt_sql a "$po" positive); fi
 facts "$a" > "$tmp/positive-$op.before"
 runtime upc_rec_auth_a "BEGIN; $stmt ROLLBACK;" >/dev/null
 facts "$a" > "$tmp/positive-$op.after"
 cmp "$tmp/positive-$op.before" "$tmp/positive-$op.after"
 id=$(runtime upc_rec_auth_a "$stmt")
 [[ "$id" =~ ^[0-9a-f-]{36}$ ]]
 verify_purchase a "$op" "$id" "$po"
 facts "$a" > "$tmp/replay-$op.before"
 [[ "$(runtime upc_rec_auth_a "$stmt")" == "$id" ]]
 if [[ "$op" == receipt ]]; then
  [[ "$(runtime upc_rec_auth_a "SELECT procurement.receive_purchase('$po','receipt-positive','delivery-positive');")" == "$id" ]]
  denied="SELECT procurement.cancel_purchase('$po');"
 else
  denied=$(receipt_sql a "$po" cancelled)
 fi
 if runtime upc_rec_auth_a "\set VERBOSITY verbose
$denied" >"$tmp/conflict-$op" 2>&1; then echo "INVALID FIXTURE: incompatible lifecycle admitted ($op)"; exit 1; fi
 grep -Fq '23514:' "$tmp/conflict-$op"
 facts "$a" > "$tmp/replay-$op.after"
 cmp "$tmp/replay-$op.before" "$tmp/replay-$op.after"
done
echo 'PASS receipt/cancellation positive controls: rollback, exact replay, wrapper delegation and lifecycle exclusion'
# Populate committed A and B receipt/cancel facts before applying the forward migration.
for side in a b; do
 for op in cancel receipt; do
  po=$(purchase "$side" "upgrade-$op")
  if [[ "$op" == cancel ]]; then stmt="SELECT procurement.cancel_purchase('$po');"; else stmt=$(receipt_sql "$side" "$po" upgrade); fi
  id=$(runtime "upc_rec_auth_$side" "$stmt")
  [[ "$id" =~ ^[0-9a-f-]{36}$ ]]
  verify_purchase "$side" "$op" "$id" "$po"
  printf '%s\n' "$stmt" > "$tmp/upgrade-$side-$op.stmt"
  printf '%s\n' "$id" > "$tmp/upgrade-$side-$op.id"
 done
done
# A already has one positive cancellation and one positive receipt; B has one of each.
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id IN ('$a','$b')")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id IN ('$a','$b') AND cancelled_at IS NOT NULL")" == 3 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.goods_receipts WHERE tenant_id IN ('$a','$b')")" == 3 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.receipt_items WHERE tenant_id IN ('$a','$b')")" == 3 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM inventory.stock_ledger WHERE tenant_id IN ('$a','$b')")" == 3 ]]
snapshot_upgrade() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,p.prosecdef,p.provolatile,p.proconfig,p.prorettype,
 CASE WHEN p.oid IN ('procurement.cancel_purchase(uuid)'::regprocedure,'procurement.receive_purchase_allocated(uuid,text,text,jsonb)'::regprocedure) THEN '[target body]' ELSE pg_get_functiondef(p.oid) END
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
psql_ci < db/migrations/0124_procurement_receipt_post_lock_authorization.sql
snapshot_upgrade > "$tmp/upgrade.after"
cmp "$tmp/upgrade.before" "$tmp/upgrade.after"
source_check 124
for side in a b; do
 for op in cancel receipt; do
  [[ "$(runtime "upc_rec_auth_$side" "$(cat "$tmp/upgrade-$side-$op.stmt")")" == "$(cat "$tmp/upgrade-$side-$op.id")" ]]
 done
done
snapshot_upgrade > "$tmp/upgrade.replay"
cmp "$tmp/upgrade.after" "$tmp/upgrade.replay"
echo 'PASS committed 0124 upgrade: six populated purchases, three cancellations, three receipts/items/stock movements, prior fixture rows, other functions, target identity/ACL and RLS preserved'

failures=0
completed=0
race() {
 local label="$1" op="$2" lock="$3" kind="$4" target="$5" mode="$6"
 local po_a po_b stmt stmt_b role_a=upc_rec_auth_a role_b=upc_rec_auth_b replay='' hash result result_b h w ready=0 blocked=0
 po_a=$(purchase a "$label"); po_b=$(purchase b "$label")
 if [[ "$op" == cancel ]]; then
  stmt="SELECT procurement.cancel_purchase('$po_a');"; stmt_b="SELECT procurement.cancel_purchase('$po_b');"
 else
  stmt=$(receipt_sql a "$po_a" "$label"); stmt_b=$(receipt_sql b "$po_b" "$label")
 fi
 if [[ "$lock" == key ]]; then
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('procurement-receipt-key','$a'::uuid,'receipt-$label')::text,0)")
 else
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('procurement-order','$a'::uuid,'$po_a'::uuid)::text,0)")
 fi
 [[ "$(authorized "$op")" == t ]]
 if [[ "$mode" == replay ]]; then
  replay=$(runtime "$role_a" "$stmt")
  [[ "$replay" =~ ^[0-9a-f-]{36}$ && "$(runtime "$role_a" "$stmt")" == "$replay" ]]
  verify_purchase a "$op" "$replay" "$po_a"
 else
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM procurement.purchase_orders WHERE tenant_id='$a' AND purchase_id='$po_a' AND cancelled_at IS NULL")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*) FROM procurement.goods_receipts WHERE tenant_id='$a' AND purchase_id='$po_a'")" == 0 ]]
 fi
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_rec_$label-holder';
BEGIN;
SET LOCAL statement_timeout='45s';
SELECT pg_advisory_xact_lock($hash);
SELECT pg_sleep(20);
COMMIT;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_rec_$label-holder' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; echo "INVALID FIXTURE: holder ($label)"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_rec_$label-waiter';
SET SESSION AUTHORIZATION $role_a;
SET statement_timeout='55s';
$stmt
SQL
 w=$!
 waiting() {
  psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_rec_$label-waiter' AND h.application_name='upc_rec_$label-holder' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1"
 }
 for i in $(seq 1 100); do
  if [[ "$(waiting)" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; echo "INVALID FIXTURE: waiter ($label)"; return 1; }
 set_gate "$kind" "$target" false
 [[ "$(authorized "$op")" == f ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: revocation not committed during wait ($label)"; return 1; }
 if psql_ci >"$tmp/$label.fresh" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION $role_a;
SET statement_timeout='4s';
$stmt
SQL
 then echo "INVALID FIXTURE: fresh call admitted ($label)"; return 1; fi
 grep -Fq '42501:' "$tmp/$label.fresh" || { cat "$tmp/$label.fresh"; echo "INVALID FIXTURE: fresh denial SQLSTATE ($label)"; return 1; }
 facts "$a" >"$tmp/$label.before"
 result_b=$(runtime "$role_b" "$stmt_b")
 [[ "$result_b" =~ ^[0-9a-f-]{36}$ ]]
 verify_purchase b "$op" "$result_b" "$po_b"
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: B did not complete during wait ($label)"; return 1; }
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if wait "$w"; then
  echo "FAIL authorization race $label: operation returned after committed revocation"
  cat "$tmp/$label.w"
  failures=$((failures+1))
 elif grep -Fq '42501:' "$tmp/$label.w"; then
  echo "PASS authorization race $label: committed revocation rejected after actual advisory wait"
 else
  cat "$tmp/$label.w"
  echo "INVALID FIXTURE: unexpected SQLSTATE ($label)"
  return 1
 fi
 facts "$a" >"$tmp/$label.after"
 if ! cmp -s "$tmp/$label.before" "$tmp/$label.after"; then
  echo "FAIL rejected-admission invariant $label: tenant A facts changed"
  failures=$((failures+1))
 fi
 set_gate "$kind" "$target" true
 [[ "$(authorized "$op")" == t ]]
 result=$(runtime "$role_a" "$stmt")
 [[ "$result" =~ ^[0-9a-f-]{36}$ ]]
 verify_purchase a "$op" "$result" "$po_a"
 if [[ "$mode" == replay ]]; then [[ "$result" == "$replay" ]]; fi
 facts "$a" >"$tmp/$label.retry-before"
 [[ "$(runtime "$role_a" "$stmt")" == "$result" ]]
 facts "$a" >"$tmp/$label.retry-after"
 cmp "$tmp/$label.retry-before" "$tmp/$label.retry-after"
 completed=$((completed+1))
 echo "OBSERVED procurement receipt/cancel race $label: exact blocker, committed revoke, fresh denial, independent tenant and authorized retry"
}
for mode in new replay; do
 race "cancel-perm-$mode" cancel order permission procurement.order.write "$mode"
 race "cancel-module-$mode" cancel order module procurement "$mode"
 for lock in key order; do
  race "rec-$lock-proc-perm-$mode" receipt "$lock" permission procurement.receive "$mode"
  race "rec-$lock-proc-mod-$mode" receipt "$lock" module procurement "$mode"
  race "rec-$lock-inv-perm-$mode" receipt "$lock" permission inventory.receive "$mode"
  race "rec-$lock-inv-mod-$mode" receipt "$lock" module inventory "$mode"
 done
done
[[ "$completed" == 20 ]]
echo "PROCUREMENT_RECEIPT_AUTH_DIAGNOSTIC completed=$completed failures=$failures"
[[ "$failures" == 0 ]]
echo 'PASS all twenty actual procurement receipt/cancellation authorization races'
