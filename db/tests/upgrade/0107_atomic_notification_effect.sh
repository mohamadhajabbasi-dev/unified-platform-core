#!/usr/bin/env bash
set -euo pipefail
: "$PG_CONTAINER"
psql_ci() { timeout 60s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
for migration in db/migrations/*.sql; do
 [[ "$migration" == db/migrations/0107_atomic_notification_effect.sql ]] && break
 psql_ci < "$migration"
done
psql_ci < db/tests/0106_outbox_worker_recovery.sql
psql_ci <<'SQL'
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1070000-0000-0000-0000-000000000003','effect-race-a','Synthetic A'),
 ('a1070000-0000-0000-0000-000000000004','effect-race-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1070000-0000-0000-0000-000000000103','test','effect-race-a'),
 ('b1070000-0000-0000-0000-000000000104','test','effect-race-b'),
 ('b1070000-0000-0000-0000-000000000105','test','effect-race-extra');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1070000-0000-0000-0000-000000000003','b1070000-0000-0000-0000-000000000103'),
 ('a1070000-0000-0000-0000-000000000003','b1070000-0000-0000-0000-000000000105'),
 ('a1070000-0000-0000-0000-000000000004','b1070000-0000-0000-0000-000000000104');
INSERT INTO ops.outbox_events(tenant_id,event_id,event_kind) VALUES
 ('a1070000-0000-0000-0000-000000000003','d1070000-0000-0000-0000-000000000003','catalog.brand.changed'),
 ('a1070000-0000-0000-0000-000000000003','d1070000-0000-0000-0000-000000000004','catalog.brand.changed'),
 ('a1070000-0000-0000-0000-000000000004','d1070000-0000-0000-0000-000000000003','catalog.brand.changed');
INSERT INTO ops.outbox_consumers(tenant_id,consumer_id,consumer_key) VALUES
 ('a1070000-0000-0000-0000-000000000003','c1070000-0000-0000-0000-000000000003','synthetic-notification-intent'),
 ('a1070000-0000-0000-0000-000000000004','c1070000-0000-0000-0000-000000000003','synthetic-notification-intent');
INSERT INTO ops.notifications(tenant_id,event_id,user_id) VALUES
 ('a1070000-0000-0000-0000-000000000003','d1070000-0000-0000-0000-000000000004','b1070000-0000-0000-0000-000000000103');
SELECT ops.claim_synthetic_outbox_event('a1070000-0000-0000-0000-000000000003','c1070000-0000-0000-0000-000000000003','d1070000-0000-0000-0000-000000000003',300);
SQL
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('ops','iam','catalog','inventory','procurement','finance','sales') AND p.prokind='f'
 AND NOT(n.nspname='ops' AND p.proname='complete_synthetic_notification_claim')
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('ops','iam','catalog','inventory','procurement','finance','sales') AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
psql_ci < db/migrations/0107_atomic_notification_effect.sql
psql_ci < db/tests/0107_atomic_notification_effect.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed pre-0107 upgrade: all prior rows including intent and claim, function definitions, ACL/RLS unchanged'
a='a1070000-0000-0000-0000-000000000003'; b='a1070000-0000-0000-0000-000000000004'
c='c1070000-0000-0000-0000-000000000003'; u='b1070000-0000-0000-0000-000000000103'
ub='b1070000-0000-0000-0000-000000000104'; ux='b1070000-0000-0000-0000-000000000105'
e='d1070000-0000-0000-0000-000000000003'; e2='d1070000-0000-0000-0000-000000000004'
where="tenant_id='$a' AND consumer_id='$c' AND event_id='$e'"
events() { psql_ci -c "SELECT to_jsonb(x) FROM ops.outbox_events x ORDER BY tenant_id,event_id"; }
events > "$tmp/events_before"
token=$(psql_ci -c "SELECT lease_token FROM ops.outbox_claims WHERE $where")
[[ "$token" =~ ^[0-9a-f-]{36}$ ]]
call="SELECT ops.complete_synthetic_notification_claim('$a','$c','$e','$token','$u')"
psql_ci > "$tmp/crash" 2>&1 <<SQL &
SET application_name='upc_effect_crash';
BEGIN;
SET LOCAL statement_timeout='45s';
$call;
SELECT pg_sleep(30);
COMMIT;
SQL
victim=$!
pid=''
for i in {1..80}; do
 pid=$(psql_ci -c "SELECT pid FROM pg_stat_activity WHERE application_name='upc_effect_crash' AND wait_event='PgSleep' AND datname=current_database()")
 [[ "$pid" =~ ^[0-9]+$ ]] && break
 sleep 0.1
done
[[ "$pid" =~ ^[0-9]+$ ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.notifications WHERE tenant_id='$a' AND event_id='$e'")" == 0 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_consumer_receipts WHERE $where")" == 0 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_claims WHERE $where AND lease_token='$token'")" == 1 ]]
[[ "$(psql_ci -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE pid=$pid AND application_name='upc_effect_crash' AND datname=current_database()")" == t ]]
if wait "$victim"; then echo 'FAIL crash transaction committed'; exit 1; fi
[[ "$(psql_ci -c "SELECT count(*) FROM ops.notifications WHERE tenant_id='$a' AND event_id='$e'")" == 0 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_consumer_receipts WHERE $where")" == 0 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_claims WHERE $where AND lease_token='$token' AND attempt_count=1")" == 1 ]]
echo 'PASS backend terminated before COMMIT: intent and receipt absent, original claim preserved'
psql_ci > "$tmp/first" 2>&1 <<SQL &
SET application_name='upc_effect_first';
BEGIN;
SET LOCAL statement_timeout='40s';
$call;
SELECT pg_sleep(12);
COMMIT;
SQL
first=$!
ready=0
for i in {1..80}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_effect_first' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
 sleep 0.1
done
[[ "$ready" == 1 ]]
psql_ci > "$tmp/second" 2>&1 <<SQL &
SET application_name='upc_effect_second';
SET statement_timeout='40s';
SELECT ops.complete_synthetic_notification_claim('$a','$c','$e','$token','$ux');
SQL
second=$!
blocked=0
for i in {1..60}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity a JOIN pg_stat_activity b ON b.pid=ANY(pg_blocking_pids(a.pid)) WHERE a.application_name='upc_effect_second' AND b.application_name='upc_effect_first'")" == 1 ]]; then blocked=1; break; fi
 sleep 0.1
done
[[ "$blocked" == 1 ]]
tb=$(psql_ci -c "SET statement_timeout='3s'; SELECT ops.claim_synthetic_outbox_event('$b','$c','$e',120)")
[[ "$tb" =~ ^[0-9a-f-]{36}$ ]]
[[ "$(psql_ci -c "SET statement_timeout='3s'; SELECT ops.complete_synthetic_notification_claim('$b','$c','$e','$tb','$ub')")" == t ]]
wait "$first"; wait "$second"
grep -qx t "$tmp/first"
grep -qx f "$tmp/second"
[[ "$(psql_ci -c "SELECT count(*) FROM ops.notifications WHERE tenant_id='$a' AND event_id='$e' AND user_id='$u'")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.notifications WHERE tenant_id='$a' AND event_id='$e'")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_consumer_receipts WHERE $where")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_claims WHERE $where")" == 0 ]]
[[ "$(psql_ci -c "$call")" == f ]]
[[ "$(psql_ci -c "SELECT ops.claim_synthetic_outbox_event('$a','$c','$e',120) IS NULL")" == t ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.notifications WHERE tenant_id='$b' AND event_id='$e' AND user_id='$ub'")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.outbox_consumer_receipts WHERE tenant_id='$b' AND consumer_id='$c' AND event_id='$e'")" == 1 ]]
events > "$tmp/events_after"
cmp "$tmp/events_before" "$tmp/events_after"
echo 'PASS competing atomic effects: observed real blocker, one committed intent and receipt, replay rejected, independent tenant and unchanged events'
