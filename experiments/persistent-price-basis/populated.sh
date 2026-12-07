#!/usr/bin/env bash
# Committed populated upgrade and formula/checkout acceptance on separate psql connections.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('catalog.price_basis_rules') IS NULL AND (SELECT count(*) FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout'))=2 AND (SELECT count(*) FROM pg_policies WHERE policyname LIKE 'direct_price_paid_%')=5")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND NOT(schemaname='catalog' AND tablename IN ('price_basis_rules','price_basis_batch_receipts')) ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 p -c "SELECT n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') AND NOT(n.nspname='catalog' AND c.relname IN ('price_basis_rules','price_basis_batch_receipts')) ORDER BY 1,2,3"
}
policies() {
 p -c "SELECT * FROM pg_policies WHERE policyname NOT IN ('price_basis_read','price_basis_insert','price_basis_receipt_read','price_basis_receipt_insert','price_basis_executor_period','price_basis_executor_entry','price_basis_executor_tier') ORDER BY schemaname,tablename,policyname"
}
roles() { p -c "SELECT * FROM pg_roles ORDER BY rolname"; }
old_orders() {
 p <<'SQL'
SELECT to_jsonb(o) FROM sales.orders o WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout') ORDER BY checkout_key;
SELECT to_jsonb(i) FROM sales.order_items i JOIN sales.orders o USING(tenant_id,order_id) WHERE o.checkout_key IN ('bulk-historical-order','bulk-fresh-checkout') ORDER BY o.checkout_key,i.variant_id;
SELECT to_jsonb(r) FROM inventory.reservations r JOIN sales.order_items i USING(tenant_id,reservation_id) JOIN sales.orders o USING(tenant_id,order_id) WHERE o.checkout_key IN ('bulk-historical-order','bulk-fresh-checkout') ORDER BY o.checkout_key,r.reservation_id;
SQL
}
snapshot >"$tmp/before"
relations >"$tmp/relations"
policies >"$tmp/policies"
roles >"$tmp/roles"
old_orders >"$tmp/orders"
[[ -s "$tmp/orders" ]]
p < experiments/persistent-price-basis/candidate.sql
snapshot >"$tmp/after"
relations >"$tmp/relations-after"
policies >"$tmp/policies-after"
roles >"$tmp/roles-after"
cmp "$tmp/before" "$tmp/after"
cmp "$tmp/relations" "$tmp/relations-after"
cmp "$tmp/policies" "$tmp/policies-after"
cmp "$tmp/roles" "$tmp/roles-after"
[[ "$(p -c "SELECT count(*) FROM pg_class WHERE oid IN ('catalog.price_basis_rules'::regclass,'catalog.price_basis_batch_receipts'::regclass) AND relrowsecurity AND relforcerowsecurity")" == 2 ]]
echo 'PASS populated candidate upgrade preserves all existing domain rows, relation ACL/RLS, prior policies and roles; exactly two empty forced-RLS metadata relations'
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; c uuid:='e1430000-0000-4000-8000-000000000002'; wholesale uuid; t uuid:=iam.current_tenant_id();
BEGIN
 IF (SELECT amount FROM catalog.quote_price(v,NULL,10,'in_person')) IS DISTINCT FROM 940000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,c,10,'in_person')) IS DISTINCT FROM 700000::numeric THEN RAISE EXCEPTION 'FAIL pre-configuration quote'; END IF;
 PERFORM catalog.configure_price_basis_rule(v,'discounted','original','percent',-15,10000);
 PERFORM catalog.configure_price_basis_rule(v,'colleague','original','fixed',-123000,10000);
 PERFORM catalog.configure_price_basis_rule(v,'wholesale','original','percent',-30,10000);
 SELECT e.price_id INTO STRICT wholesale FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND l.list_key='wholesale' AND upper_inf(e.valid_during);
 IF catalog.configure_price_basis_tiers(v,1,wholesale,'{"[2,10)":{"kind":"percent","delta":-35},"[10,)":{"kind":"fixed","delta":-530000}}')<>2 THEN RAISE EXCEPTION 'FAIL committed tier configuration'; END IF;
END $test$;
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
old_orders >"$tmp/orders-after-config"
cmp "$tmp/orders" "$tmp/orders-after-config"
# New psql connection after configuration COMMIT.
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; base uuid; t uuid:=iam.current_tenant_id(); result jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM catalog.price_basis_rules WHERE tenant_id=t AND variant_id=v AND revision=2 AND tier_rules='{"[2,10)":{"kind":"percent","delta":-35},"[10,)":{"kind":"fixed","delta":-530000}}'::jsonb) THEN RAISE EXCEPTION 'FAIL tier rules missing after reconnect'; END IF;
 SELECT e.price_id INTO STRICT base FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND l.list_key='original' AND upper_inf(e.valid_during);
 result:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000040',ARRAY[base],'percent',10,'IRR',10000,transaction_timestamp());
 IF (SELECT count(*) FROM jsonb_object_keys(result))<>4 THEN RAISE EXCEPTION 'FAIL committed automatic batch result'; END IF;
END $test$;
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
old_orders >"$tmp/orders-after-adjust"
cmp "$tmp/orders" "$tmp/orders-after-adjust"
# Third connection: verify persisted canonical amounts, exact replay, no extra outbox/audit.
snapshot >"$tmp/before-replay"
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; c uuid:='e1430000-0000-4000-8000-000000000002'; w uuid:='e1440000-0000-4000-8000-000000000002'; t uuid:=iam.current_tenant_id(); base uuid; wholesale uuid; at_time timestamptz; expected jsonb; actual jsonb; l uuid; o sales.orders%ROWTYPE;
BEGIN
 SELECT lower(e.valid_during) INTO STRICT at_time FROM catalog.price_entries e JOIN catalog.price_lists pl USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND pl.list_key='original' AND upper_inf(e.valid_during);
 SELECT e.price_id INTO STRICT base FROM catalog.price_entries e JOIN catalog.price_lists pl USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND pl.list_key='original' AND upper(e.valid_during)=at_time;
 SELECT e.price_id INTO STRICT wholesale FROM catalog.price_entries e JOIN catalog.price_lists pl USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND pl.list_key='wholesale' AND upper_inf(e.valid_during);
 SELECT jsonb_object_agg(old.price_id::text,n.price_id) INTO expected FROM catalog.price_entries old JOIN catalog.price_entries n ON n.tenant_id=old.tenant_id AND n.variant_id=old.variant_id AND n.price_list_id=old.price_list_id AND lower(n.valid_during)=at_time WHERE old.tenant_id=t AND old.variant_id=v AND upper(old.valid_during)=at_time;
 actual:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000040',ARRAY[base],'percent',10,'IRR',10000,at_time);
 IF actual IS DISTINCT FROM expected OR (SELECT count(*) FROM jsonb_object_keys(actual))<>4 THEN RAISE EXCEPTION 'FAIL committed tier request replay'; END IF;
 IF (SELECT array_agg(tier_amount ORDER BY lower(quantity_range)) FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=wholesale) IS DISTINCT FROM ARRAY[790000,680000]::numeric[] THEN RAISE EXCEPTION 'FAIL committed tier amounts'; END IF;
 IF (SELECT amount FROM catalog.quote_price(v,NULL,10,'in_person')) IS DISTINCT FROM 1030000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,c,2,'in_person')) IS DISTINCT FROM 790000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,c,10,'in_person')) IS DISTINCT FROM 680000::numeric THEN RAISE EXCEPTION 'FAIL post-reconnect public/private quote'; END IF;
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 FOR o IN SELECT * FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout') LOOP
  IF sales.create_checkout(o.checkout_key,c,w,l,'in_person',o.reservation_deadline,jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',CASE o.checkout_key WHEN 'bulk-historical-order' THEN 750000 ELSE 700000 END))) IS DISTINCT FROM o.order_id THEN RAISE EXCEPTION 'FAIL historical exact replay after formula'; END IF;
 END LOOP;
 BEGIN
  PERFORM sales.create_checkout('basis-stale-checkout',c,w,l,'in_person',clock_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',700000)));
  RAISE EXCEPTION 'FAIL stale configured checkout';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Price changed; refresh checkout' THEN RAISE; END IF;
 END;
END $test$;
RESET SESSION AUTHORIZATION;
SQL
snapshot >"$tmp/after-replay"
cmp "$tmp/before-replay" "$tmp/after-replay"
[[ "$(p -c "SELECT count(*) FROM catalog.price_basis_batch_receipts WHERE request_id='e1460000-0000-4000-8000-000000000040'")" == 1 ]]
echo 'PASS committed tier formula and calculation across separate connections, replay and stale checkout leave all existing rows and audit/outbox unchanged'
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE l uuid; o uuid; v uuid:='e1410000-0000-4000-8000-000000000002';
BEGIN
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 o:=sales.create_checkout('basis-fresh-checkout','e1430000-0000-4000-8000-000000000002','e1440000-0000-4000-8000-000000000002',l,'in_person',clock_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',680000)));
 IF NOT EXISTS(SELECT 1 FROM sales.order_items WHERE order_id=o AND price_kind_snapshot='wholesale' AND unit_price=680000 AND original_unit_price=1210000 AND price_tier_id IS NOT NULL) THEN RAISE EXCEPTION 'FAIL configured fresh checkout snapshot'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SQL
old_orders >"$tmp/orders-after-checkout"
cmp "$tmp/orders" "$tmp/orders-after-checkout"
echo 'PASS new canonical configured wholesale checkout snapshot; both historical orders/items/reservations preserved exactly'
