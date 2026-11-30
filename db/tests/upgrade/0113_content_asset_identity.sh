#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
sql() { timeout 90s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(sql -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for m in db/migrations/*.sql; do
 [[ "$m" == db/migrations/0113_content_asset_identity.sql ]] && break
 sql < "$m"
done
sql <<'SQL'
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES ('a1130000-0000-0000-0000-000000000101','asset-upgrade-a','Synthetic A'),('a1130000-0000-0000-0000-000000000102','asset-upgrade-b','Synthetic B');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES ('a1130000-0000-0000-0000-000000000101','c1130000-0000-0000-0000-000000000101','Synthetic A','physical'),('a1130000-0000-0000-0000-000000000102','c1130000-0000-0000-0000-000000000101','Synthetic B','physical');
INSERT INTO catalog.product_media(tenant_id,media_id,product_id,kind,storage_ref) VALUES ('a1130000-0000-0000-0000-000000000101','e1130000-0000-0000-0000-000000000101','c1130000-0000-0000-0000-000000000101','image','synthetic/prior'),('a1130000-0000-0000-0000-000000000102','e1130000-0000-0000-0000-000000000101','c1130000-0000-0000-0000-000000000101','image','synthetic/prior');
INSERT INTO content.articles(tenant_id,slug,title,body,cover_asset_ref) VALUES ('a1130000-0000-0000-0000-000000000101','asset-prior','Synthetic','Synthetic','synthetic/prior');
SQL
snapshot() {
 sql <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(%s ORDER BY (%s)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,expr,expr,schemaname,tablename)
 FROM (SELECT schemaname,tablename,CASE WHEN (schemaname,tablename)=('catalog','product_media') THEN 'to_jsonb(t)-''asset_id''' ELSE 'to_jsonb(t)' END AS expr FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' AND (schemaname,tablename)<>('content','assets')) q ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f' ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' AND (n.nspname,c.relname)<>('content','assets') ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies WHERE (schemaname,tablename,policyname)<>('catalog','product_media','media_asset_binding_dormant') ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot > "$tmp/before"
sql < db/migrations/0113_content_asset_identity.sql
[[ "$(sql -c "SELECT count(*) FROM content.assets")" == 0 ]]
[[ "$(sql -c "SELECT count(*) FROM catalog.product_media WHERE asset_id IS NOT NULL")" == 0 ]]
[[ "$(sql -c "SELECT count(*) FROM pg_policies WHERE schemaname='catalog' AND tablename='product_media' AND policyname='media_asset_binding_dormant' AND permissive='RESTRICTIVE' AND cmd='INSERT' AND roles=ARRAY['upc_runtime']::name[] AND with_check='(asset_id IS NULL)'")" == 1 ]]
sql < db/tests/0113_content_asset_identity.sql
snapshot > "$tmp/after"
if ! cmp "$tmp/before" "$tmp/after"; then diff -u "$tmp/before" "$tmp/after" || true; exit 1; fi
echo 'PASS committed pre-0113 upgrade: old rows, references, functions, table ACL/RLS and prior policies unchanged; no backfill; exact restrictive new insert policy'
a='a1130000-0000-0000-0000-000000000101'
b='a1130000-0000-0000-0000-000000000102'
for outcome in COMMIT ROLLBACK; do
 if [[ "$outcome" == COMMIT ]]; then d='d1130000-0000-0000-0000-000000000101'; else d='d1130000-0000-0000-0000-000000000102'; fi
 sql > "$tmp/first" 2>&1 <<SQL &
SET application_name='upc_asset_first';
BEGIN;
SET LOCAL statement_timeout='55s';
INSERT INTO content.assets(tenant_id,asset_id) VALUES('$a','$d');
SELECT pg_sleep(12);
$outcome;
SQL
 first=$!
 ready=0
 for i in {1..100}; do
  if [[ "$(sql -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_asset_first' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]]
 [[ "$(sql -c "SELECT count(*) FROM content.assets WHERE tenant_id='$a' AND asset_id='$d'")" == 0 ]]
 sql > "$tmp/second" 2>&1 <<SQL &
SET application_name='upc_asset_second';
SET statement_timeout='40s';
WITH inserted AS (INSERT INTO content.assets(tenant_id,asset_id) VALUES('$a','$d') ON CONFLICT DO NOTHING RETURNING 1) SELECT count(*) FROM inserted;
SQL
 second=$!
 blocked=0
 for i in {1..100}; do
  if [[ "$(sql -c "SELECT count(*) FROM pg_stat_activity w WHERE w.application_name='upc_asset_second' AND EXISTS(SELECT 1 FROM pg_stat_activity h WHERE h.application_name='upc_asset_first' AND h.pid=ANY(pg_blocking_pids(w.pid)))")" == 1 ]]; then blocked=1; break; fi
  sleep 0.1
 done
 [[ "$blocked" == 1 ]]
 sql -c "SET statement_timeout='3s'; INSERT INTO content.assets(tenant_id,asset_id) VALUES('$b','$d')"
 [[ "$(sql -c "SELECT count(*) FROM content.assets WHERE tenant_id='$b' AND asset_id='$d'")" == 1 ]]
 [[ "$(sql -c "SELECT count(*) FROM content.assets WHERE tenant_id='$a' AND asset_id='$d'")" == 0 ]]
 wait "$first" || { cat "$tmp/first"; exit 1; }
 wait "$second" || { cat "$tmp/second"; exit 1; }
 if [[ "$outcome" == COMMIT ]]; then grep -qx 0 "$tmp/second"; else grep -qx 1 "$tmp/second"; fi
 [[ "$(sql -c "SELECT count(*) FROM content.assets WHERE asset_id='$d'")" == 2 ]]
 echo "PASS synthetic asset identity $outcome: observed unique-key blocker, uncommitted identity invisible, independent tenant commit"
done
snapshot > "$tmp/final"
if ! cmp "$tmp/before" "$tmp/final"; then diff -u "$tmp/before" "$tmp/final" || true; exit 1; fi
[[ "$(sql -c "SELECT count(*) FROM content.assets")" == 4 ]]
echo 'PASS four scoped registrations; pre-existing facts and canonical outbox unchanged; no storage operation'
