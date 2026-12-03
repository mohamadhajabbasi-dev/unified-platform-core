#!/usr/bin/env bash
# Synthetic supplier finance lock-wait diagnostic; no migration or runtime changes.
set -euo pipefail
export LC_ALL=C
: "${PG_CONTAINER:?Disposable CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0123_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 122 ]]
# Compare actual deployed bodies against the last source definition across ALL migrations.
source_check() {
python3 - "$PG_CONTAINER" "$1" <<'PY'
import pathlib, re, subprocess, sys
targets = {
 "record_supplier_invoice": "finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)",
 "record_supplier_settlement": "finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)",
}
def query(sql):
    return subprocess.check_output(["docker","exec",sys.argv[1],"psql","-X","-qAt","-U","postgres","-d","upc_greenfield_test","-v","ON_ERROR_STOP=1","-c",sql], text=True).strip()
for name, signature in targets.items():
    pattern = re.compile(r"\bCREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+finance\."+name+r"\s*\(.*?\bAS\s+(\$[A-Za-z_0-9]*\$)(.*?)\1", re.I|re.S)
    matches = [(p.name,m.group(2)) for p in sorted(pathlib.Path("db/migrations").glob("*.sql")) if int(p.name[:4]) <= int(sys.argv[2]) for m in pattern.finditer(p.read_text())]
    assert matches, name
    body = bytes.fromhex(query("SELECT encode(convert_to(prosrc,'UTF8'),'hex') FROM pg_proc WHERE oid='"+signature+"'::regprocedure")).decode()
    assert body.strip() == matches[-1][1].strip(), (name,"deployed body differs from final matched source")
    assert query("SELECT count(*) FROM pg_proc WHERE pronamespace='finance'::regnamespace AND proname='"+name+"'") == "1", (name,"unexpected overload")
    print("SOURCE CHECK", signature, [p for p,_ in matches])
PY

}
source_check 122
psql_ci <<'SQL'
SELECT pg_get_functiondef(oid),proowner::regrole,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE oid IN (
 'finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)'::regprocedure,
 'finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)'::regprocedure,
 'finance.require_access(text)'::regprocedure,
 'finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)'::regprocedure,
 'finance.assign_period()'::regprocedure,
 'iam.has_permission(text)'::regprocedure,
 'platform.module_enabled(text)'::regprocedure);
SELECT schemaname,tablename,policyname,roles,cmd,qual,with_check FROM pg_policies
 WHERE schemaname IN ('finance','procurement','inventory') ORDER BY schemaname,tablename,policyname;
CREATE ROLE upc_fin_auth_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin_auth_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_fin_auth_a,upc_fin_auth_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a9500000-0000-0000-0000-000000000001','fin-auth-a','Synthetic A'),
 ('a9500000-0000-0000-0000-000000000002','fin-auth-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b9500000-0000-0000-0000-000000000001','test','fin-auth-a'),
 ('b9500000-0000-0000-0000-000000000002','test','fin-auth-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a9500000-0000-0000-0000-000000000001','b9500000-0000-0000-0000-000000000001'),
 ('a9500000-0000-0000-0000-000000000002','b9500000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_fin_auth_a','a9500000-0000-0000-0000-000000000001','b9500000-0000-0000-0000-000000000001'),
 ('upc_fin_auth_b','a9500000-0000-0000-0000-000000000002','b9500000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'fin-auth-editor' FROM core.tenants WHERE tenant_key IN ('fin-auth-a','fin-auth-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='fin-auth-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','procurement.order.write','procurement.receive','catalog.read','inventory.read','inventory.receive','finance.read','finance.accounts.write','finance.period.manage','finance.post.purchase','finance.post.supplier_settlement');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='fin-auth-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic supplier finance authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a9500000-0000-0000-0000-000000000001','a9500000-0000-0000-0000-000000000002') AND p.module_key IN ('procurement','catalog','inventory','finance');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a9500000-0000-0000-0000-000000000001','c9500000-0000-0000-0000-000000000001','Synthetic physical A','physical'),
 ('a9500000-0000-0000-0000-000000000002','c9500000-0000-0000-0000-000000000002','Synthetic physical B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a9500000-0000-0000-0000-000000000001','d9500000-0000-0000-0000-000000000001','c9500000-0000-0000-0000-000000000001','synthetic-a','A'),
 ('a9500000-0000-0000-0000-000000000002','d9500000-0000-0000-0000-000000000002','c9500000-0000-0000-0000-000000000002','synthetic-b','B');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('a9500000-0000-0000-0000-000000000001','e9500000-0000-0000-0000-000000000001','main','A'),
 ('a9500000-0000-0000-0000-000000000002','e9500000-0000-0000-0000-000000000002','main','B');
SET SESSION AUTHORIZATION upc_fin_auth_a;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic A supplier');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin_auth_b;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic B supplier');
RESET SESSION AUTHORIZATION;
CREATE ROLE upc_fin_invoice_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin_invoice_b LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin_payment_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin_payment_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_fin_invoice_a,upc_fin_invoice_b,upc_fin_payment_a,upc_fin_payment_b;
GRANT upc_supplier_document_verifier TO upc_fin_invoice_a,upc_fin_invoice_b;
GRANT upc_supplier_payment_verifier TO upc_fin_payment_a,upc_fin_payment_b;
INSERT INTO iam.db_principals(login_role,tenant_id,user_id)
 SELECT v.login_role::name,p.tenant_id,p.user_id FROM (VALUES
 ('upc_fin_invoice_a','upc_fin_auth_a'),('upc_fin_payment_a','upc_fin_auth_a'),
 ('upc_fin_invoice_b','upc_fin_auth_b'),('upc_fin_payment_b','upc_fin_auth_b')) v(login_role,source_role)
 JOIN iam.db_principals p ON p.login_role=v.source_role::name;
DO $$
DECLARE inv regprocedure:='finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)';
 pay regprocedure:='finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)';
BEGIN
 IF NOT has_function_privilege('upc_fin_invoice_a',inv,'EXECUTE')
 OR has_function_privilege('upc_fin_invoice_a',pay,'EXECUTE')
 OR NOT has_function_privilege('upc_fin_payment_a',pay,'EXECUTE')
 OR has_function_privilege('upc_fin_payment_a',inv,'EXECUTE')
 OR has_function_privilege('upc_fin_auth_a',inv,'EXECUTE')
 OR has_function_privilege('upc_fin_auth_a',pay,'EXECUTE')
 THEN RAISE EXCEPTION 'INVALID FIXTURE: verifier ACL boundary'; END IF;
END $$;
SQL
a=a9500000-0000-0000-0000-000000000001
b=a9500000-0000-0000-0000-000000000002
actor=b9500000-0000-0000-0000-000000000001
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date")
paid=$(psql_ci -c "SELECT clock_timestamp()")
runtime() {
 local role="$1" stmt="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION $role;
SET statement_timeout='55s';
$stmt
SQL
}
acct() {
 local side="$1" kind="$2" suffix
 if [[ "$side" == a ]]; then suffix=1; else suffix=2; fi
 printf 'f9500000-0000-0000-000%s-00000000000%s' "$kind" "$suffix"
}
for side in a b; do
 runtime "upc_fin_auth_$side" "INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'$(acct "$side" 1)','inventory','Inventory','asset','IRR'),
 (iam.current_tenant_id(),'$(acct "$side" 2)','payable','Payable','liability','IRR'),
 (iam.current_tenant_id(),'$(acct "$side" 3)','cash','Cash','asset','IRR');
 SELECT finance.open_period('Synthetic period','$d'::date,'$d'::date+30);" >/dev/null
done
purchase() {
 local side="$1" key="$2" tenant suffix sid po
 if [[ "$side" == a ]]; then tenant="$a"; suffix=1; else tenant="$b"; suffix=2; fi
 sid=$(psql_ci -c "SELECT counterparty_id FROM procurement.counterparties WHERE tenant_id='$tenant' AND party_key='supplier'")
 po=$(runtime "upc_fin_auth_$side" "SELECT procurement.issue_purchase('$key','$sid','e9500000-0000-0000-0000-00000000000$suffix','IRR',jsonb_build_array(jsonb_build_object('variant_id','d9500000-0000-0000-0000-00000000000$suffix','quantity',2,'unit_cost',100)));")
 [[ "$po" =~ ^[0-9a-f-]{36}$ ]]
 runtime "upc_fin_auth_$side" "SELECT procurement.receive_purchase('$po','receipt-$key','delivery-$key');" >/dev/null
 printf '%s\n' "$po"
}
invoice_sql() {
 local side="$1" po="$2" ref="$3"
 printf "SELECT finance.record_supplier_invoice('%s','%s','%s'::date,'%s'::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'%s','%s');" "$po" "$ref" "$d" "$d" "$(acct "$side" 1)" "$(acct "$side" 2)"
}
settlement_sql() {
 local side="$1" iid="$2" ref="$3" amount="$4"
 printf "SELECT finance.record_supplier_settlement('%s','bank','synthetic','%s',%s,'IRR','%s',decode(repeat('cd',32),'hex'),'%s');" "$iid" "$ref" "$amount" "$paid" "$(acct "$side" 3)"
}
authorized() {
 local op="$1"
 if [[ "$op" == invoice ]]; then
  runtime upc_fin_invoice_a "SELECT iam.has_permission('finance.post.purchase') AND platform.module_enabled('finance') AND iam.has_permission('procurement.read') AND platform.module_enabled('procurement');"
 else
  runtime upc_fin_payment_a "SELECT iam.has_permission('finance.post.supplier_settlement') AND platform.module_enabled('finance');"
 fi
}
set_gate() {
 local kind="$1" target="$2" enabled="$3"
 if [[ "$kind" == permission ]]; then
  if [[ "$enabled" == false ]]; then
   psql_ci -c "DELETE FROM iam.role_grants WHERE tenant_id='$a' AND permission_key='$target' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='$a' AND role_key='fin-auth-editor')"
  else
   psql_ci -c "INSERT INTO iam.role_grants SELECT tenant_id,role_id,'$target' FROM iam.roles WHERE tenant_id='$a' AND role_key='fin-auth-editor'"
  fi
 else
  psql_ci -c "INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$enabled,'$actor','Synthetic supplier finance authorization race' FROM platform.modules WHERE module_key='$target'"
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
verify_financial() {
 local side="$1" op="$2" id="$3" tenant
 if [[ "$side" == a ]]; then tenant="$a"; else tenant="$b"; fi
 if [[ "$op" == invoice ]]; then
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.supplier_invoices WHERE tenant_id='$tenant' AND invoice_id='$id' AND amount=200 AND currency='IRR'")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.journal_entries WHERE tenant_id='$tenant' AND supplier_invoice_id='$id' AND source_key='supplier-invoice:$id'")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*)=2 AND sum(l.amount)=0 AND max(l.amount)=200 AND min(l.amount)=-200 FROM finance.journal_entries j JOIN finance.journal_lines l USING(tenant_id,entry_id) WHERE j.tenant_id='$tenant' AND j.supplier_invoice_id='$id'")" == t ]]
 else
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.supplier_settlements WHERE tenant_id='$tenant' AND settlement_id='$id' AND amount=50 AND currency='IRR'")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.journal_entries WHERE tenant_id='$tenant' AND supplier_settlement_id='$id' AND source_key='supplier-settlement:$id'")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*)=2 AND sum(l.amount)=0 AND max(l.amount)=50 AND min(l.amount)=-50 FROM finance.journal_entries j JOIN finance.journal_lines l USING(tenant_id,entry_id) WHERE j.tenant_id='$tenant' AND j.supplier_settlement_id='$id'")" == t ]]
  [[ "$(psql_ci -c "SELECT i.amount-COALESCE(sum(s.amount),0)=150 FROM finance.supplier_invoices i LEFT JOIN finance.supplier_settlements s USING(tenant_id,invoice_id) WHERE i.tenant_id='$tenant' AND i.invoice_id=(SELECT invoice_id FROM finance.supplier_settlements WHERE tenant_id='$tenant' AND settlement_id='$id') GROUP BY i.amount")" == t ]]
 fi
}
# Positive controls: real committed prerequisite, rollback, exact replay, no overpayment.
po=$(purchase a positive)
inv_stmt=$(invoice_sql a "$po" POSITIVE)
facts "$a" > "$tmp/positive.before"
runtime upc_fin_invoice_a "BEGIN; $inv_stmt ROLLBACK;" >/dev/null
facts "$a" > "$tmp/positive.after"
cmp "$tmp/positive.before" "$tmp/positive.after"
iid=$(runtime upc_fin_invoice_a "$inv_stmt")
[[ "$iid" =~ ^[0-9a-f-]{36}$ ]]
verify_financial a invoice "$iid"
pay_stmt=$(settlement_sql a "$iid" POSITIVE 50)
facts "$a" > "$tmp/pay.before"
runtime upc_fin_payment_a "BEGIN; $pay_stmt ROLLBACK;" >/dev/null
facts "$a" > "$tmp/pay.after"
cmp "$tmp/pay.before" "$tmp/pay.after"
sid=$(runtime upc_fin_payment_a "$pay_stmt")
[[ "$sid" =~ ^[0-9a-f-]{36}$ ]]
verify_financial a settlement "$sid"
facts "$a" > "$tmp/replay.before"
[[ "$(runtime upc_fin_invoice_a "$inv_stmt")" == "$iid" && "$(runtime upc_fin_payment_a "$pay_stmt")" == "$sid" ]]
if runtime upc_fin_payment_a "\set VERBOSITY verbose
$(settlement_sql a "$iid" OVERPAY 151)" >"$tmp/overpay" 2>&1; then
 echo 'INVALID FIXTURE: overpayment admitted'; exit 1
fi
grep -Fq '23514:' "$tmp/overpay"
facts "$a" > "$tmp/replay.after"
cmp "$tmp/replay.before" "$tmp/replay.after"
echo 'PASS supplier finance positive controls: rollback, exact replay, balanced journal and overpayment rejection'
# Apply forward correction over committed nonempty supplier facts in BOTH tenants.
po_b_upgrade=$(purchase b upgrade-b)
inv_b_upgrade=$(invoice_sql b "$po_b_upgrade" UPGRADE-B)
iid_b_upgrade=$(runtime upc_fin_invoice_b "$inv_b_upgrade")
pay_b_upgrade=$(settlement_sql b "$iid_b_upgrade" UPGRADE-B 50)
sid_b_upgrade=$(runtime upc_fin_payment_b "$pay_b_upgrade")
verify_financial b invoice "$iid_b_upgrade"
verify_financial b settlement "$sid_b_upgrade"
[[ "$(psql_ci -c "SELECT count(*) FROM finance.supplier_invoices WHERE tenant_id IN ('$a','$b')")" == 2 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM finance.supplier_settlements WHERE tenant_id IN ('$a','$b')")" == 2 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM finance.journal_entries WHERE tenant_id IN ('$a','$b')")" == 4 ]]
snapshot_upgrade() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,p.prosecdef,p.provolatile,p.proconfig,p.prorettype,
 CASE WHEN p.oid IN ('finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)'::regprocedure,'finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)'::regprocedure) THEN '[target body]' ELSE pg_get_functiondef(p.oid) END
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
psql_ci < db/migrations/0123_supplier_finance_post_lock_authorization.sql
snapshot_upgrade > "$tmp/upgrade.after"
cmp "$tmp/upgrade.before" "$tmp/upgrade.after"
source_check 123
[[ "$(runtime upc_fin_invoice_a "$inv_stmt")" == "$iid" ]]
[[ "$(runtime upc_fin_payment_a "$pay_stmt")" == "$sid" ]]
[[ "$(runtime upc_fin_invoice_b "$inv_b_upgrade")" == "$iid_b_upgrade" ]]
[[ "$(runtime upc_fin_payment_b "$pay_b_upgrade")" == "$sid_b_upgrade" ]]
snapshot_upgrade > "$tmp/upgrade.replay"
cmp "$tmp/upgrade.after" "$tmp/upgrade.replay"
echo 'PASS committed 0123 upgrade: two populated invoices and settlements, four journals, all prior fixture rows, other functions, target identity/ACL and RLS preserved'

failures=0
completed=0
race() {
 local label="$1" op="$2" lock="$3" kind="$4" target="$5" mode="$6"
 local po_a po_b iid_a iid_b stmt stmt_b role_a role_b replay='' hash result result_b h w ready=0 blocked=0
 po_a=$(purchase a "$label"); po_b=$(purchase b "$label")
 if [[ "$op" == invoice ]]; then
  role_a=upc_fin_invoice_a; role_b=upc_fin_invoice_b
  stmt=$(invoice_sql a "$po_a" "$label"); stmt_b=$(invoice_sql b "$po_b" "$label")
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('procurement-order','$a'::uuid,'$po_a'::uuid)::text,0)")
 else
  role_a=upc_fin_payment_a; role_b=upc_fin_payment_b
  iid_a=$(runtime upc_fin_invoice_a "$(invoice_sql a "$po_a" "$label")")
  iid_b=$(runtime upc_fin_invoice_b "$(invoice_sql b "$po_b" "$label")")
  [[ "$iid_a" =~ ^[0-9a-f-]{36}$ && "$iid_b" =~ ^[0-9a-f-]{36}$ ]]
  stmt=$(settlement_sql a "$iid_a" "$label" 50); stmt_b=$(settlement_sql b "$iid_b" "$label" 50)
  if [[ "$lock" == ref ]]; then
   hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('supplier-payment-ref','$a'::uuid,'bank','synthetic','$label')::text,0)")
  else
   hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('supplier-invoice','$a'::uuid,'$iid_a'::uuid)::text,0)")
  fi
 fi
 [[ "$(authorized "$op")" == t ]]
 if [[ "$mode" == replay ]]; then
  replay=$(runtime "$role_a" "$stmt")
  [[ "$replay" =~ ^[0-9a-f-]{36}$ && "$(runtime "$role_a" "$stmt")" == "$replay" ]]
  verify_financial a "$op" "$replay"
 else
  if [[ "$op" == invoice ]]; then
   [[ "$(psql_ci -c "SELECT count(*) FROM finance.supplier_invoices WHERE tenant_id='$a' AND purchase_id='$po_a'")" == 0 ]]
  else
   [[ "$(psql_ci -c "SELECT count(*) FROM finance.supplier_settlements WHERE tenant_id='$a' AND invoice_id='$iid_a'")" == 0 ]]
  fi
 fi
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_fin_$label-holder';
BEGIN;
SET LOCAL statement_timeout='45s';
SELECT pg_advisory_xact_lock($hash);
SELECT pg_sleep(20);
COMMIT;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_fin_$label-holder' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; echo "INVALID FIXTURE: holder ($label)"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_fin_$label-waiter';
SET SESSION AUTHORIZATION $role_a;
SET statement_timeout='55s';
$stmt
SQL
 w=$!
 waiting() {
  psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_fin_$label-waiter' AND h.application_name='upc_fin_$label-holder' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1"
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
 verify_financial b "$op" "$result_b"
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
 verify_financial a "$op" "$result"
 if [[ "$mode" == replay ]]; then [[ "$result" == "$replay" ]]; fi
 facts "$a" >"$tmp/$label.retry-before"
 [[ "$(runtime "$role_a" "$stmt")" == "$result" ]]
 facts "$a" >"$tmp/$label.retry-after"
 cmp "$tmp/$label.retry-before" "$tmp/$label.retry-after"
 completed=$((completed+1))
 echo "OBSERVED supplier finance race $label: exact blocker, committed revoke, fresh denial, independent tenant and authorized retry"
}
for mode in new replay; do
 race "inv-fin-perm-$mode" invoice order permission finance.post.purchase "$mode"
 race "inv-fin-module-$mode" invoice order module finance "$mode"
 race "inv-proc-perm-$mode" invoice order permission procurement.read "$mode"
 race "inv-proc-module-$mode" invoice order module procurement "$mode"
 for lock in ref invoice; do
  race "pay-$lock-perm-$mode" settlement "$lock" permission finance.post.supplier_settlement "$mode"
  race "pay-$lock-module-$mode" settlement "$lock" module finance "$mode"
 done
done
[[ "$completed" == 16 ]]
echo "SUPPLIER_FINANCE_AUTH_DIAGNOSTIC completed=$completed failures=$failures"
[[ "$failures" == 0 ]]
echo 'PASS all sixteen actual supplier finance authorization races'
