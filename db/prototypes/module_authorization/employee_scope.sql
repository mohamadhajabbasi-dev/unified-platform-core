\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
END $guard$;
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
\echo PASS employee independent roles, shared identity A/B isolation, denied escalation, role removal and membership cascade
