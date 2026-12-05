#!/usr/bin/env bash
# Runs only after the verified rollback batch fixture, on the disposable CI service.
set -euo pipefail
: "${PG_CONTAINER:?CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND count(*)=4 FROM platform.tenant_tariff_versions")" == t ]]
[[ "$(psql_ci -c "SELECT to_regprocedure('platform.append_tenant_tariff_batch(uuid,uuid,jsonb)') IS NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
a=c8000000-0000-4000-8000-000000000001
m1=c8200000-0000-4000-8000-000000000001
m2=c8200000-0000-4000-8000-000000000002
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date + 1")
e=$(psql_ci -c "SELECT ('$d'::date+interval '1 month')::date")
docker exec "$PG_CONTAINER" psql -X -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 -f /tmp/tenant_tariff/batch.sql
psql_ci -c "INSERT INTO platform.modules(module_id,module_key,version_label) VALUES('$m2','tariff-fixture-second','test')"
# A fresh complete snapshot per race, including exact financial/grant history and all audit rows.
snapshot() {
 psql_ci -c "SELECT jsonb_build_object(
 'versions',(SELECT jsonb_agg(to_jsonb(v) ORDER BY tenant_id,version_id) FROM platform.tenant_tariff_versions v),
 'audits',(SELECT jsonb_agg(to_jsonb(a) ORDER BY to_jsonb(a)::text) FROM ops.audit_events a),
 'historical',jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g)))"
}
assert_delta() {
 snapshot >"$tmp/after.json"
 python3 - "$tmp/before.json" "$tmp/after.json" "$a" "$@" <<'PY'
import json,sys
from collections import Counter
from decimal import Decimal
before,after=(json.load(open(p),parse_float=Decimal) for p in sys.argv[1:3])
tenant=sys.argv[3]
expected=dict((p.split(',')[0], p.split(',')[1:]) for p in sys.argv[4:])
assert all(before["historical"]), "historical fixture must be populated"
assert before["historical"]==after["historical"], "historical billing/grants changed"
key=lambda v:(v["tenant_id"],v["version_id"])
old={key(v):v for v in before["versions"]}
new={key(v):v for v in after["versions"]}
assert all(new.get(k)==v for k,v in old.items()), "prior tariff modified or removed"
added=[v for k,v in new.items() if k not in old]
assert len(added)==len(expected), "unexpected tariff count or partial loser write"
assert set(v["request_id"] for v in added)==set(expected), "wrong successful request set"
for v in added:
    module,revision,amount,*group=expected[v["request_id"]]
    assert v["batch_id"]==(group[0] if group else None), "wrong group membership"
    assert v["tenant_id"]==tenant and v["module_id"]==module and v["revision"]==int(revision) and Decimal(v["amount"])==Decimal(amount), "wrong committed stream or amount"
canonical=lambda v:json.dumps(v,sort_keys=True,default=str)
prior=Counter(map(canonical,before["audits"]))
current=Counter(map(canonical,after["audits"]))
assert not (prior-current), "prior audit changed or removed"
delta=current-prior
assert sum(delta.values())==len(added), "unexpected new audit count"
for v in added:
    assert sum(count for row,count in delta.items() if (lambda e:e["tenant_id"]==tenant and e["entity_id"]==v["version_id"] and e["actor_user_id"]==v["recorded_by"] and e["event_type"]=="tariff-version-appended" and e["entity_type"]=="platform.tenant_tariff_versions")(json.loads(row)))==1, "missing or invalid audit"
PY
}
line() {
 printf "jsonb_build_object('moduleId','%s','period','monthly','customDays',0,'expectedRevision',%s,'requestId','%s','priceState','known','amount',%s,'currency','IRR','unit','toman','fixedDiscount',NULL,'percentDiscount',NULL,'startsOn','%s','endsBefore','%s','reason','Batch race fixture')" "$1" "$2" "$3" "$4" "$d" "$e"
}
batch() { printf "SELECT * FROM platform.append_tenant_tariff_batch('%s','%s',jsonb_build_array(%s,%s));" "$a" "$1" "$2" "$3"; }
single() {
 printf "SELECT platform.append_tenant_tariff('%s','%s','monthly',0,%s,'%s','known',%s,'IRR','toman',NULL,NULL,'%s','%s','Batch race fixture');" "$a" "$1" "$2" "$3" "$4" "$d" "$e"
}
wait_holder() {
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='$1' AND l.locktype='advisory' AND l.granted")" -ge 1 ]]; then return 0; fi
  sleep 0.1
 done
 echo "FAIL no holder lock $1"; return 1
}
wait_blocked_by() {
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='$1' AND h.application_name='$2' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]]; then return 0; fi
  sleep 0.1
 done
 echo "FAIL no observed blocking relationship $1 $2"; return 1
}
race() {
 local phase="$1" first_role="$2" first_sql="$3" second_sql="$4" expected="$5" first second
 shift 5
 snapshot >"$tmp/before.json"
 psql_ci >"$tmp/$phase-first" 2>&1 <<SQL &
SET application_name='batch_${phase}_first';
SET SESSION AUTHORIZATION $first_role;
BEGIN;
SET LOCAL statement_timeout='40s';
$first_sql
SELECT pg_sleep(8);
COMMIT;
SQL
 first=$!
 wait_holder "batch_${phase}_first"
 psql_ci >"$tmp/$phase-second" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='batch_${phase}_second';
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
SET statement_timeout='40s';
$second_sql
SQL
 second=$!
 wait_blocked_by "batch_${phase}_second" "batch_${phase}_first"
 wait "$first" || { cat "$tmp/$phase-first"; return 1; }
 if [[ "$expected" == replay ]]; then
  wait "$second" || { cat "$tmp/$phase-second"; return 1; }
  local left right
  left=$(grep -E '^([0-9a-f-]{36}\|){2}[0-9a-f-]{36}$' "$tmp/$phase-first" | sort)
  right=$(grep -E '^([0-9a-f-]{36}\|){2}[0-9a-f-]{36}$' "$tmp/$phase-second" | sort)
  [[ -n "$left" && "$left" == "$right" && "$(printf '%s\n' "$left" | wc -l)" == 2 ]]
 else
  if wait "$second"; then cat "$tmp/$phase-second"; echo 'FAIL expected loser rejection'; return 1; fi
  grep -Fq "$expected" "$tmp/$phase-second" || { cat "$tmp/$phase-second"; return 1; }
 fi
 assert_delta "$@"
 echo "PASS batch race $phase observed blocker, exact winner revisions/audits, no loser rows, historical invariance"
}
r1=c8500000-0000-4000-8000-000000000001
r2=c8500000-0000-4000-8000-000000000002
r3=c8500000-0000-4000-8000-000000000003
r4=c8500000-0000-4000-8000-000000000004
r5=c8500000-0000-4000-8000-000000000005
r6=c8500000-0000-4000-8000-000000000006
r7=c8500000-0000-4000-8000-000000000007
r8=c8500000-0000-4000-8000-000000000008
r9=c8500000-0000-4000-8000-000000000009
r10=c8500000-0000-4000-8000-000000000010
r11=c8500000-0000-4000-8000-000000000011
r12=c8500000-0000-4000-8000-000000000012
g1=c8700000-0000-4000-8000-000000000001
g2=c8700000-0000-4000-8000-000000000002
g3=c8700000-0000-4000-8000-000000000003
g4=c8700000-0000-4000-8000-000000000004
g5=c8700000-0000-4000-8000-000000000005
g6=c8700000-0000-4000-8000-000000000006
g7=c8700000-0000-4000-8000-000000000007
# Batch loser targets m1 first, then stale m2. Both must roll back.
race single_wins upc_tariff_fixture_admin "$(single "$m2" 0 "$r1" 200)" "$(batch "$g1" "$(line "$m1" 3 "$r2" 151)" "$(line "$m2" 0 "$r3" 201)")" '40001: Stale tariff revision' "$r1,$m2,1,200"
# Batch winner holds both streams while single waits.
race batch_wins upc_tariff_fixture_admin "$(batch "$g2" "$(line "$m1" 3 "$r4" 152)" "$(line "$m2" 1 "$r5" 202)")" "$(single "$m1" 3 "$r6" 153)" '40001: Stale tariff revision' "$r4,$m1,4,152,$g2" "$r5,$m2,2,202,$g2"
# Two actual overlapping batches, input order reversed, no deadlock/partial commit.
race reversed_batches upc_tariff_fixture_admin "$(batch "$g3" "$(line "$m1" 4 "$r7" 154)" "$(line "$m2" 2 "$r8" 204)")" "$(batch "$g4" "$(line "$m2" 2 "$r9" 205)" "$(line "$m1" 4 "$r10" 155)")" '40001: Stale tariff revision' "$r7,$m1,5,154,$g3" "$r8,$m2,3,204,$g3"
# Revoke after caller is blocked on the second stream, before any write.
race revoked postgres "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-stream','$a'::uuid,'$m2'::uuid,'monthly',0)::text,0)); UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_tariff_fixture_admin';" "$(batch "$g5" "$(line "$m1" 5 "$r11" 156)" "$(line "$m2" 3 "$r12" 206)")" '42501:'
psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_tariff_fixture_admin'"
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_tariff_versions")" == 9 ]]
r13=c8500000-0000-4000-8000-000000000013
r14=c8500000-0000-4000-8000-000000000014
r15=c8500000-0000-4000-8000-000000000015
r16=c8500000-0000-4000-8000-000000000016
race exact_group_replay upc_tariff_fixture_admin "$(batch "$g6" "$(line "$m1" 5 "$r13" 157)" "$(line "$m2" 3 "$r14" 207)")" "$(batch "$g6" "$(line "$m2" 3 "$r14" 207.0000)" "$(line "$m1" 5 "$r13" 157)")" replay "$r13,$m1,6,157,$g6" "$r14,$m2,4,207,$g6"
race changed_group_payload upc_tariff_fixture_admin "$(batch "$g7" "$(line "$m1" 6 "$r15" 158)" "$(line "$m2" 4 "$r16" 208)")" "$(batch "$g7" "$(line "$m2" 4 "$r16" 209)" "$(line "$m1" 6 "$r15" 158)")" '23505: Tariff request conflict' "$r15,$m1,7,158,$g7" "$r16,$m2,5,208,$g7"
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_tariff_versions")" == 13 ]]
echo 'PASS batch contention/revocation/receipt suite; disposable service only'

# Readback from a distinct connection, after commit, in an explicit read-only
# transaction. Compare the exact receipt, not just row counts.
receipt() {
 psql_ci <<SQL
SET SESSION AUTHORIZATION $1;
BEGIN READ ONLY;
SELECT * FROM platform.read_tenant_tariff_batch_receipt('$2','$3');
COMMIT;
SQL
}
snapshot >"$tmp/receipt-before.json"
expected=$(grep -E '^([0-9a-f-]{36}\|){2}[0-9a-f-]{36}$' "$tmp/exact_group_replay-first" | sort)
actual=$(receipt upc_tariff_fixture_admin "$a" "$g6" | sort)
[[ -n "$expected" && "$actual" == "$expected" ]]
# Later revisions in g7 have already committed; g6 receipt must not change.
[[ -z "$(receipt upc_tariff_fixture_admin c8000000-0000-4000-8000-000000000002 "$g6")" ]]
[[ -z "$(receipt upc_tariff_fixture_admin "$a" "$g5")" ]]
# Elevate synthetic staff to a second approver for this fixture only. An
# otherwise valid second actor cannot recover the original actor's receipt.
psql_ci -c "UPDATE iam.platform_staff_assignments SET is_superadmin=true WHERE login_role='upc_tariff_fixture_staff'"
[[ -z "$(receipt upc_tariff_fixture_staff "$a" "$g6")" ]]
psql_ci -c "UPDATE iam.platform_staff_assignments SET is_superadmin=false WHERE login_role='upc_tariff_fixture_staff'"
deny_receipt() {
 local name="$1" role="$2" mode="$3" tenant="$4" group="$5" code="$6"
 if psql_ci >"$tmp/$name" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION $role;
BEGIN $mode;
SELECT * FROM platform.read_tenant_tariff_batch_receipt($tenant,$group);
COMMIT;
SQL
 then cat "$tmp/$name"; echo "FAIL receipt denial $name"; return 1; fi
 grep -Fq "$code" "$tmp/$name" || { cat "$tmp/$name"; return 1; }
}
deny_receipt rw upc_tariff_fixture_admin 'READ WRITE' "'$a'" "'$g6'" '25006:'
deny_receipt staff upc_tariff_fixture_staff 'READ ONLY' "'$a'" "'$g6'" '42501:'
deny_receipt tenant upc_tariff_fixture_tenant 'READ ONLY' "'$a'" "'$g6'" '42501:'
deny_receipt nil upc_tariff_fixture_admin 'READ ONLY' "'$a'" "'00000000-0000-0000-0000-000000000000'" '22023:'
deny_receipt null_scope upc_tariff_fixture_admin 'READ ONLY' NULL "'$g6'" '22023:'
psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_tariff_fixture_admin'"
deny_receipt revoked upc_tariff_fixture_admin 'READ ONLY' "'$a'" "'$g6'" '42501:'
psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_tariff_fixture_admin'"
# A real uncommitted group is invisible to another session and remains absent
# after rollback. Use a distinct group and exact next revisions.
g8=c8700000-0000-4000-8000-000000000008
r17=c8500000-0000-4000-8000-000000000017
r18=c8500000-0000-4000-8000-000000000018
psql_ci >"$tmp/uncommitted" 2>&1 <<SQL &
SET application_name='batch_receipt_uncommitted';
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
BEGIN;
SET LOCAL statement_timeout='40s';
$(batch "$g8" "$(line "$m1" 7 "$r17" 159)" "$(line "$m2" 5 "$r18" 210)")
SELECT pg_sleep(8);
ROLLBACK;
SQL
writer=$!
# Wait for the writer to finish its append and reach the sleep, not merely
# its first lock, to establish that the group really is uncommitted.
seen=false
for i in {1..100}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='batch_receipt_uncommitted' AND wait_event='PgSleep' AND state='active'")" == 1 ]]; then seen=true; break; fi
 sleep 0.1
done
[[ "$seen" == true ]]
[[ -z "$(receipt upc_tariff_fixture_admin "$a" "$g8")" ]]
wait "$writer" || { cat "$tmp/uncommitted"; exit 1; }
[[ "$(grep -Ec '^([0-9a-f-]{36}\|){2}[0-9a-f-]{36}$' "$tmp/uncommitted")" == 2 ]]
[[ -z "$(receipt upc_tariff_fixture_admin "$a" "$g8")" ]]
snapshot >"$tmp/receipt-after.json"
cmp "$tmp/receipt-before.json" "$tmp/receipt-after.json"
echo 'PASS committed receipt recovery in independent read-only session; exact historical IDs, actor/tenant isolation, revoked/invalid/RW denial, uncommitted and rolled-back invisibility, no tariff/audit/financial/grant change'
