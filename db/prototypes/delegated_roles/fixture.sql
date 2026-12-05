\set ON_ERROR_STOP on
BEGIN;
-- Inject failure in the existing shared audit ledger, proving role mutation
-- and audit append are one transaction. All fixture DDL is rolled back.
CREATE FUNCTION ops.synthetic_delegation_audit_failure() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $fn$
BEGIN
 IF NEW.entity_type='iam.membership_roles' THEN RAISE EXCEPTION 'Synthetic audit failure' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $fn$;
CREATE TRIGGER synthetic_delegation_audit_failure BEFORE INSERT ON ops.audit_events
 FOR EACH ROW EXECUTE FUNCTION ops.synthetic_delegation_audit_failure();
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$ BEGIN
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000002',true);
 RAISE EXCEPTION 'FAIL injected audit failure ignored'; EXCEPTION WHEN check_violation THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.membership_roles WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND user_id='b1000000-0000-0000-0000-000000000099')
 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE entity_type='iam.membership_roles')
 THEN RAISE EXCEPTION 'FAIL audit failure left role or audit'; END IF;
END $test$;
DROP TRIGGER synthetic_delegation_audit_failure ON ops.audit_events;
DROP FUNCTION ops.synthetic_delegation_audit_failure();
-- A target with any administrative grant is not manageable by this prototype.
INSERT INTO iam.membership_roles VALUES('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000005');
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$ BEGIN
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000002',true);
 RAISE EXCEPTION 'FAIL administrative target admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM iam.membership_roles WHERE user_id='b1000000-0000-0000-0000-000000000099';
 RAISE EXCEPTION 'FAIL direct role write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.membership_roles WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND user_id='b1000000-0000-0000-0000-000000000099' AND role_id='b4000000-0000-0000-0000-000000000005';
SET SESSION AUTHORIZATION upc_paid_menu_staff;
DO $test$ BEGIN
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000002',true);
 RAISE EXCEPTION 'FAIL platform staff delegation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
\echo PASS injected audit rollback, administrative target and direct write denial
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$
DECLARE u uuid:='b1000000-0000-0000-0000-000000000099'; r uuid:='b4000000-0000-0000-0000-000000000003'; bad uuid;
BEGIN
 FOREACH bad IN ARRAY ARRAY['b4000000-0000-0000-0000-000000000004','b4000000-0000-0000-0000-000000000005','b4000000-0000-0000-0000-000000000006','b4000000-0000-0000-0000-000000000012']::uuid[] LOOP
  BEGIN PERFORM iam.set_synthetic_member_business_role(u,bad,true); RAISE EXCEPTION 'FAIL forbidden role admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000003',r,true); RAISE EXCEPTION 'FAIL self grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000004',r,true); RAISE EXCEPTION 'FAIL foreign membership'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF NOT iam.set_synthetic_member_business_role(u,r,true) OR iam.set_synthetic_member_business_role(u,r,true) THEN
  RAISE EXCEPTION 'FAIL first grant or no-op retry'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegated_employee_a;
DO $test$ BEGIN
 IF (SELECT array_agg(permission_key ORDER BY permission_key) FROM iam.current_member_permissions()) IS DISTINCT FROM ARRAY['catalog.read','web.analytics.read']::text[]
 THEN RAISE EXCEPTION 'FAIL multi-module employee role'; END IF;
 BEGIN PERFORM iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000002',true); RAISE EXCEPTION 'FAIL employee delegation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegated_employee_b;
DO $test$ BEGIN IF EXISTS(SELECT 1 FROM iam.current_member_permissions()) THEN RAISE EXCEPTION 'FAIL cross tenant leakage'; END IF; END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
SELECT iam.set_synthetic_member_business_role('b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000012',true);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','catalog',false,NULL,'Synthetic disable');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $test$
DECLARE u uuid:='b1000000-0000-0000-0000-000000000099'; r uuid:='b4000000-0000-0000-0000-000000000003';
BEGIN
 BEGIN PERFORM iam.set_synthetic_member_business_role(u,'b4000000-0000-0000-0000-000000000002',true); RAISE EXCEPTION 'FAIL disabled module grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF NOT iam.set_synthetic_member_business_role(u,r,false) OR iam.set_synthetic_member_business_role(u,r,false)
 THEN RAISE EXCEPTION 'FAIL removal while disabled or no-op retry'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegated_employee_a;
DO $test$ BEGIN IF EXISTS(SELECT 1 FROM iam.current_member_permissions()) THEN RAISE EXCEPTION 'FAIL revoked role'; END IF; END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_delegated_employee_b;
DO $test$ BEGIN IF (SELECT array_agg(permission_key) FROM iam.current_member_permissions()) IS DISTINCT FROM ARRAY['app.analytics.read']::text[] THEN RAISE EXCEPTION 'FAIL independent B'; END IF; END $test$;
RESET SESSION AUTHORIZATION;
DO $test$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='iam.membership_roles')<>3
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND actor_user_id='b1000000-0000-0000-0000-000000000003' AND entity_id='b1000000-0000-0000-0000-000000000099' AND related_entity_id='b4000000-0000-0000-0000-000000000003' AND event_type IN ('member-role-assigned','member-role-removed'))<>2
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id='b0000000-0000-0000-0000-000000000002' AND actor_user_id='b1000000-0000-0000-0000-000000000004' AND entity_id='b1000000-0000-0000-0000-000000000099' AND related_entity_id='b4000000-0000-0000-0000-000000000012' AND event_type='member-role-assigned')<>1
 THEN RAISE EXCEPTION 'FAIL exact actor/target/role audit'; END IF;
END $test$;
ROLLBACK;
\echo PASS delegated role prototype: paid/approved multi-module grant, bounded actor scope, no self or foreign/admin grant, removal, independent B and exact shared audit
