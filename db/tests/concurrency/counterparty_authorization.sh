#!/usr/bin/env bash
# Independent diagnostic and regression gate; disposable GitHub PostgreSQL only.
set -euo pipefail
: "$PG_CONTAINER"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('procurement.counterparties') IS NOT NULL")" == t ]]
# Inspect deployed function after every migration, not merely historical 0022.
psql_ci -c "SELECT pg_get_functiondef('procurement.register_counterparty(text,uuid,text)'::regprocedure)"
psql_ci <<'SQL'
CREATE ROLE upc_party_race_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_party_race_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_party_race_a,upc_party_race_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1180000-0000-0000-0000-000000000001','party-race-a','Synthetic A'),
 ('a1180000-0000-0000-0000-000000000002','party-race-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1180000-0000-0000-0000-000000000001','test','party-race-a'),
 ('b1180000-0000-0000-0000-000000000002','test','party-race-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1180000-0000-0000-0000-000000000001','b1180000-0000-0000-0000-000000000001'),
 ('a1180000-0000-0000-0000-000000000002','b1180000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_party_race_a','a1180000-0000-0000-0000-000000000001','b1180000-0000-0000-0000-000000000001'),
 ('upc_party_race_b','a1180000-0000-0000-0000-000000000002','b1180000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key)
 SELECT tenant_id,'party-race-editor' FROM core.tenants WHERE tenant_key IN ('party-race-a','party-race-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='party-race-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','crm.read');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id)
 WHERE r.role_key='party-race-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic party race' FROM iam.memberships m
 CROSS JOIN platform.modules p WHERE m.tenant_id IN ('a1180000-0000-0000-0000-000000000001','a1180000-0000-0000-0000-000000000002')
 AND p.module_key IN ('procurement','crm');
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES
 ('a1180000-0000-0000-0000-000000000001','c1180000-0000-0000-0000-000000000001','Synthetic linked A1'),
 ('a1180000-0000-0000-0000-000000000001','c1180000-0000-0000-0000-000000000002','Synthetic linked A2');
SQL
tenant=a1180000-0000-0000-0000-000000000001
actor=b1180000-0000-0000-0000-000000000001
runtime() {
 local role="$1" sql="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION $role;
SET statement_timeout='45s';
$sql
SQL
}
reg() { printf "SELECT procurement.register_counterparty('%s',%s,%s);" "$1" "$2" "$3"; }
module() {
 psql_ci -c "INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$tenant',module_id,$2,'$actor','Synthetic authorization race' FROM platform.modules WHERE module_key='$1'"
}
permission() {
 if [[ "$2" == false ]]; then
  psql_ci -c "DELETE FROM iam.role_grants WHERE tenant_id='$tenant' AND permission_key='$1' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='$tenant' AND role_key='party-race-editor')"
 else
  psql_ci -c "INSERT INTO iam.role_grants SELECT tenant_id,role_id,'$1' FROM iam.roles WHERE tenant_id='$tenant' AND role_key='party-race-editor'"
 fi
}
facts() {
 psql_ci -c "SELECT COALESCE(jsonb_agg(to_jsonb(p) ORDER BY counterparty_id),'[]'::jsonb) FROM procurement.counterparties p WHERE tenant_id='$tenant'"
 psql_ci -c "SELECT COALESCE(jsonb_agg(to_jsonb(e) ORDER BY event_id),'[]'::jsonb) FROM ops.audit_events e WHERE tenant_id='$tenant' AND entity_type='procurement.counterparties'"
}
replay_sql=$(reg replay-key NULL "'Synthetic replay'")
replay=$(runtime upc_party_race_a "$replay_sql")
[[ "$replay" =~ ^[0-9a-f-]{36}$ ]]
[[ "$(runtime upc_party_race_a "$replay_sql")" == "$replay" ]]
runtime upc_party_race_a "BEGIN; $(reg rollback-key NULL "'Synthetic rollback'") ROLLBACK;" >/dev/null
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.counterparties WHERE tenant_id='$tenant' AND party_key='rollback-key'")" == 0 ]]
echo 'PASS counterparty authorization positive controls: exact replay and rollback under ordinary runtime'
failures=0
race() {
 local label="$1" key="$2" stmt="$3" kind="$4" target="$5" h w ready=0 blocked=0
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_party_$label-holder';
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('procurement-party','$tenant'::uuid,'$key')::text,0));
SELECT pg_sleep(20);
COMMIT;
SQL
 h=$!
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity a JOIN pg_locks l USING(pid) WHERE a.application_name='upc_party_$label-holder' AND a.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_party_$label-waiter';
SET SESSION AUTHORIZATION upc_party_race_a;
SET statement_timeout='45s';
$stmt
SQL
 w=$!
 waiting() {
  psql_ci -c "SELECT count(*) FROM pg_stat_activity a JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(a.pid)) WHERE a.application_name='upc_party_$label-waiter' AND h.application_name='upc_party_$label-holder' AND l.locktype='advisory' AND NOT l.granted"
 }
 for i in {1..100}; do
  if [[ "$(waiting)" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; return 1; }
 "$kind" "$target" false
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: revocation not committed while waiter blocked ($label)"; return 1; }
 facts > "$tmp/$label.before"
 [[ "$(runtime upc_party_race_b "$(reg "$key" NULL "'Synthetic independent B'")")" =~ ^[0-9a-f-]{36}$ ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: no independent-tenant operation while A blocked ($label)"; return 1; }
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if wait "$w"; then
  echo "FAIL authorization race $label: operation returned success after committed revocation"
  cat "$tmp/$label.w"
  failures=$((failures+1))
 elif grep -Fq '42501:' "$tmp/$label.w"; then
  echo "PASS authorization race $label: committed revocation rejected after actual advisory wait"
 else
  cat "$tmp/$label.w"
  echo "FAIL unexpected SQLSTATE ($label)"
  failures=$((failures+1))
 fi
 facts > "$tmp/$label.after"
 if ! cmp -s "$tmp/$label.before" "$tmp/$label.after"; then
  echo "FAIL rejected-admission invariant $label: tenant A counterparty/audit facts changed"
  failures=$((failures+1))
 fi
 "$kind" "$target" true
}
race procurement_module module-key "$(reg module-key NULL "'Synthetic module'")" module procurement
race procurement_permission replay-key "$replay_sql" permission procurement.supplier.write
race crm_permission crm-perm-key "$(reg crm-perm-key "'c1180000-0000-0000-0000-000000000001'::uuid" NULL)" permission crm.read
race crm_module crm-module-key "$(reg crm-module-key "'c1180000-0000-0000-0000-000000000002'::uuid" NULL)" module crm
[[ "$(runtime upc_party_race_a "$replay_sql")" == "$replay" ]]
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.counterparties WHERE tenant_id='a1180000-0000-0000-0000-000000000002'")" == 4 ]]
[[ "$failures" == 0 ]] || { echo "FAIL counterparty authorization: $failures observed violations; no promotion"; exit 1; }
echo 'PASS all four actual post-lock authorization races; independent tenant, unchanged facts and exact replay preserved'
