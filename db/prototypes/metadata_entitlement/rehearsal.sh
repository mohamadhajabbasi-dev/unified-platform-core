#!/usr/bin/env bash
# Execute after SECURITY-INDEPENDENCE-001 in its disposable CI service.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('iam.current_member_permissions()') IS NOT NULL AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_id='b0000000-0000-0000-0000-000000000003')")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(git hash-object 'db/prototypes/delegated_roles/linked_executor_expiry_fixture.sql')" == '6838efb708c754c200fc9d4ef8490043f87b3320' ]]
# Reuse the exact existing historical seed prefix, not its diagnostic assertions/DDL.
# Adapt only the four explicit inputs for a combined four-module synthetic tenant.
python3 - "$tmp/seed.sql" <<'PY'
from pathlib import Path
import sys
source = Path("db/prototypes/delegated_roles/linked_executor_expiry_fixture.sql").read_text()
marker = "\\echo OBSERVED expired approved catalog/CRM/content permit actual link and attribute inserts/updates and article capture/replay"
changes = [
  [
    "INSERT INTO iam.memberships(tenant_id,user_id) VALUES",
    "INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('b1000000-0000-0000-0000-000000000099','test','combined-metadata-peer');\nINSERT INTO iam.memberships(tenant_id,user_id) VALUES",
    1
  ],
  [
    "'content.revisions.capture','platform.billing.read'",
    "'content.revisions.capture','sales.read','sales.shipping.write','platform.billing.read'",
    1
  ],
  [
    "ARRAY['catalog','crm','content']",
    "ARRAY['catalog','crm','content','sales']",
    2
  ],
  [
    "attr:=catalog.register_attribute_definition('history-color','Historical color');",
    "IF sales.register_shipping_method('history-method','Historical method') IS NULL THEN RAISE EXCEPTION 'FAIL historical shipping seed'; END IF;\n attr:=catalog.register_attribute_definition('history-color','Historical color');",
    1
  ]
]
if source.count(marker) != 1:
    raise SystemExit("Unexpected source seed boundary")
seed = source.split(marker)[0]
for old, new, expected in changes:
    if seed.count(old) != expected:
        raise SystemExit("Unexpected seed replacement count: " + old)
    seed = seed.replace(old, new)
if not seed.endswith("RESET SESSION AUTHORIZATION;\n"):
    raise SystemExit("Unexpected seed end")
Path(sys.argv[1]).write_text(seed + "\nCOMMIT;\n")
PY
psql_ci < "$tmp/seed.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
snapshot > "$tmp/prior"
psql_ci < db/prototypes/metadata_entitlement/apply.sql
snapshot > "$tmp/applied"
cmp "$tmp/prior" "$tmp/applied"
echo 'PASS committed grouped patch preserves all prior domain rows'
psql_ci < db/prototypes/metadata_entitlement/acceptance.sql
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND to_regclass('platform.tenant_tariff_versions') IS NULL AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')=6")" == t ]]
echo 'PASS grouped test rollback preserves populated independent baseline; no pricing relation'
