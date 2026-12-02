#!/usr/bin/env bash
set -euo pipefail
: "$PG_CONTAINER"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0117_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 116 ]]
awk '/^-- 0117 TEST START$/{exit} {print}' db/tests/0117_synthetic_checkbook_allocation.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
financial() {
 psql_ci <<'SQL'
SELECT jsonb_agg(to_jsonb(a) ORDER BY tenant_id,account_id) FROM finance.accounts a;
SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,entry_id) FROM finance.journal_entries e;
SELECT jsonb_agg(to_jsonb(l) ORDER BY tenant_id,entry_id,account_id) FROM finance.journal_lines l;
SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,account_id) FROM finance.trial_balance t;
SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,settlement_id) FROM finance.supplier_settlements s;
SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM finance.supplier_invoices i;
SELECT relname,relacl,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid IN ('finance.accounts'::regclass,'finance.journal_entries'::regclass,'finance.journal_lines'::regclass,'finance.trial_balance'::regclass,'finance.supplier_settlements'::regclass,'finance.supplier_invoices'::regclass) ORDER BY relname;
SELECT tablename,policyname,roles,cmd,qual,with_check FROM pg_policies WHERE schemaname='finance' AND tablename IN ('accounts','journal_entries','journal_lines','supplier_settlements','supplier_invoices','bank_accounts') AND policyname<>'checkbook_bank_dependency' ORDER BY tablename,policyname;
SELECT oid::regprocedure,pg_get_functiondef(oid),proacl FROM pg_proc WHERE oid IN ('finance.register_synthetic_bank_account(uuid,uuid,text)'::regprocedure,'finance.set_synthetic_bank_account_active(uuid,boolean)'::regprocedure,'finance.preview_account_subtree(uuid)'::regprocedure) ORDER BY oid;
SELECT rolname,has_table_privilege(rolname,'finance.bank_accounts','SELECT'),has_table_privilege(rolname,'finance.bank_accounts','INSERT'),has_table_privilege(rolname,'finance.bank_accounts','UPDATE'),has_table_privilege(rolname,'finance.bank_accounts','DELETE') FROM pg_roles WHERE rolname IN ('upc_runtime','upc_bank_account_executor') ORDER BY rolname;
SQL
}
bank_rows() { psql_ci -c "SELECT jsonb_agg(to_jsonb(b) ORDER BY tenant_id,bank_account_id) FROM finance.bank_accounts b"; }
audit_rows() { psql_ci -c "SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,event_id) FROM ops.audit_events e WHERE entity_type NOT IN ('finance.bank_checkbooks','finance.checkbook_leaf_allocations')"; }
financial > "$tmp/before"
bank_rows > "$tmp/banks"
audit_rows > "$tmp/audit"
psql_ci < db/migrations/0117_synthetic_checkbook_allocation.sql
financial > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
bank_rows > "$tmp/after_banks"
cmp "$tmp/banks" "$tmp/after_banks"
audit_rows > "$tmp/after_audit"
cmp "$tmp/audit" "$tmp/after_audit"
[[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT 1 FROM finance.bank_checkbooks) AND NOT EXISTS(SELECT 1 FROM finance.checkbook_leaf_allocations)")" == t ]]
echo 'PASS committed pre-0117 upgrade: bank and financial facts, prior audits, policies, selected functions and existing role privileges preserved; no backfill'
psql_ci <<'SQL'
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='book-fixture-editor' AND p.permission_key IN ('finance.checkbooks.read','finance.checkbooks.write');
SET SESSION AUTHORIZATION upc_account_a117;
SELECT finance.register_synthetic_checkbook('f1170000-0000-0000-0000-000000000001','e1170000-0000-0000-0000-000000000001',1,20);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b117;
SELECT finance.register_synthetic_checkbook('f1170000-0000-0000-0000-000000000001','e1170000-0000-0000-0000-000000000001',1,20);
SQL
bank=e1170000-0000-0000-0000-000000000001
book=f1170000-0000-0000-0000-000000000001
tenant=a1170000-0000-0000-0000-000000000001
race() {
 local label="$1" holder_sql="$2" finish="$3" waiter_sql="$4" expected="$5" independent="$6" h w ready=0 blocked=0
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_book_$label-holder';
SET SESSION AUTHORIZATION upc_account_a117;
BEGIN;
SET LOCAL statement_timeout='35s';
$holder_sql;
SELECT pg_sleep(10);
$finish;
SQL
 h=$!
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_book_$label-holder' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_book_$label-waiter';
SET SESSION AUTHORIZATION upc_account_a117;
SET statement_timeout='30s';
$waiter_sql;
SQL
 w=$!
 for i in {1..50}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='upc_book_$label-waiter' AND h.application_name='upc_book_$label-holder' AND w.wait_event_type='Lock'")" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; return 1; }
 [[ "$(psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_b117;
SET statement_timeout='3s';
SELECT finance.allocate_synthetic_checkbook_leaf('f1170000-0000-0000-0000-0000000000$independent','$book',$independent);
SQL
)" == "f1170000-0000-0000-0000-0000000000$independent" ]]
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if [[ "$expected" == success ]]; then
  wait "$w" || { cat "$tmp/$label.w"; return 1; }
 else
  if wait "$w"; then cat "$tmp/$label.w"; return 1; fi
  grep -F "$expected:" "$tmp/$label.w"
 fi
}
alloc() { echo "SELECT finance.allocate_synthetic_checkbook_leaf('f1170000-0000-0000-0000-0000000000$1','$book',$2)"; }
off="SELECT finance.set_synthetic_bank_account_active('$bank',false)"
on="SELECT finance.set_synthetic_bank_account_active('$bank',true)"
race commit "$(alloc 11 1)" COMMIT "$(alloc 12 1)" 23505 11
race rollback "$(alloc 13 2)" ROLLBACK "$(alloc 14 2)" success 12
race deactivate "$off" COMMIT "$(alloc 15 3)" 55000 13
psql_ci -c "SET SESSION AUTHORIZATION upc_account_a117; $on"
race allocate_first "$(alloc 16 3)" COMMIT "$off" success 14
[[ "$(psql_ci -c "SELECT count(*)=3 AND count(*) FILTER(WHERE leaf_ordinal=1)=1 AND count(*) FILTER(WHERE leaf_ordinal=2)=1 AND count(*) FILTER(WHERE leaf_ordinal=3)=1 FROM finance.checkbook_leaf_allocations WHERE tenant_id='$tenant'")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=3 FROM ops.audit_events WHERE tenant_id='$tenant' AND entity_type='finance.checkbook_leaf_allocations'")" == t ]]
[[ "$(psql_ci -c "SELECT NOT is_active FROM finance.bank_accounts WHERE tenant_id='$tenant' AND bank_account_id='$bank'")" == t ]]
psql_ci -c "SET SESSION AUTHORIZATION upc_account_a117; $on"
financial > "$tmp/after_races"
cmp "$tmp/before" "$tmp/after_races"
bank_rows > "$tmp/after_race_banks"
cmp "$tmp/banks" "$tmp/after_race_banks"
echo 'PASS real leaf allocation races: duplicate commit rejected, rollback retry, independent tenant, deactivation versus allocation both orders, exact committed allocation audit'
echo 'PASS prior financial facts and bank rows preserved after races; no posting'
