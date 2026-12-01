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
 [[ "$(basename "$migration")" == 0115_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 114 ]]
awk '/^-- 0115 TEST START$/{exit} {print}' db/tests/0115_account_subtree_preview.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT jsonb_agg(to_jsonb(a) ORDER BY tenant_id,account_id) FROM finance.accounts a;
SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,entry_id) FROM finance.journal_entries e;
SELECT jsonb_agg(to_jsonb(l) ORDER BY tenant_id,entry_id,account_id) FROM finance.journal_lines l;
SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,account_id) FROM finance.trial_balance t;
SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,event_id) FROM ops.audit_events e;
SELECT relname,relacl,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid IN ('finance.accounts'::regclass,'finance.journal_entries'::regclass,'finance.journal_lines'::regclass,'finance.trial_balance'::regclass) ORDER BY relname;
SELECT oid::regprocedure,pg_get_functiondef(oid),proacl FROM pg_proc WHERE oid IN ('finance.set_account_parent(uuid,uuid)'::regprocedure,'finance.post_manual(text,text,text,jsonb)'::regprocedure,'finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)'::regprocedure) ORDER BY oid;
SELECT pg_get_viewdef('finance.trial_balance'::regclass,true);
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0115_account_subtree_preview.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed pre-0115 upgrade: account graph, journal, balances, audit, ACL/RLS and existing functions/view unchanged'
a=d1150000-0000-0000-0000-000000000001
b=d1150000-0000-0000-0000-000000000002
c=d1150000-0000-0000-0000-000000000003
preview_a() {
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_reader115;
SET statement_timeout='3s';
SELECT account_count||':'||subtree_net_debit::text FROM finance.preview_account_subtree('$c');
SQL
}
preview_b() {
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_b115;
SET statement_timeout='3s';
SELECT account_count||':'||subtree_debit::text||':'||subtree_credit::text FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000006');
SQL
}
[[ "$(preview_a)" == 3:55.0000 ]]
[[ "$(preview_b)" == 2:99.0000:99.0000 ]]
race() {
 local label="$1" parent="$2" outcome="$3" expected="$4" writer ready=0
 psql_ci >"$tmp/$label.writer" 2>&1 <<SQL &
SET application_name='upc_preview_${label}';
SET SESSION AUTHORIZATION upc_account_a115;
BEGIN;
SET LOCAL statement_timeout='30s';
SELECT finance.set_account_parent('$a',$parent);
SELECT pg_sleep(8);
$outcome;
SQL
 writer=$!
 for i in {1..50}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_preview_${label}' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]]
 [[ "$(preview_a)" == "$expected" ]]
 [[ "$(preview_b)" == 2:99.0000:99.0000 ]]
 wait "$writer" || { cat "$tmp/$label.writer"; exit 1; }
}
race commit NULL COMMIT 3:55.0000
[[ "$(preview_a)" == 2:35.0000 ]]
race rollback "'$b'" ROLLBACK 2:35.0000
[[ "$(preview_a)" == 2:35.0000 ]]
[[ "$(psql_ci -c "SELECT count(*)=4 FROM finance.journal_entries")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=1 FROM ops.audit_events WHERE tenant_id='a1150000-0000-0000-0000-000000000001' AND entity_type='finance.accounts' AND entity_id='$a' AND event_type='account_parent_changed' AND occurred_at=(SELECT max(occurred_at) FROM ops.audit_events WHERE tenant_id='a1150000-0000-0000-0000-000000000001')")" == t ]]
echo 'PASS preview snapshot: uncommitted reparent invisible, committed change visible, rollback invisible, independent tenant reads, no new journal entries'
