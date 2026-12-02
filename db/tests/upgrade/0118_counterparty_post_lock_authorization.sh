#!/usr/bin/env bash
set -euo pipefail
: "$PG_CONTAINER"
export LC_ALL=C
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0118_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 117 ]]
awk '/^-- 0118 TEST START$/{exit} {print}' db/tests/0118_counterparty_post_lock_authorization.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
snapshot() {
 psql_ci <<'SQL'
SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,counterparty_id) FROM procurement.counterparties p;
SELECT jsonb_agg(to_jsonb(c) ORDER BY tenant_id,customer_id) FROM crm.customers c;
SELECT jsonb_agg(to_jsonb(e) ORDER BY tenant_id,event_id) FROM ops.audit_events e;
SELECT jsonb_agg(to_jsonb(g) ORDER BY tenant_id,role_id,permission_key) FROM iam.role_grants g;
SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g;
SELECT oid,proowner,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE oid='procurement.register_counterparty(text,uuid,text)'::regprocedure;
SELECT oid,relowner,relacl,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid IN ('procurement.counterparties'::regclass,'crm.customers'::regclass) ORDER BY oid;
SELECT schemaname,tablename,policyname,roles,cmd,qual,with_check FROM pg_policies WHERE schemaname IN ('procurement','crm') ORDER BY schemaname,tablename,policyname;
SELECT pg_get_functiondef('procurement.require_access(text)'::regprocedure);
SELECT count(*) FROM information_schema.tables WHERE table_type='BASE TABLE' AND table_schema NOT IN ('pg_catalog','information_schema');
SQL
}
[[ "$(psql_ci -c "SELECT count(*) FROM procurement.counterparties")" == 3 ]]
snapshot > "$tmp/before"
psql_ci < db/migrations/0118_counterparty_post_lock_authorization.sql
snapshot > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS committed 0118 upgrade: three existing party records, CRM rows, audits, grants, function identity/ACL and RLS preserved'
# Run the exact original diagnostic unchanged on independent synthetic tenant IDs.
bash db/tests/concurrency/counterparty_authorization.sh
