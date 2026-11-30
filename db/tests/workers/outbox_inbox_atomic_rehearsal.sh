#!/usr/bin/env bash
# Synthetic same-database composition only. No transport or operational worker.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
sql() { timeout 90s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(sql -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for m in db/migrations/*.sql; do sql < "$m"; done
a='a1850000-0000-0000-0000-000000000001'
b='a1850000-0000-0000-0000-000000000002'
p='b1850000-0000-0000-0000-000000000001'
c='c1850000-0000-0000-0000-000000000001'
conn='c1850000-0000-0000-0000-000000000002'
e='d1850000-0000-0000-0000-000000000001'
e2='d1850000-0000-0000-0000-000000000002'
e3='d1850000-0000-0000-0000-000000000003'
v='e1850000-0000-0000-0000-000000000001'
v2='e1850000-0000-0000-0000-000000000002'
ext='f1850000-0000-0000-0000-000000000001'
ext2='f1850000-0000-0000-0000-000000000002'
ext3='f1850000-0000-0000-0000-000000000003'
sql <<SQL
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES ('$a','compose-a','Synthetic A'),('$b','compose-b','Synthetic B');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES ('$a','$p','Synthetic A','physical'),('$b','$p','Synthetic B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES ('$a','$v','$p','compose-1','Synthetic'),('$a','$v2','$p','compose-2','Synthetic'),('$b','$v','$p','compose-1','Synthetic');
INSERT INTO ops.outbox_consumers(tenant_id,consumer_id,consumer_key) VALUES ('$a','$c','synthetic-compose'),('$b','$c','synthetic-compose');
INSERT INTO ops.integration_connections(tenant_id,connection_id,connection_key,adapter_key) VALUES ('$a','$conn','compose','synthetic-inbound-mapping'),('$b','$conn','compose','synthetic-inbound-mapping');
INSERT INTO ops.outbox_events(tenant_id,event_id,event_kind) VALUES ('$a','$e','catalog.brand.changed'),('$a','$e2','catalog.brand.changed'),('$a','$e3','catalog.brand.changed'),('$b','$e','catalog.brand.changed');
SQL
snapshot() {
 sql <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND (schemaname,tablename) NOT IN (('ops','outbox_claims'),('ops','outbox_consumer_receipts'),('ops','inbound_inbox'),('ops','external_variant_mappings')) ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
claim() { sql -c "SELECT ops.claim_synthetic_outbox_event('$1','$c','$2',300)"; }
# Every call below uses a real transaction in a fresh session. The source event
# equality is a fixture convention, not a provider identity/payload contract.
# Completing first locks the claim. A false result or rejected inbound effect
# must abort the whole transaction, not commit the receipt or remove the claim.
compose() {
 local scope="$1" event="$2" token="$3" external="$4" variant="$5" outcome="$6" name="$7"
 cat <<SQL
SET application_name='$name';
BEGIN;
SET LOCAL statement_timeout='55s';
DO \$compose\$
BEGIN
 IF ops.complete_synthetic_outbox_claim('$scope','$c','$event','$token') IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'fixture receipt not acquired' USING ERRCODE='P0002';
 END IF;
 IF ops.process_synthetic_inbound_variant('$scope','$conn','$event','$external','$variant') IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'fixture inbound identity not new' USING ERRCODE='P0003';
 END IF;
END \$compose\$;
\echo COMPOSED_BEFORE_COMMIT
SQL
 if [[ "$outcome" == INJECT ]]; then
  cat <<'SQL'
DO $injection$ BEGIN RAISE EXCEPTION 'fixture crash boundary' USING ERRCODE='P0001'; END $injection$;
SQL
 elif [[ "$outcome" == HOLD ]]; then
  printf 'SELECT pg_sleep(15);\nCOMMIT;\n'
 else
  printf '%s;\n' "$outcome"
 fi
}
state() {
 local scope="$1" event="$2" external="$3"
 sql -c "SELECT (SELECT count(*) FROM ops.outbox_consumer_receipts WHERE tenant_id='$scope' AND consumer_id='$c' AND event_id='$event'),(SELECT count(*) FROM ops.inbound_inbox WHERE tenant_id='$scope' AND connection_id='$conn' AND source_event_id='$event'),(SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id='$scope' AND connection_id='$conn' AND external_variant_id='$external'),(SELECT count(*) FROM ops.outbox_claims WHERE tenant_id='$scope' AND consumer_id='$c' AND event_id='$event')"
}
must_fail() {
 local expected="$1"; shift
 if compose "$@" | sql -v VERBOSITY=verbose > "$tmp/failure" 2>&1; then echo 'FAIL composition accepted'; exit 1; fi
 grep -q "$expected" "$tmp/failure" || { cat "$tmp/failure"; exit 1; }
}
token=$(claim "$a" "$e")
tb=$(claim "$b" "$e")
[[ "$token" =~ ^[0-9a-f-]{36}$ && "$tb" =~ ^[0-9a-f-]{36}$ ]]
[[ "$token" != "$tb" ]]
claim_before=$(sql -c "SELECT to_jsonb(l) FROM ops.outbox_claims l WHERE tenant_id='$a' AND consumer_id='$c' AND event_id='$e'")
must_fail 'P0002:.*fixture receipt not acquired' "$a" "$e" "$tb" "$ext" "$v" COMMIT upc_compose_stale
[[ "$(state "$a" "$e" "$ext")" == '0|0|0|1' ]]
must_fail '23503:' "$a" "$e" "$token" "$ext" 'e1850000-0000-0000-0000-000000000099' COMMIT upc_compose_invalid
[[ "$(state "$a" "$e" "$ext")" == '0|0|0|1' ]]
must_fail 'P0001:.*fixture crash boundary' "$a" "$e" "$token" "$ext" "$v" INJECT upc_compose_fault
grep -q COMPOSED_BEFORE_COMMIT "$tmp/failure"
[[ "$(state "$a" "$e" "$ext")" == '0|0|0|1' ]]
[[ "$(sql -c "SELECT to_jsonb(l) FROM ops.outbox_claims l WHERE tenant_id='$a' AND consumer_id='$c' AND event_id='$e'")" == "$claim_before" ]]
echo 'PASS wrong fence, invalid target and injected post-effect failure preserve exact committed claim and no partial receipt/inbox/mapping'
compose "$a" "$e" "$token" "$ext" "$v" HOLD upc_compose_first | sql > "$tmp/first" 2>&1 &
first=$!
ready=0
for i in {1..100}; do
 if [[ "$(sql -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_compose_first' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
 sleep 0.1
done
[[ "$ready" == 1 ]]
[[ "$(state "$a" "$e" "$ext")" == '0|0|0|1' ]]
compose "$a" "$e" "$token" "$ext2" "$v2" COMMIT upc_compose_second | sql -v VERBOSITY=verbose > "$tmp/second" 2>&1 &
second=$!
blocked=0
for i in {1..100}; do
 if [[ "$(sql -c "SELECT count(*) FROM pg_stat_activity w WHERE w.application_name='upc_compose_second' AND EXISTS(SELECT 1 FROM pg_stat_activity h WHERE h.application_name='upc_compose_first' AND h.pid=ANY(pg_blocking_pids(w.pid)))")" == 1 ]]; then blocked=1; break; fi
 sleep 0.1
done
[[ "$blocked" == 1 ]]
compose "$b" "$e" "$tb" "$ext" "$v" COMMIT upc_compose_other | sql
[[ "$(state "$b" "$e" "$ext")" == '1|1|1|0' ]]
[[ "$(state "$a" "$e" "$ext")" == '0|0|0|1' ]]
wait "$first" || { cat "$tmp/first"; exit 1; }
if wait "$second"; then echo 'FAIL competing receipt accepted'; exit 1; fi
grep -q 'P0002:.*fixture receipt not acquired' "$tmp/second" || { cat "$tmp/second"; exit 1; }
[[ "$(state "$a" "$e" "$ext")" == '1|1|1|0' ]]
[[ "$(state "$a" "$e" "$ext2")" == '1|1|0|0' ]]
[[ "$(sql -c "SELECT ops.claim_synthetic_outbox_event('$a','$c','$e',300) IS NULL")" == t ]]
echo 'PASS actual competing blocker, invisible precommit effects, independent tenant commit, one receipt/inbox/mapping and replay fence'
# A previous identity-only record cannot prove the mapping effect happened.
# Do not silently acknowledge it; abort completion and preserve its claim.
[[ "$(sql -c "SELECT ops.record_synthetic_inbound_identity('$a','$conn','$e2')")" == t ]]
t2=$(claim "$a" "$e2")
[[ "$t2" =~ ^[0-9a-f-]{36}$ ]]
before2=$(sql -c "SELECT to_jsonb(l) FROM ops.outbox_claims l WHERE tenant_id='$a' AND consumer_id='$c' AND event_id='$e2'")
must_fail 'P0003:.*fixture inbound identity not new' "$a" "$e2" "$t2" "$ext2" "$v2" COMMIT upc_compose_duplicate
[[ "$(state "$a" "$e2" "$ext2")" == '0|1|0|1' ]]
[[ "$(sql -c "SELECT to_jsonb(l) FROM ops.outbox_claims l WHERE tenant_id='$a' AND consumer_id='$c' AND event_id='$e2'")" == "$before2" ]]
echo 'PASS prior identity alone is not effect proof; receipt and claim removal rolled back'
# Conflict on existing mapping is distinct from a replay of the same identity.
t3=$(claim "$a" "$e3")
[[ "$t3" =~ ^[0-9a-f-]{36}$ ]]
must_fail '23505:' "$a" "$e3" "$t3" "$ext" "$v2" COMMIT upc_compose_conflict
[[ "$(state "$a" "$e3" "$ext")" == '0|0|1|1' ]]
[[ "$(sql -c "SELECT ops.fail_synthetic_outbox_claim('$a','$c','$e3','$t3',2)")" == t ]]
[[ "$(sql -c "SELECT ops.claim_synthetic_outbox_event('$a','$c','$e3',300) IS NULL")" == t ]]
must_fail 'P0002:.*fixture receipt not acquired' "$a" "$e3" "$t3" "$ext3" "$v2" COMMIT upc_compose_cooldown
[[ "$(state "$a" "$e3" "$ext3")" == '0|0|0|1' ]]
sleep 2.2
new=$(claim "$a" "$e3")
[[ "$new" =~ ^[0-9a-f-]{36}$ && "$new" != "$t3" ]]
[[ "$(sql -c "SELECT attempt_count FROM ops.outbox_claims WHERE tenant_id='$a' AND consumer_id='$c' AND event_id='$e3'")" == 2 ]]
compose "$a" "$e3" "$new" "$ext3" "$v2" COMMIT upc_compose_retry | sql
[[ "$(state "$a" "$e3" "$ext3")" == '1|1|1|0' ]]
echo 'PASS mapping conflict rolls receipt and identity back; explicit cooldown, new fence and retry commit'
[[ "$(sql -c "SELECT count(*) FROM ops.outbox_consumer_receipts")" == 3 ]]
[[ "$(sql -c "SELECT count(*) FROM ops.inbound_inbox")" == 4 ]]
[[ "$(sql -c "SELECT count(*) FROM ops.external_variant_mappings")" == 3 ]]
[[ "$(sql -c "SELECT count(*) FROM ops.outbox_claims")" == 1 ]]
[[ "$(sql -c "SELECT variant_id FROM ops.external_variant_mappings WHERE tenant_id='$a' AND connection_id='$conn' AND external_variant_id='$ext'")" == "$v" ]]
[[ "$(sql -c "SELECT variant_id FROM ops.external_variant_mappings WHERE tenant_id='$a' AND connection_id='$conn' AND external_variant_id='$ext3'")" == "$v2" ]]
snapshot > "$tmp/after"
if ! cmp "$tmp/before" "$tmp/after"; then diff -u "$tmp/before" "$tmp/after" || true; exit 1; fi
echo 'PASS all other facts, canonical events, function definitions and ACL/RLS unchanged; no operational worker, external delivery or payload equivalence claim'
