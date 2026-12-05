#!/usr/bin/env bash
# Final step of the disposable CI service only. Global setup was separately
# tested with rollback. Here committed synthetic DDL enables multiple sessions;
# CI destroys the service at job end. Never run on another database.
set -euo pipefail
: "${PG_CONTAINER:?CI service required}"
test "$GITHUB_ACTIONS" = true
test "$RUNNER_ENVIRONMENT" = github-hosted
test "$GITHUB_REF" = refs/heads/feature/sazmano-tariff-storage-prototype
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND count(*)=13 AND count(*) FILTER(WHERE tenant_id IS NULL)=0 FROM platform.tenant_tariff_versions")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql_ci <<'SQL'
BEGIN;
SET LOCAL upc.global_tariff_prototype='fixture-only';
\i /tmp/tenant_tariff/global-scope-setup.sql
GRANT upc_global_tariff_approver TO upc_tariff_fixture_admin;
COMMIT;
SQL
m=c8200000-0000-4000-8000-000000000001
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date + 1")
e=$(psql_ci -c "SELECT ('$d'::date+interval '1 month')::date")
snapshot() {
 psql_ci -c "SELECT jsonb_build_object(
 'versions',(SELECT jsonb_agg(to_jsonb(v) ORDER BY tariff_scope_key,version_id) FROM platform.tenant_tariff_versions v),
 'audits',(SELECT jsonb_agg(to_jsonb(a) ORDER BY audit_scope_key,event_id) FROM ops.audit_events a),
 'historical',jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g)))"
}
assert_delta() {
 snapshot >"$tmp/after.json"
 python3 - "$tmp/before.json" "$tmp/after.json" "$m" "$@" <<'PY'
import json,sys
from collections import Counter
from decimal import Decimal
before,after=(json.load(open(p),parse_float=Decimal) for p in sys.argv[1:3])
module=sys.argv[3]
expected={p.split(',')[0]:p.split(',')[1:] for p in sys.argv[4:]}
assert all(before["historical"]) and before["historical"]==after["historical"], "historical facts changed"
def key(v):return (v["tariff_scope_key"],v["version_id"])
old={key(v):v for v in before["versions"]}
new={key(v):v for v in after["versions"]}
assert all(new.get(k)==v for k,v in old.items()), "prior version changed"
added=[v for k,v in new.items() if k not in old]
assert len(added)==len(expected) and set(v["request_id"] for v in added)==set(expected), "wrong winner count or requests"
for v in added:
    rev,amount=expected[v["request_id"]]
    assert v["tenant_id"] is None and v["tariff_scope_key"]=="global" and v["batch_id"] is None
    assert v["module_id"]==module and v["revision"]==int(rev) and Decimal(v["amount"])==Decimal(amount)
def canon(a):return json.dumps(a,sort_keys=True,default=str)
prior=Counter(map(canon,before["audits"]))
current=Counter(map(canon,after["audits"]))
assert not (prior-current), "prior audit changed"
delta=current-prior
assert sum(delta.values())==len(added)
for v in added:
    assert sum(count for row,count in delta.items() if (lambda a:a["tenant_id"] is None and a["audit_scope_key"]=="global" and a["entity_id"]==v["version_id"] and a["actor_user_id"]==v["recorded_by"] and a["event_type"]=="tariff-version-appended" and a["entity_type"]=="platform.tenant_tariff_versions")(json.loads(row)))==1
PY
}
append() {
 printf "SELECT platform.append_global_module_tariff('%s','monthly',0,%s,'%s','known',%s,'IRR','toman',NULL,NULL,'%s','%s','Global race fixture');" "$m" "$1" "$2" "$3" "$d" "$e"
}
wait_holder() {
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='$1' AND wait_event='PgSleep' AND state='active'")" == 1 ]]; then return 0; fi
  sleep 0.1
 done
 echo "FAIL holder did not finish write/lock $1"; return 1
}
wait_blocked() {
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='$1' AND h.application_name='$2' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]]; then return 0; fi
  sleep 0.1
 done
 echo "FAIL no actual blocker $1 $2"; return 1
}
race() {
 local name="$1" holder_role="$2" holder_sql="$3" waiter_sql="$4" result="$5" first second
 shift 5
 snapshot >"$tmp/before.json"
 psql_ci >"$tmp/$name-first" 2>&1 <<SQL &
SET application_name='global_${name}_first';
SET SESSION AUTHORIZATION $holder_role;
BEGIN;
SET LOCAL statement_timeout='40s';
$holder_sql
SELECT pg_sleep(8);
COMMIT;
SQL
 first=$!
 wait_holder "global_${name}_first"
 psql_ci >"$tmp/$name-second" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='global_${name}_second';
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
SET statement_timeout='40s';
$waiter_sql
SQL
 second=$!
 wait_blocked "global_${name}_second" "global_${name}_first"
 wait "$first" || { cat "$tmp/$name-first"; return 1; }
 if [[ "$result" == replay ]]; then
  wait "$second" || { cat "$tmp/$name-second"; return 1; }
  local left right
  left=$(grep -E '^[0-9a-f-]{36}$' "$tmp/$name-first")
  right=$(grep -E '^[0-9a-f-]{36}$' "$tmp/$name-second")
  [[ -n "$left" && "$left" == "$right" ]]
 else
  if wait "$second"; then cat "$tmp/$name-second"; echo "FAIL expected rejection $name"; return 1; fi
  grep -Fq "$result" "$tmp/$name-second" || { cat "$tmp/$name-second"; return 1; }
 fi
 assert_delta "$@"
 echo "PASS global race $name observed blocker, exact global version/audit delta and unchanged tenant/financial/grant history"
}
r1=c8910000-0000-4000-8000-000000000001
r2=c8910000-0000-4000-8000-000000000002
r3=c8910000-0000-4000-8000-000000000003
r4=c8910000-0000-4000-8000-000000000004
r5=c8910000-0000-4000-8000-000000000005
r6=c8910000-0000-4000-8000-000000000006
race competing upc_tariff_fixture_admin "$(append 0 "$r1" 301)" "$(append 0 "$r2" 302)" '40001: Stale tariff revision' "$r1,1,301"
race exact_replay upc_tariff_fixture_admin "$(append 1 "$r3" 303)" "$(append 1 "$r3" 303.0000)" replay "$r3,2,303"
race payload_conflict upc_tariff_fixture_admin "$(append 2 "$r4" 304)" "$(append 2 "$r4" 305)" '23505: Tariff request conflict' "$r4,3,304"
# Role membership must be checked again after the actual blocking lock.
lock="SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-stream',NULL::uuid,'$m'::uuid,'monthly',0)::text,0));"
race revoked_role postgres "$lock REVOKE upc_global_tariff_approver FROM upc_tariff_fixture_admin;" "$(append 3 "$r5" 306)" '42501:'
psql_ci -c "GRANT upc_global_tariff_approver TO upc_tariff_fixture_admin"
race revoked_staff postgres "$lock UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_tariff_fixture_admin';" "$(append 3 "$r6" 307)" '42501:'
psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_tariff_fixture_admin'"
[[ "$(psql_ci -c "SELECT count(*)=16 AND count(*) FILTER(WHERE tenant_id IS NULL)=3 FROM platform.tenant_tariff_versions")" == t ]]
echo 'PASS global competing/replay/revocation suite; committed synthetic DDL and data confined to final disposable CI service'
