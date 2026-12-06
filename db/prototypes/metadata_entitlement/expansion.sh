#!/usr/bin/env bash
# Continue the verified grouped disposable CI database, never an operational DB.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(git hash-object 'db/migrations/0065_category_hierarchy.sql')" == 'c842968fa3f3e0d9bc2063d35d53c783a791ac9e' ]]
[[ "$(git hash-object 'db/migrations/0066_variant_barcodes.sql')" == '0314ef8d86adb79ef11129f06477ecd83a5ba4d0' ]]
[[ "$(git hash-object 'db/migrations/0068_reorder_policy_config.sql')" == '404c2ed67639d88d63e7d81366147833223f1926' ]]
[[ "$(git hash-object 'db/migrations/0077_sla_policies.sql')" == 'e2c2211a85cb609e482e438fb927232c4ff230a3' ]]
[[ "$(git hash-object 'db/migrations/0081_shipping_zones.sql')" == '86f3d81b9ea2d7bc77859d5cce6806d48376ce8f' ]]

[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')=6")" == t ]]
fixture=db/prototypes/metadata_entitlement/expansion_fixture.sql
awk '/^\\echo EXPANSION_ACCEPTANCE_START$/{exit} {print}' "$fixture" > "$tmp/seed.sql"
awk 'seen{print} /^\\echo EXPANSION_ACCEPTANCE_START$/{seen=1}' "$fixture" > "$tmp/accept.sql"
[[ -s "$tmp/seed.sql" && -s "$tmp/accept.sql" ]]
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
psql_ci < db/prototypes/metadata_entitlement/expand.sql
snapshot > "$tmp/applied"
cmp "$tmp/prior" "$tmp/applied"
psql_ci < "$tmp/accept.sql"
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')=6 AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid')=5")" == t ]]
echo 'PASS five-writer expansion preserves full populated baseline and prior six-writer candidate'
