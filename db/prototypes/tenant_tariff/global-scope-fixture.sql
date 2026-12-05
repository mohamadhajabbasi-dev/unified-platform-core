\set ON_ERROR_STOP on
-- GLOBAL SCOPE HYPOTHESIS ONLY. Existing verified disposable tenant tariff
-- races/readback must have completed. Every change below is rolled back.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR (SELECT count(*) FROM platform.tenant_tariff_versions)<>13
 OR (SELECT count(*) FROM platform.tenant_tariff_versions WHERE tenant_id IS NULL)<>0
 THEN RAISE EXCEPTION 'Disposable verified tariff fixture required'; END IF;
END $$;
CREATE TEMP VIEW global_history AS SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g)) AS snapshot;
CREATE TEMP TABLE global_before AS SELECT * FROM global_history;
CREATE TEMP TABLE old_versions AS SELECT to_jsonb(v) AS row FROM platform.tenant_tariff_versions v;
CREATE TEMP TABLE old_audits AS SELECT to_jsonb(a) AS row FROM ops.audit_events a;
CREATE TEMP TABLE old_audit_policies AS SELECT to_jsonb(p) AS row FROM pg_policies p
 WHERE schemaname='ops' AND tablename='audit_events';
SET LOCAL upc.global_tariff_prototype='fixture-only';
\ir global-scope-setup.sql

-- Tenant-only approver cannot use global API even with NULL tenant scope.
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $$ DECLARE m uuid:='c8200000-0000-4000-8000-000000000001'; d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; BEGIN
 BEGIN
  PERFORM platform.append_global_module_tariff(m,'monthly',0,0,gen_random_uuid(),'known',100,'IRR','toman',NULL,NULL,d,(d+interval '1 month')::date,'Global test');
  RAISE EXCEPTION 'FAIL ordinary approver wrote global';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM platform.read_global_module_tariff(m,'monthly',0,d);
  RAISE EXCEPTION 'FAIL ordinary approver read global';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
GRANT upc_global_tariff_approver TO upc_tariff_fixture_admin,upc_tariff_fixture_staff,upc_tariff_fixture_tenant;
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $test$
DECLARE m uuid:='c8200000-0000-4000-8000-000000000001';
 a uuid:='c8000000-0000-4000-8000-000000000001';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; e date:=(d+interval '1 month')::date; f date:=(e+interval '1 month')::date;
 -- Reuse a committed standalone request ID from tenant A: global is independent.
 req uuid:='c8300000-0000-4000-8000-000000000001'; v uuid; replay uuid;
BEGIN
 BEGIN
  PERFORM platform.append_tenant_tariff(NULL,m,'monthly',0,0,gen_random_uuid(),'known',100,'IRR','toman',NULL,NULL,d,e,'Null tenant test');
  RAISE EXCEPTION 'FAIL implicit global through tenant API';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=platform.append_global_module_tariff(m,'monthly',0,0,req,'known',100,'IRR','toman',NULL,10,d,e,'Global first');
 replay:=platform.append_global_module_tariff(m,'monthly',0,0,req,'known',100.0000,'IRR','toman',NULL,10,d,e,'Global first');
 IF v IS DISTINCT FROM replay THEN RAISE EXCEPTION 'FAIL global exact replay'; END IF;
 IF (SELECT amount FROM platform.read_global_module_tariff(m,'monthly',0,d)) IS DISTINCT FROM 100::numeric
 OR (SELECT amount FROM platform.read_tenant_tariff(a,m,'monthly',0,d)) IS DISTINCT FROM 158::numeric
 THEN RAISE EXCEPTION 'FAIL global/tenant scope separation'; END IF;
 BEGIN
  PERFORM platform.append_global_module_tariff(m,'monthly',0,0,req,'known',101,'IRR','toman',NULL,10,d,e,'Global first');
  RAISE EXCEPTION 'FAIL global conflicting retry';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM platform.append_global_module_tariff(m,'monthly',0,0,gen_random_uuid(),'known',120,'IRR','toman',NULL,NULL,d,e,'Global stale');
  RAISE EXCEPTION 'FAIL global stale revision';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 PERFORM platform.append_global_module_tariff(m,'monthly',0,1,gen_random_uuid(),'known',0,'IRR','toman',NULL,NULL,e,f,'Global future zero');
 IF (SELECT amount FROM platform.read_global_module_tariff(m,'monthly',0,d)) IS DISTINCT FROM 100::numeric
 OR (SELECT amount FROM platform.read_global_module_tariff(m,'monthly',0,e)) IS DISTINCT FROM 0::numeric
 THEN RAISE EXCEPTION 'FAIL future/zero'; END IF;
 PERFORM platform.append_global_module_tariff(m,'monthly',0,2,gen_random_uuid(),'withdrawn',NULL,'IRR','toman',NULL,NULL,e,f,'Global withdrawal');
 IF (SELECT price_state FROM platform.read_global_module_tariff(m,'monthly',0,e)) IS DISTINCT FROM 'withdrawn'
 OR (SELECT price_state FROM platform.read_global_module_tariff(m,'monthly',0,f)) IS DISTINCT FROM 'expired'
 THEN RAISE EXCEPTION 'FAIL global withdrawal/expiry'; END IF;
 RAISE NOTICE 'PASS global module tariff in canonical version stream, scoped replay/conflict, stale denial, temporal zero/withdrawal and tenant isolation';
END $test$;
RESET SESSION AUTHORIZATION;
-- Even membership in the global role cannot bypass active superadmin or tenant scope.
SET SESSION AUTHORIZATION upc_tariff_fixture_staff;
DO $$ BEGIN
 BEGIN
  PERFORM platform.read_global_module_tariff('c8200000-0000-4000-8000-000000000001','monthly',0,current_date);
  RAISE EXCEPTION 'FAIL staff global read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
-- Prove RLS with a real permitted reader, not merely a denied reader.
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('c8000000-0000-4000-8000-000000000001','c8900000-0000-4000-8000-000000000001','global-fixture-audit-reader');
INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES
 ('c8000000-0000-4000-8000-000000000001','c8900000-0000-4000-8000-000000000001','ops.audit.read');
INSERT INTO iam.membership_roles(tenant_id,user_id,role_id) VALUES
 ('c8000000-0000-4000-8000-000000000001','c8100000-0000-4000-8000-000000000003','c8900000-0000-4000-8000-000000000001');
-- Exact expected own-tenant audit rows, available to the fixture via temp view.
CREATE TEMP TABLE expected_audit_reader AS
 SELECT to_jsonb(a) AS row FROM ops.audit_events a
 WHERE tenant_id='c8000000-0000-4000-8000-000000000001';
GRANT SELECT ON expected_audit_reader TO upc_tariff_fixture_tenant;
SET SESSION AUTHORIZATION upc_tariff_fixture_tenant;
DO $$ BEGIN
 BEGIN
  PERFORM platform.read_global_module_tariff('c8200000-0000-4000-8000-000000000001','monthly',0,current_date);
  RAISE EXCEPTION 'FAIL tenant global read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF NOT iam.has_permission('ops.audit.read')
 OR NOT EXISTS(SELECT 1 FROM expected_audit_reader)
 OR NOT EXISTS(SELECT 1 FROM ops.audit_events WHERE entity_type='platform.tenant_tariff_versions')
 OR EXISTS(SELECT row FROM expected_audit_reader EXCEPT SELECT to_jsonb(a) FROM ops.audit_events a)
 OR EXISTS(SELECT to_jsonb(a) FROM ops.audit_events a EXCEPT SELECT row FROM expected_audit_reader)
 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id IS DISTINCT FROM iam.current_tenant_id())
 THEN RAISE EXCEPTION 'FAIL permitted tenant audit reader scope or visibility'; END IF;
 RAISE NOTICE 'PASS real permitted audit reader sees exactly own tenant audit rows, no global or foreign tenant audit';
END $$;
RESET SESSION AUTHORIZATION;
-- Inject shared audit rejection and prove the same version/request did not survive.
CREATE FUNCTION ops.global_fixture_reject() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF NEW.tenant_id IS NULL THEN RAISE EXCEPTION 'Synthetic global audit failure'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER global_fixture_reject BEFORE INSERT ON ops.audit_events FOR EACH ROW EXECUTE FUNCTION ops.global_fixture_reject();
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $$ DECLARE d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; BEGIN
 BEGIN
  PERFORM platform.append_global_module_tariff('c8200000-0000-4000-8000-000000000001','monthly',0,3,
  'c8800000-0000-4000-8000-000000000001','known',250,'IRR','toman',NULL,NULL,d,(d+interval '1 month')::date,'Global failed audit');
  RAISE EXCEPTION 'FAIL global audit rejection missing';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'Synthetic global audit failure' THEN RAISE; END IF;
 END;
END $$;
RESET SESSION AUTHORIZATION;
DROP TRIGGER global_fixture_reject ON ops.audit_events;
DROP FUNCTION ops.global_fixture_reject();
DO $$ BEGIN
 IF (SELECT count(*) FROM platform.tenant_tariff_versions WHERE tenant_id IS NULL)<>3
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id IS NULL)<>3
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v WHERE v.tenant_id IS NULL
 AND (SELECT count(*) FROM ops.audit_events a WHERE a.tenant_id IS NULL AND a.entity_id=v.version_id
 AND a.actor_user_id=v.recorded_by AND a.event_type='tariff-version-appended'
 AND a.entity_type='platform.tenant_tariff_versions')<>1)
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions WHERE request_id='c8800000-0000-4000-8000-000000000001')
 THEN RAISE EXCEPTION 'FAIL global shared audit/revision count or rollback'; END IF;
 IF EXISTS(SELECT row FROM old_versions EXCEPT SELECT to_jsonb(v)-'tariff_scope_key' FROM platform.tenant_tariff_versions v WHERE tenant_id IS NOT NULL)
 OR EXISTS(SELECT to_jsonb(v)-'tariff_scope_key' FROM platform.tenant_tariff_versions v WHERE tenant_id IS NOT NULL EXCEPT SELECT row FROM old_versions)
 OR EXISTS(SELECT row FROM old_audits EXCEPT SELECT to_jsonb(a)-'audit_scope_key' FROM ops.audit_events a WHERE tenant_id IS NOT NULL)
 OR EXISTS(SELECT to_jsonb(a)-'audit_scope_key' FROM ops.audit_events a WHERE tenant_id IS NOT NULL EXCEPT SELECT row FROM old_audits)
 OR EXISTS(SELECT row FROM old_audit_policies EXCEPT SELECT to_jsonb(p) FROM pg_policies p WHERE schemaname='ops' AND tablename='audit_events')
 OR (SELECT snapshot FROM global_before) IS DISTINCT FROM (SELECT snapshot FROM global_history)
 THEN RAISE EXCEPTION 'FAIL existing tenant versions/audits/policies/billing/grants changed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='ops.audit_events'::regclass
  AND contype='u' AND pg_get_constraintdef(oid)='UNIQUE (tenant_id, event_id)')
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='platform.tenant_tariff_versions'::regclass
  AND contype='u' AND pg_get_constraintdef(oid)='UNIQUE (tenant_id, version_id)')
 THEN RAISE EXCEPTION 'FAIL original tenant reference keys missing'; END IF;
 RAISE NOTICE 'PASS original tenant reference keys retained';
 RAISE NOTICE 'PASS global authority, shared global audit, failed audit rollback, original tenant rows/policies and financial/grant history unchanged';
END $$;
ROLLBACK;
