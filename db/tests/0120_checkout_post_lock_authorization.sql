\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_checkout0120_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_checkout0120_b LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_checkout0120_reader LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_checkout0120_a,upc_checkout0120_b,upc_checkout0120_reader;
GRANT upc_checkout_offline TO upc_checkout0120_a,upc_checkout0120_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1200000-0000-0000-0000-000000000001','checkout0120-a','Synthetic A'),
 ('a1200000-0000-0000-0000-000000000002','checkout0120-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1200000-0000-0000-0000-000000000001','test','checkout0120-a'),
 ('b1200000-0000-0000-0000-000000000002','test','checkout0120-b'),
 ('b1200000-0000-0000-0000-000000000003','test','checkout0120-reader');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1200000-0000-0000-0000-000000000001','b1200000-0000-0000-0000-000000000001'),
 ('a1200000-0000-0000-0000-000000000002','b1200000-0000-0000-0000-000000000002'),
 ('a1200000-0000-0000-0000-000000000001','b1200000-0000-0000-0000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_checkout0120_a','a1200000-0000-0000-0000-000000000001','b1200000-0000-0000-0000-000000000001'),
 ('upc_checkout0120_b','a1200000-0000-0000-0000-000000000002','b1200000-0000-0000-0000-000000000002'),
 ('upc_checkout0120_reader','a1200000-0000-0000-0000-000000000001','b1200000-0000-0000-0000-000000000003');
INSERT INTO iam.roles(tenant_id,role_key) VALUES
 ('a1200000-0000-0000-0000-000000000001','checkout0120-editor'),
 ('a1200000-0000-0000-0000-000000000002','checkout0120-editor'),
 ('a1200000-0000-0000-0000-000000000001','checkout0120-reader');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='checkout0120-editor' AND p.permission_key LIKE 'inventory.%';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'inventory.read' FROM iam.roles WHERE role_key='checkout0120-reader';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id)
 WHERE (m.user_id='b1200000-0000-0000-0000-000000000003' AND r.role_key='checkout0120-reader')
 OR (m.user_id<>'b1200000-0000-0000-0000-000000000003' AND r.role_key='checkout0120-editor');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1200000-0000-0000-0000-000000000001','Synthetic test'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('checkout0120-a','checkout0120-b') AND m.module_key='inventory';
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1200000-0000-0000-0000-000000000001','c1200000-0000-0000-0000-000000000001','A','physical'),
 ('a1200000-0000-0000-0000-000000000002','c1200000-0000-0000-0000-000000000002','B','physical'),
 ('a1200000-0000-0000-0000-000000000001','c1200000-0000-0000-0000-000000000003','Digital','digital');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1200000-0000-0000-0000-000000000001','d1200000-0000-0000-0000-000000000001','c1200000-0000-0000-0000-000000000001','stock-a','A'),
 ('a1200000-0000-0000-0000-000000000002','d1200000-0000-0000-0000-000000000002','c1200000-0000-0000-0000-000000000002','stock-b','B'),
 ('a1200000-0000-0000-0000-000000000001','d1200000-0000-0000-0000-000000000003','c1200000-0000-0000-0000-000000000003','digital-a','Digital');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('a1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','main','A'),
 ('a1200000-0000-0000-0000-000000000002','e1200000-0000-0000-0000-000000000002','main','B');

GRANT upc_payment_recorder TO upc_checkout0120_a;
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='checkout0120-editor' AND (p.permission_key LIKE 'sales.%' OR p.permission_key IN ('crm.read','catalog.read'));
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'sales.read' FROM iam.roles WHERE role_key='checkout0120-reader';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1200000-0000-0000-0000-000000000001','Synthetic sales test'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('checkout0120-a','checkout0120-b') AND m.module_key IN ('sales','crm','catalog');
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES
 ('a1200000-0000-0000-0000-000000000001','f1200000-0000-0000-0000-000000000001','Synthetic customer A'),
 ('a1200000-0000-0000-0000-000000000002','f1200000-0000-0000-0000-000000000002','Synthetic customer B');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1200000-0000-0000-0000-000000000001','c1200000-0000-0000-0000-000000000004','No stock','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1200000-0000-0000-0000-000000000001','d1200000-0000-0000-0000-000000000004','c1200000-0000-0000-0000-000000000004','no-stock','No stock');
INSERT INTO catalog.price_lists(tenant_id,price_list_id,list_key,currency,name) VALUES
 ('a1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','original','IRR','Synthetic retail');
INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during)
 SELECT 'a1200000-0000-0000-0000-000000000001',v.variant_id,'a2200000-0000-0000-0000-000000000001',1000,tstzrange('2020-01-01 00:00+00',NULL,'[)')
 FROM catalog.variants v WHERE v.tenant_id='a1200000-0000-0000-0000-000000000001';

-- 0120: preserve the existing executor identity and direct-write restrictions.
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
 WHERE p.oid='sales.create_checkout(text,uuid,uuid,uuid,text,timestamptz,jsonb)'::regprocedure AND r.rolname='upc_sales_executor'
 AND p.prosecdef AND p.provolatile='v' AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR NOT has_function_privilege('upc_runtime','sales.create_checkout(text,uuid,uuid,uuid,text,timestamptz,jsonb)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) x
 WHERE p.oid='sales.create_checkout(text,uuid,uuid,uuid,text,timestamptz,jsonb)'::regprocedure AND x.grantee=0 AND x.privilege_type='EXECUTE')
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['sales.orders','sales.order_items','inventory.reservations']) r(rel)
 WHERE has_table_privilege('upc_runtime',r.rel,'INSERT,UPDATE,DELETE'))
 OR (SELECT count(*) FROM pg_class WHERE oid IN ('sales.orders'::regclass,'sales.order_items'::regclass,'inventory.reservations'::regclass)
 AND relrowsecurity AND relforcerowsecurity)<>3
 THEN RAISE EXCEPTION 'FAIL checkout owner/ACL/RLS contract'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_checkout0120_a;
SELECT inventory.adjust_stock('e1200000-0000-0000-0000-000000000001','d1200000-0000-0000-0000-000000000001',10,'checkout0120-receipt','Synthetic receipt');
DO $$ DECLARE o uuid; BEGIN
 o:=sales.create_checkout('checkout0120-replay','f1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','in_person',transaction_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id','d1200000-0000-0000-0000-000000000001','quantity',1,'expected_unit_price',1000)));
 IF sales.create_checkout('checkout0120-replay','f1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','in_person',transaction_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id','d1200000-0000-0000-0000-000000000001','quantity',1,'expected_unit_price',1000))) IS DISTINCT FROM o
 OR (SELECT count(*) FROM sales.orders)<>1 OR (SELECT count(*) FROM inventory.reservations)<>1
 OR (SELECT total FROM sales.order_totals WHERE order_id=o) IS DISTINCT FROM 1000::numeric
 THEN RAISE EXCEPTION 'FAIL positive checkout/replay'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a1200000-0000-0000-0000-000000000001' AND permission_key='sales.checkout';
SET SESSION AUTHORIZATION upc_checkout0120_a;
DO $$ BEGIN
 BEGIN PERFORM sales.create_checkout('checkout0120-replay','f1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','in_person',transaction_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id','d1200000-0000-0000-0000-000000000001','quantity',1,'expected_unit_price',1000)));
 RAISE EXCEPTION 'FAIL permission replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM sales.create_checkout('checkout0120-permission','f1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','in_person',transaction_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id','d1200000-0000-0000-0000-000000000001','quantity',1,'expected_unit_price',1000)));
 RAISE EXCEPTION 'FAIL permission admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'sales.checkout' FROM iam.roles
 WHERE tenant_id='a1200000-0000-0000-0000-000000000001' AND role_key='checkout0120-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a1200000-0000-0000-0000-000000000001',module_id,false,'b1200000-0000-0000-0000-000000000001','Synthetic checkout revoke' FROM platform.modules WHERE module_key='sales';
SET SESSION AUTHORIZATION upc_checkout0120_a;
DO $$ BEGIN
 BEGIN PERFORM sales.create_checkout('checkout0120-replay','f1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','in_person',transaction_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id','d1200000-0000-0000-0000-000000000001','quantity',1,'expected_unit_price',1000)));
 RAISE EXCEPTION 'FAIL module replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM sales.create_checkout('checkout0120-module','f1200000-0000-0000-0000-000000000001','e1200000-0000-0000-0000-000000000001','a2200000-0000-0000-0000-000000000001','in_person',transaction_timestamp()+interval '1 hour',jsonb_build_array(jsonb_build_object('variant_id','d1200000-0000-0000-0000-000000000001','quantity',1,'expected_unit_price',1000)));
 RAISE EXCEPTION 'FAIL module admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM sales.orders WHERE tenant_id='a1200000-0000-0000-0000-000000000001')<>1
 OR (SELECT count(*) FROM sales.order_items WHERE tenant_id='a1200000-0000-0000-0000-000000000001')<>1
 OR (SELECT count(*) FROM inventory.reservations WHERE tenant_id='a1200000-0000-0000-0000-000000000001')<>1
 OR EXISTS(SELECT 1 FROM sales.payments WHERE tenant_id='a1200000-0000-0000-0000-000000000001')
 THEN RAISE EXCEPTION 'FAIL rejected checkout changed domain facts'; END IF;
END $$;
ROLLBACK;
\echo PASS checkout post-lock authorization: owner/ACL/RLS, positive checkout, exact retry, revoked permission/module rejection
