#!/usr/bin/env bash
# Strict acceptance: ordinary mapped runtime waits on the existing pricing lock.
# No production credentials, no permanent fixture; all attempted writes roll back.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_key='bulk-pair-b') AND (SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_price_paid_insert','direct_price_paid_update'))=5")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk '/^CREATE TEMP TABLE bulk_prior AS/{exit} {print}' db/tests/0136_temporal_bulk_pricing.sql >"$tmp/fixture.sql"
printf '\nCOMMIT;\n' >>"$tmp/fixture.sql"
p <"$tmp/fixture.sql"
t=e1390000-0000-4000-8000-000000000002
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$t' AND role_key='bulk-pair-writer'")
[[ "$role" =~ ^[0-9a-f-]{36}$ ]]
facts() {
 p -c "SELECT kind,row FROM (SELECT 'list' kind,to_jsonb(x) row FROM catalog.price_lists x UNION ALL SELECT 'entry',to_jsonb(x) FROM catalog.price_entries x UNION ALL SELECT 'tier',to_jsonb(x) FROM catalog.price_quantity_tiers x UNION ALL SELECT 'outbox',to_jsonb(x) FROM ops.outbox_events x) q ORDER BY kind,row::text"
}
facts >"$tmp/prior"
wait_condition() {
 local sql="$1" i
 for i in {1..100}; do
  [[ "$(p -c "$sql")" == t ]] && return 0
  sleep .1
 done
 echo 'FAIL expected actual lock observation'; return 1
}
cmds=(
 "INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name) VALUES('$t','race-extra','IRR','Synthetic list') RETURNING 'ADMITTED'"
 "UPDATE catalog.price_lists SET name='Synthetic rename' WHERE tenant_id='$t' AND list_key='original' RETURNING 'ADMITTED'"
 "INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during) SELECT tenant_id,'e1410000-0000-4000-8000-000000000003',price_list_id,950000,tstzrange('2020-01-01',NULL,'[)') FROM catalog.price_lists WHERE tenant_id='$t' AND list_key='colleague' RETURNING 'ADMITTED'"
 "UPDATE catalog.price_entries SET valid_during=tstzrange(lower(valid_during),transaction_timestamp()+interval '1 day','[)') WHERE tenant_id='$t' AND price_id='e1420000-0000-4000-8000-000000000006' RETURNING 'ADMITTED'"
 "INSERT INTO catalog.price_quantity_tiers(tenant_id,price_id,quantity_range,tier_amount) VALUES('$t','e1420000-0000-4000-8000-000000000005',int8range(2,10,'[)'),700000) RETURNING 'ADMITTED'"
)
names=(list_insert list_update entry_insert period_update tier_insert)
mode="${1:-strict}"
[[ "$mode" == diagnostic || "$mode" == strict ]]
admitted=0
for i in "${!cmds[@]}"; do
 cmd="${cmds[$i]}"
 echo "DIRECT_RACE_CASE index=$i operation=${names[$i]}"
 p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='price_gate_holder';
BEGIN;
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-pricing','$t'::uuid)::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.price.write';
SELECT pg_sleep(5);
COMMIT;
SQL
 holder=$!
 wait_condition "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='price_gate_holder' AND l.locktype='advisory' AND l.granted)"
 p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='price_gate_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN; SET LOCAL statement_timeout='40s';
$cmd;
ROLLBACK;
SQL
 waiter=$!
 wait_condition "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='price_gate_waiter' AND h.application_name='price_gate_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted))"
 wait "$holder" || { cat "$tmp/holder"; exit 1; }
 if wait "$waiter"; then
  if grep -qx ADMITTED "$tmp/waiter"; then
   admitted=$((admitted+1))
   echo "DIRECT_RACE ${names[$i]} ADMITTED_AFTER_REVOKE (rolled back)"
  else
   echo "DIRECT_RACE ${names[$i]} DENIED_ZERO_ROWS"
  fi
 else
  grep -q '42501:' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
  echo "DIRECT_RACE ${names[$i]} DENIED_42501"
 fi
 # Revoke really committed and restored grant permits the identical valid statement.
 [[ "$(p -c "SELECT NOT EXISTS(SELECT 1 FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.price.write')")" == t ]]
 p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','catalog.price.write')"
 p >"$tmp/retry" <<SQL
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
$cmd;
ROLLBACK;
SQL
 grep -qx ADMITTED "$tmp/retry" || { cat "$tmp/retry"; exit 1; }
 facts >"$tmp/after"
 cmp "$tmp/prior" "$tmp/after"
done
echo "DIRECT_RACE_SUMMARY mode=$mode admitted_after_committed_revoke=$admitted/5"
if [[ "$mode" == strict && "$admitted" != 0 ]]; then echo "FAIL post-lock permission gate"; exit 1; fi
echo 'PASS five actual lock waits, positive retries, and unchanged prices/tier/list/outbox facts'
