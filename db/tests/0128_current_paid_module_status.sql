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
-- 0128 TEST START
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
   WHERE p.oid='platform.current_paid_module_status()'::regprocedure
   AND r.rolname='upc_policy_reader' AND p.prosecdef AND p.provolatile='s'
   AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a
   WHERE p.oid='platform.current_paid_module_status()'::regprocedure AND a.grantee=0 AND a.privilege_type='EXECUTE')
 OR NOT has_function_privilege('upc_runtime','platform.current_paid_module_status()','EXECUTE')
 OR has_function_privilege('upc_paid_menu_staff','platform.current_paid_module_status()','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL projection ACL or ownership'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM platform.current_paid_module_status()) OR NOT platform.module_enabled('commerce')
 OR platform.has_paid_entitlement('commerce') OR EXISTS(SELECT 1 FROM platform.subscription_modules)
 OR EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL unpaid/approved-only projection or billing disclosure'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $$ BEGIN
 IF (SELECT array_agg(module_key||':'||approval_enabled::text ORDER BY module_key) FROM platform.current_paid_module_status())
  IS DISTINCT FROM ARRAY['app.analytics:false']::text[]
 OR NOT platform.has_paid_entitlement('app.analytics') OR platform.app_eligible()
 OR platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog')
 OR EXISTS(SELECT 1 FROM platform.subscription_modules WHERE tenant_id<>'b0000000-0000-0000-0000-000000000002')
 THEN RAISE EXCEPTION 'FAIL B current vs expired, paid vs approved or isolation'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SELECT invoice_id AS menu_a_invoice FROM platform.subscription_invoices WHERE tenant_id='b0000000-0000-0000-0000-000000000001' \gset
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000001',:'menu_a_invoice','synthetic','platform','menu-a-paid',1000,'IRR',clock_timestamp());
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000002','app.analytics',true,NULL,'B approval');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $$ BEGIN
 IF (SELECT array_agg(module_key||':'||approval_enabled::text ORDER BY module_key) FROM platform.current_paid_module_status())
  IS DISTINCT FROM ARRAY['catalog:false','commerce:true']::text[]
 OR NOT platform.commerce_eligible() OR platform.has_paid_entitlement('inventory')
 OR EXISTS(SELECT 1 FROM platform.subscription_modules)
 OR EXISTS(SELECT 1 FROM platform.billing_payments)
 THEN RAISE EXCEPTION 'FAIL paid modules, approval distinction or billing privacy'; END IF;
 IF EXISTS(SELECT 1 FROM platform.current_paid_module_status() p
  WHERE NOT platform.has_paid_entitlement(p.module_key) OR p.approval_enabled IS DISTINCT FROM platform.module_enabled(p.module_key))
 THEN RAISE EXCEPTION 'FAIL canonical predicate consistency'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $$ BEGIN
 IF (SELECT array_agg(module_key||':'||approval_enabled::text ORDER BY module_key) FROM platform.current_paid_module_status())
  IS DISTINCT FROM ARRAY['app.analytics:true']::text[] OR NOT platform.app_eligible()
 THEN RAISE EXCEPTION 'FAIL independent B approval'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','commerce',false,NULL,'Synthetic disable');
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','catalog',true,NULL,'Synthetic enable');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $$ BEGIN
 IF (SELECT array_agg(module_key||':'||approval_enabled::text ORDER BY module_key) FROM platform.current_paid_module_status())
  IS DISTINCT FROM ARRAY['catalog:true','commerce:false']::text[]
 OR platform.commerce_eligible() OR NOT platform.has_paid_entitlement('commerce')
 THEN RAISE EXCEPTION 'FAIL paid-but-disabled and independent approval changes'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_unmapped;
DO $$ BEGIN
 IF iam.current_tenant_id() IS NOT NULL OR EXISTS(SELECT 1 FROM platform.current_paid_module_status())
 THEN RAISE EXCEPTION 'FAIL unmapped runtime leakage'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_staff;
DO $$ BEGIN
 BEGIN PERFORM platform.current_paid_module_status(); RAISE EXCEPTION 'FAIL staff projection execute';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
-- Synthetic owner simulates expiry, not a runtime mutation.
UPDATE platform.subscriptions SET service_dates=daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-60,(clock_timestamp() AT TIME ZONE 'UTC')::date-30,'[)')
 WHERE tenant_id='b0000000-0000-0000-0000-000000000001';
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM platform.current_paid_module_status()) OR NOT platform.module_enabled('catalog')
 THEN RAISE EXCEPTION 'FAIL expired paid term projection'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $$ BEGIN
 IF (SELECT array_agg(module_key||':'||approval_enabled::text ORDER BY module_key) FROM platform.current_paid_module_status())
 IS DISTINCT FROM ARRAY['app.analytics:true']::text[] THEN RAISE EXCEPTION 'FAIL expiry affected independent B'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.journal_entries) OR EXISTS(SELECT 1 FROM sales.payments)
 THEN RAISE EXCEPTION 'FAIL platform projection affected tenant finance'; END IF;
END $$;
ROLLBACK;
\echo PASS current paid module status: canonical paid and independent approval, unpaid/expired exclusion, billing privacy, unmapped/staff denial and tenant isolation
