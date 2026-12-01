#!/usr/bin/env bash
set -euo pipefail
: "$PG_CONTAINER"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0116_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 115 ]]
awk '/^-- 0116 TEST START$/{exit} {print}' db/tests/0116_synthetic_bank_account_lifecycle.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT jsonb_agg(to_jsonb(a) ORDER BY tenant_id,account_id) FROM finance.accounts a;
SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,entry_id) FROM finance.journal_entries e;
SELECT jsonb_agg(to_jsonb(l) ORDER BY tenant_id,entry_id,account_id) FROM finance.journal_lines l;
SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,account_id) FROM finance.trial_balance t;
SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,event_id) FROM ops.audit_events e WHERE entity_type<>'finance.bank_accounts';
SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,settlement_id) FROM finance.supplier_settlements s;
SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM finance.supplier_invoices i;
SELECT relname,relacl,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid IN ('finance.accounts'::regclass,'finance.journal_entries'::regclass,'finance.journal_lines'::regclass,'finance.trial_balance'::regclass,'finance.supplier_settlements'::regclass,'finance.supplier_invoices'::regclass) ORDER BY relname;
SELECT tablename,policyname,roles,cmd,qual,with_check FROM pg_policies WHERE schemaname='finance' AND tablename IN ('accounts','journal_entries','journal_lines','supplier_settlements','supplier_invoices') ORDER BY tablename,policyname;
SELECT oid::regprocedure,pg_get_functiondef(oid),proacl FROM pg_proc WHERE oid IN ('finance.set_account_parent(uuid,uuid)'::regprocedure,'finance.preview_account_subtree(uuid)'::regprocedure,'finance.post_manual(text,text,text,jsonb)'::regprocedure,'finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)'::regprocedure,'finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)'::regprocedure) ORDER BY oid;
SELECT pg_get_viewdef('finance.trial_balance'::regclass,true);
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0116_synthetic_bank_account_lifecycle.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
[[ "$(psql_ci -c "SELECT count(*)=0 FROM finance.bank_accounts")" == t ]]
echo 'PASS committed pre-0116 upgrade: prior financial facts, functions, ACL/RLS unchanged; no backfill'
psql_ci <<'SQL'
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='bank-fixture-editor' AND p.permission_key IN ('finance.bank_accounts.read','finance.bank_accounts.write');
SQL
a=d1160000-0000-0000-0000-000000000001
b=d1160000-0000-0000-0000-000000000002
foreign=d1160000-0000-0000-0000-000000000006
tenant_a=a1160000-0000-0000-0000-000000000001
tenant_b=a1160000-0000-0000-0000-000000000002
race() {
 local label="$1" id="$2" outcome="$3" second_account="$4" holder waiter ready=0 blocked=0
 psql_ci >"$tmp/$label.holder" 2>&1 <<SQL &
SET application_name='upc_bank_$label-holder';
SET SESSION AUTHORIZATION upc_account_a116;
BEGIN;
SET LOCAL statement_timeout='35s';
SELECT finance.register_synthetic_bank_account('$id','$a','IRR');
SELECT pg_sleep(10);
$outcome;
SQL
 holder=$!
 for i in {1..60}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_bank_$label-holder' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]]
 psql_ci >"$tmp/$label.waiter" 2>&1 <<SQL &
SET application_name='upc_bank_$label-waiter';
SET SESSION AUTHORIZATION upc_account_a116;
SET statement_timeout='30s';
SELECT finance.register_synthetic_bank_account('$id','$second_account','IRR');
SQL
 waiter=$!
 for i in {1..50}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='upc_bank_$label-waiter' AND h.application_name='upc_bank_$label-holder' AND w.wait_event_type='Lock'")" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*)=0 FROM finance.bank_accounts WHERE tenant_id='$tenant_a' AND bank_account_id='$id'")" == t ]]
 [[ "$(psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_b116;
SET statement_timeout='3s';
SELECT finance.register_synthetic_bank_account('$id','$foreign','IRR');
SQL
)" == "$id" ]]
 wait "$holder" || { cat "$tmp/$label.holder"; exit 1; }
 wait "$waiter" || { cat "$tmp/$label.waiter"; exit 1; }
 grep -Fx "$id" "$tmp/$label.waiter"
 [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.bank_accounts WHERE tenant_id='$tenant_a' AND bank_account_id='$id' AND account_id='$second_account' AND is_active")" == t ]]
 [[ "$(psql_ci -c "SELECT count(*)=1 FROM ops.audit_events WHERE tenant_id='$tenant_a' AND entity_type='finance.bank_accounts' AND event_type='bank_account_registered' AND entity_id='$id'")" == t ]]
 [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.bank_accounts WHERE tenant_id='$tenant_b' AND bank_account_id='$id' AND account_id='$foreign'")" == t ]]
}
race commit e1160000-0000-0000-0000-000000000010 COMMIT "$a"
race rollback e1160000-0000-0000-0000-000000000011 ROLLBACK "$b"
echo 'PASS registration races: observed real advisory blocker, invisible uncommitted identity, commit exact replay, rollback permits different link, independent tenant and one registration audit per identity'
snapshot > "$tmp/after_races"
cmp "$tmp/before" "$tmp/after_races"
echo 'PASS concurrent registration preserves prior financial facts and ACL/RLS'
