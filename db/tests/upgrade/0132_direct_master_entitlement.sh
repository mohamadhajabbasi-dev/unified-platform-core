#!/usr/bin/env bash
# Exact populated 0131 -> 0132 upgrade; disposable GitHub CI only.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND (SELECT count(*) FROM pg_policies WHERE policyname IN ('candidate_metadata_paid','candidate_metadata_expanded_paid','candidate_shared_metadata_insert_paid'))=13 AND NOT EXISTS(SELECT 1 FROM pg_policies WHERE policyname IN ('direct_master_paid_insert','direct_master_paid_update')) AND NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_id='d1320000-0000-4000-8000-000000000003')")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(git hash-object db/migrations/0132_direct_master_entitlement.sql)" == a7329df4f439ee00d620ec40b477520bb8f5b764 ]]
[[ "$(git hash-object db/tests/0132_direct_master_entitlement.sql)" == 197423a0132fb202c7e13c0af51fa80220741b8b ]]
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 psql_ci -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
psql_ci <<'SQL'
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('d1320000-0000-4000-8000-000000000003','master-upgrade-history','Synthetic committed upgrade');
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000003','Committed product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000003','master-history','Committed warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000003','master-history','Committed article','Synthetic body');
COMMIT;
SQL
snapshot > "$tmp/prior"
relations > "$tmp/relations-prior"
psql_ci < db/migrations/0132_direct_master_entitlement.sql
snapshot > "$tmp/applied"
relations > "$tmp/relations-applied"
cmp "$tmp/prior" "$tmp/applied"
cmp "$tmp/relations-prior" "$tmp/relations-applied"
psql_ci < db/tests/0132_direct_master_entitlement.sql
snapshot > "$tmp/after"
relations > "$tmp/relations-after"
cmp "$tmp/prior" "$tmp/after"
cmp "$tmp/relations-prior" "$tmp/relations-after"
echo "PASS 0132 populated upgrade: historical domain rows and relation inventory preserved; direct master acceptance rolled back"
