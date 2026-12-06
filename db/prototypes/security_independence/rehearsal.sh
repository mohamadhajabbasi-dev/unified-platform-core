#!/usr/bin/env bash
# SECURITY-INDEPENDENCE-001: run exact unmerged 0130/0131 source on 0128
# without applying 0129. Disposable diagnostic, not a new numbered sequence.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
baseline=b01db616be2f8c954372ee5216c2fb7109c3ce42
git merge-base --is-ancestor "$baseline" HEAD
git diff --exit-code --diff-filter=DMRTUXB "$baseline" HEAD -- db/migrations db/tests
python3 db/check_migrations.py
[[ "$(git hash-object 'db/tests/upgrade/0128_current_paid_module_status.sh')" == '0d10ba940b65ad145d0642d4ddb6e4f3db12a716' ]]
[[ "$(git hash-object 'db/tests/upgrade/0130_module_post_lock_authorization.sh')" == '5ece16c274823e939065a3246d8ff8beca39e06f' ]]
[[ "$(git hash-object 'db/tests/upgrade/0131_tenant_role_review.sh')" == '63a911c6fb1ad3f8890891e1aed1920e0d9a22d4' ]]
[[ "$(git hash-object 'db/migrations/0130_module_post_lock_authorization.sql')" == '59f7ea8d9a56ab74aad13007ee818fad0004b8d6' ]]
[[ "$(git hash-object 'db/migrations/0131_tenant_role_review.sql')" == '8d42c3840120aea0ce893f6a32697a2a814661bb' ]]
[[ "$(git hash-object 'db/tests/0128_current_paid_module_status.sql')" == '47316af7612f90118fdddec49f993c7bf4b47264' ]]
[[ "$(git hash-object 'db/tests/0130_module_post_lock_authorization.sql')" == '016e7c647801a71146f08f4de79119a1afd99357' ]]
[[ "$(git hash-object 'db/tests/0131_tenant_role_review.sql')" == 'e6e38bd87dc7cc89829de9cc82c17edeb924aeb9' ]]

psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Reuse original populated 0128 upgrade. It applies only 0001..0128.
bash db/tests/upgrade/0128_current_paid_module_status.sh
[[ "$(psql_ci -c "SELECT to_regprocedure('platform.current_paid_module_status()') IS NOT NULL AND to_regprocedure('iam.current_member_permissions()') IS NULL AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND (SELECT count(*) FROM platform.subscriptions)=3 AND (SELECT count(*) FROM platform.subscription_modules)=4 AND (SELECT count(*) FROM platform.subscription_invoices)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
# Only the precondition about the price relation is replaced in a temporary copy.
# Original upgrade scripts, paired SQL, snapshot comparisons, race assertions,
# privilege checks, positive controls and rollback tests remain untouched.
python3 - "$tmp" <<'PY'
from pathlib import Path
import sys
dst = Path(sys.argv[1])
cases = [
    ("db/tests/upgrade/0130_module_post_lock_authorization.sh",
     "SELECT to_regclass('platform.tenant_module_price_quotes') IS NOT NULL AND count(*)=13 FROM platform.tenant_module_price_quotes",
     "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL"),
    ("db/tests/upgrade/0131_tenant_role_review.sh",
     "(SELECT count(*) FROM platform.tenant_module_price_quotes)=13",
     "to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL"),
]
for name, old, new in cases:
    source = Path(name).read_bytes()
    old, new = old.encode(), new.encode()
    if source.count(old) != 1:
        raise SystemExit("Expected exactly one pinned baseline precondition: " + name)
    patched = source.replace(old, new, 1)
    if patched.replace(new, old, 1) != source:
        raise SystemExit("Nonreversible precondition adaptation: " + name)
    (dst / Path(name).name).write_bytes(patched)
    print("Adapted only price-presence precondition: " + name)
PY
relations() {
  psql_ci -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
relations > "$tmp/relations-before"
bash -n "$tmp/0130_module_post_lock_authorization.sh"
bash "$tmp/0130_module_post_lock_authorization.sh"
bash -n "$tmp/0131_tenant_role_review.sh"
bash "$tmp/0131_tenant_role_review.sh"
relations > "$tmp/relations-after"
cmp "$tmp/relations-before" "$tmp/relations-after"
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND to_regprocedure('iam.current_member_permissions()') IS NOT NULL AND (SELECT count(*) FROM platform.subscriptions)=4 AND (SELECT count(*) FROM platform.subscription_modules)=4 AND (SELECT count(*) FROM platform.subscription_invoices)=3 AND (SELECT count(*) FROM platform.billing_payments)=2")" == t ]]
echo 'PASS security independence: exact 0130/0131 sources and existing races/role review on populated 0128, no pricing table and unchanged relation set'
