#!/usr/bin/env bash
# Synthetic committed fixture from the existing candidate acceptance, CI only.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
t=e1390000-0000-4000-8000-000000000002
v=e1410000-0000-4000-8000-000000000002
v2=e1410000-0000-4000-8000-000000000003
req=e1460000-0000-4000-8000-000000000010
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND (SELECT count(*) FROM catalog.price_basis_batch_receipts)=1")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
wait_condition() {
 local sql="$1" n
 for n in {1..100}; do
  [[ "$(p -c "$sql")" == t ]] && return 0
  sleep .1
 done
 echo 'FAIL expected actual pricing lock observation'; return 1
}
holder_ready() {
 wait_condition "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='basis_race_holder' AND l.locktype='advisory' AND l.granted)"
}
waiter_blocked() {
 wait_condition "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='basis_race_waiter' AND h.application_name='basis_race_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted))"
}
facts() {
 p -c "SELECT k,row FROM (SELECT 'list' k,to_jsonb(x) row FROM catalog.price_lists x UNION ALL SELECT 'entry',to_jsonb(x) FROM catalog.price_entries x UNION ALL SELECT 'tier',to_jsonb(x) FROM catalog.price_quantity_tiers x UNION ALL SELECT 'outbox',to_jsonb(x) FROM ops.outbox_events x) q ORDER BY k,row::text"
}
base=$(p -c "SELECT p.price_id FROM catalog.price_entries p JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE p.tenant_id='$t' AND p.variant_id='$v' AND l.list_key='original' AND upper_inf(p.valid_during)")
base2=$(p -c "SELECT p.price_id FROM catalog.price_entries p JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE p.tenant_id='$t' AND p.variant_id='$v2' AND l.list_key='original' AND upper_inf(p.valid_during)")
at=$(p -c "SELECT lower(valid_during)+interval '1 day' FROM catalog.price_entries WHERE tenant_id='$t' AND price_id='$base'")
tiers=$(p -c "SELECT jsonb_object_agg(q.tier_id,CASE WHEN lower(q.quantity_range)=2 THEN 800000 ELSE 750000 END) FROM catalog.price_quantity_tiers q JOIN catalog.price_entries p USING(tenant_id,price_id) WHERE p.tenant_id='$t' AND p.variant_id='$v' AND upper_inf(p.valid_during)")
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$t' AND role_key='bulk-pair-writer'")
[[ "$base" =~ ^[0-9a-f-]{36}$ && "$base2" =~ ^[0-9a-f-]{36}$ && "$role" =~ ^[0-9a-f-]{36}$ && -n "$tiers" && -n "$at" ]]
batch="SELECT catalog.adjust_configured_price_batch('$req',ARRAY['$base'::uuid],'percent',10,'IRR',10000,'$at'::timestamptz,'$tiers'::jsonb)"
amounts="SELECT string_agg(l.list_key||':'||trim_scale(e.amount)::text,',' ORDER BY l.list_key) FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id='$t' AND e.variant_id='$v' AND e.valid_during @> '$at'::timestamptz"
expected='colleague:1090000,discounted:910000,original:1210000,wholesale:850000'
# A rule reactivation wins the lock; a previously legal direct writer waits,
# then observes the committed active rule and must fail closed.
p <<SQL
SET SESSION AUTHORIZATION upc_bulk_pair_b;
SELECT catalog.revise_price_basis_rule('$v2','discounted',1,false,'percent',-10,10000);
SQL
facts >"$tmp/before"
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='basis_race_holder';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SELECT catalog.revise_price_basis_rule('$v2','discounted',2,true,'percent',-10,10000);
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!
holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='basis_race_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SET LOCAL statement_timeout='40s';
UPDATE catalog.price_entries SET valid_during=valid_during WHERE price_id='$base2';
ROLLBACK;
SQL
waiter=$!
waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL direct writer admitted after reactivation'; exit 1; fi
grep -q '42501:.*Active price formula requires' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
facts >"$tmp/after"; cmp "$tmp/before" "$tmp/after"
echo 'PASS actual rule reactivation vs direct writer, committed rule observed after advisory wait, no price/outbox effects'
# A formula revision wins the lock; a new request must use the committed revision.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='basis_race_holder';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SELECT catalog.revise_price_basis_rule('$v','discounted',4,true,'percent',-25,10000);
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!
holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
SET application_name='basis_race_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SET LOCAL statement_timeout='40s';
$batch;
$amounts;
ROLLBACK;
SQL
waiter=$!
waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
wait "$waiter" || { cat "$tmp/waiter"; exit 1; }
grep -Fxq "$expected" "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT count(*) FROM catalog.price_basis_batch_receipts WHERE tenant_id='$t' AND request_id='$req'")" == 0 ]]
facts >"$tmp/after"; cmp "$tmp/before" "$tmp/after"
echo 'PASS actual revision vs configured price batch, committed revision used, rollback preserved price/outbox and receipt facts'
# A committed permission revoke while the configured writer waits must deny
# both new requests and historical receipt access. Restore permission afterwards.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='basis_race_holder';
BEGIN;
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-pricing','$t'::uuid)::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.price.write';
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!
holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='basis_race_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SET LOCAL statement_timeout='40s';
$batch;
ROLLBACK;
SQL
waiter=$!
waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL configured writer admitted after revoke'; exit 1; fi
grep -q '42501:.*Price rule access denied after lock' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT NOT EXISTS(SELECT 1 FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.price.write')")" == t ]]
[[ "$(p -c "SELECT count(*) FROM catalog.price_basis_batch_receipts WHERE tenant_id='$t' AND request_id='$req'")" == 0 ]]
facts >"$tmp/after"; cmp "$tmp/before" "$tmp/after"
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','catalog.price.write')"
echo 'PASS actual committed permission revoke vs configured writer, denied after lock with unchanged price/outbox/receipt facts'
# Identical concurrent commands: first holder commits prices and receipt,
# second connection must return exactly the same IDs without a second mutation.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='basis_race_holder';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
$batch;
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!
holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
SET application_name='basis_race_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SET LOCAL statement_timeout='40s';
$batch;
COMMIT;
SQL
waiter=$!
waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
wait "$waiter" || { cat "$tmp/waiter"; exit 1; }
grep '^\{' "$tmp/holder" >"$tmp/result1"
grep '^\{' "$tmp/waiter" >"$tmp/result2"
cmp "$tmp/result1" "$tmp/result2"
[[ "$(p -c "SELECT count(*) FROM catalog.price_basis_batch_receipts WHERE tenant_id='$t' AND request_id='$req'")" == 1 ]]
[[ "$(p -c "$amounts")" == "$expected" ]]
[[ "$(p -c "SELECT count(*) FROM catalog.price_entries e WHERE e.tenant_id='$t' AND e.variant_id='$v' AND lower(e.valid_during)='$at'::timestamptz")" == 4 ]]
[[ "$(p -c "SELECT count(*) FROM catalog.price_entries e WHERE e.tenant_id='$t' AND e.variant_id='$v' AND upper(e.valid_during)='$at'::timestamptz")" == 4 ]]
facts >"$tmp/committed"
p >"$tmp/replay" <<SQL
SET SESSION AUTHORIZATION upc_bulk_pair_b;
$batch;
SQL
grep '^\{' "$tmp/replay" >"$tmp/result3"; cmp "$tmp/result1" "$tmp/result3"
facts >"$tmp/after"; cmp "$tmp/committed" "$tmp/after"
echo 'PASS actual concurrent duplicate requests, one committed receipt, identical successor IDs, historical periods and repeat outbox unchanged'
echo 'PASS four actual independent-connection price formula races'
