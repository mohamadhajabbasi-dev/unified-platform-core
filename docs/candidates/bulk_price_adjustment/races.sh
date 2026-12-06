#!/usr/bin/env bash
# Actual competing sessions on disposable PostgreSQL; reuse exact committed acceptance seed.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamp with time zone)') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_key='bulk-pair-b')")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk '/^CREATE TEMP TABLE bulk_prior AS/{exit} {print}' docs/candidates/bulk_price_adjustment/acceptance.sql >"$tmp/fixture.sql"
printf '\nCOMMIT;\n' >>"$tmp/fixture.sql"
p <"$tmp/fixture.sql"
t=e1390000-0000-4000-8000-000000000002
a=e1390000-0000-4000-8000-000000000001
role=$(p -c "SELECT role_id FROM iam.roles WHERE tenant_id='$t' AND role_key='bulk-pair-writer'")
[[ "$role" =~ ^[0-9a-f-]{36}$ ]]
ids=$(p -c "SELECT array_agg(price_id ORDER BY price_id) FROM catalog.price_entries WHERE tenant_id='$t'")
at1=$(p -c "SELECT (date_trunc('second',clock_timestamp())+interval '1 day')::text")
at2=$(p -c "SELECT (date_trunc('second',clock_timestamp())+interval '2 days')::text")
at3=$(p -c "SELECT (date_trunc('second',clock_timestamp())+interval '3 days')::text")
rows() { p -c "SELECT to_jsonb(e) FROM catalog.price_entries e WHERE tenant_id='$1' ORDER BY price_id"; }
events() { p -c "SELECT count(*) FROM ops.outbox_events WHERE tenant_id='$t' AND event_kind='catalog.price_entry.changed'"; }
rows "$a" >"$tmp/a-prior"
rows "$t" >"$tmp/b-prior"
n=$(events)
wait_holder() {
 for i in {1..100}; do
  [[ "$(p -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='bulk_holder' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
  sleep .1
 done
 echo 'FAIL bulk holder not observed'; return 1
}
wait_blocked() {
 for i in {1..100}; do
  [[ "$(p -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='bulk_waiter' AND h.application_name='bulk_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]] && return 0
  sleep .1
 done
 echo 'FAIL bulk waiter not blocked'; return 1
}
race() {
 local first_sql="$1" second_sql="$2" expected="$3" ending="$4" first second
 p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='bulk_holder';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN; SET LOCAL statement_timeout='40s';
$first_sql
SELECT pg_sleep(5);
$ending;
SQL
 first=$!; wait_holder
 p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='bulk_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
SET statement_timeout='40s';
$second_sql
SQL
 second=$!; wait_blocked
 wait "$first" || { cat "$tmp/holder"; return 1; }
 if [[ "$expected" == success ]]; then
  wait "$second" || { cat "$tmp/waiter"; return 1; }
 else
  if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL concurrent admission'; return 1; fi
  grep -q "$expected:" "$tmp/waiter"
 fi
}
call1="SELECT catalog.adjust_price_batch('$ids'::uuid[],'percent',10,'IRR',10000,'$at1'::timestamptz);"
race "$call1" "$call1" success COMMIT
# Both sessions return the same mapping. Holder also emits a blank pg_sleep row.
grep '^{' "$tmp/holder" >"$tmp/holder-json"
grep '^{' "$tmp/waiter" >"$tmp/waiter-json"
cmp "$tmp/holder-json" "$tmp/waiter-json"
[[ "$(events)" == "$((n+10))" ]]
[[ "$(p -c "SELECT count(*) FROM catalog.price_entries WHERE tenant_id='$t'")" == 10 ]]
echo 'PASS actual simultaneous batch desired-state replay, identical IDs and one set of outbox changes'
ids2=$(p -c "SELECT array_agg(price_id ORDER BY price_id) FROM catalog.price_entries WHERE tenant_id='$t' AND lower(valid_during)='$at1'::timestamptz")
call2="SELECT catalog.adjust_price_batch('$ids2'::uuid[],'fixed',10000,'IRR',10000,'$at2'::timestamptz);"
conflict="SELECT catalog.adjust_price_batch('$ids2'::uuid[],'fixed',20000,'IRR',10000,'$at2'::timestamptz);"
race "$call2" "$conflict" 22023 COMMIT
[[ "$(events)" == "$((n+20))" ]]
[[ "$(p -c "SELECT count(*) FROM catalog.price_entries WHERE tenant_id='$t' AND lower(valid_during)='$at2'::timestamptz")" == 5 ]]
echo 'PASS actual conflicting batch, one committed temporal successor per price'
ids3=$(p -c "SELECT array_agg(price_id ORDER BY price_id) FROM catalog.price_entries WHERE tenant_id='$t' AND lower(valid_during)='$at2'::timestamptz")
call3="SELECT catalog.adjust_price_batch('$ids3'::uuid[],'fixed',-10000,'IRR',10000,'$at3'::timestamptz);"
race "$call3" "$call3" success ROLLBACK
[[ "$(events)" == "$((n+30))" ]]
[[ "$(p -c "SELECT count(*) FROM catalog.price_entries WHERE tenant_id='$t'")" == 20 ]]
echo 'PASS actual rollback then competing retry, only committed effects'
at4=$(p -c "SELECT (date_trunc('second',clock_timestamp())+interval '4 days')::text")
ids4=$(p -c "SELECT array_agg(price_id ORDER BY price_id) FROM catalog.price_entries WHERE tenant_id='$t' AND lower(valid_during)='$at3'::timestamptz")
call4="SELECT catalog.adjust_price_batch('$ids4'::uuid[],'fixed',10000,'IRR',10000,'$at4'::timestamptz);"
rows "$t" >"$tmp/b-before-revoke"
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='bulk_holder';
BEGIN; SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-pricing','$t'::uuid)::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='catalog.price.write';
SELECT pg_sleep(5);
COMMIT;
SQL
first=$!; wait_holder
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='bulk_waiter';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
SET statement_timeout='40s';
$call4
SQL
second=$!; wait_blocked
wait "$first" || { cat "$tmp/holder"; exit 1; }
if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL post-lock revoked pricing admission'; exit 1; fi
grep -q '42501:' "$tmp/waiter"
rows "$t" >"$tmp/b-after-revoke"
cmp "$tmp/b-before-revoke" "$tmp/b-after-revoke"
[[ "$(events)" == "$((n+30))" ]]
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','catalog.price.write')"
p <<SQL
SET SESSION AUTHORIZATION upc_bulk_pair_b;
$call4
RESET SESSION AUTHORIZATION;
SQL
[[ "$(events)" == "$((n+40))" ]]
rows "$a" >"$tmp/a-after"
cmp "$tmp/a-prior" "$tmp/a-after"
# Original amounts and original start boundaries remain unchanged across all committed changes.
[[ "$(p -c "SELECT array_agg(amount ORDER BY price_id)=ARRAY[1000000,900000,850000,800000,1200000]::numeric[] AND bool_and(lower(valid_during)='2020-01-01'::timestamptz) FROM catalog.price_entries WHERE tenant_id='$t' AND price_id=ANY('$ids'::uuid[])")" == t ]]
echo 'PASS actual committed permission revoke after pricing lock, authorized retry, preserved historical amounts and independent tenant'
