\set ON_ERROR_STOP on
BEGIN;
-- Isolated expiry rehearsal; historic paid term is deliberately expired at construction.
-- No time travel, no mutations of existing subscriptions, no new permanent policy.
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
 s:=platform.create_subscription(t,'delegation-expired-c',d-30,d,'Synthetic expired C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','sales','content'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
  PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic C approval');
 END LOOP;
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','delegation-expired-c-paid',1000,'IRR',clock_timestamp());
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

-- Bootstrap historical assignments to model a worker whose roles outlive a subscription.
INSERT INTO iam.membership_roles VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000022'),
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000023');
INSERT INTO iam.role_grants VALUES('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000021','platform.billing.read');
CREATE TEMP TABLE expired_term_original AS
 SELECT to_jsonb(s) AS row_value FROM platform.subscriptions s WHERE request_key='delegation-expired-c';
CREATE TEMP TABLE expired_invoice_original AS
 SELECT to_jsonb(i) AS row_value FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='delegation-expired-c';
CREATE TEMP TABLE expired_payment_original AS
 SELECT to_jsonb(p) AS row_value FROM platform.billing_payments p JOIN platform.subscription_invoices i USING(tenant_id,invoice_id) JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='delegation-expired-c';
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$
DECLARE m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','inventory','sales','content'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m)
  THEN RAISE EXCEPTION 'FAIL expired entitlement fixture %',m; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM platform.current_paid_module_status())
 OR NOT iam.has_permission('catalog.write') OR NOT iam.has_permission('sales.read')
 THEN RAISE EXCEPTION 'FAIL independent roles/expiry baseline'; END IF;
 IF (SELECT count(*) FROM catalog.products)<>1 OR (SELECT count(*) FROM inventory.warehouses)<>1
 OR (SELECT count(*) FROM content.articles)<>1 OR (SELECT count(*) FROM sales.orders)<>1
 THEN RAISE EXCEPTION 'Unexpected baseline: reassess expiry scope'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SAVEPOINT baseline_writes;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','Expired baseline product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','expired-baseline','Expired baseline');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','expired-baseline','Expired baseline','x');
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT baseline_writes;
\echo OBSERVED baseline permits four domain reads and three inserts with expired paid term; writes rolled back
-- Hypothesis ONLY: retain every existing policy, add restrictive runtime gates
-- to four tested base tables. No function/ACL/owner/legacy migration rewrite.
-- Not an approved historic-data access or universal entitlement policy.
CREATE POLICY synthetic_paid_catalog_gate ON catalog.products AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('catalog')) WITH CHECK(platform.has_paid_entitlement('catalog'));
CREATE POLICY synthetic_paid_inventory_gate ON inventory.warehouses AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('inventory')) WITH CHECK(platform.has_paid_entitlement('inventory'));
CREATE POLICY synthetic_paid_content_gate ON content.articles AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('content')) WITH CHECK(platform.has_paid_entitlement('content'));
CREATE POLICY synthetic_paid_sales_gate ON sales.orders AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('sales')) WITH CHECK(platform.has_paid_entitlement('sales'));
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$
BEGIN
 IF EXISTS(SELECT 1 FROM catalog.products) OR EXISTS(SELECT 1 FROM inventory.warehouses)
 OR EXISTS(SELECT 1 FROM content.articles) OR EXISTS(SELECT 1 FROM sales.orders)
 OR NOT iam.has_permission('catalog.write') OR NOT iam.has_permission('sales.read')
 THEN RAISE EXCEPTION 'FAIL expired/unpaid domain restriction or role retention'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','Denied product','physical');
 RAISE EXCEPTION 'FAIL expired product write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','denied','Denied');
 RAISE EXCEPTION 'FAIL expired warehouse write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','denied','Denied','x');
 RAISE EXCEPTION 'FAIL expired content write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM platform.subscriptions) OR EXISTS(SELECT 1 FROM platform.subscription_invoices)
 OR EXISTS(SELECT 1 FROM platform.billing_payments) THEN RAISE EXCEPTION 'FAIL employee billing privacy'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_manager_c;
DO $test$ BEGIN
 IF (SELECT count(*) FROM platform.subscriptions)<>1 OR (SELECT count(*) FROM platform.subscription_invoices)<>1
 OR (SELECT count(*) FROM platform.billing_payments)<>1 THEN RAISE EXCEPTION 'FAIL authorized historical billing visibility'; END IF;
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000022',true);
 RAISE EXCEPTION 'FAIL expired delegation replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
\echo PASS proposed expired gate denies actual reads/inserts, retains IAM and authorized billing history
-- Current unpaid renewal is a NEW immutable term, never a modification of prior terms.
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'delegation-renew-c',d,d+30,'Synthetic renewed C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','sales','content'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
 END LOOP;
 PERFORM platform.issue_subscription_invoice(t,s,d+7);
END $test$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS renewal_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='delegation-renew-c' \gset
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$
BEGIN
 IF EXISTS(SELECT 1 FROM catalog.products) OR EXISTS(SELECT 1 FROM inventory.warehouses)
 OR EXISTS(SELECT 1 FROM content.articles) OR EXISTS(SELECT 1 FROM sales.orders)
 OR NOT iam.has_permission('catalog.write') OR NOT iam.has_permission('sales.read')
 THEN RAISE EXCEPTION 'FAIL expired/unpaid domain restriction or role retention'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','Denied product','physical');
 RAISE EXCEPTION 'FAIL expired product write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','denied','Denied');
 RAISE EXCEPTION 'FAIL expired warehouse write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','denied','Denied','x');
 RAISE EXCEPTION 'FAIL expired content write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
DO $test$ BEGIN IF EXISTS(SELECT 1 FROM platform.current_paid_module_status()) THEN RAISE EXCEPTION 'FAIL unpaid renewal visible as paid'; END IF; END $test$;
RESET SESSION AUTHORIZATION;
\echo PASS unpaid renewal still denied
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000003',:'renewal_invoice','synthetic','platform','delegation-renew-c-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$ BEGIN
 IF (SELECT array_agg(module_key ORDER BY module_key) FROM platform.current_paid_module_status() WHERE approval_enabled)
 IS DISTINCT FROM ARRAY['catalog','content','inventory','sales']::text[]
 OR (SELECT count(*) FROM catalog.products)<>1 OR (SELECT count(*) FROM inventory.warehouses)<>1
 OR (SELECT count(*) FROM content.articles)<>1 OR (SELECT count(*) FROM sales.orders)<>1
 THEN RAISE EXCEPTION 'FAIL paid renewal did not restore existing scoped reads'; END IF;
END $test$;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','Renewed product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000003','renewed','Renewed');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('b0000000-0000-0000-0000-000000000003','renewed','Renewed','x');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000003','catalog',false,NULL,'Synthetic independent approval disabled');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegate_employee_c;
DO $test$ BEGIN
 IF NOT platform.has_paid_entitlement('catalog') OR platform.module_enabled('catalog') OR EXISTS(SELECT 1 FROM catalog.products)
 OR (SELECT count(*) FROM inventory.warehouses)<>2 OR (SELECT count(*) FROM content.articles)<>2
 THEN RAISE EXCEPTION 'FAIL independent paid/approval gates'; END IF;
 BEGIN INSERT INTO catalog.products(tenant_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000003','Disabled product','physical');
 RAISE EXCEPTION 'FAIL paid but unapproved write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $test$ BEGIN IF NOT platform.has_paid_entitlement('app.analytics') OR NOT platform.module_enabled('app.analytics') THEN RAISE EXCEPTION 'FAIL independent B entitlement'; END IF; END $test$;
RESET SESSION AUTHORIZATION;
DO $test$ BEGIN
 IF (SELECT to_jsonb(s) FROM platform.subscriptions s WHERE request_key='delegation-expired-c') IS DISTINCT FROM (SELECT row_value FROM expired_term_original)
 OR (SELECT to_jsonb(i) FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='delegation-expired-c') IS DISTINCT FROM (SELECT row_value FROM expired_invoice_original)
 OR (SELECT to_jsonb(p) FROM platform.billing_payments p JOIN platform.subscription_invoices i USING(tenant_id,invoice_id) JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='delegation-expired-c') IS DISTINCT FROM (SELECT row_value FROM expired_payment_original)
 THEN RAISE EXCEPTION 'FAIL historical term changed on renewal'; END IF;
 IF (SELECT count(*) FROM iam.membership_roles WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND user_id='b1000000-0000-0000-0000-000000000099')<>2
 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type='iam.membership_roles')
 THEN RAISE EXCEPTION 'FAIL renewal altered employee assignments'; END IF;
END $test$;
\echo PASS paid renewal restores scoped access without changing historical billing or IAM; independent approval and B retained
ROLLBACK;
\echo PASS disposable expiry gate rehearsal rolled back all new policies and fixture facts
