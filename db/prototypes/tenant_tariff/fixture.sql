\set ON_ERROR_STOP on
-- Independent disposable UPC only. Existing migrations must already be applied.
-- This script rolls back prototype DDL and all synthetic rows.
BEGIN;
SET LOCAL upc.tariff_prototype='fixture-only';
\ir storage.sql
CREATE ROLE upc_tariff_fixture_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_tariff_fixture_staff LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_tariff_fixture_tenant LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_tariff_approver TO upc_tariff_fixture_admin,upc_tariff_fixture_staff,upc_tariff_fixture_tenant;
GRANT upc_runtime TO upc_tariff_fixture_tenant;
GRANT upc_platform_approver,upc_billing_recorder TO upc_tariff_fixture_admin;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('c8000000-0000-4000-8000-000000000001','tariff-fixture-a','Synthetic A'),
 ('c8000000-0000-4000-8000-000000000002','tariff-fixture-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('c8100000-0000-4000-8000-000000000001','test','tariff-fixture-admin'),
 ('c8100000-0000-4000-8000-000000000002','test','tariff-fixture-staff'),
 ('c8100000-0000-4000-8000-000000000003','test','tariff-fixture-tenant');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES
 ('upc_tariff_fixture_admin','c8100000-0000-4000-8000-000000000001',true),
 ('upc_tariff_fixture_staff','c8100000-0000-4000-8000-000000000002',false),
 ('upc_tariff_fixture_tenant','c8100000-0000-4000-8000-000000000003',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('c8000000-0000-4000-8000-000000000001','c8100000-0000-4000-8000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_tariff_fixture_tenant','c8000000-0000-4000-8000-000000000001','c8100000-0000-4000-8000-000000000003');
INSERT INTO platform.modules(module_id,module_key,version_label) VALUES
 ('c8200000-0000-4000-8000-000000000001','tariff-fixture-module','test');
-- Populate prior billing and entitlement through existing approved functions.
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $$
DECLARE a uuid:='c8000000-0000-4000-8000-000000000001'; d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date;
 sid uuid; iid uuid;
BEGIN
 sid:=platform.create_subscription(a,'tariff-existing-term',d,d+30,'Synthetic prior term',1000,'IRR');
 PERFORM platform.specify_purchased_module(a,sid,'tariff-fixture-module');
 iid:=platform.issue_subscription_invoice(a,sid,d+7);
 PERFORM platform.record_billing_payment(a,iid,'synthetic','tariff-fixture','prior-receipt',1000,'IRR',clock_timestamp());
 PERFORM platform.record_module_decision(a,'tariff-fixture-module',true,NULL,'Synthetic prior entitlement');
END $$;
RESET SESSION AUTHORIZATION;
CREATE TEMP VIEW tariff_financial_snapshot AS SELECT
 (SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id),'[]'::jsonb) FROM platform.subscriptions s) AS subscriptions,
 (SELECT COALESCE(jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id),'[]'::jsonb) FROM platform.subscription_invoices i) AS invoices,
 (SELECT COALESCE(jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id),'[]'::jsonb) FROM platform.billing_payments p) AS payments,
 (SELECT COALESCE(jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id),'[]'::jsonb) FROM platform.subscription_modules m) AS purchased_modules,
 (SELECT COALESCE(jsonb_agg(to_jsonb(g) ORDER BY decision_id),'[]'::jsonb) FROM platform.tenant_module_grants g) AS grants;
CREATE TEMP TABLE before_tariff AS SELECT * FROM tariff_financial_snapshot;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM before_tariff WHERE subscriptions='[]' OR invoices='[]' OR payments='[]'
 OR purchased_modules='[]' OR grants='[]') THEN RAISE EXCEPTION 'FAIL historical fixture empty'; END IF;
END $$;
-- Synthetic failure injected solely in this rollback fixture.
CREATE FUNCTION ops.tariff_fixture_reject_audit() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF NEW.event_type='tariff-version-appended' AND current_setting('upc.tariff_fixture_fail_audit',true)='yes'
 THEN RAISE EXCEPTION 'Synthetic tariff audit failure' USING ERRCODE='P0001'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER tariff_fixture_reject_audit BEFORE INSERT ON ops.audit_events
 FOR EACH ROW EXECUTE FUNCTION ops.tariff_fixture_reject_audit();
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $$
DECLARE a uuid:='c8000000-0000-4000-8000-000000000001'; b uuid:='c8000000-0000-4000-8000-000000000002';
 m uuid:='c8200000-0000-4000-8000-000000000001'; req uuid:=gen_random_uuid(); first_id uuid;
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date; e date:=(d+interval '1 month')::date;
 f date:=(d+interval '2 months')::date;
BEGIN
 first_id:=platform.append_tenant_tariff(a,m,'monthly',0,0,req,'known',100,'IRR','toman',NULL,20,d,e,'Synthetic first');
 IF platform.append_tenant_tariff(a,m,'monthly',0,0,req,'known',100.0000,'IRR','toman',NULL,20,d,e,'Synthetic first')<>first_id
 THEN RAISE EXCEPTION 'FAIL exact replay'; END IF;
 BEGIN
  PERFORM platform.append_tenant_tariff(a,m,'monthly',0,0,req,'known',101,'IRR','toman',NULL,20,d,e,'Synthetic first');
  RAISE EXCEPTION 'FAIL changed replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM platform.append_tenant_tariff(a,m,'monthly',0,0,gen_random_uuid(),'known',100,'IRR','toman',NULL,20,d,e,'Stale');
  RAISE EXCEPTION 'FAIL stale revision';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 PERFORM platform.append_tenant_tariff(b,m,'monthly',0,0,req,'known',0,'IRR','toman',NULL,NULL,d,e,'Explicit zero');
 PERFORM platform.append_tenant_tariff(a,m,'monthly',0,1,gen_random_uuid(),'quote-required',NULL,'IRR','toman',NULL,NULL,e,(e+interval '1 month')::date,'Future quote');
 IF (SELECT amount FROM platform.read_tenant_tariff(a,m,'monthly',0,d)) IS DISTINCT FROM 100
 OR (SELECT amount FROM platform.read_tenant_tariff(b,m,'monthly',0,d)) IS DISTINCT FROM 0
 OR (SELECT price_state FROM platform.read_tenant_tariff(a,m,'monthly',0,e)) IS DISTINCT FROM 'quote-required'
 OR (SELECT price_state FROM platform.read_tenant_tariff(a,m,'monthly',0,(e+interval '1 month')::date)) IS DISTINCT FROM 'expired'
 THEN RAISE EXCEPTION 'FAIL temporal or tenant selection'; END IF;
 -- The older revision is scheduled later; newer overlapping revision ends first.
 PERFORM platform.append_tenant_tariff(a,m,'custom',30,0,gen_random_uuid(),'known',70,'IRR','toman',NULL,NULL,d+10,d+40,'Older scheduled version');
 PERFORM platform.append_tenant_tariff(a,m,'custom',30,1,gen_random_uuid(),'known',80,'IRR','toman',NULL,NULL,d,d+30,'Newer overlapping version');
 IF (SELECT price_state FROM platform.read_tenant_tariff(a,m,'custom',30,d+31)) IS DISTINCT FROM 'expired'
 THEN RAISE EXCEPTION 'FAIL expired newer revision resurrected older schedule'; END IF;
 -- A withdrawal supersedes the earlier override.
 PERFORM platform.append_tenant_tariff(a,m,'custom',60,0,gen_random_uuid(),'known',60,'IRR','toman',NULL,NULL,d,d+60,'Older custom');
 PERFORM platform.append_tenant_tariff(a,m,'custom',60,1,gen_random_uuid(),'withdrawn',NULL,'IRR','toman',NULL,NULL,d,d+60,'Withdrawal');
 IF (SELECT price_state FROM platform.read_tenant_tariff(a,m,'custom',60,d)) IS DISTINCT FROM 'withdrawn'
 THEN RAISE EXCEPTION 'FAIL withdrawal selection'; END IF;
 BEGIN
  PERFORM platform.append_tenant_tariff(a,m,'monthly',0,2,gen_random_uuid(),'known',100,'IRR','toman',101,NULL,d,e,'Invalid discount');
  RAISE EXCEPTION 'FAIL invalid discount';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  UPDATE platform.tenant_tariff_versions SET amount=1; RAISE EXCEPTION 'FAIL direct mutation';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 -- The failed audit insert must roll back the preceding tariff insert.
 PERFORM set_config('upc.tariff_fixture_fail_audit','yes',true);
 BEGIN
  PERFORM platform.append_tenant_tariff(a,m,'monthly',0,2,gen_random_uuid(),'known',120,'IRR','toman',NULL,NULL,d,e,'Audit failure');
  RAISE EXCEPTION 'FAIL audit rejection did not occur';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM <> 'Synthetic tariff audit failure' THEN RAISE; END IF;
 END;
 PERFORM set_config('upc.tariff_fixture_fail_audit','no',true);
 IF (SELECT revision FROM platform.read_tenant_tariff(a,m,'monthly',0,e)) IS DISTINCT FROM 2::bigint
 THEN RAISE EXCEPTION 'FAIL failed audit left a version'; END IF;
 RAISE NOTICE 'PASS scoped revision, replay, stale conflict, temporal selection, zero, withdrawal and failed audit rollback';
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_tariff_fixture_staff;
DO $$ BEGIN
 BEGIN
  PERFORM platform.read_tenant_tariff('c8000000-0000-4000-8000-000000000001','c8200000-0000-4000-8000-000000000001','monthly',0,current_date);
  RAISE EXCEPTION 'FAIL non-superadmin read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_tariff_fixture_tenant;
DO $$ BEGIN
 BEGIN
  PERFORM platform.read_tenant_tariff('c8000000-0000-4000-8000-000000000002','c8200000-0000-4000-8000-000000000001','monthly',0,current_date);
  RAISE EXCEPTION 'FAIL tenant-context privileged read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM count(*) FROM platform.tenant_tariff_versions;
  RAISE EXCEPTION 'FAIL direct tenant read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM platform.tenant_tariff_versions)<>7
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='platform.tenant_tariff_versions')<>7
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v WHERE NOT EXISTS(
 SELECT 1 FROM ops.audit_events a WHERE a.tenant_id=v.tenant_id AND a.entity_id=v.version_id
 AND a.actor_user_id=v.recorded_by AND a.event_type='tariff-version-appended'))
 THEN RAISE EXCEPTION 'FAIL atomic audit or revision count'; END IF;
 IF EXISTS(SELECT 1 FROM before_tariff b CROSS JOIN tariff_financial_snapshot a
 WHERE to_jsonb(b) IS DISTINCT FROM to_jsonb(a))
 THEN RAISE EXCEPTION 'FAIL historical billing or entitlement values changed'; END IF;
 RAISE NOTICE 'PASS audit references and no billing/entitlement changes';
END $$;
ROLLBACK;
