\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF EXISTS(SELECT 1 FROM iam.role_grants WHERE permission_key='tenant.members.roles.assign') THEN
 RAISE EXCEPTION 'FAIL prototype authority auto-granted'; END IF;
END $guard$;
CREATE ROLE upc_delegated_employee_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_delegated_employee_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_delegated_employee_a,upc_delegated_employee_b;
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('b1000000-0000-0000-0000-000000000099','test','delegated-peer');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000099'),
 ('b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.db_principals VALUES
 ('upc_delegated_employee_a','b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000099'),
 ('upc_delegated_employee_b','b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000001','b4000000-0000-0000-0000-000000000001','delegated-manager-a'),
 ('b0000000-0000-0000-0000-000000000001','b4000000-0000-0000-0000-000000000002','delegated-catalog'),
 ('b0000000-0000-0000-0000-000000000001','b4000000-0000-0000-0000-000000000003','delegated-multiple'),
 ('b0000000-0000-0000-0000-000000000001','b4000000-0000-0000-0000-000000000004','delegated-crm'),
 ('b0000000-0000-0000-0000-000000000001','b4000000-0000-0000-0000-000000000005','delegated-forbidden'),
 ('b0000000-0000-0000-0000-000000000001','b4000000-0000-0000-0000-000000000006','delegated-app'),
 ('b0000000-0000-0000-0000-000000000002','b4000000-0000-0000-0000-000000000011','delegated-manager-b'),
 ('b0000000-0000-0000-0000-000000000002','b4000000-0000-0000-0000-000000000012','delegated-app-b');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['tenant.members.read','tenant.members.roles.read','tenant.members.roles.assign']) p WHERE role_key IN ('delegated-manager-a','delegated-manager-b');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','crm.read','web.analytics.read']) p WHERE role_key='delegated-manager-a';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'app.analytics.read' FROM iam.roles WHERE role_key IN ('delegated-manager-b','delegated-app-b','delegated-app');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'catalog.read' FROM iam.roles WHERE role_key IN ('delegated-catalog','delegated-multiple');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'web.analytics.read' FROM iam.roles WHERE role_key='delegated-multiple';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'crm.read' FROM iam.roles WHERE role_key='delegated-crm';
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'tenant.members.roles.assign' FROM iam.roles WHERE role_key='delegated-forbidden';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id)
 WHERE (m.user_id='b1000000-0000-0000-0000-000000000003' AND r.role_key='delegated-manager-a')
 OR (m.user_id='b1000000-0000-0000-0000-000000000004' AND r.role_key='delegated-manager-b');
SELECT i.invoice_id AS a_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='menu-a' \gset
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000001',:'a_invoice','synthetic','platform','delegation-a-paid',1000,'IRR',clock_timestamp());
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','catalog',true,NULL,'Synthetic delegation');
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000002','app.analytics',true,NULL,'Synthetic delegation B');
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','crm',true,NULL,'Synthetic approved but unpaid CRM');
RESET SESSION AUTHORIZATION;
COMMIT;
