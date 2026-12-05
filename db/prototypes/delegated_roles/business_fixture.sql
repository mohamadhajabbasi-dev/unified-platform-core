\set ON_ERROR_STOP on
BEGIN;
-- New synthetic tenant C. No change to prior committed subscriptions or fixtures.
CREATE ROLE upc_delegate_manager_c LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_delegate_employee_c LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_delegate_manager_c,upc_delegate_employee_c;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('b0000000-0000-0000-0000-000000000003','delegation-c','Synthetic C');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000003'),
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.db_principals VALUES
 ('upc_delegate_manager_c','b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000003'),
 ('upc_delegate_employee_c','b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000021','delegated-manager-c'),
 ('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000022','delegated-business-read-c'),
 ('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000023','delegated-business-write-c'),
 ('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000024','delegated-financial-deny-c');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['tenant.members.read','tenant.members.roles.read','tenant.members.roles.assign','catalog.read','catalog.write','inventory.read','inventory.warehouse.write','sales.read','content.read','content.write','catalog.price.write','sales.payment.record']) p WHERE role_key='delegated-manager-c';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','inventory.read','sales.read','content.read']) p WHERE role_key='delegated-business-read-c';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.write','inventory.warehouse.write','content.write']) p WHERE role_key='delegated-business-write-c';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.price.write','sales.payment.record']) p WHERE role_key='delegated-financial-deny-c';
INSERT INTO iam.membership_roles VALUES('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000021');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'delegation-c',d,d+30,'Synthetic C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','sales','content'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
  PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic C approval');
 END LOOP;
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','delegation-c-paid',1000,'IRR',clock_timestamp());
END $test$;
RESET SESSION AUTHORIZATION;
-- Seed visible facts, not a financial posting or a fabricated checkout path.
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000001','C product','physical'),
 ('b0000000-0000-0000-0000-000000000001','b5000000-0000-0000-0000-000000000002','A product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000011','c-main','C warehouse'),
 ('b0000000-0000-0000-0000-000000000001','b5000000-0000-0000-0000-000000000012','a-main','A warehouse');
INSERT INTO content.articles(tenant_id,article_id,slug,title,body) VALUES
 ('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000021','c-seed','C article','Synthetic body'),
 ('b0000000-0000-0000-0000-000000000001','b5000000-0000-0000-0000-000000000022','a-seed','A article','Synthetic body');
-- Read-only order fixture; no real checkout, payment or inventory mutation.
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES
 ('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000031','Synthetic C customer');
INSERT INTO catalog.price_lists(tenant_id,price_list_id,list_key,currency,name) VALUES
 ('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000041','original','IRR','Synthetic list');
INSERT INTO sales.orders(tenant_id,order_id,customer_id,warehouse_id,price_list_id,checkout_key,channel,currency,created_at,reservation_deadline,created_by) VALUES
 ('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000051','b5000000-0000-0000-0000-000000000031','b5000000-0000-0000-0000-000000000011','b5000000-0000-0000-0000-000000000041','synthetic-delegation-c','offline','IRR',clock_timestamp(),clock_timestamp()+interval '1 hour','b1000000-0000-0000-0000-000000000003');
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM catalog.products) OR EXISTS(SELECT 1 FROM inventory.warehouses)
 OR EXISTS(SELECT 1 FROM content.articles) OR EXISTS(SELECT 1 FROM sales.orders)
 THEN RAISE EXCEPTION 'FAIL unassigned employee sees business data'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_manager_c;
DO $test$ BEGIN
 IF NOT iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000022',true)
 THEN RAISE EXCEPTION 'FAIL business reader assignment'; END IF;
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000024',true);
 RAISE EXCEPTION 'FAIL financial role delegated'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$ BEGIN
 IF (SELECT array_agg(name) FROM catalog.products) IS DISTINCT FROM ARRAY['C product']::text[]
 OR (SELECT array_agg(name) FROM inventory.warehouses) IS DISTINCT FROM ARRAY['C warehouse']::text[]
 OR (SELECT array_agg(title) FROM content.articles) IS DISTINCT FROM ARRAY['C article']::text[]
 OR (SELECT array_agg(order_id) FROM sales.orders) IS DISTINCT FROM ARRAY['b5000000-0000-0000-0000-000000000051']::uuid[]
 THEN RAISE EXCEPTION 'FAIL actual read isolation'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','Forbidden','physical');
 RAISE EXCEPTION 'FAIL reader product insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','forbidden','Forbidden');
 RAISE EXCEPTION 'FAIL reader warehouse insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','forbidden','Forbidden','x');
 RAISE EXCEPTION 'FAIL reader content insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_manager_c;
SELECT iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000023',true);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','b5000000-0000-0000-0000-000000000003','C created product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','c-created','C created warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','c-created','C created article','Synthetic body');
DO $test$ BEGIN
 IF (SELECT count(*) FROM catalog.products)<>2 OR (SELECT count(*) FROM inventory.warehouses)<>2 OR (SELECT count(*) FROM content.articles)<>2
 OR iam.has_permission('catalog.price.write') OR iam.has_permission('sales.payment.record')
 THEN RAISE EXCEPTION 'FAIL actual authorized writes or privileged permissions'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000001','Cross tenant','physical');
 RAISE EXCEPTION 'FAIL cross tenant write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000003','inventory',false,NULL,'Synthetic disable C');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM inventory.warehouses) OR NOT iam.has_permission('inventory.read')
 OR (SELECT count(*) FROM catalog.products)<>2
 THEN RAISE EXCEPTION 'FAIL module disable must gate domain independently of role'; END IF;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','disabled','Disabled');
 RAISE EXCEPTION 'FAIL disabled warehouse write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_manager_c;
SELECT iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000023',false);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$ BEGIN
 IF iam.has_permission('catalog.write') OR iam.has_permission('content.write') OR (SELECT count(*) FROM catalog.products)<>2
 THEN RAISE EXCEPTION 'FAIL role removal must preserve independent read role'; END IF;
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','revoked','Revoked','x');
 RAISE EXCEPTION 'FAIL revoked editor writes'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type='iam.membership_roles')<>3
 OR EXISTS(SELECT 1 FROM iam.membership_roles WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND user_id='b1000000-0000-0000-0000-000000000099' AND role_id='b4000000-0000-0000-0000-000000000023')
 THEN RAISE EXCEPTION 'FAIL exact role audit and removal'; END IF;
END $test$;
ROLLBACK;
\echo PASS business role extension: actual isolated catalog/inventory/content writes, sales read, read-only denial, module disable, role removal and financial denial
