#!/usr/bin/env bash
# Committed prior fixture, then 0129; preserve prior rows, existing ACL/RLS and contracts.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for m in db/migrations/*.sql; do
 [[ "$m" == db/migrations/0129_* ]] && break
 psql_ci < "$m"
done
testfile=db/tests/0129_tenant_module_price_quotes.sql
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk '/^-- 0129 TEST START$/{exit} {print}' "$testfile" > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND (SELECT count(*) FROM platform.subscriptions)=3 AND (SELECT count(*) FROM platform.subscription_modules)=4 AND (SELECT count(*) FROM platform.subscription_invoices)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND NOT(schemaname='platform' AND tablename='tenant_module_price_quotes') ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,pg_get_functiondef(p.oid)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('platform','iam') AND p.prokind='f'
 AND NOT(n.nspname='platform' AND p.proname IN ('record_module_price_quote','list_module_price_quotes','record_module_price_quote_batch','list_module_price_quote_history')) ORDER BY 1,2,3;
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relrowsecurity,c.relforcerowsecurity,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('platform','iam') AND c.relkind IN ('r','v','S') AND NOT(n.nspname='platform' AND c.relname IN ('tenant_module_price_quotes','tenant_module_price_quotes_quote_id_seq')) ORDER BY 1,2;
SELECT * FROM pg_policies WHERE (schemaname IN ('platform','iam') OR (schemaname='ops' AND tablename='audit_events'))
 AND NOT(schemaname='platform' AND tablename='tenant_module_price_quotes')
 AND NOT(schemaname='ops' AND tablename='audit_events' AND policyname='module_quote_audit_insert') ORDER BY schemaname,tablename,policyname;
-- Ignore only the explicitly added audit INSERT and schema USAGE, not other ACL entries.
SELECT 'audit-acl',e.grantor,e.grantee,e.privilege_type,e.is_grantable FROM pg_class c
 CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl,acldefault('r',c.relowner))) e
 WHERE c.oid='ops.audit_events'::regclass
 AND NOT(e.grantee='upc_billing_executor'::regrole AND e.privilege_type='INSERT' AND NOT e.is_grantable)
 ORDER BY 2,3,4,5;
SELECT 'ops-acl',e.grantor,e.grantee,e.privilege_type,e.is_grantable FROM pg_namespace n
 CROSS JOIN LATERAL aclexplode(COALESCE(n.nspacl,acldefault('n',n.nspowner))) e
 WHERE n.nspname='ops'
 AND NOT(e.grantee='upc_billing_executor'::regrole AND e.privilege_type='USAGE' AND NOT e.is_grantable)
 ORDER BY 2,3,4,5;
SELECT oid,relowner,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid='ops.audit_events'::regclass;
SQL
}
snapshot > "$tmp/prior"
psql_ci < db/migrations/0129_tenant_module_price_quotes.sql
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
[[ "$(psql_ci -c "SELECT has_schema_privilege('upc_billing_executor','ops','USAGE') AND has_table_privilege('upc_billing_executor','ops.audit_events','INSERT') AND NOT has_table_privilege('upc_billing_executor','ops.audit_events','SELECT,UPDATE,DELETE,TRUNCATE') AND EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='ops' AND tablename='audit_events' AND policyname='module_quote_audit_insert' AND cmd='INSERT' AND roles=ARRAY['upc_billing_executor'::name])")" == t ]]
echo 'PASS audit ACL delta limited to scoped executor INSERT and ops USAGE; historical policies preserved'
echo 'PASS committed 0128 prior fixture: all domain rows, existing platform/IAM functions/OIDs/ACL and table ACL/RLS unchanged'
{ printf 'BEGIN;\n'; awk 'seen{print} /^-- 0129 TEST START$/{seen=1}' "$testfile"; } | psql_ci
snapshot > "$tmp/after-test"
cmp "$tmp/prior" "$tmp/after-test"
echo 'PASS populated upgrade quote tests rolled back without changing prior billing, grants, other domain rows or existing ACL/RLS'
