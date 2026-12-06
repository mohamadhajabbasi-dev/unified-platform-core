#!/usr/bin/env bash
# Continue eleven-writer disposable CI database, never an operational DB.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('platform.tenant_module_price_quotes') IS NULL AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')=6 AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid')=5")" == t ]]
[[ "$(git hash-object 'db/migrations/0020_four_prices.sql')" == 'a026e986e803d409d3989e2e965a8af0199e2939' ]]
[[ "$(git hash-object 'db/migrations/0064_service_queues.sql')" == 'c2b35f2f456cc1af973ed1eae401f32a2da5d857' ]]
fixture=db/prototypes/metadata_entitlement/shared_fixture.sql
awk '/^\\echo SHARED_ACCEPTANCE_START$/{exit} {print}' "$fixture" > "$tmp/seed.sql"
awk 'seen{print} /^\\echo SHARED_ACCEPTANCE_START$/{seen=1}' "$fixture" > "$tmp/accept.sql"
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
psql_ci < db/prototypes/metadata_entitlement/shared_apply.sql
snapshot > "$tmp/applied"
cmp "$tmp/prior" "$tmp/applied"
psql_ci < "$tmp/accept.sql"
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
[[ "$(psql_ci -c "SELECT to_regclass('platform.tenant_module_price_quotes') IS NULL AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')=6 AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid')=5 AND (SELECT count(*) FROM pg_policies WHERE policyname='candidate_shared_metadata_insert_paid')=2")" == t ]]
echo 'PASS shared candidate preserves full populated baseline and prior eleven-writer candidate'
