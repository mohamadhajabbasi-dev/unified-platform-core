#!/usr/bin/env bash
# Committed populated upgrade of the option retirement, synthetic PG only.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
dir=docs/candidates/catalog_attribute_lifecycle
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('catalog.extend_attribute_options(text,text[],text[])') IS NOT NULL AND to_regprocedure('catalog.retire_attribute_option(text,text)') IS NULL")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
p <<'SQL'
BEGIN;
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.register_attribute_definition('retirement-upgrade','Existing option','option',ARRAY['X','Y']) AS a \gset
SELECT catalog.set_variant_attribute_value('d1350000-0000-4000-8000-000000000002',:'a','Y');
RESET SESSION AUTHORIZATION;
COMMIT;
SQL
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(j ORDER BY j::text),''[]''::jsonb) FROM (SELECT %s AS j FROM %I.%I t) q;',schemaname||'.'||tablename, CASE WHEN schemaname='catalog' AND tablename='attribute_definitions' THEN 'to_jsonb(t)-''retired_options''' ELSE 'to_jsonb(t)' END,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 p -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
label() {
 p <<'SQL'
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT to_jsonb(t) FROM catalog.variant_label_data('d1350000-0000-4000-8000-000000000002') t;
RESET SESSION AUTHORIZATION;
SQL
}
snapshot >"$tmp/prior"
relations >"$tmp/relations"
label >"$tmp/label"
[[ -s "$tmp/label" ]]
grep -q '"key": "retirement-upgrade"' "$tmp/label"
p < db/migrations/0135_catalog_option_retirement.sql
[[ "$(p -c "SELECT count(*) FROM catalog.attribute_definitions WHERE retired_options<>ARRAY[]::text[]")" == 0 ]]
snapshot >"$tmp/after"
relations >"$tmp/relations-after"
label >"$tmp/label-after"
cmp "$tmp/prior" "$tmp/after"
cmp "$tmp/relations" "$tmp/relations-after"
cmp "$tmp/label" "$tmp/label-after"
p <<'SQL'
BEGIN;
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
DO $$ DECLARE a uuid; BEGIN
 SELECT attribute_id INTO STRICT a FROM catalog.attribute_definitions WHERE attribute_key='retirement-upgrade';
 IF catalog.retire_attribute_option('retirement-upgrade','Y') IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL existing definition retirement'; END IF;
 IF catalog.set_variant_attribute_value('d1350000-0000-4000-8000-000000000002',a,'Y') IS NULL THEN RAISE EXCEPTION 'FAIL existing assignment replay'; END IF;
 IF (SELECT retired_options FROM catalog.attribute_definitions WHERE attribute_id=a) IS DISTINCT FROM ARRAY['Y'] THEN RAISE EXCEPTION 'FAIL retirement state'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variant_attribute_values WHERE attribute_id=a AND value_text='Y') THEN RAISE EXCEPTION 'FAIL prior assignment'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
SQL
[[ "$(p -c "SELECT count(*) FROM catalog.attribute_definitions WHERE retired_options<>ARRAY[]::text[]")" == 0 ]]
snapshot >"$tmp/rollback"
cmp "$tmp/prior" "$tmp/rollback"
echo 'PASS committed populated retirement upgrade, exact existing rows/relations/labels and rollback'
