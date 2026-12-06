\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_paid_menu_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_paid_menu_staff LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_paid_menu_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_paid_menu_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_paid_menu_admin,upc_paid_menu_staff;
GRANT upc_runtime TO upc_paid_menu_a,upc_paid_menu_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('b0000000-0000-0000-0000-000000000001','bill-a','Synthetic A'),('b0000000-0000-0000-0000-000000000002','bill-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1000000-0000-0000-0000-000000000001','test','bill-admin'),('b1000000-0000-0000-0000-000000000002','test','bill-staff'),
 ('b1000000-0000-0000-0000-000000000003','test','bill-a'),('b1000000-0000-0000-0000-000000000004','test','bill-b');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES
 ('upc_paid_menu_admin','b1000000-0000-0000-0000-000000000001',true),('upc_paid_menu_staff','b1000000-0000-0000-0000-000000000002',false);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000003'),
 ('b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.db_principals VALUES
 ('upc_paid_menu_a','b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000003'),
 ('upc_paid_menu_b','b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.roles(tenant_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000001','billing-reader'),('b0000000-0000-0000-0000-000000000002','billing-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'platform.billing.read' FROM iam.roles WHERE role_key='billing-reader';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='billing-reader';
CREATE ROLE upc_paid_menu_unmapped LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_paid_menu_unmapped;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND permission_key='platform.billing.read';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $$
DECLARE ta uuid:='b0000000-0000-0000-0000-000000000001'; tb uuid:='b0000000-0000-0000-0000-000000000002';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date; sa uuid; sb uuid; expired_b uuid; ia uuid; ib uuid; ie uuid;
BEGIN
 sa:=platform.create_subscription(ta,'menu-a',d,d+30,'Synthetic menu A',1000,'IRR');
 sb:=platform.create_subscription(tb,'menu-b',d,d+30,'Synthetic menu B',2000,'IRR');
 expired_b:=platform.create_subscription(tb,'menu-b-expired',d-60,d-30,'Expired synthetic B',500,'IRR');
 PERFORM platform.specify_purchased_module(ta,sa,'commerce');
 PERFORM platform.specify_purchased_module(ta,sa,'catalog');
 PERFORM platform.specify_purchased_module(tb,sb,'app.analytics');
 PERFORM platform.specify_purchased_module(tb,expired_b,'catalog');
 ia:=platform.issue_subscription_invoice(ta,sa,d+7);
 ib:=platform.issue_subscription_invoice(tb,sb,d+7);
 ie:=platform.issue_subscription_invoice(tb,expired_b,d+7);
 PERFORM platform.record_billing_payment(tb,ib,'synthetic','platform','menu-b-paid',2000,'IRR',clock_timestamp());
 PERFORM platform.record_billing_payment(tb,ie,'synthetic','platform','menu-expired-paid',500,'IRR',clock_timestamp());
 PERFORM platform.record_module_decision(ta,'commerce',true,NULL,'Synthetic approval');
 PERFORM platform.record_module_decision(ta,'inventory',true,NULL,'Approved but not purchased');
 PERFORM platform.record_module_decision(tb,'catalog',true,NULL,'Approved but expired purchase');
END $$;
RESET SESSION AUTHORIZATION;

-- 0130 TEST START
DO $test$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
 WHERE p.oid='platform.record_module_decision(uuid,text,boolean,timestamptz,text)'::regprocedure
 AND r.rolname='upc_module_executor' AND p.prosecdef AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
 WHERE p.oid='platform.specify_purchased_module(uuid,uuid,text)'::regprocedure
 AND r.rolname='upc_billing_executor' AND p.prosecdef AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR has_function_privilege('upc_runtime','platform.record_module_decision(uuid,text,boolean,timestamptz,text)','EXECUTE')
 OR has_function_privilege('upc_runtime','platform.specify_purchased_module(uuid,uuid,text)','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL 0130 ownership or execution boundary'; END IF;
END $test$;
SELECT subscription_id AS existing_sid FROM platform.subscriptions WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND request_key='menu-a' \gset
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000001'; s uuid; old uuid;
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+100; m uuid;
BEGIN
 s:=platform.create_subscription(t,'0130-future',d,d+30,'Synthetic future',100,'IRR');
 m:=platform.specify_purchased_module(t,s,'catalog');
 IF platform.specify_purchased_module(t,s,'catalog') IS DISTINCT FROM m
 THEN RAISE EXCEPTION 'FAIL authorized replay'; END IF;
 PERFORM platform.record_module_decision(t,'commerce',false,NULL,'Synthetic disabled');
 PERFORM platform.record_module_decision(t,'commerce',true,NULL,'Synthetic enabled');
END $test$;
-- Existing invoiced scope cannot grow, even for an active authorized caller.
SELECT platform.specify_purchased_module('b0000000-0000-0000-0000-000000000001',:'existing_sid','commerce');
RESET SESSION AUTHORIZATION;
CREATE TEMP TABLE module_existing_fixture AS SELECT subscription_id FROM platform.subscriptions
 WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND request_key='menu-a';
GRANT SELECT ON module_existing_fixture TO upc_paid_menu_admin,upc_paid_menu_staff;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$ BEGIN
 BEGIN PERFORM platform.specify_purchased_module('b0000000-0000-0000-0000-000000000001',(SELECT subscription_id FROM pg_temp.module_existing_fixture),'inventory');
 RAISE EXCEPTION 'FAIL expanded invoiced scope'; EXCEPTION WHEN check_violation THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_staff;
DO $test$ BEGIN
 BEGIN PERFORM platform.record_module_decision('b0000000-0000-0000-0000-000000000001','commerce',false,NULL,'Denied');
 RAISE EXCEPTION 'FAIL staff approval'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM platform.specify_purchased_module('b0000000-0000-0000-0000-000000000001',(SELECT subscription_id FROM pg_temp.module_existing_fixture),'commerce');
 RAISE EXCEPTION 'FAIL staff purchase replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_paid_menu_admin';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$ BEGIN
 BEGIN PERFORM platform.record_module_decision('b0000000-0000-0000-0000-000000000001','commerce',false,NULL,'Denied');
 RAISE EXCEPTION 'FAIL revoked approval'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM platform.specify_purchased_module('b0000000-0000-0000-0000-000000000001',(SELECT subscription_id FROM pg_temp.module_existing_fixture),'commerce');
 RAISE EXCEPTION 'FAIL revoked purchase replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_paid_menu_admin';
DO $test$ BEGIN
 IF (SELECT count(*) FROM platform.subscriptions)<>4 OR (SELECT count(*) FROM platform.subscription_modules)<>5
 OR (SELECT count(*) FROM platform.subscription_invoices)<>3 OR (SELECT count(*) FROM platform.billing_payments)<>2
 OR (SELECT count(*) FROM platform.tenant_module_grants)<>5
 THEN RAISE EXCEPTION 'FAIL historical billing or decisions changed unexpectedly'; END IF;
END $test$;
CREATE ROLE upc_module_employee_a LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_module_employee_a;
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.db_principals VALUES('upc_module_employee_a','b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES('b0000000-0000-0000-0000-000000000001','b2000000-0000-0000-0000-000000000001','employee-diagnostic');
INSERT INTO iam.role_grants VALUES('b0000000-0000-0000-0000-000000000001','b2000000-0000-0000-0000-000000000001','crm.read');
INSERT INTO iam.membership_roles VALUES('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004','b2000000-0000-0000-0000-000000000001');
INSERT INTO crm.customers(tenant_id,display_name) VALUES('b0000000-0000-0000-0000-000000000001','Synthetic CRM A'),('b0000000-0000-0000-0000-000000000002','Synthetic CRM B');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','crm',true,NULL,'Synthetic employee scope A');
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000002','crm',true,NULL,'Synthetic employee scope B');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_module_employee_a;
DO $test$ BEGIN
 IF NOT iam.has_permission('crm.read') OR iam.has_permission('crm.write')
 OR (SELECT array_agg(display_name) FROM crm.customers) IS DISTINCT FROM ARRAY['Synthetic CRM A']::text[]
 THEN RAISE EXCEPTION 'FAIL A employee CRM read'; END IF;
 BEGIN
  INSERT INTO iam.role_grants VALUES('b0000000-0000-0000-0000-000000000001','b2000000-0000-0000-0000-000000000001','crm.write');
  RAISE EXCEPTION 'FAIL employee direct escalation'; EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$ BEGIN
 IF iam.has_permission('crm.read') OR EXISTS(SELECT 1 FROM crm.customers) THEN RAISE EXCEPTION 'FAIL peer employee grant leaked'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $test$ BEGIN
 IF iam.current_user_id() IS DISTINCT FROM 'b1000000-0000-0000-0000-000000000004'::uuid
 OR iam.has_permission('crm.read') OR EXISTS(SELECT 1 FROM crm.customers)
 THEN RAISE EXCEPTION 'FAIL shared user B inherited A permission'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'crm.read' FROM iam.roles WHERE tenant_id='b0000000-0000-0000-0000-000000000002' AND role_key='billing-reader';
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $test$ BEGIN
 IF NOT iam.has_permission('crm.read') OR (SELECT array_agg(display_name) FROM crm.customers) IS DISTINCT FROM ARRAY['Synthetic CRM B']::text[]
 THEN RAISE EXCEPTION 'FAIL independently granted B scope'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.membership_roles WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND user_id='b1000000-0000-0000-0000-000000000004';
SET SESSION AUTHORIZATION upc_module_employee_a;
DO $test$ BEGIN
 IF iam.has_permission('crm.read') OR EXISTS(SELECT 1 FROM crm.customers) OR NOT platform.module_enabled('crm')
 THEN RAISE EXCEPTION 'FAIL role removal or independent module state'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.membership_roles VALUES('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004','b2000000-0000-0000-0000-000000000001');
DELETE FROM iam.memberships WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND user_id='b1000000-0000-0000-0000-000000000004';
SET SESSION AUTHORIZATION upc_module_employee_a;
DO $test$ BEGIN
 IF iam.current_tenant_id() IS NOT NULL OR iam.current_user_id() IS NOT NULL OR iam.has_permission('crm.read')
 OR platform.module_enabled('crm') OR EXISTS(SELECT 1 FROM crm.customers) OR EXISTS(SELECT 1 FROM platform.current_paid_module_status())
 THEN RAISE EXCEPTION 'FAIL deleted membership did not revoke scope'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $test$ BEGIN
 IF NOT iam.has_permission('crm.read') OR (SELECT array_agg(display_name) FROM crm.customers) IS DISTINCT FROM ARRAY['Synthetic CRM B']::text[]
 OR (SELECT array_agg(module_key) FROM platform.current_paid_module_status()) IS DISTINCT FROM ARRAY['app.analytics']::text[]
 THEN RAISE EXCEPTION 'FAIL A revocation affected B'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS 0130 preserved approval/purchase authority, immutable invoiced scope, employee role isolation and membership cascade
