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
CREATE TEMP TABLE before_tariff AS SELECT
 (SELECT count(*) FROM platform.subscriptions) AS subscriptions,
 (SELECT count(*) FROM platform.subscription_invoices) AS invoices,
 (SELECT count(*) FROM platform.billing_payments) AS payments,
 (SELECT count(*) FROM platform.tenant_module_grants) AS grants;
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
 RAISE NOTICE 'PASS scoped revision, replay, stale conflict, temporal selection, zero and withdrawal';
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
 IF EXISTS(SELECT 1 FROM before_tariff b WHERE
 b.subscriptions<>(SELECT count(*) FROM platform.subscriptions) OR
 b.invoices<>(SELECT count(*) FROM platform.subscription_invoices) OR
 b.payments<>(SELECT count(*) FROM platform.billing_payments) OR
 b.grants<>(SELECT count(*) FROM platform.tenant_module_grants))
 THEN RAISE EXCEPTION 'FAIL billing or entitlement changed'; END IF;
 RAISE NOTICE 'PASS audit references and no billing/entitlement changes';
END $$;
ROLLBACK;
