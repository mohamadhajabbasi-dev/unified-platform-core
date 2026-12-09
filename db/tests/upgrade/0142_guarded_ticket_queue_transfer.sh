#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
t=a0640000-0000-0000-0000-000000000001
tb=a0640000-0000-0000-0000-000000000002
ticket=e0640000-0000-0000-0000-000000000001
ticketb=e0640000-0000-0000-0000-000000000002
role=c0640000-0000-0000-0000-000000000001
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('crm.set_ticket_queue(uuid,uuid,uuid)') IS NULL")" == t ]]
python3 - "$tmp/seed.sql" <<'PY'
from pathlib import Path
import sys
s=Path("db/tests/0142_guarded_ticket_queue_transfer.sql").read_text()
marker="-- END COMMITTED SEED"
assert s.count(marker)==1
Path(sys.argv[1]).write_text(s.split(marker)[0]+"\nCOMMIT;\n")
PY
p <"$tmp/seed.sql"
# An actually assigned historical ticket, distinct from the race target.
history=e0640000-0000-0000-0000-000000000003
hist_queue=$(p -c "SELECT queue_id FROM crm.service_queues WHERE tenant_id='$t' AND queue_key='main'")
p -c "INSERT INTO crm.support_tickets(tenant_id,ticket_id,ticket_key,customer_id,subject) VALUES('$t','$history','A-HISTORY','d0640000-0000-0000-0000-000000000003','Historical assigned ticket')"
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$history','$hist_queue')"
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SQL
}
# Upgrade-only projection: ignore precisely the two additive columns; all prior facts
# retain byte-identical JSON. Full snapshots for every later race are unchanged.
snapshot_upgrade() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(%s ORDER BY (%s)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,expr,expr,schemaname,tablename)
 FROM (SELECT schemaname,tablename,CASE WHEN schemaname='crm' AND tablename='support_tickets' THEN 'to_jsonb(t)-''queue_revision''-''queue_fenced''' ELSE 'to_jsonb(t)' END expr
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%') q ORDER BY schemaname,tablename
\gexec
SQL
}
metadata() {
 p -c "SELECT n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
 p -c "SELECT * FROM pg_policies ORDER BY schemaname,tablename,policyname"
 p -c "SELECT * FROM pg_roles ORDER BY rolname"
 p -c "SELECT to_jsonb(p)-'prosrc' FROM pg_proc p WHERE oid='crm.set_ticket_queue(uuid,uuid)'::regprocedure"
}
# Reproduce the baseline bypass before hardening, with no lasting facts.
p <<'SQL'
BEGIN;
UPDATE platform.subscriptions SET service_dates=daterange((statement_timestamp() AT TIME ZONE 'UTC')::date-30,(statement_timestamp() AT TIME ZONE 'UTC')::date,'[)') WHERE tenant_id='a0640000-0000-0000-0000-000000000001' AND request_key='queue-paid-0142';
SET SESSION AUTHORIZATION upc_queue_a;
DO $probe$ DECLARE q uuid; ticket uuid:='e0640000-0000-0000-0000-000000000001'; result uuid; BEGIN
 IF platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL invalid expired baseline'; END IF;
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='main';
 result:=crm.set_ticket_queue(ticket,q);
 IF result IS DISTINCT FROM ticket OR NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_id=q) THEN RAISE EXCEPTION 'FAIL expected baseline legacy bypass not reproduced'; END IF;
END $probe$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
SQL
echo 'PASS reproduced pre-0142 expired legacy transfer in rolled-back fixture'
snapshot_upgrade >"$tmp/before"
metadata >"$tmp/meta-before"
p < db/migrations/0142_guarded_ticket_queue_transfer.sql
snapshot_upgrade >"$tmp/after"
metadata >"$tmp/meta-after"
cmp "$tmp/before" "$tmp/after"
cmp "$tmp/meta-before" "$tmp/meta-after"
[[ "$(p -c "SELECT count(*)=3 AND bool_and(queue_revision=0 AND NOT queue_fenced) FROM crm.support_tickets WHERE tenant_id IN ('$t','$tb')")" == t ]]
[[ "$(p -c "SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$history'")" == "$hist_queue" ]]
[[ "$(p -c "SELECT (length(prosrc)-length(replace(prosrc,'platform.has_paid_entitlement','')))/length('platform.has_paid_entitlement')=2 FROM pg_proc WHERE oid='crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint)'::regprocedure")" == t ]]
[[ "$(p -c "SELECT NOT has_function_privilege('upc_runtime','crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint)','EXECUTE') AND NOT has_column_privilege('upc_runtime','crm.support_tickets','queue_revision','UPDATE') AND NOT has_column_privilege('upc_runtime','crm.support_tickets','queue_fenced','UPDATE')")" == t ]]
echo 'PASS populated upgrade preserves all prior facts and historical assignment, existing relation ACL/RLS, policies, roles, legacy API identity/ACL; two additive fields start unfenced at revision zero'
q=$(p -c "SELECT queue_id FROM crm.service_queues WHERE tenant_id='$t' AND queue_key='main'")
q2=$(p -c "SELECT queue_id FROM crm.service_queues WHERE tenant_id='$t' AND queue_key='second'")
q3=$(p -c "SELECT queue_id FROM crm.service_queues WHERE tenant_id='$t' AND queue_key='third'")
qb=$(p -c "SELECT queue_id FROM crm.service_queues WHERE tenant_id='$tb' AND queue_key='main'")
for id in "$q" "$q2" "$q3" "$qb"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket',NULL,'$q')"
wait_condition() {
 local sql="$1" n
 for n in {1..100}; do
  [[ "$(p -c "$sql")" == t ]] && return 0
  sleep .1
 done
 echo 'FAIL expected actual ticket row lock'; return 1
}
holder_ready() { wait_condition "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='queue_holder' AND wait_event='PgSleep')"; }
waiter_blocked() { wait_condition "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='queue_waiter' AND h.application_name='queue_holder' AND w.wait_event_type='Lock')"; }
# Existing compatibility writer wins; new guarded caller must see committed state.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='queue_holder';
SET SESSION AUTHORIZATION upc_queue_a;
BEGIN;
SELECT crm.set_ticket_queue('$ticket','$q2');
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='queue_waiter';
SET SESSION AUTHORIZATION upc_queue_a;
SET statement_timeout='40s';
SELECT crm.set_ticket_queue('$ticket','$q','$q3');
SQL
waiter=$!; waiter_blocked
# Independent B can advance while A is actually blocked.
p -c "SET SESSION AUTHORIZATION upc_queue_b; SELECT crm.set_ticket_queue('$ticketb',NULL,'$qb')"
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL stale queued transfer admitted'; exit 1; fi
grep -q '40001:.*Ticket queue changed' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")" == "$q2" ]]
[[ "$(p -c "SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$tb' AND ticket_id='$ticketb'")" == "$qb" ]]
[[ "$(p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$t' AND entity_type='crm.support_tickets' AND entity_id='$ticket' AND event_type='update'")" == 2 ]]
echo 'PASS real row wait observes legacy winner; stale transfer rejected with no extra audit; independent tenant completes'
# Guarded transfer after committed revocation during wait.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='queue_holder';
BEGIN;
SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket' FOR UPDATE;
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='queue_waiter';
SET SESSION AUTHORIZATION upc_queue_a;
SET statement_timeout='40s';
SELECT crm.set_ticket_queue('$ticket','$q2','$q3');
SQL
waiter=$!; waiter_blocked
p -c "DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='crm.queues.write'"
snapshot >"$tmp/revoked-before"
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL revoked transfer admitted'; exit 1; fi
grep -q '42501:.*Guarded queue transfer denied after lock' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
snapshot >"$tmp/revoked-after"
cmp "$tmp/revoked-before" "$tmp/revoked-after"
echo 'PASS actual wait with committed queue permission revocation denies transition and leaves all facts unchanged'
p -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','crm.queues.write')"
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket','$q2','$q3')"
snapshot >"$tmp/noop-before"
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket','$q3','$q3')"
snapshot >"$tmp/noop-after"
cmp "$tmp/noop-before" "$tmp/noop-after"
echo 'PASS refreshed committed transfer succeeds after restoration of permission; same-state request changes no facts'

# Both signatures must deny committed authorization changes during actual row waits.
deny_wait() {
 local call="$1" revoke="$2" restore="$3" holder waiter
 p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='queue_holder';
BEGIN;
SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket' FOR UPDATE;
SELECT pg_sleep(5);
COMMIT;
SQL
 holder=$!; holder_ready
 p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='queue_waiter';
SET SESSION AUTHORIZATION upc_queue_a;
SET statement_timeout='40s';
SELECT $call;
SQL
 waiter=$!; waiter_blocked
 p -c "$revoke"
 snapshot >"$tmp/denied-before"
 wait "$holder" || { cat "$tmp/holder"; return 1; }
 if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL revoked writer admitted'; return 1; fi
 grep -q '42501:' "$tmp/waiter" || { cat "$tmp/waiter"; return 1; }
 snapshot >"$tmp/denied-after"
 cmp "$tmp/denied-before" "$tmp/denied-after"
 p -c "$restore"
}
deny_wait "crm.set_ticket_queue('$ticket','$q')" "DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='crm.queues.write'" "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','crm.queues.write')"
echo 'PASS legacy writer denies committed permission revocation during actual lock wait'
# Synthetic fixture mutation simulates paid entitlement loss, not a billing revocation API.
capture=$(p -c "SELECT captured_at FROM platform.billing_payments WHERE tenant_id='$t'")
[[ -n "$capture" ]]
for call in "crm.set_ticket_queue('$ticket','$q')" "crm.set_ticket_queue('$ticket','$q3','$q')"; do
 deny_wait "$call" "UPDATE platform.billing_payments SET captured_at=clock_timestamp()+interval '1 day' WHERE tenant_id='$t'" "UPDATE platform.billing_payments SET captured_at='$capture'::timestamptz WHERE tenant_id='$t'"
done
echo 'PASS both APIs deny committed loss of paid entitlement during actual lock wait'
# Reverse race demonstrates remaining compatibility limitation.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='queue_holder';
SET SESSION AUTHORIZATION upc_queue_a;
BEGIN;
SELECT crm.set_ticket_queue('$ticket','$q3','$q');
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
SET application_name='queue_waiter';
SET SESSION AUTHORIZATION upc_queue_a;
SET statement_timeout='40s';
SELECT crm.set_ticket_queue('$ticket','$q2');
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
wait "$waiter" || { cat "$tmp/waiter"; exit 1; }
[[ "$(p -c "SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")" == "$q2" ]]
echo 'LIMITATION reproduced: unconditional compatibility writer overwrites newer guarded intent'
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket','$q2','$q'); SELECT crm.set_ticket_queue('$ticket','$q','$q2'); SELECT crm.set_ticket_queue('$ticket','$q2','$q3')"
[[ "$(p -c "SELECT queue_id FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")" == "$q3" ]]
echo 'LIMITATION reproduced: A-B-A admits stale expected queue; CAS is not version fencing or durable replay'

# Strict adoption under the same row lock: a delayed compatibility writer must
# see the committed fence and fail, not overwrite the accepted intent.
rev=$(p -c "SELECT queue_revision FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")
[[ "$rev" =~ ^[0-9]+$ ]]
audit_before=$(p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$t' AND entity_type='crm.support_tickets' AND entity_id='$ticket' AND event_type='update'")
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='queue_holder';
SET SESSION AUTHORIZATION upc_queue_a;
BEGIN;
SELECT crm.set_ticket_queue('$ticket','$q3',$rev::bigint,'$q');
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='queue_waiter';
SET SESSION AUTHORIZATION upc_queue_a;
SET statement_timeout='40s';
SELECT crm.set_ticket_queue('$ticket','$q2');
SQL
waiter=$!; waiter_blocked
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL compatibility writer overwrites adopted ticket'; exit 1; fi
grep -q '40001:.*Ticket requires versioned transfer' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
rev=$((rev+1))
[[ "$(p -c "SELECT queue_id='$q' AND queue_revision=$rev AND queue_fenced FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")" == t ]]
[[ "$(p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$t' AND entity_type='crm.support_tickets' AND entity_id='$ticket' AND event_type='update'")" == "$((audit_before+1))" ]]
echo 'PASS real delayed compatibility writer denied after committed versioned adoption; exactly one audit'
# Two versioned commands sharing the same revision: only one can commit.
p >"$tmp/holder" 2>&1 <<SQL &
SET application_name='queue_holder';
SET SESSION AUTHORIZATION upc_queue_a;
BEGIN;
SELECT crm.set_ticket_queue('$ticket','$q',$rev::bigint,'$q2');
SELECT pg_sleep(5);
COMMIT;
SQL
holder=$!; holder_ready
p >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='queue_waiter';
SET SESSION AUTHORIZATION upc_queue_a;
SET statement_timeout='40s';
SELECT crm.set_ticket_queue('$ticket','$q',$rev::bigint,'$q3');
SQL
waiter=$!; waiter_blocked
# Historical unadopted ticket in A and independent B keep compatibility.
# B's no-op must not adopt a fence or increment its revision.
p -c "SET SESSION AUTHORIZATION upc_queue_b; SELECT crm.set_ticket_queue('$ticketb','$qb')"
wait "$holder" || { cat "$tmp/holder"; exit 1; }
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL duplicate versioned admission'; exit 1; fi
grep -q '40001:.*Ticket queue changed' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
rev=$((rev+1))
[[ "$(p -c "SELECT queue_id='$q2' AND queue_revision=$rev AND queue_fenced FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")" == t ]]
[[ "$(p -c "SELECT queue_id='$qb' AND queue_revision=1 AND NOT queue_fenced FROM crm.support_tickets WHERE tenant_id='$tb' AND ticket_id='$ticketb'")" == t ]]
[[ "$(p -c "SELECT count(*) FROM ops.audit_events WHERE tenant_id='$t' AND entity_type='crm.support_tickets' AND entity_id='$ticket' AND event_type='update'")" == "$((audit_before+2))" ]]
echo 'PASS competing versioned commands admit one winner and one audit, other tenant remains compatible'
# Real wait with both committed authorization losses, using the strict entry point.
deny_wait "crm.set_ticket_queue('$ticket','$q2',$rev::bigint,'$q3')" "DELETE FROM iam.role_grants WHERE tenant_id='$t' AND role_id='$role' AND permission_key='crm.queues.write'" "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$t','$role','crm.queues.write')"
deny_wait "crm.set_ticket_queue('$ticket','$q2',$rev::bigint,'$q3')" "UPDATE platform.billing_payments SET captured_at=clock_timestamp()+interval '1 day' WHERE tenant_id='$t'" "UPDATE platform.billing_payments SET captured_at='$capture'::timestamptz WHERE tenant_id='$t'"
echo 'PASS versioned writer denies committed permission and paid entitlement loss during real waits'
# ABA across independently committed calls: queue matches but revision has changed.
oldrev=$rev
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket','$q2',$rev::bigint,'$q')"
rev=$((rev+1))
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket','$q',$rev::bigint,'$q2')"
rev=$((rev+1))
snapshot >"$tmp/aba-before"
if p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$ticket','$q2',$oldrev::bigint,'$q3')" >"$tmp/aba" 2>&1; then cat "$tmp/aba"; echo 'FAIL stale ABA revision'; exit 1; fi
grep -q 'Ticket queue revision changed' "$tmp/aba"
snapshot >"$tmp/aba-after"
cmp "$tmp/aba-before" "$tmp/aba-after"
[[ "$(p -c "SELECT queue_id='$q2' AND queue_revision=$rev AND queue_fenced FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$ticket'")" == t ]]
p -c "SET SESSION AUTHORIZATION upc_queue_a; SELECT crm.set_ticket_queue('$history','$q2')"
[[ "$(p -c "SELECT queue_id='$q2' AND queue_revision=1 AND NOT queue_fenced FROM crm.support_tickets WHERE tenant_id='$t' AND ticket_id='$history'")" == t ]]
echo 'PASS committed ABA stale revision rejected with unchanged facts; historical unadopted ticket still accepts legacy API'
