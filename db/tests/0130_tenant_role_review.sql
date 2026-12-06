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
-- 0131 TEST START
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.role_grants WHERE permission_key='tenant.members.roles.read')
 THEN RAISE EXCEPTION 'FAIL role-review permission auto-granted'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
 WHERE p.oid IN ('iam.current_member_permissions()'::regprocedure,'iam.list_tenant_members_for_role_review(uuid,integer)'::regprocedure,'iam.list_tenant_roles_for_review(uuid,integer)'::regprocedure)
 AND (r.rolname<>'upc_policy_reader' OR NOT p.prosecdef OR p.provolatile<>'s' OR p.proconfig IS DISTINCT FROM ARRAY['search_path=pg_catalog']))
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
 WHERE p.oid IN ('iam.current_member_permissions()'::regprocedure,'iam.list_tenant_members_for_role_review(uuid,integer)'::regprocedure,'iam.list_tenant_roles_for_review(uuid,integer)'::regprocedure)
 AND e.grantee=0 AND e.privilege_type='EXECUTE')
 OR has_function_privilege('upc_paid_menu_staff','iam.list_tenant_roles_for_review(uuid,integer)','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL role-review function boundary'; END IF;
END $test$;
-- No tenant-supplied scope; only trusted mapped membership.
CREATE ROLE upc_role_review_peer LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_role_review_peer;
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.db_principals VALUES('upc_role_review_peer','b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000001','review-manager'),
 ('b0000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000002','review-peer'),
 ('b0000000-0000-0000-0000-000000000002','b3000000-0000-0000-0000-000000000003','review-other');
INSERT INTO iam.role_grants VALUES
 ('b0000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000001','tenant.members.read'),
 ('b0000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000002','crm.read'),
 ('b0000000-0000-0000-0000-000000000002','b3000000-0000-0000-0000-000000000003','tenant.members.read'),
 ('b0000000-0000-0000-0000-000000000002','b3000000-0000-0000-0000-000000000003','tenant.members.roles.read');
INSERT INTO iam.membership_roles VALUES
 ('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000003','b3000000-0000-0000-0000-000000000001'),
 ('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000004','b3000000-0000-0000-0000-000000000002'),
 ('b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000004','b3000000-0000-0000-0000-000000000003');
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$ BEGIN
 IF (SELECT array_agg(permission_key) FROM iam.current_member_permissions()) IS DISTINCT FROM ARRAY['tenant.members.read']::text[]
 THEN RAISE EXCEPTION 'FAIL own permissions'; END IF;
 BEGIN PERFORM * FROM iam.list_tenant_members_for_role_review(NULL,10);
 RAISE EXCEPTION 'FAIL personnel-only roster'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM * FROM iam.list_tenant_roles_for_review(NULL,10);
 RAISE EXCEPTION 'FAIL personnel-only catalog'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants VALUES('b0000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000001','tenant.members.roles.read');
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$
DECLARE first_user uuid; first_role uuid;
BEGIN
 IF (SELECT array_agg(permission_key ORDER BY permission_key) FROM iam.current_member_permissions()) IS DISTINCT FROM ARRAY['tenant.members.read','tenant.members.roles.read']::text[]
 OR (SELECT array_agg(user_id ORDER BY user_id) FROM iam.list_tenant_members_for_role_review(NULL,100))
 IS DISTINCT FROM ARRAY['b1000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000004']::uuid[]
 OR (SELECT role_ids FROM iam.list_tenant_members_for_role_review(NULL,100) WHERE user_id='b1000000-0000-0000-0000-000000000004') IS DISTINCT FROM ARRAY['b3000000-0000-0000-0000-000000000002']::uuid[]
 OR (SELECT array_agg(role_key ORDER BY role_key) FROM iam.list_tenant_roles_for_review(NULL,100))
 IS DISTINCT FROM ARRAY['billing-reader','review-manager','review-peer']::text[]
 OR (SELECT permission_keys FROM iam.list_tenant_roles_for_review(NULL,100) WHERE role_key='review-peer') IS DISTINCT FROM ARRAY['crm.read']::text[]
 OR (SELECT permission_keys FROM iam.list_tenant_roles_for_review(NULL,100) WHERE role_key='billing-reader') IS DISTINCT FROM ARRAY[]::text[]
 THEN RAISE EXCEPTION 'FAIL A exact role review'; END IF;
 SELECT user_id INTO first_user FROM iam.list_tenant_members_for_role_review(NULL,1);
 SELECT role_id INTO first_role FROM iam.list_tenant_roles_for_review(NULL,1);
 IF (SELECT count(*) FROM iam.list_tenant_members_for_role_review(first_user,100))<>1
 OR (SELECT count(*) FROM iam.list_tenant_roles_for_review(first_role,100))<>2
 OR EXISTS(SELECT 1 FROM iam.list_tenant_members_for_role_review('ffffffff-ffff-ffff-ffff-ffffffffffff',1))
 THEN RAISE EXCEPTION 'FAIL keyset pagination'; END IF;
 BEGIN PERFORM * FROM iam.list_tenant_roles_for_review(NULL,101);
 RAISE EXCEPTION 'FAIL unbounded catalog'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM * FROM iam.list_tenant_members_for_role_review(NULL,0);
 RAISE EXCEPTION 'FAIL invalid page size'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN INSERT INTO iam.role_grants VALUES('b0000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000001','crm.write');
 RAISE EXCEPTION 'FAIL review grants write authority'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM iam.membership_roles WHERE role_id='b3000000-0000-0000-0000-000000000002';
 RAISE EXCEPTION 'FAIL review grants removal authority'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_role_review_peer;
DO $test$ BEGIN
 IF (SELECT array_agg(permission_key) FROM iam.current_member_permissions()) IS DISTINCT FROM ARRAY['crm.read']::text[]
 THEN RAISE EXCEPTION 'FAIL peer permission'; END IF;
 BEGIN PERFORM * FROM iam.list_tenant_roles_for_review(NULL,10);
 RAISE EXCEPTION 'FAIL peer catalog'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $test$ BEGIN
 IF (SELECT array_agg(permission_key ORDER BY permission_key) FROM iam.current_member_permissions())
 IS DISTINCT FROM ARRAY['platform.billing.read','tenant.members.read','tenant.members.roles.read']::text[]
 OR (SELECT array_agg(role_key ORDER BY role_key) FROM iam.list_tenant_roles_for_review(NULL,100)) IS DISTINCT FROM ARRAY['billing-reader','review-other']::text[]
 OR (SELECT role_ids FROM iam.list_tenant_members_for_role_review(NULL,100)) @> ARRAY['b3000000-0000-0000-0000-000000000002']::uuid[]
 OR (SELECT count(*) FROM iam.list_tenant_members_for_role_review(NULL,100))<>1
 THEN RAISE EXCEPTION 'FAIL independent B shared identity'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_unmapped;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.current_member_permissions()) THEN RAISE EXCEPTION 'FAIL unmapped own permissions'; END IF;
 BEGIN PERFORM * FROM iam.list_tenant_members_for_role_review(NULL,10);
 RAISE EXCEPTION 'FAIL unmapped roster'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
-- Both independent permissions must stay present.
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND role_id='b3000000-0000-0000-0000-000000000001' AND permission_key='tenant.members.read';
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$ BEGIN
 BEGIN PERFORM * FROM iam.list_tenant_roles_for_review(NULL,10);
 RAISE EXCEPTION 'FAIL reviewer without personnel permission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.memberships WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND user_id='b1000000-0000-0000-0000-000000000004';
SET SESSION AUTHORIZATION upc_role_review_peer;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.current_member_permissions()) OR iam.current_tenant_id() IS NOT NULL
 THEN RAISE EXCEPTION 'FAIL revoked membership retains effective permissions'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $test$ BEGIN
 IF (SELECT count(*) FROM iam.list_tenant_members_for_role_review(NULL,100))<>1 OR NOT iam.has_permission('tenant.members.roles.read')
 THEN RAISE EXCEPTION 'FAIL A removal affected B'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS 0131 tenant role review, dual permission, own permission projection, keyset paging, isolation and no assignment authority
