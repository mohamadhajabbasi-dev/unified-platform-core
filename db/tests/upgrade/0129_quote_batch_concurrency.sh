#!/usr/bin/env bash
# Adapted from the tariff batch-concurrency fixture. Runs after the quote
# concurrency diagnostic, on the same disposable CI service only.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND count(*)=6 FROM platform.tenant_module_price_quotes")" == t ]]
[[ "$(psql_ci -c "SELECT to_regprocedure('platform.record_module_price_quote_batch(uuid,date,date,jsonb)') IS NOT NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
a=b0000000-0000-0000-0000-000000000001
m1=commerce
m2=catalog
id1=$(psql_ci -c "SELECT module_id FROM platform.modules WHERE module_key='$m1'")
id2=$(psql_ci -c "SELECT module_id FROM platform.modules WHERE module_key='$m2'")
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date + 121")
e=$(psql_ci -c "SELECT '$d'::date+30")
# A fresh complete snapshot per race, including exact financial/grant history and all audit rows.
snapshot() {
 psql_ci -c "SELECT jsonb_build_object(
 'versions',(SELECT jsonb_agg(to_jsonb(v) ORDER BY tenant_id,quote_id) FROM platform.tenant_module_price_quotes v),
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
key=lambda v:(v["tenant_id"],v["quote_id"])
old={key(v):v for v in before["versions"]}
new={key(v):v for v in after["versions"]}
assert all(new.get(k)==v for k,v in old.items()), "prior quote modified or removed"
added=[v for k,v in new.items() if k not in old]
assert len(added)==len(expected), "unexpected quote count or partial loser write"
assert set(v["request_key"] for v in added)==set(expected), "wrong successful request set"
for v in added:
    module,revision,amount=expected[v["request_key"]]
    assert v["tenant_id"]==tenant and v["module_id"]==module and v["revision"]==int(revision) and Decimal(v["amount"])==Decimal(amount), "wrong committed stream or amount"
canonical=lambda v:json.dumps(v,sort_keys=True,default=str)
prior=Counter(map(canonical,before["audits"]))
current=Counter(map(canonical,after["audits"]))
assert not (prior-current), "prior audit changed or removed"
delta=current-prior
assert sum(delta.values())==len(added), "unexpected new audit count"
for v in added:
    assert sum(count for row,count in delta.items() if (lambda e:e["tenant_id"]==tenant and e["entity_id"]==v["quote_id"] and e["actor_user_id"]==v["quoted_by"] and e["event_type"]=="module-price-version-appended" and e["entity_type"]=="platform.tenant_module_price_quotes")(json.loads(row)))==1, "missing or invalid audit"
PY
}
line() {
 printf "jsonb_build_object('moduleKey','%s','expectedRevision',%s,'requestKey','%s','amount',%s,'currency','IRR')" "$1" "$2" "$3" "$4"
}
batch() { printf "SELECT * FROM platform.record_module_price_quote_batch('%s','%s','%s',jsonb_build_array(%s,%s));" "$a" "$d" "$e" "$1" "$2"; }
single() {
 printf "SELECT platform.record_module_price_quote('%s','%s','%s','%s','%s',%s,'IRR',%s);" "$a" "$3" "$1" "$d" "$e" "$4" "$2"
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
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SET statement_timeout='40s';
$second_sql
SQL
 second=$!
 wait_blocked_by "batch_${phase}_second" "batch_${phase}_first"
 wait "$first" || { cat "$tmp/$phase-first"; return 1; }
 if wait "$second"; then cat "$tmp/$phase-second"; echo 'FAIL expected loser rejection'; return 1; fi
 grep -Fq "$expected" "$tmp/$phase-second" || { cat "$tmp/$phase-second"; return 1; }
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
# Single wins one stream; losing batch must not append either line.
race single_wins upc_paid_menu_admin "$(single "$m2" 0 "$r1" 200)" "$(batch "$(line "$m1" 0 "$r2" 151)" "$(line "$m2" 0 "$r3" 201)")" '40001: Stale module price revision' "$r1,$id2,1,200"
# Batch winner holds both streams while single waits.
race batch_wins upc_paid_menu_admin "$(batch "$(line "$m1" 0 "$r4" 152)" "$(line "$m2" 1 "$r5" 202)")" "$(single "$m1" 0 "$r6" 153)" '40001: Stale module price revision' "$r4,$id1,1,152" "$r5,$id2,2,202"
# Reversed input order, deterministic lock order; loser must leave no rows.
race reversed_batches upc_paid_menu_admin "$(batch "$(line "$m1" 1 "$r7" 154)" "$(line "$m2" 2 "$r8" 204)")" "$(batch "$(line "$m2" 2 "$r9" 205)" "$(line "$m1" 1 "$r10" 155)")" '40001: Stale module price revision' "$r7,$id1,2,154" "$r8,$id2,3,204"
# Authority revoked while waiting on a canonical term lock.
race revoked postgres "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-module-quote-term','$a'::uuid,'$id2'::uuid,'$d'::date,'$e'::date)::text,0)); UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_paid_menu_admin';" "$(batch "$(line "$m1" 2 "$r11" 156)" "$(line "$m2" 3 "$r12" 206)")" '42501:'
psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_paid_menu_admin'"
# Retry exactly the revoked request pair after authorization is restored.
snapshot >"$tmp/before.json"
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_paid_menu_admin;
$(batch "$(line "$m1" 2 "$r11" 156)" "$(line "$m2" 3 "$r12" 206)")
SQL
assert_delta "$r11,$id1,3,156" "$r12,$id2,4,206"
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_price_quotes")" == 13 ]]
echo 'PASS quote batch contention/revocation suite, authorized retry and exact shared audit; disposable service only'
