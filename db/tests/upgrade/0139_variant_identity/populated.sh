#!/usr/bin/env bash
# Synthetic committed data, including pre-existing labels and historical orders.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
p() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('catalog.product_identity_attributes') IS NULL AND (SELECT count(*) FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout','basis-fresh-checkout'))=3")" == t ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Reuse the already accepted typed-attribute, barcode, and tenant fixture.
python3 - "$tmp/catalog.sql" <<'PY'
from pathlib import Path
import sys
s=Path("db/tests/0133_typed_catalog_attributes.sql").read_text()
i=s.rfind("ROLLBACK;")
assert i>0 and s.count("ROLLBACK;")==2
Path(sys.argv[1]).write_text(s[:i]+"COMMIT;"+s[i+len("ROLLBACK;"):])
PY
p <"$tmp/catalog.sql"
snapshot() {
 p <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND NOT(schemaname='catalog' AND tablename='product_identity_attributes') ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 p -c "SELECT n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') AND NOT(n.nspname='catalog' AND c.relname='product_identity_attributes') ORDER BY 1,2,3"
}
policies() {
 p -c "SELECT * FROM pg_policies WHERE policyname NOT IN ('product_identity_read','product_identity_insert','product_identity_dependency','variant_identity_create') ORDER BY schemaname,tablename,policyname"
}
roles() { p -c "SELECT * FROM pg_roles ORDER BY rolname"; }
old_facts() {
 p <<'SQL'
SELECT 'product',to_jsonb(x) FROM catalog.products x WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002') ORDER BY tenant_id,product_id;
SELECT 'variant',to_jsonb(x) FROM catalog.variants x WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002') ORDER BY tenant_id,variant_id;
SELECT 'label-variant',to_jsonb(x) FROM catalog.variants x WHERE variant_id IN ('d1330000-0000-4000-8000-000000000001','d1330000-0000-4000-8000-000000000002') ORDER BY tenant_id,variant_id;
SELECT 'label-value',to_jsonb(x) FROM catalog.variant_attribute_values x WHERE variant_id IN ('d1330000-0000-4000-8000-000000000001','d1330000-0000-4000-8000-000000000002') ORDER BY tenant_id,assignment_id;
SELECT 'barcode',to_jsonb(x) FROM catalog.variant_barcodes x ORDER BY tenant_id,barcode_id;
SELECT 'price',to_jsonb(x) FROM catalog.price_entries x ORDER BY tenant_id,price_id;
SELECT 'tier',to_jsonb(x) FROM catalog.price_quantity_tiers x ORDER BY tenant_id,tier_id;
SELECT 'rule',to_jsonb(x) FROM catalog.price_basis_rules x ORDER BY tenant_id,variant_id,target_list_id,revision;
SELECT 'receipt',to_jsonb(x) FROM catalog.price_basis_batch_receipts x ORDER BY tenant_id,request_id;
SELECT 'order',to_jsonb(x) FROM sales.orders x ORDER BY tenant_id,order_id;
SELECT 'item',to_jsonb(x) FROM sales.order_items x ORDER BY tenant_id,order_id,to_jsonb(x)::text;
SELECT 'reservation',to_jsonb(x) FROM inventory.reservations x ORDER BY tenant_id,reservation_id;
SELECT 'stock',to_jsonb(x) FROM inventory.stock_ledger x ORDER BY tenant_id,to_jsonb(x)::text;
SQL
}
snapshot >"$tmp/before"
relations >"$tmp/relations"
policies >"$tmp/policies"
roles >"$tmp/roles"
old_facts >"$tmp/old"
p < db/migrations/0139_variant_combination_identity.sql
snapshot >"$tmp/after"
relations >"$tmp/relations-after"
policies >"$tmp/policies-after"
roles >"$tmp/roles-after"
cmp "$tmp/before" "$tmp/after"
cmp "$tmp/relations" "$tmp/relations-after"
cmp "$tmp/policies" "$tmp/policies-after"
cmp "$tmp/roles" "$tmp/roles-after"
[[ "$(p -c "SELECT relrowsecurity AND relforcerowsecurity AND (SELECT count(*) FROM catalog.product_identity_attributes)=0 FROM pg_class WHERE oid='catalog.product_identity_attributes'::regclass")" == t ]]
[[ "$(p -c "SELECT NOT has_table_privilege('upc_runtime','catalog.product_identity_attributes','INSERT,UPDATE,DELETE,TRUNCATE') AND NOT has_table_privilege('upc_attribute_executor','catalog.product_identity_attributes','UPDATE,DELETE,TRUNCATE')")" == t ]]
echo 'PASS populated identity upgrade: all prior domain rows, relation ACL/RLS, prior policies and roles exactly preserved; one empty forced-RLS dependent mapping'
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
DO $test$
DECLARE v uuid:='d1330000-0000-4000-8000-000000000002'; p uuid; c uuid; w uuid; t uuid:=iam.current_tenant_id(); prior jsonb;
BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id=v;
 SELECT attribute_id INTO STRICT c FROM catalog.attribute_definitions WHERE attribute_key='color';
 SELECT attribute_id INTO STRICT w FROM catalog.attribute_definitions WHERE attribute_key='weight';
 SELECT to_jsonb(x) INTO STRICT prior FROM catalog.variant_label_by_barcode('00123') x;
 IF catalog.configure_product_identity(p,ARRAY[c,w])<>p THEN RAISE EXCEPTION 'FAIL opt-in populated product'; END IF;
 IF prior IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.variant_label_by_barcode('00123') x) THEN RAISE EXCEPTION 'FAIL historical label after configuration'; END IF;
END $test$;
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
# Reconnect after configuration COMMIT; all old canonical facts must stay intact.
old_facts >"$tmp/after-config"; cmp "$tmp/old" "$tmp/after-config"
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_b;
BEGIN;
DO $test$
DECLARE v uuid:='d1330000-0000-4000-8000-000000000002'; p uuid; c uuid; w uuid; nv uuid; prior jsonb;
BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id=v;
 SELECT attribute_id INTO STRICT c FROM catalog.attribute_definitions WHERE attribute_key='color';
 SELECT attribute_id INTO STRICT w FROM catalog.attribute_definitions WHERE attribute_key='weight';
 IF (SELECT count(*) FROM catalog.product_identity_attributes WHERE product_id=p)<>2 THEN RAISE EXCEPTION 'FAIL committed config missing after reconnect'; END IF;
 IF catalog.configure_product_identity(p,ARRAY[w,c])<>p THEN RAISE EXCEPTION 'FAIL config replay'; END IF;
 SELECT to_jsonb(x) INTO STRICT prior FROM catalog.variant_label_by_barcode('00123') x;
 BEGIN
  PERFORM catalog.create_identity_variant(p,'upgrade-dupe','Duplicate',jsonb_build_object(c::text,'White',w::text,'1.250'));
  RAISE EXCEPTION 'FAIL duplicate existing combo after reconnect';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 PERFORM catalog.retire_attribute_option('color','Black');
 BEGIN
  PERFORM catalog.create_identity_variant(p,'upgrade-retired','Retired',jsonb_build_object(c::text,'Black',w::text,'2.00'));
  RAISE EXCEPTION 'FAIL retired option accepted';
 EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Option retired' THEN RAISE; END IF; END;
 nv:=catalog.create_identity_variant(p,'upgrade-new','New identity',jsonb_build_object(c::text,'White',w::text,'2.00'));
 IF (SELECT count(*) FROM catalog.variant_attribute_values WHERE variant_id=nv)<>2 THEN RAISE EXCEPTION 'FAIL new assignments'; END IF;
 IF prior IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.variant_label_by_barcode('00123') x) THEN RAISE EXCEPTION 'FAIL historical label after new variant'; END IF;
END $test$;
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
old_facts >"$tmp/after-create"; cmp "$tmp/old" "$tmp/after-create"
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_a;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM catalog.product_identity_attributes) THEN RAISE EXCEPTION 'FAIL cross tenant read of configured identity'; END IF;
 IF (SELECT variant_id FROM catalog.variant_label_by_barcode('00123')) IS DISTINCT FROM 'd1330000-0000-4000-8000-000000000001'::uuid THEN RAISE EXCEPTION 'FAIL independent tenant barcode'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SQL
[[ "$(p -c "SELECT count(*) FROM catalog.variants WHERE sku='upgrade-new'")" == 1 ]]
[[ "$(p -c "SELECT count(*) FROM catalog.variants WHERE sku IN ('upgrade-dupe','upgrade-retired')")" == 0 ]]
echo 'PASS populated opt-in and separate committed reconnect, duplicate/retired rejection, canonical new variant, cross-tenant barcode; all pre-existing labels, prices, orders, stock and reservations unchanged'
