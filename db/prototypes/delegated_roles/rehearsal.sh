#!/usr/bin/env bash
# Disposable prototype after committed 0131 upgrade; no operational application.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('iam.current_member_permissions()') IS NOT NULL AND (SELECT count(*) FROM platform.tenant_module_price_quotes)=13")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND NOT(schemaname='iam' AND tablename='permissions') AND NOT(schemaname='ops' AND tablename='audit_events') ORDER BY schemaname,tablename
\gexec
SELECT 'permissions',COALESCE(jsonb_agg(to_jsonb(p) ORDER BY permission_key),'[]'::jsonb) FROM iam.permissions p WHERE permission_key<>'tenant.members.roles.assign';
SELECT 'audit_events',COALESCE(jsonb_agg(to_jsonb(a)-'related_entity_id' ORDER BY tenant_id,event_id),'[]'::jsonb) FROM ops.audit_events a;
SQL
}
snapshot >"$tmp/prior"
psql_ci < db/prototypes/delegated_roles/access_surface.sql
psql_ci < db/prototypes/module_price_batch_identity/rehearsal.sql
snapshot >"$tmp/after-price-convergence"
cmp "$tmp/prior" "$tmp/after-price-convergence"
echo 'PASS convergence rehearsal leaves all prior domain/pricing/IAM rows unchanged'
bash -n db/prototypes/module_price_batch_identity/committed_receipt.sh
bash db/prototypes/module_price_batch_identity/committed_receipt.sh
snapshot >"$tmp/after-committed-receipt"
cmp "$tmp/prior" "$tmp/after-committed-receipt"
echo 'PASS committed receipt rehearsal preserves source database snapshot'
psql_ci < db/prototypes/delegated_roles/storage.sql
snapshot >"$tmp/after-ddl"
cmp "$tmp/prior" "$tmp/after-ddl"
echo 'PASS disposable delegated role DDL preserves all prior business rows'
psql_ci < db/prototypes/delegated_roles/setup.sql
snapshot >"$tmp/before"
psql_ci < db/prototypes/delegated_roles/fixture.sql
snapshot >"$tmp/after"
cmp "$tmp/before" "$tmp/after"
# Actual wait: revoke the manager authority and commit while the caller waits.
a=b0000000-0000-0000-0000-000000000001
manager=b4000000-0000-0000-0000-000000000001
u=b1000000-0000-0000-0000-000000000099
role=b4000000-0000-0000-0000-000000000002
psql_ci >"$tmp/holder" 2>&1 <<SQL &
SET application_name='delegate_holder';
BEGIN;
SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-member-role','$a'::uuid)::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$a' AND role_id='$manager' AND permission_key='tenant.members.roles.assign';
SELECT pg_sleep(8);
COMMIT;
SQL
holder=$!
wait_for() {
 local sql="$1"
 for i in {1..100}; do
  [[ "$(psql_ci -c "$sql")" == t ]] && return 0
  sleep 0.1
 done
 cat "$tmp/holder"; return 1
}
wait_for "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='delegate_holder' AND l.locktype='advisory' AND l.granted)"
psql_ci >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='delegate_waiter';
SET SESSION AUTHORIZATION upc_paid_menu_a;
SET statement_timeout='40s';
SELECT iam.set_synthetic_member_business_role('$u','$role',true);
SQL
waiter=$!
wait_for "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='delegate_waiter' AND h.application_name='delegate_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted))"
wait "$holder"
if wait "$waiter"; then cat "$tmp/waiter"; echo 'FAIL revoked delegated manager admitted'; exit 1; fi
grep -q '42501:' "$tmp/waiter" || { cat "$tmp/waiter"; exit 1; }
psql_ci -c "INSERT INTO iam.role_grants VALUES('$a','$manager','tenant.members.roles.assign')"
snapshot >"$tmp/after-race"
cmp "$tmp/before" "$tmp/after-race"
echo 'PASS actual delegated post-lock revocation, no role or audit effect'
# Authorized retry after restored grant, with rollback.
psql_ci < db/prototypes/delegated_roles/fixture.sql
snapshot >"$tmp/after-retry"
cmp "$tmp/before" "$tmp/after-retry"
echo 'PASS authorized retry and exact prior fixture invariance'
psql_ci < db/prototypes/delegated_roles/business_fixture.sql
snapshot >"$tmp/after-business"
cmp "$tmp/before" "$tmp/after-business"
echo 'PASS business fixture rollback preserves prior domain and pricing rows'
psql_ci < db/prototypes/delegated_roles/expiry_fixture.sql
snapshot >"$tmp/after-expiry"
cmp "$tmp/before" "$tmp/after-expiry"
[[ "$(psql_ci -c "SELECT count(*) FROM pg_policies WHERE policyname IN ('synthetic_paid_catalog_gate','synthetic_paid_inventory_gate','synthetic_paid_content_gate','synthetic_paid_sales_gate')")" == 0 ]]
echo 'PASS expiry rehearsal leaves prior domain/pricing/IAM rows and original policies unchanged'
psql_ci < db/prototypes/delegated_roles/executor_expiry_fixture.sql
snapshot >"$tmp/after-executor-expiry"
cmp "$tmp/before" "$tmp/after-executor-expiry"
[[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT 1 FROM pg_policies WHERE policyname IN ('synthetic_executor_paid','synthetic_runtime_only_expiry')) AND NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid IN ('catalog.register_attribute_definition(text,text)'::regprocedure,'crm.register_customer_tag(text,text)'::regprocedure,'sales.register_shipping_method(text,text)'::regprocedure) AND prosrc LIKE '%has_paid_entitlement%')")" == t ]]
echo 'PASS executor expiry rollback preserves prior rows and original writer gates'
psql_ci < db/prototypes/delegated_roles/linked_executor_expiry_fixture.sql
snapshot >"$tmp/after-linked-executor"
cmp "$tmp/before" "$tmp/after-linked-executor"
[[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT 1 FROM pg_policies WHERE policyname='synthetic_link_paid') AND NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid IN ('catalog.set_variant_attribute_value(uuid,uuid,text)'::regprocedure,'crm.set_customer_tag(uuid,uuid,boolean)'::regprocedure,'content.capture_article_revision(uuid)'::regprocedure) AND prosrc LIKE '%has_paid_entitlement%')")" == t ]]
echo 'PASS linked executor rollback preserves prior facts and original guards'
