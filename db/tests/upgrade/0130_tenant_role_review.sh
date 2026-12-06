#!/usr/bin/env bash
# Security-only integration after 0129 security; original source 0131 labels retained.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('iam.current_member_permissions()') IS NULL AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND (SELECT count(*) FROM platform.subscriptions)=4")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND NOT(schemaname='iam' AND tablename='permissions') ORDER BY schemaname,tablename
\gexec
SELECT 'permissions',COALESCE(jsonb_agg(to_jsonb(p) ORDER BY permission_key),'[]'::jsonb) FROM iam.permissions p WHERE permission_key<>'tenant.members.roles.read';
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,pg_get_functiondef(p.oid)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('platform','iam') AND p.prokind='f'
 AND NOT(n.nspname='iam' AND p.proname IN ('current_member_permissions','list_tenant_members_for_role_review','list_tenant_roles_for_review')) ORDER BY 1,2,3;
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relrowsecurity,c.relforcerowsecurity,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('platform','iam','ops') AND c.relkind IN ('r','v','S') ORDER BY 1,2;
SELECT * FROM pg_policies WHERE schemaname IN ('platform','iam','ops') ORDER BY schemaname,tablename,policyname;
SELECT n.nspname,c.relname,a.attname,e.grantor,e.grantee,e.privilege_type,e.is_grantable
 FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 -- aclexplode rejects zero-dimensional empty ACL arrays; NULL denotes no column grants.
 CROSS JOIN LATERAL aclexplode(CASE WHEN cardinality(a.attacl)>0 THEN a.attacl ELSE NULL::aclitem[] END) e
 WHERE n.nspname IN ('platform','iam','ops') AND a.attnum>0 AND NOT a.attisdropped
 AND NOT(n.nspname='iam' AND ((c.relname='memberships' AND a.attname IN ('tenant_id','user_id')) OR (c.relname='roles' AND a.attname IN ('tenant_id','role_id','role_key')))
 AND e.grantee='upc_policy_reader'::regrole AND e.privilege_type='SELECT' AND NOT e.is_grantable)
 ORDER BY 1,2,3,4,5,6,7;
SQL
}
# Record the exact explicitly granted column privileges separately. No empty
# ACL is synthesized, and no grantor/grantee/option mismatch is ignored.
reader_column_grants() {
 psql_ci <<'SQL'
SELECT c.relname,a.attname,e.grantor,e.grantee,e.privilege_type,e.is_grantable
 FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 CROSS JOIN LATERAL aclexplode(CASE WHEN cardinality(a.attacl)>0 THEN a.attacl ELSE NULL::aclitem[] END) e
 WHERE n.nspname='iam' AND c.relname IN ('memberships','roles')
 AND a.attnum>0 AND NOT a.attisdropped AND e.grantee='upc_policy_reader'::regrole
 ORDER BY 1,2,3,4,5,6;
SQL
}
reader_column_grants >"$tmp/grants-before"
[[ ! -s "$tmp/grants-before" ]]
snapshot >"$tmp/before"
psql_ci < db/migrations/0130_tenant_role_review.sql
snapshot >"$tmp/after"
cmp "$tmp/before" "$tmp/after"
reader_column_grants >"$tmp/grants-after"
psql_ci <<'SQL' >"$tmp/grants-expected"
SELECT v.relname,v.attname,c.relowner,'upc_policy_reader'::regrole::oid,'SELECT',false
 FROM (VALUES ('memberships','tenant_id'),('memberships','user_id'),('roles','tenant_id'),('roles','role_id'),('roles','role_key')) v(relname,attname)
 JOIN pg_class c ON c.relname=v.relname JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='iam'
 ORDER BY 1,2;
SQL
cmp "$tmp/grants-expected" "$tmp/grants-after"
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM iam.permissions WHERE permission_key='tenant.members.roles.read')=1 AND NOT EXISTS(SELECT 1 FROM iam.role_grants WHERE permission_key='tenant.members.roles.read') AND has_column_privilege('upc_policy_reader','iam.memberships','user_id','SELECT') AND has_column_privilege('upc_policy_reader','iam.roles','role_key','SELECT')")" == t ]]
echo 'PASS 0131 exact prior domain/pricing rows, existing functions, ACL/RLS preserved except explicit permission and five reader column grants'
{ printf 'BEGIN;\n'; awk 'seen{print} /^-- 0131 TEST START$/{seen=1}' db/tests/0130_tenant_role_review.sql; } | psql_ci
snapshot >"$tmp/after-test"
cmp "$tmp/before" "$tmp/after-test"
reader_column_grants >"$tmp/grants-after-test"
cmp "$tmp/grants-expected" "$tmp/grants-after-test"
echo 'PASS 0131 review test rollback preserves populated prior pricing/billing/IAM facts'
