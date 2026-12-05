#!/usr/bin/env bash
# Committed prior fixture, then 0128; preserve prior rows, existing ACL/RLS and contracts.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for m in db/migrations/*.sql; do
 [[ "$m" == db/migrations/0128_* ]] && break
 psql_ci < "$m"
done
testfile=db/tests/0128_current_paid_module_status.sql
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk '/^-- 0128 TEST START$/{exit} {print}' "$testfile" > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
[[ "$(psql_ci -c "SELECT to_regprocedure('platform.current_paid_module_status()') IS NULL AND (SELECT count(*) FROM platform.subscriptions)=3 AND (SELECT count(*) FROM platform.subscription_modules)=4 AND (SELECT count(*) FROM platform.subscription_invoices)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,pg_get_functiondef(p.oid)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('platform','iam') AND p.prokind='f'
 AND NOT(n.nspname='platform' AND p.proname='current_paid_module_status') ORDER BY 1,2,3;
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relrowsecurity,c.relforcerowsecurity,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('platform','iam') AND c.relkind IN ('r','v','S') ORDER BY 1,2;
SELECT * FROM pg_policies WHERE schemaname IN ('platform','iam') ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/prior"
psql_ci < db/migrations/0128_current_paid_module_status.sql
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
echo 'PASS committed 0127 prior fixture: all domain rows, existing platform/IAM functions/OIDs/ACL and table ACL/RLS unchanged'
{ printf 'BEGIN;\n'; awk 'seen{print} /^-- 0128 TEST START$/{seen=1}' "$testfile"; } | psql_ci
snapshot > "$tmp/after-test"
cmp "$tmp/prior" "$tmp/after-test"
echo 'PASS populated upgrade projection tests rolled back without changing prior billing, grants, other domain rows or existing ACL/RLS'
