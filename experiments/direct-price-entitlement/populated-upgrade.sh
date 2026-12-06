#!/usr/bin/env bash
# Apply both candidate corrections after a committed real synthetic checkout and temporal price change.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz)') IS NOT NULL AND (SELECT count(*) FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout'))=2 AND NOT EXISTS(SELECT 1 FROM pg_policies WHERE policyname LIKE 'direct_price_paid_%')")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 p -c "SELECT n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
policies() {
 p -c "SELECT * FROM pg_policies WHERE policyname NOT IN ('direct_price_paid_insert','direct_price_paid_update') ORDER BY schemaname,tablename,policyname"
}
roles() {
 p -c "SELECT * FROM pg_roles ORDER BY rolname"
}
snapshot >"$tmp/prior"
relations >"$tmp/relations"
policies >"$tmp/policies"
roles >"$tmp/roles"
p < experiments/direct-price-entitlement/candidate.sql
p < experiments/direct-price-entitlement/post-lock-candidate.sql
snapshot >"$tmp/applied"
relations >"$tmp/relations-applied"
policies >"$tmp/policies-applied"
roles >"$tmp/roles-applied"
cmp "$tmp/prior" "$tmp/applied"
cmp "$tmp/relations" "$tmp/relations-applied"
cmp "$tmp/policies" "$tmp/policies-applied"
cmp "$tmp/roles" "$tmp/roles-applied"
[[ "$(p -c "SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_price_paid_insert','direct_price_paid_update') AND permissive='RESTRICTIVE' AND roles=ARRAY['upc_runtime'::name]")" == 5 ]]
echo 'PASS populated pricing security upgrade: all domain rows, relation ACL/RLS, prior policies and roles exactly preserved'
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
DO $verify$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; c uuid:='e1430000-0000-4000-8000-000000000002'; w uuid:='e1440000-0000-4000-8000-000000000002'; l uuid; o sales.orders%ROWTYPE;
BEGIN
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 IF (SELECT amount FROM catalog.quote_price(v,NULL,10,'in_person')) IS DISTINCT FROM 940000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,c,10,'in_person')) IS DISTINCT FROM 700000::numeric THEN RAISE EXCEPTION 'FAIL quote preserved'; END IF;
 FOR o IN SELECT * FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout') LOOP
  IF sales.create_checkout(o.checkout_key,c,w,l,'in_person',o.reservation_deadline,jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',CASE o.checkout_key WHEN 'bulk-historical-order' THEN 750000 ELSE 700000 END))) IS DISTINCT FROM o.order_id THEN
   RAISE EXCEPTION 'FAIL historical exact replay'; END IF;
 END LOOP;
 IF (SELECT count(*) FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout'))<>2 THEN RAISE EXCEPTION 'FAIL fixture replay count'; END IF;
END $verify$;
ROLLBACK;
RESET SESSION AUTHORIZATION;
SQL
snapshot >"$tmp/after-replay"
cmp "$tmp/prior" "$tmp/after-replay"
echo 'PASS public/private quotes, two exact historical checkout replays and all order/reservation/price/outbox facts preserved'
