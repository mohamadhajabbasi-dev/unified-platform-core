#!/usr/bin/env bash
# Diagnostic only: runs after the existing committed 0128 -> 0129 upgrade
# rehearsal, in its disposable CI service. No new schema or price policy.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('platform.tenant_module_price_quotes') IS NOT NULL AND (SELECT count(*) FROM platform.tenant_module_price_quotes)=0 AND (SELECT count(*) FROM platform.subscriptions)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
a=b0000000-0000-0000-0000-000000000001
b=b0000000-0000-0000-0000-000000000002
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date + 1")
e=$(psql_ci -c "SELECT '$d'::date+30")
mid=$(psql_ci -c "SELECT module_id FROM platform.modules WHERE module_key='commerce'")
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('platform','finance','sales')
 AND NOT(schemaname='platform' AND tablename='tenant_module_price_quotes') ORDER BY schemaname,tablename
\gexec
SQL
}
before=$(snapshot)
call() {
 printf "SELECT platform.record_module_price_quote('%s','%s','commerce','%s','%s',%s,'IRR',%s);" "$1" "$2" "$d" "$e" "$3" "$4"
}
wait_held() {
 local name="$1"
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='$name' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
  sleep 0.1
 done
 echo "FAIL missing advisory holder $name"; return 1
}
wait_blocked() {
 local first="$1" second="$2"
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) JOIN pg_locks l ON l.pid=w.pid WHERE w.application_name='$second' AND h.application_name='$first' AND l.locktype='advisory' AND NOT l.granted")" -ge 1 ]] && return 0
  sleep 0.1
 done
 echo "FAIL missing observed blocker $first -> $second"; return 1
}
race() {
 local phase="$1" left="$2" right="$3" expected="$4" first second l r
 psql_ci >"$tmp/$phase-first" 2>&1 <<SQL &
SET application_name='quote_${phase}_first';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
BEGIN;
SET LOCAL statement_timeout='45s';
$left
SELECT pg_sleep(10);
COMMIT;
SQL
 first=$!
 wait_held "quote_${phase}_first"
 psql_ci >"$tmp/$phase-second" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='quote_${phase}_second';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SET statement_timeout='45s';
$right
SQL
 second=$!
 wait_blocked "quote_${phase}_first" "quote_${phase}_second"
 wait "$first" || { cat "$tmp/$phase-first"; return 1; }
 if [[ "$expected" == conflict || "$expected" == stale ]]; then
  if wait "$second"; then cat "$tmp/$phase-second"; echo 'FAIL expected quote conflict'; return 1; fi
  if [[ "$expected" == stale ]]; then
   grep -q '40001: Stale module price revision' "$tmp/$phase-second" || { cat "$tmp/$phase-second"; return 1; }
  else
   grep -q '23505: Module quote idempotency conflict' "$tmp/$phase-second" || { cat "$tmp/$phase-second"; return 1; }
  fi
 else
  wait "$second" || { cat "$tmp/$phase-second"; return 1; }
  l=$(grep -Ex '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$tmp/$phase-first")
  r=$(grep -Ex '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$tmp/$phase-second")
  [[ -n "$l" && "$l" == "$r" ]]
 fi
 echo "PASS quote actual blocked race $phase"
}
race replay "$(call "$a" race-replay 100 0)" "$(call "$a" race-replay 100 0)" replay
race conflict "$(call "$a" race-conflict 110 1)" "$(call "$a" race-conflict 111 1)" conflict
race revision "$(call "$a" race-revision-a 120 2)" "$(call "$a" race-revision-b 130 2)" stale
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_paid_menu_admin;
$(call "$a" race-revision-b 130 3)
SQL
revoke_race() {
 local phase="$1" key="$2" amount="$3" expected="$4" first second count_before
 count_before=$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes")
 psql_ci >"$tmp/$phase-first" 2>&1 <<SQL &
SET application_name='quote_${phase}_first';
BEGIN;
SET LOCAL statement_timeout='45s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-module-quote-term','$a'::uuid,'$mid'::uuid,'$d'::date,'$e'::date)::text,0));
UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_paid_menu_admin';
SELECT pg_sleep(10);
COMMIT;
SQL
 first=$!
 wait_held "quote_${phase}_first"
 psql_ci >"$tmp/$phase-second" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='quote_${phase}_second';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SET statement_timeout='45s';
$(call "$a" "$key" "$amount" "$expected")
SQL
 second=$!
 wait_blocked "quote_${phase}_first" "quote_${phase}_second"
 wait "$first" || { cat "$tmp/$phase-first"; return 1; }
 if wait "$second"; then cat "$tmp/$phase-second"; echo 'FAIL revoked caller admitted'; return 1; fi
 grep -q '42501: Active platform billing administrator required' "$tmp/$phase-second" || { cat "$tmp/$phase-second"; return 1; }
 [[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes")" == "$count_before" ]]
 psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_paid_menu_admin'"
 echo "PASS quote post-lock revocation $phase"
}
revoke_race revoke_new race-revoked-new 140 4
revoke_race revoke_replay race-replay 100 0
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_paid_menu_admin;
$(call "$a" race-revoked-new 140 4)
$(call "$b" race-replay 200 0)
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes WHERE tenant_id='$a'")" == 5 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes WHERE tenant_id='$b' AND request_key='race-replay' AND amount=200")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes WHERE quoted_by<>'b1000000-0000-0000-0000-000000000001'")" == 0 ]]
[[ "$(psql_ci -c "SET SESSION AUTHORIZATION upc_paid_menu_admin; SELECT amount=140 FROM platform.list_module_price_quotes('$a','$d','$e') WHERE module_key='commerce'")" == t ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.audit_events WHERE entity_type='platform.tenant_module_price_quotes'")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes q WHERE (SELECT count(*) FROM ops.audit_events a WHERE a.tenant_id=q.tenant_id AND a.entity_id=q.quote_id AND a.actor_user_id=q.quoted_by AND a.event_type='module-price-version-appended' AND a.entity_type='platform.tenant_module_price_quotes')<>1")" == 0 ]]
[[ "$(snapshot)" == "$before" ]]
echo 'PASS quote retry after restored authority, independent tenant and exact prior platform billing/tenant finance/sales unchanged'
