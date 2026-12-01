#!/usr/bin/env bash
set -euo pipefail
: "${PG_CONTAINER:?CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0114_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 113 ]]
awk '/^-- 0114 TEST START$/{exit} {print}' db/tests/0114_account_hierarchy.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT jsonb_agg(jsonb_build_array(tenant_id,account_id,account_code,name,account_type,currency) ORDER BY tenant_id,account_id) FROM finance.accounts;
SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,entry_id) FROM finance.journal_entries t;
SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,entry_id,account_id) FROM finance.journal_lines t;
SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,account_id) FROM finance.trial_balance t;
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY tenant_id,event_id),'[]'::jsonb) FROM ops.audit_events t;
SELECT relname,relacl,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid IN ('finance.accounts'::regclass,'finance.journal_entries'::regclass,'finance.journal_lines'::regclass) ORDER BY relname;
SELECT tgname,pg_get_triggerdef(oid) FROM pg_trigger WHERE tgrelid IN ('finance.accounts'::regclass,'finance.journal_entries'::regclass,'finance.journal_lines'::regclass) AND NOT tgisinternal AND tgname<>'account_parent_audit' ORDER BY tgrelid,tgname;
SELECT oid::regprocedure,pg_get_functiondef(oid),proacl FROM pg_proc WHERE oid IN ('finance.post_manual(text,text,text,jsonb)'::regprocedure,'finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)'::regprocedure,'finance.guard_inventory_period_mutation()'::regprocedure) ORDER BY oid;
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0114_account_hierarchy.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
[[ "$(psql_ci -c "SELECT count(*)=7 AND bool_and(parent_account_id IS NULL) FROM finance.accounts")" == t ]]
echo 'PASS committed pre-0114 upgrade: old accounts, journal, balances, audit, ACL/RLS, posting functions and old triggers preserved; no backfill'
psql_ci <<'SQL'
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.accounts.hierarchy.write' FROM iam.roles WHERE role_key='account-tree-editor';
SQL
a=d1140000-0000-0000-0000-000000000001
b=d1140000-0000-0000-0000-000000000002
c=d1140000-0000-0000-0000-000000000003
race() {
 local label="$1" outcome="$2" query="$3" competing="$4" first second ready=0 blocked=0
 psql_ci >"$tmp/$label.first" 2>&1 <<SQL &
SET application_name='upc_acc_${label}_first';
SET SESSION AUTHORIZATION upc_account_a114;
BEGIN;
SET LOCAL statement_timeout='30s';
SELECT $query;
SELECT pg_sleep(8);
$outcome;
SQL
 first=$!
 for i in {1..50}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_acc_${label}_first' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]]
 psql_ci >"$tmp/$label.second" 2>&1 <<SQL &
\\set VERBOSITY verbose
SET application_name='upc_acc_${label}_second';
SET SESSION AUTHORIZATION upc_account_a114;
SET statement_timeout='30s';
SELECT $competing;
SQL
 second=$!
 for i in {1..50}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_acc_${label}_second' AND wait_event_type='Lock' AND wait_event='advisory' AND cardinality(pg_blocking_pids(pid))>0")" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]]
 if [[ "$label" == commit ]]; then
  [[ "$(psql_ci -c "SELECT parent_account_id IS NULL FROM finance.accounts WHERE tenant_id='a1140000-0000-0000-0000-000000000001' AND account_id='$a'")" == t ]]
  # B commits using the same account UUID while A still holds its own graph lock.
  psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_b114;
SET statement_timeout='3s';
SELECT finance.set_account_parent('$a','d1140000-0000-0000-0000-000000000006');
SQL
 fi
 wait "$first" || { cat "$tmp/$label.first"; exit 1; }
 if [[ "$outcome" == COMMIT ]]; then
  if wait "$second"; then cat "$tmp/$label.second"; exit 1; fi
  grep -Eq '23514.*Account cycle or invalid ancestry' "$tmp/$label.second"
 else
  wait "$second" || { cat "$tmp/$label.second"; exit 1; }
 fi
}
race commit COMMIT "finance.set_account_parent('$a','$b')" "finance.set_account_parent('$b','$a')"
race rollback ROLLBACK "finance.set_account_parent('$b','$c')" "finance.set_account_parent('$b','$c')"
[[ "$(psql_ci -c "SELECT parent_account_id='$b' FROM finance.accounts WHERE tenant_id='a1140000-0000-0000-0000-000000000001' AND account_id='$a'")" == t ]]
[[ "$(psql_ci -c "SELECT parent_account_id='$c' FROM finance.accounts WHERE tenant_id='a1140000-0000-0000-0000-000000000001' AND account_id='$b'")" == t ]]
[[ "$(psql_ci -c "SELECT parent_account_id='d1140000-0000-0000-0000-000000000006' FROM finance.accounts WHERE tenant_id='a1140000-0000-0000-0000-000000000002' AND account_id='$a'")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=2 FROM ops.audit_events WHERE tenant_id='a1140000-0000-0000-0000-000000000001' AND event_type='account_parent_changed'")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=1 FROM ops.audit_events WHERE tenant_id='a1140000-0000-0000-0000-000000000002' AND event_type='account_parent_changed'")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.journal_entries")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=2 AND sum(amount)=0 FROM finance.journal_lines")" == t ]]
echo 'PASS account hierarchy concurrency: observed real tenant graph waits, commit rejects reverse edge, rollback permits retry, independent tenant and exact committed audits'
