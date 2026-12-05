#!/usr/bin/env bash
# Disposable CI service only. Committed synthetic rows are required for races.
set -euo pipefail
: "${PG_CONTAINER:?CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('platform.tenant_tariff_versions') IS NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Reuse the verified fixture setup, stopping immediately before its first tariff call.
# The separate rollback fixture has already run; this disposable service is then destroyed by CI.
awk '/^SET SESSION AUTHORIZATION upc_tariff_fixture_admin;$/ {n++} n==2 {exit} {print}' db/prototypes/tenant_tariff/fixture.sql >"$tmp/setup.sql"
# The temporary snapshot is session-local; capture persisted historical rows separately below.
printf '\nCOMMIT;\n' >>"$tmp/setup.sql"
docker cp "$tmp/setup.sql" "$PG_CONTAINER:/tmp/tenant_tariff/race-setup.sql"
docker exec "$PG_CONTAINER" psql -X -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 -f /tmp/tenant_tariff/race-setup.sql
a=c8000000-0000-4000-8000-000000000001
b=c8000000-0000-4000-8000-000000000002
m=c8200000-0000-4000-8000-000000000001
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date + 1")
e=$(psql_ci -c "SELECT ('$d'::date+interval '1 month')::date")
snapshot() {
 psql_ci -c "SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g))"
}
before=$(snapshot)
[[ "$(psql_ci -c "SELECT count(*) FROM platform.subscriptions")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.subscription_invoices")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.billing_payments")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.subscription_modules")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_module_grants")" == 1 ]]
call() {
 printf "SELECT platform.append_tenant_tariff('%s','%s','monthly',0,%s,'%s','known',%s,'IRR','toman',NULL,NULL,'%s','%s','Race fixture');" "$1" "$m" "$2" "$3" "$4" "$d" "$e"
}
wait_lock() {
 local name="$1" granted="$2"
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='$name' AND l.locktype='advisory' AND l.granted=$granted")" -ge 1 ]]; then return 0; fi
  sleep 0.1
 done
 echo "FAIL expected advisory lock $name $granted"; return 1
}
race() {
 local phase="$1" first_sql="$2" second_sql="$3" expected="$4" first second
 psql_ci >"$tmp/$phase-first" 2>&1 <<SQL &
SET application_name='tariff_${phase}_first';
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
BEGIN;
SET LOCAL statement_timeout='40s';
$first_sql
SELECT pg_sleep(8);
COMMIT;
SQL
 first=$!
 wait_lock "tariff_${phase}_first" true
 psql_ci >"$tmp/$phase-second" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='tariff_${phase}_second';
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
SET statement_timeout='40s';
$second_sql
SQL
 second=$!
 wait_lock "tariff_${phase}_second" false
 wait "$first" || { cat "$tmp/$phase-first"; return 1; }
 if [[ "$expected" == replay ]]; then
  wait "$second" || { cat "$tmp/$phase-second"; return 1; }
  local left right
  left=$(grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' "$tmp/$phase-first")
  right=$(grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' "$tmp/$phase-second")
  [[ "$left" == "$right" && -n "$left" ]]
 else
  if wait "$second"; then cat "$tmp/$phase-second"; echo "FAIL expected conflict"; return 1; fi
  grep -q "$expected" "$tmp/$phase-second" || { cat "$tmp/$phase-second"; return 1; }
 fi
 echo "PASS tariff race $phase"
}
r1=c8300000-0000-4000-8000-000000000001
r2=c8300000-0000-4000-8000-000000000002
r3=c8300000-0000-4000-8000-000000000003
r4=c8300000-0000-4000-8000-000000000004
r5=c8300000-0000-4000-8000-000000000005
race replay "$(call "$a" 0 "$r1" 100)" "$(call "$a" 0 "$r1" 100)" replay
race stale "$(call "$a" 1 "$r2" 110)" "$(call "$a" 1 "$r3" 120)" '40001: Stale tariff revision'
race conflict "$(call "$a" 2 "$r4" 130)" "$(call "$a" 2 "$r4" 131)" '23505: Tariff request conflict'
# Hold the exact stream lock as fixture administrator, revoke the caller while it waits.
psql_ci >"$tmp/revoke-first" 2>&1 <<SQL &
SET application_name='tariff_revoke_first';
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-stream','$a'::uuid,'$m'::uuid,'monthly',0)::text,0));
UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_tariff_fixture_admin';
SELECT pg_sleep(8);
COMMIT;
SQL
first=$!
wait_lock tariff_revoke_first true
psql_ci >"$tmp/revoke-second" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='tariff_revoke_second';
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
SET statement_timeout='40s';
$(call "$a" 3 "$r5" 140)
SQL
second=$!
wait_lock tariff_revoke_second false
wait "$first" || { cat "$tmp/revoke-first"; exit 1; }
if wait "$second"; then cat "$tmp/revoke-second"; echo 'FAIL revoked caller wrote tariff'; exit 1; fi
grep -q '42501:' "$tmp/revoke-second" || { cat "$tmp/revoke-second"; exit 1; }
echo 'PASS post-lock revocation rejected'
psql_ci -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_tariff_fixture_admin'"
# The same request identity is independent across tenant scopes.
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
$(call "$b" 0 "$r1" 200)
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_tariff_versions WHERE tenant_id='$a'")" == 3 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_tariff_versions WHERE tenant_id='$b' AND revision=1 AND amount=200")" == 1 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM ops.audit_events WHERE entity_type='platform.tenant_tariff_versions'")" == 4 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM platform.tenant_tariff_versions v WHERE NOT EXISTS(SELECT 1 FROM ops.audit_events e WHERE e.tenant_id=v.tenant_id AND e.entity_id=v.version_id AND e.actor_user_id=v.recorded_by AND e.event_type='tariff-version-appended')")" == 0 ]]
[[ "$(snapshot)" == "$before" ]]
echo 'PASS tenant independence, four immutable revisions/audits, exact populated historical billing/grants unchanged'
