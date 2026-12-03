\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_buy0122_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_buy0122_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_buy0122_a,upc_buy0122_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1220000-0000-0000-0000-000000000001','buy0122-a','Synthetic A'),
 ('a1220000-0000-0000-0000-000000000002','buy0122-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1220000-0000-0000-0000-000000000001','test','buy0122-a'),
 ('b1220000-0000-0000-0000-000000000002','test','buy0122-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1220000-0000-0000-0000-000000000001','b1220000-0000-0000-0000-000000000001'),
 ('a1220000-0000-0000-0000-000000000002','b1220000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_buy0122_a','a1220000-0000-0000-0000-000000000001','b1220000-0000-0000-0000-000000000001'),
 ('upc_buy0122_b','a1220000-0000-0000-0000-000000000002','b1220000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'buy0122-editor' FROM core.tenants WHERE tenant_key IN ('buy0122-a','buy0122-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='buy0122-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','procurement.order.write','catalog.read','inventory.read');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='buy0122-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic purchase authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002') AND p.module_key IN ('procurement','catalog','inventory');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1220000-0000-0000-0000-000000000001','c1220000-0000-0000-0000-000000000001','Synthetic physical A','physical'),
 ('a1220000-0000-0000-0000-000000000002','c1220000-0000-0000-0000-000000000002','Synthetic physical B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1220000-0000-0000-0000-000000000001','d1220000-0000-0000-0000-000000000001','c1220000-0000-0000-0000-000000000001','synthetic-a','A'),
 ('a1220000-0000-0000-0000-000000000002','d1220000-0000-0000-0000-000000000002','c1220000-0000-0000-0000-000000000002','synthetic-b','B');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('a1220000-0000-0000-0000-000000000001','e1220000-0000-0000-0000-000000000001','main','A'),
 ('a1220000-0000-0000-0000-000000000002','e1220000-0000-0000-0000-000000000002','main','B');
SET SESSION AUTHORIZATION upc_buy0122_a;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic A supplier');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_buy0122_b;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic B supplier');
RESET SESSION AUTHORIZATION;
SELECT set_config('upc_test.purchase_a',counterparty_id::text,true) FROM procurement.counterparties WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND party_key='supplier';
SELECT set_config('upc_test.purchase_b',counterparty_id::text,true) FROM procurement.counterparties WHERE tenant_id='a1220000-0000-0000-0000-000000000002' AND party_key='supplier';
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
 WHERE p.oid='procurement.issue_purchase(text,uuid,uuid,text,jsonb)'::regprocedure
 AND r.rolname='upc_procurement_executor' AND p.prosecdef AND p.provolatile='v' AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR NOT has_function_privilege('upc_runtime','procurement.issue_purchase(text,uuid,uuid,text,jsonb)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) x
 WHERE p.oid='procurement.issue_purchase(text,uuid,uuid,text,jsonb)'::regprocedure AND x.grantee=0 AND x.privilege_type='EXECUTE')
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['procurement.purchase_orders','procurement.purchase_items','procurement.counterparties']) r(rel)
 WHERE has_table_privilege('upc_runtime',r.rel,'INSERT,UPDATE,DELETE'))
 OR (SELECT count(*) FROM pg_class WHERE oid IN ('procurement.purchase_orders'::regclass,'procurement.purchase_items'::regclass,'procurement.counterparties'::regclass)
 AND relrowsecurity AND relforcerowsecurity)<>3
 THEN RAISE EXCEPTION 'FAIL purchase owner/ACL/RLS contract'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ DECLARE p uuid; BEGIN
 p:=procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 IF procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100))) IS DISTINCT FROM p
 OR (SELECT count(*) FROM procurement.purchase_orders)<>1 OR (SELECT count(*) FROM procurement.purchase_items)<>1
 OR (SELECT ordered_total FROM procurement.purchase_summary WHERE purchase_id=p) IS DISTINCT FROM 200::numeric
 THEN RAISE EXCEPTION 'FAIL purchase positive replay'; END IF;
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',3,'unit_cost',100))); RAISE EXCEPTION 'FAIL purchase conflicting retry'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-cross-tenant',current_setting('upc_test.purchase_b')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL cross tenant supplier'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-rollback',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100))); RAISE EXCEPTION 'rollback fixture' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 IF (SELECT count(*) FROM procurement.purchase_orders)<>1 THEN RAISE EXCEPTION 'FAIL rollback'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_buy0122_b;
DO $$ DECLARE p uuid; BEGIN
 p:=procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_b')::uuid,'e1220000-0000-0000-0000-000000000002','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000002','quantity',2,'unit_cost',100)));
 IF procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_b')::uuid,'e1220000-0000-0000-0000-000000000002','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000002','quantity',2,'unit_cost',100))) IS DISTINCT FROM p OR (SELECT count(*) FROM procurement.purchase_orders)<>1
 THEN RAISE EXCEPTION 'FAIL independent tenant replay'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND permission_key='procurement.order.write' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND role_key='buy0122-editor');
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL procurement-perm replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-denied-procurement-perm',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL procurement-perm admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'procurement.order.write' FROM iam.roles WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND role_key='buy0122-editor';

INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1220000-0000-0000-0000-000000000001',module_id,false,'b1220000-0000-0000-0000-000000000001','Synthetic 0122 revoke' FROM platform.modules WHERE module_key='procurement';
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL procurement-module replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-denied-procurement-module',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL procurement-module admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1220000-0000-0000-0000-000000000001',module_id,true,'b1220000-0000-0000-0000-000000000001','Synthetic 0122 restore' FROM platform.modules WHERE module_key='procurement';

DELETE FROM iam.role_grants WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND permission_key='catalog.read' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND role_key='buy0122-editor');
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL catalog-perm replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-denied-catalog-perm',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL catalog-perm admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'catalog.read' FROM iam.roles WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND role_key='buy0122-editor';

INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1220000-0000-0000-0000-000000000001',module_id,false,'b1220000-0000-0000-0000-000000000001','Synthetic 0122 revoke' FROM platform.modules WHERE module_key='catalog';
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL catalog-module replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-denied-catalog-module',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL catalog-module admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1220000-0000-0000-0000-000000000001',module_id,true,'b1220000-0000-0000-0000-000000000001','Synthetic 0122 restore' FROM platform.modules WHERE module_key='catalog';

DELETE FROM iam.role_grants WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND permission_key='inventory.read' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND role_key='buy0122-editor');
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL inventory-perm replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-denied-inventory-perm',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL inventory-perm admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'inventory.read' FROM iam.roles WHERE tenant_id='a1220000-0000-0000-0000-000000000001' AND role_key='buy0122-editor';

INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1220000-0000-0000-0000-000000000001',module_id,false,'b1220000-0000-0000-0000-000000000001','Synthetic 0122 revoke' FROM platform.modules WHERE module_key='inventory';
SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL inventory-module replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.issue_purchase('0122-denied-inventory-module',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)));
 RAISE EXCEPTION 'FAIL inventory-module admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1220000-0000-0000-0000-000000000001',module_id,true,'b1220000-0000-0000-0000-000000000001','Synthetic 0122 restore' FROM platform.modules WHERE module_key='inventory';

SET SESSION AUTHORIZATION upc_buy0122_a;
DO $$ BEGIN
 IF procurement.issue_purchase('0122-replay',current_setting('upc_test.purchase_a')::uuid,'e1220000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1220000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100))) IS DISTINCT FROM (SELECT purchase_id FROM procurement.purchase_orders WHERE request_key='0122-replay')
 OR (SELECT count(*) FROM procurement.purchase_orders)<>1 THEN RAISE EXCEPTION 'FAIL restored gate retry'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM procurement.purchase_items WHERE tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002'))<>2
 OR EXISTS(SELECT 1 FROM procurement.goods_receipts WHERE tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002'))
 OR EXISTS(SELECT 1 FROM inventory.stock_ledger WHERE tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002'))
 OR EXISTS(SELECT 1 FROM finance.supplier_invoices WHERE tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002'))
 OR EXISTS(SELECT 1 FROM finance.journal_entries WHERE tenant_id IN ('a1220000-0000-0000-0000-000000000001','a1220000-0000-0000-0000-000000000002'))
 THEN RAISE EXCEPTION 'FAIL rejected purchase changed business facts'; END IF;
END $$;
SELECT count(*) AS upc_base_table_count FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN ('r','p') AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web');
ROLLBACK;
\echo PASS purchase post-lock authorization: owner/ACL/RLS, six gates new and replay, independent tenant, exact retry, rollback and no receipt or financial effect
