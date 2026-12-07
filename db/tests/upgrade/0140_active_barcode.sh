#!/usr/bin/env bash
# Committed synthetic upgrade, no mutation or new relation from selector.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$tmp/catalog.sql" <<'PY'
from pathlib import Path
import sys
s=Path("db/tests/0133_typed_catalog_attributes.sql").read_text()
i=s.rfind("ROLLBACK;")
assert i>0
Path(sys.argv[1]).write_text(s[:i]+"COMMIT;"+s[i+len("ROLLBACK;"):])
PY
p < "$tmp/catalog.sql"
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3;
SELECT * FROM pg_policies ORDER BY schemaname,tablename,policyname;
SELECT * FROM pg_roles ORDER BY rolname;
SQL
}
snapshot > "$tmp/before"
p < db/migrations/0140_active_barcode_selector.sql
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_b;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('00123') WHERE variant_id='d1330000-0000-4000-8000-000000000002')
 OR (SELECT to_jsonb(l) FROM catalog.active_variant_label_by_barcode('00123') l) IS DISTINCT FROM (SELECT to_jsonb(l) FROM catalog.variant_label_by_barcode('00123') l)
 THEN RAISE EXCEPTION 'FAIL committed historical label'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SQL
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
p < db/tests/0140_active_barcode_selector.sql
echo 'PASS committed populated barcode upgrade: prior data, relations, roles, ACL and RLS unchanged; exact active lookup across connections'
