\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
 IF (SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_master_paid_insert','direct_master_paid_update') AND permissive='RESTRICTIVE' AND roles=ARRAY['upc_runtime'::name])<>6
 OR EXISTS(SELECT 1 FROM pg_policies WHERE policyname IN ('direct_master_paid_insert','direct_master_paid_update') AND cmd NOT IN ('INSERT','UPDATE'))
 THEN RAISE EXCEPTION 'FAIL direct master policy boundaries'; END IF;
END $$;
CREATE ROLE upc_master_write_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_master_write_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_master_write_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_master_write_admin;
GRANT upc_runtime TO upc_master_write_a,upc_master_write_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('d1320000-0000-4000-8000-000000000001','master-write-a','Synthetic A'),('d1320000-0000-4000-8000-000000000002','master-write-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('d1320000-0000-4000-8000-000000000011','test','master-write-a'),('d1320000-0000-4000-8000-000000000012','test','master-write-b'),('d1320000-0000-4000-8000-000000000013','test','master-write-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_master_write_admin','d1320000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000011'),('d1320000-0000-4000-8000-000000000002','d1320000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_master_write_a','d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000011'),('upc_master_write_b','d1320000-0000-4000-8000-000000000002','d1320000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('d1320000-0000-4000-8000-000000000001','master-writer'),('d1320000-0000-4000-8000-000000000002','master-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.warehouse.write','content.read','content.write','platform.billing.read']) p WHERE role_key='master-writer';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='master-writer';
SET SESSION AUTHORIZATION upc_master_write_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['d1320000-0000-4000-8000-000000000001'::uuid,'d1320000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'master-write-initial',CASE WHEN t='d1320000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='d1320000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','master-write-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','Historical product','physical'),('d1320000-0000-4000-8000-000000000002','Historical product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','master-history','Historical warehouse'),('d1320000-0000-4000-8000-000000000002','master-history','Historical warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000001','master-history','Historical article','Synthetic'),('d1320000-0000-4000-8000-000000000002','master-history','Historical article','Synthetic');
CREATE TEMP VIEW master_write_facts AS
 SELECT 'products'::text AS rel,to_jsonb(x) AS row FROM catalog.products x WHERE tenant_id IN ('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'warehouses',to_jsonb(x) FROM inventory.warehouses x WHERE tenant_id IN ('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'articles',to_jsonb(x) FROM content.articles x WHERE tenant_id IN ('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'outbox',to_jsonb(x) FROM ops.outbox_events x WHERE tenant_id IN ('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'audit',to_jsonb(x) FROM ops.audit_events x WHERE tenant_id IN ('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000002') AND entity_type IN ('catalog.products','inventory.warehouses','content.articles');
CREATE TEMP TABLE master_write_prior AS SELECT * FROM master_write_facts;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $deny$
DECLARE n integer;
BEGIN
 IF platform.has_paid_entitlement('catalog') IS DISTINCT FROM false OR platform.module_enabled('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Invalid expired fixture catalog'; END IF;
 IF (SELECT count(*) FROM catalog.products WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'FAIL historical read catalog'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','New product','physical'); RAISE EXCEPTION 'FAIL expired insert catalog'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE catalog.products SET name='Denied edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001';
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL expired update catalog'; END IF;
 IF platform.has_paid_entitlement('inventory') IS DISTINCT FROM false OR platform.module_enabled('inventory') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Invalid expired fixture inventory'; END IF;
 IF (SELECT count(*) FROM inventory.warehouses WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'FAIL historical read inventory'; END IF;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New warehouse'); RAISE EXCEPTION 'FAIL expired insert inventory'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE inventory.warehouses SET name='Denied edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001';
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL expired update inventory'; END IF;
 IF platform.has_paid_entitlement('content') IS DISTINCT FROM false OR platform.module_enabled('content') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Invalid expired fixture content'; END IF;
 IF (SELECT count(*) FROM content.articles WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'FAIL historical read content'; END IF;
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New article','Synthetic body'); RAISE EXCEPTION 'FAIL expired insert content'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE content.articles SET title='Denied edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001';
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL expired update content'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS((SELECT * FROM master_write_facts EXCEPT ALL SELECT * FROM master_write_prior) UNION ALL (SELECT * FROM master_write_prior EXCEPT ALL SELECT * FROM master_write_facts)) THEN RAISE EXCEPTION 'FAIL expired row/outbox/audit effects'; END IF; END $$;
\echo PASS expired: three insert denials and three zero-row updates, historical reads retained
SET SESSION AUTHORIZATION upc_master_write_admin;
DO $renew$ DECLARE t uuid:='d1320000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text; BEGIN
 s:=platform.create_subscription(t,'master-write-renew',d,d+30,'Synthetic renewal',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP PERFORM platform.specify_purchased_module(t,s,m); END LOOP;
 PERFORM platform.issue_subscription_invoice(t,s,d+7);
END $renew$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS master_renew_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.tenant_id='d1320000-0000-4000-8000-000000000001' AND s.request_key='master-write-renew' \gset
SET SESSION AUTHORIZATION upc_master_write_a;
DO $deny$
DECLARE n integer;
BEGIN
 IF platform.has_paid_entitlement('catalog') IS DISTINCT FROM false OR platform.module_enabled('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Invalid unpaid fixture catalog'; END IF;
 IF (SELECT count(*) FROM catalog.products WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'FAIL historical read catalog'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','New product','physical'); RAISE EXCEPTION 'FAIL unpaid insert catalog'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE catalog.products SET name='Denied edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001';
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL unpaid update catalog'; END IF;
 IF platform.has_paid_entitlement('inventory') IS DISTINCT FROM false OR platform.module_enabled('inventory') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Invalid unpaid fixture inventory'; END IF;
 IF (SELECT count(*) FROM inventory.warehouses WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'FAIL historical read inventory'; END IF;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New warehouse'); RAISE EXCEPTION 'FAIL unpaid insert inventory'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE inventory.warehouses SET name='Denied edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001';
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL unpaid update inventory'; END IF;
 IF platform.has_paid_entitlement('content') IS DISTINCT FROM false OR platform.module_enabled('content') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Invalid unpaid fixture content'; END IF;
 IF (SELECT count(*) FROM content.articles WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'FAIL historical read content'; END IF;
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New article','Synthetic body'); RAISE EXCEPTION 'FAIL unpaid insert content'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE content.articles SET title='Denied edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001';
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL unpaid update content'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS((SELECT * FROM master_write_facts EXCEPT ALL SELECT * FROM master_write_prior) UNION ALL (SELECT * FROM master_write_prior EXCEPT ALL SELECT * FROM master_write_facts)) THEN RAISE EXCEPTION 'FAIL unpaid row/outbox/audit effects'; END IF; END $$;
\echo PASS unpaid: all six write paths denied without historical data changes
SET SESSION AUTHORIZATION upc_master_write_b;
DO $paid$
DECLARE n integer;
BEGIN
 IF NOT platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Invalid paid fixture catalog'; END IF;
 IF (SELECT count(*) FROM catalog.products WHERE tenant_id='d1320000-0000-4000-8000-000000000002')<>1 OR EXISTS(SELECT 1 FROM catalog.products WHERE tenant_id='d1320000-0000-4000-8000-000000000001') THEN RAISE EXCEPTION 'FAIL paid historical scope catalog'; END IF;
 UPDATE catalog.products SET name='Updated history' WHERE tenant_id='d1320000-0000-4000-8000-000000000002'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'FAIL paid update catalog'; END IF;
 INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000002','New product','physical');
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','New product','physical'); RAISE EXCEPTION 'FAIL cross tenant insert catalog'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE catalog.products SET name='Foreign edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'FAIL cross tenant update catalog'; END IF;
 IF NOT platform.has_paid_entitlement('inventory') OR NOT platform.module_enabled('inventory') THEN RAISE EXCEPTION 'Invalid paid fixture inventory'; END IF;
 IF (SELECT count(*) FROM inventory.warehouses WHERE tenant_id='d1320000-0000-4000-8000-000000000002')<>1 OR EXISTS(SELECT 1 FROM inventory.warehouses WHERE tenant_id='d1320000-0000-4000-8000-000000000001') THEN RAISE EXCEPTION 'FAIL paid historical scope inventory'; END IF;
 UPDATE inventory.warehouses SET name='Updated history' WHERE tenant_id='d1320000-0000-4000-8000-000000000002'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'FAIL paid update inventory'; END IF;
 INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000002','master-new','New warehouse');
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New warehouse'); RAISE EXCEPTION 'FAIL cross tenant insert inventory'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE inventory.warehouses SET name='Foreign edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'FAIL cross tenant update inventory'; END IF;
 IF NOT platform.has_paid_entitlement('content') OR NOT platform.module_enabled('content') THEN RAISE EXCEPTION 'Invalid paid fixture content'; END IF;
 IF (SELECT count(*) FROM content.articles WHERE tenant_id='d1320000-0000-4000-8000-000000000002')<>1 OR EXISTS(SELECT 1 FROM content.articles WHERE tenant_id='d1320000-0000-4000-8000-000000000001') THEN RAISE EXCEPTION 'FAIL paid historical scope content'; END IF;
 UPDATE content.articles SET title='Updated history' WHERE tenant_id='d1320000-0000-4000-8000-000000000002'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'FAIL paid update content'; END IF;
 INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000002','master-new','New article','Synthetic body');
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New article','Synthetic body'); RAISE EXCEPTION 'FAIL cross tenant insert content'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE content.articles SET title='Foreign edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'FAIL cross tenant update content'; END IF;
END $paid$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_admin;
SELECT platform.record_billing_payment('d1320000-0000-4000-8000-000000000001',:'master_renew_invoice','synthetic','platform','master-write-renew-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $paid$
DECLARE n integer;
BEGIN
 IF NOT platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Invalid paid fixture catalog'; END IF;
 IF (SELECT count(*) FROM catalog.products WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 OR EXISTS(SELECT 1 FROM catalog.products WHERE tenant_id='d1320000-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'FAIL paid historical scope catalog'; END IF;
 UPDATE catalog.products SET name='Updated history' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'FAIL paid update catalog'; END IF;
 INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','New product','physical');
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000002','New product','physical'); RAISE EXCEPTION 'FAIL cross tenant insert catalog'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE catalog.products SET name='Foreign edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000002'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'FAIL cross tenant update catalog'; END IF;
 IF NOT platform.has_paid_entitlement('inventory') OR NOT platform.module_enabled('inventory') THEN RAISE EXCEPTION 'Invalid paid fixture inventory'; END IF;
 IF (SELECT count(*) FROM inventory.warehouses WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 OR EXISTS(SELECT 1 FROM inventory.warehouses WHERE tenant_id='d1320000-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'FAIL paid historical scope inventory'; END IF;
 UPDATE inventory.warehouses SET name='Updated history' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'FAIL paid update inventory'; END IF;
 INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New warehouse');
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000002','master-new','New warehouse'); RAISE EXCEPTION 'FAIL cross tenant insert inventory'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE inventory.warehouses SET name='Foreign edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000002'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'FAIL cross tenant update inventory'; END IF;
 IF NOT platform.has_paid_entitlement('content') OR NOT platform.module_enabled('content') THEN RAISE EXCEPTION 'Invalid paid fixture content'; END IF;
 IF (SELECT count(*) FROM content.articles WHERE tenant_id='d1320000-0000-4000-8000-000000000001')<>1 OR EXISTS(SELECT 1 FROM content.articles WHERE tenant_id='d1320000-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'FAIL paid historical scope content'; END IF;
 UPDATE content.articles SET title='Updated history' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'FAIL paid update content'; END IF;
 INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000001','master-new','New article','Synthetic body');
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000002','master-new','New article','Synthetic body'); RAISE EXCEPTION 'FAIL cross tenant insert content'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE content.articles SET title='Foreign edit' WHERE tenant_id='d1320000-0000-4000-8000-000000000002'; GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'FAIL cross tenant update content'; END IF;
END $paid$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM master_write_facts WHERE rel='products')<>(SELECT count(*)+2 FROM master_write_prior WHERE rel='products')
 OR (SELECT count(*) FROM master_write_facts WHERE rel='warehouses')<>(SELECT count(*)+2 FROM master_write_prior WHERE rel='warehouses')
 OR (SELECT count(*) FROM master_write_facts WHERE rel='articles')<>(SELECT count(*)+2 FROM master_write_prior WHERE rel='articles')
 OR (SELECT count(*) FROM master_write_facts WHERE rel='outbox' AND row->>'event_kind'='catalog.product.changed')<>(SELECT count(*)+4 FROM master_write_prior WHERE rel='outbox' AND row->>'event_kind'='catalog.product.changed')
 THEN RAISE EXCEPTION 'FAIL paid facts or existing product outbox'; END IF;
END $$;
\echo PASS paid renewal and independent tenant: three inserts and updates each, cross-tenant denial and exact product outbox
CREATE TEMP TABLE master_write_paid AS SELECT * FROM master_write_facts;
DELETE FROM iam.role_grants WHERE tenant_id='d1320000-0000-4000-8000-000000000001' AND permission_key='catalog.write';
SET SESSION AUTHORIZATION upc_master_write_admin;
SELECT platform.record_module_decision('d1320000-0000-4000-8000-000000000001','inventory',false,NULL,'Synthetic approval disabled');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $$ DECLARE n integer; BEGIN
 IF NOT platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog') OR iam.has_permission('catalog.write') OR NOT platform.has_paid_entitlement('inventory') OR platform.module_enabled('inventory') THEN RAISE EXCEPTION 'Invalid independent denial fixture'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','Denied permission','physical'); RAISE EXCEPTION 'FAIL role denial'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE catalog.products SET name='Denied permission' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL role update denial'; END IF;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','denied-approval','Denied'); RAISE EXCEPTION 'FAIL approval denial'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE inventory.warehouses SET name='Denied approval' WHERE tenant_id='d1320000-0000-4000-8000-000000000001'; GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'FAIL approval update denial'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS((SELECT * FROM master_write_facts EXCEPT ALL SELECT * FROM master_write_paid) UNION ALL (SELECT * FROM master_write_paid EXCEPT ALL SELECT * FROM master_write_facts)) THEN RAISE EXCEPTION 'FAIL independent denial effects'; END IF; END $$;
\echo PASS independent existing role/approval controls preserved
ROLLBACK;
\echo PASS direct master acceptance rolled back
