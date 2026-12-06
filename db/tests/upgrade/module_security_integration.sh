#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
python3 db/check_migrations.py
[[ "$(git hash-object 'db/migrations/0129_module_post_lock_authorization.sql')" == '59f7ea8d9a56ab74aad13007ee818fad0004b8d6' ]]
[[ "$(git hash-object 'db/migrations/0130_tenant_role_review.sql')" == '8d42c3840120aea0ce893f6a32697a2a814661bb' ]]
[[ "$(git hash-object 'db/tests/0129_module_post_lock_authorization.sql')" == '016e7c647801a71146f08f4de79119a1afd99357' ]]
[[ "$(git hash-object 'db/tests/0130_tenant_role_review.sql')" == 'e6e38bd87dc7cc89829de9cc82c17edeb924aeb9' ]]
[[ "$(git hash-object db/tests/upgrade/0128_current_paid_module_status.sh)" == "0d10ba940b65ad145d0642d4ddb6e4f3db12a716" ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bash db/tests/upgrade/0128_current_paid_module_status.sh
[[ "$(psql_ci -c "SELECT to_regprocedure('platform.current_paid_module_status()') IS NOT NULL AND to_regprocedure('iam.current_member_permissions()') IS NULL AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND (SELECT count(*) FROM platform.subscriptions)=3 AND (SELECT count(*) FROM platform.subscription_modules)=4 AND (SELECT count(*) FROM platform.subscription_invoices)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
relations() {
  psql_ci -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
relations > "$tmp/before"
bash -n db/tests/upgrade/0129_module_post_lock_authorization.sh
bash db/tests/upgrade/0129_module_post_lock_authorization.sh
bash -n db/tests/upgrade/0130_tenant_role_review.sh
bash db/tests/upgrade/0130_tenant_role_review.sh
relations > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND to_regprocedure('iam.current_member_permissions()') IS NOT NULL AND (SELECT count(*) FROM platform.subscriptions)=4 AND (SELECT count(*) FROM platform.subscription_modules)=4 AND (SELECT count(*) FROM platform.subscription_invoices)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
echo "PASS independent numbered security integration: no price authority, same relations, prior facts and security preserved"
