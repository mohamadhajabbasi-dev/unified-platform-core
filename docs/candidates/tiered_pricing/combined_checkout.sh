#!/usr/bin/env bash
# Populated upgrade and real checkout against the existing canonical pricing path.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NOT NULL AND to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamp with time zone)') IS NULL AND NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_key='bulk-pair-b')")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Reuse unchanged candidate seed, widening only the disposable fixture's purchased modules.
python3 - "$tmp/fixture.sql" <<'PY'
from pathlib import Path
import sys
s=Path("docs/candidates/bulk_price_adjustment/acceptance.sql").read_text()
marker="CREATE TEMP TABLE bulk_prior AS"
assert s.count(marker)==1
s=s.split(marker)[0]
old="FOREACH m IN ARRAY ARRAY['catalog'] LOOP"
assert s.count(old)==1
s=s.replace(old,"FOREACH m IN ARRAY ARRAY['catalog','inventory','sales','crm'] LOOP")
Path(sys.argv[1]).write_text(s+"\nCOMMIT;\n")
PY
p <"$tmp/fixture.sql"
p <<'SQL'
BEGIN;
GRANT upc_checkout_offline,upc_price_customer_verifier TO upc_bulk_pair_b;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,permission_key FROM iam.roles CROSS JOIN iam.permissions
 WHERE tenant_id='e1390000-0000-4000-8000-000000000002' AND role_key='bulk-pair-writer'
 AND (permission_key LIKE 'sales.%' OR permission_key LIKE 'inventory.%' OR permission_key IN ('crm.read','catalog.price.customer','catalog.price.eligibility.write'))
 ON CONFLICT DO NOTHING;
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES('e1390000-0000-4000-8000-000000000002','e1430000-0000-4000-8000-000000000002','Historical buyer');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES('e1390000-0000-4000-8000-000000000002','e1440000-0000-4000-8000-000000000002','bulk-warehouse','Synthetic warehouse');
SET SESSION AUTHORIZATION upc_bulk_pair_b;
INSERT INTO catalog.price_quantity_tiers(tenant_id,tier_id,price_id,quantity_range,tier_amount) VALUES
(iam.current_tenant_id(),'e1450000-0000-4000-8000-000000000001','e1420000-0000-4000-8000-000000000005',int8range(2,10,'[)'),790000),
(iam.current_tenant_id(),'e1450000-0000-4000-8000-000000000002','e1420000-0000-4000-8000-000000000005',int8range(10,NULL,'[)'),750000);
SELECT catalog.decide_customer_price('e1430000-0000-4000-8000-000000000002','wholesale',true,NULL,'Synthetic wholesale approval');
SELECT inventory.adjust_stock('e1440000-0000-4000-8000-000000000002','e1410000-0000-4000-8000-000000000002',100,'bulk-stock-before','Synthetic');
DO $test$
DECLARE l uuid; o uuid; v uuid:='e1410000-0000-4000-8000-000000000002';
BEGIN
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 IF (SELECT amount FROM catalog.quote_price(v,NULL,10,'in_person')) IS DISTINCT FROM 900000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,'e1430000-0000-4000-8000-000000000002',10,'in_person')) IS DISTINCT FROM 750000::numeric THEN RAISE EXCEPTION 'FAIL original public/private quote'; END IF;
 o:=sales.create_checkout('bulk-historical-order','e1430000-0000-4000-8000-000000000002','e1440000-0000-4000-8000-000000000002',l,'in_person',clock_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',750000)));
 IF NOT EXISTS(SELECT 1 FROM sales.order_items WHERE order_id=o AND price_kind_snapshot='wholesale' AND unit_price=750000 AND original_unit_price=1000000 AND price_tier_id='e1450000-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'FAIL original checkout snapshot'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
COMMIT;
SQL
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(j ORDER BY j::text),''[]''::jsonb) FROM (SELECT to_jsonb(t) AS j FROM %I.%I t) q;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 p -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
orders() {
 p <<'SQL'
SELECT to_jsonb(o) FROM sales.orders o WHERE checkout_key='bulk-historical-order';
SELECT to_jsonb(i) FROM sales.order_items i JOIN sales.orders o USING(tenant_id,order_id) WHERE o.checkout_key='bulk-historical-order' ORDER BY i.variant_id;
SELECT to_jsonb(r) FROM inventory.reservations r JOIN sales.order_items i USING(tenant_id,reservation_id) JOIN sales.orders o USING(tenant_id,order_id) WHERE o.checkout_key='bulk-historical-order' ORDER BY r.reservation_id;
SQL
}
snapshot >"$tmp/before"
relations >"$tmp/relations-before"
orders >"$tmp/old-order"
[[ -s "$tmp/old-order" ]]
p <docs/candidates/bulk_price_adjustment/adjust.sql
p <docs/candidates/dependent_pricing/dependent.sql
p <docs/candidates/tiered_pricing/tiered.sql
snapshot >"$tmp/after"
relations >"$tmp/relations-after"
cmp "$tmp/before" "$tmp/after"
cmp "$tmp/relations-before" "$tmp/relations-after"
echo 'PASS combined populated pricing upgrade, exact all-domain rows and relation inventory preserved'
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
BEGIN;
SELECT catalog.adjust_price_batch(ARRAY['e1420000-0000-4000-8000-000000000002'::uuid,'e1420000-0000-4000-8000-000000000003'::uuid,'e1420000-0000-4000-8000-000000000004'::uuid,'e1420000-0000-4000-8000-000000000005'::uuid],
 'percent',10,'IRR',10000,transaction_timestamp(),
 jsonb_build_object(
 'e1420000-0000-4000-8000-000000000003',jsonb_build_object('basis_price_id','e1420000-0000-4000-8000-000000000002','kind','percent','delta',-15),
 'e1420000-0000-4000-8000-000000000004',jsonb_build_object('basis_price_id','e1420000-0000-4000-8000-000000000002','kind','fixed','delta',-123000),
 'e1420000-0000-4000-8000-000000000005',jsonb_build_object('basis_price_id','e1420000-0000-4000-8000-000000000002','kind','percent','delta',-30)),
 jsonb_build_object('e1450000-0000-4000-8000-000000000001',740000,'e1450000-0000-4000-8000-000000000002',700000));
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
orders >"$tmp/order-after-price"
cmp "$tmp/old-order" "$tmp/order-after-price"
snapshot >"$tmp/before-stale"
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE l uuid; v uuid:='e1410000-0000-4000-8000-000000000002'; c uuid:='e1430000-0000-4000-8000-000000000002'; w uuid:='e1440000-0000-4000-8000-000000000002'; prior sales.orders%ROWTYPE;
BEGIN
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 SELECT * INTO STRICT prior FROM sales.orders WHERE checkout_key='bulk-historical-order';
 IF (SELECT amount FROM catalog.quote_price(v,NULL,10,'in_person')) IS DISTINCT FROM 940000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,c,2,'in_person')) IS DISTINCT FROM 740000::numeric OR
 (SELECT amount FROM catalog.quote_price(v,c,10,'in_person')) IS DISTINCT FROM 700000::numeric THEN RAISE EXCEPTION 'FAIL public/private quote after combined adjustment'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.price_quantity_tiers WHERE tier_id='e1450000-0000-4000-8000-000000000002' AND tier_amount=750000 AND price_id='e1420000-0000-4000-8000-000000000005') THEN RAISE EXCEPTION 'FAIL historical tier'; END IF;
 IF sales.create_checkout(prior.checkout_key,c,w,l,'in_person',prior.reservation_deadline,jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',750000))) IS DISTINCT FROM prior.order_id THEN RAISE EXCEPTION 'FAIL historical exact checkout replay'; END IF;
 BEGIN
  PERFORM sales.create_checkout('bulk-stale-checkout',c,w,l,'in_person',clock_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',750000)));
  RAISE EXCEPTION 'FAIL stale checkout admitted';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Price changed; refresh checkout' THEN RAISE; END IF;
 END;
END $test$;
RESET SESSION AUTHORIZATION;
SQL
snapshot >"$tmp/after-stale"
cmp "$tmp/before-stale" "$tmp/after-stale"
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE l uuid; o uuid; v uuid:='e1410000-0000-4000-8000-000000000002';
BEGIN
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 o:=sales.create_checkout('bulk-fresh-checkout','e1430000-0000-4000-8000-000000000002','e1440000-0000-4000-8000-000000000002',l,'in_person',clock_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',700000)));
 IF NOT EXISTS(SELECT 1 FROM sales.order_items WHERE order_id=o AND price_kind_snapshot='wholesale' AND unit_price=700000 AND original_unit_price=1100000 AND price_id<>'e1420000-0000-4000-8000-000000000005' AND price_tier_id IS NOT NULL AND price_tier_id<>'e1450000-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'FAIL fresh checkout snapshot'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SQL
orders >"$tmp/order-after-checkout"
cmp "$tmp/old-order" "$tmp/order-after-checkout"
echo 'PASS combined dependent wholesale tiers, public/private quotes, stale wholesale checkout denied without effects, new tier snapshot and historical order/reservation/replay preserved'
