#!/usr/bin/env bash
# Run after committed independent 0130 in the disposable module-security-integration CI job.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('iam.current_member_permissions()') IS NOT NULL AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND NOT EXISTS(SELECT 1 FROM pg_policies WHERE policyname IN ('candidate_metadata_paid','candidate_metadata_expanded_paid','candidate_shared_metadata_insert_paid')) AND NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_id IN ('b0000000-0000-0000-0000-000000000003','b0000000-0000-0000-0000-000000000004'))")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(git hash-object db/migrations/0131_metadata_entitlement.sql)" == 90c0e0166c6427404eb93e923cbe2a043137b278 ]]
[[ "$(git hash-object db/tests/fixtures/metadata_entitlement/prior.sql)" == 789ee07f0977ab253f358c71c4fca4db79606820 ]]
[[ "$(git hash-object db/tests/fixtures/metadata_entitlement/current.sql)" == a5d96b3ff44b5192a5a010cb99231a3e354d6fd8 ]]
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 psql_ci -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
psql_ci < db/tests/fixtures/metadata_entitlement/prior.sql
snapshot > "$tmp/prior"
relations > "$tmp/relations-prior"
psql_ci < db/migrations/0131_metadata_entitlement.sql
snapshot > "$tmp/applied"
relations > "$tmp/relations-applied"
cmp "$tmp/prior" "$tmp/applied"
cmp "$tmp/relations-prior" "$tmp/relations-applied"
psql_ci < db/tests/0131_metadata_entitlement.sql
psql_ci < db/tests/fixtures/metadata_entitlement/current.sql
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
echo "PASS 0131 one atomic populated migration, all existing rows and relation inventory preserved, 13-writer acceptance rolled back"
# Committed synthetic renewal for post-lock races. Existing paid historical facts retained.
psql_ci <<'SQL'
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $renew$ DECLARE t uuid:='b0000000-0000-0000-0000-000000000004'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'integration-race-renew-d',d,d+30,'Synthetic integration race',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog'); PERFORM platform.specify_purchased_module(t,s,'crm');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','integration-race-renew-d-paid',1000,'IRR',clock_timestamp());
END $renew$;
RESET SESSION AUTHORIZATION;
SQL
tenant=b0000000-0000-0000-0000-000000000004
role=b4000000-0000-0000-0000-000000000032
wait_lock() { for i in {1..100}; do
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='$1' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
 sleep 0.1; done; echo "FAIL holder not observed"; return 1; }
wait_blocked() { for i in {1..100}; do
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='$1' AND h.application_name='$2' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]] && return 0
 sleep 0.1; done; echo "FAIL blocked waiter not observed"; return 1; }
race() {
 local kind="$1" key perm lock_sql call_sql first second
 case "$kind" in
  queue_new) key=integration-race-queue; perm=crm.queues.write; call_sql="SELECT crm.register_service_queue('$key','Race queue');";;
  queue_replay) key=shared-history; perm=crm.queues.write; call_sql="SELECT crm.register_service_queue('$key','Historical queue');";;
  price_init) perm=catalog.price.write; call_sql="SELECT catalog.initialize_standard_prices('IRR');";;
  *) return 1;; esac
 if [[ "$kind" == price_init ]]; then
  lock_sql="SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-pricing','$tenant'::uuid)::text,0));"
 else
  lock_sql="SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('crm-service-queue','$tenant'::uuid,'$key'::text)::text,0));"
 fi
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='$perm'")" == 1 ]]
 snapshot > "$tmp/race-before"
 psql_ci >"$tmp/holder" 2>&1 <<SQL &
SET application_name='metadata_holder';
BEGIN; SET LOCAL statement_timeout='40s';
$lock_sql
DELETE FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='$perm';
SELECT pg_sleep(8); COMMIT;
SQL
 first=$!; wait_lock metadata_holder
 psql_ci >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='metadata_waiter';
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
BEGIN; SET LOCAL statement_timeout='40s';
$call_sql
ROLLBACK;
SQL
 second=$!; wait_blocked metadata_waiter metadata_holder
 wait "$first" || { cat "$tmp/holder"; return 1; }
 if wait "$second"; then cat "$tmp/waiter"; echo "FAIL revoked operation admitted: $kind"; return 1; fi
 grep -q "42501:" "$tmp/waiter" || { cat "$tmp/waiter"; return 1; }
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='$perm'")" == 0 ]]
 psql_ci -c "INSERT INTO iam.role_grants VALUES('$tenant','$role','$perm')"
 snapshot > "$tmp/race-after"; cmp "$tmp/race-before" "$tmp/race-after"
 # Positive retry with restored permission under the same paid tenant. All effects rolled back.
 psql_ci <<SQL
BEGIN; SET SESSION AUTHORIZATION upc_metadata_expansion_d;
$call_sql
RESET SESSION AUTHORIZATION;
ROLLBACK;
SQL
 snapshot > "$tmp/retry-after"; cmp "$tmp/race-before" "$tmp/retry-after"
 echo "PASS 0131 actual post-lock committed permission revocation and restored retry: $kind"
}
for kind in queue_new queue_replay price_init; do race "$kind"; done
relations > "$tmp/relations-after"; cmp "$tmp/relations-prior" "$tmp/relations-after"
echo "PASS 0131 actual shared-writer lock races, no new data or duplicate relation from denied/retry operations"
