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
-- Real scope discriminator, not a made-up tenant FK. Preserve exactly the old
-- per-tenant identity, including possible identical UUIDs across tenants.
-- No CASCADE: any existing dependent FK makes this candidate fail closed.
ALTER TABLE platform.tenant_tariff_versions DROP CONSTRAINT tenant_tariff_versions_pkey,
 ALTER COLUMN tenant_id DROP NOT NULL,
 ADD COLUMN tariff_scope_key text GENERATED ALWAYS AS
  (CASE WHEN tenant_id IS NULL THEN 'global' ELSE 'tenant:'||tenant_id::text END) STORED,
 ADD PRIMARY KEY(tariff_scope_key,version_id);
ALTER TABLE platform.tenant_tariff_versions
 DROP CONSTRAINT tenant_tariff_versions_tenant_id_request_id_key,
 ADD UNIQUE NULLS NOT DISTINCT(tenant_id,request_id);
-- Locate stream uniqueness by its exact columns; PostgreSQL may truncate name.
DO $$ DECLARE n name; BEGIN
 SELECT conname INTO STRICT n FROM pg_constraint
 WHERE conrelid='platform.tenant_tariff_versions'::regclass AND contype='u'
 AND pg_get_constraintdef(oid)='UNIQUE (tenant_id, module_id, period, custom_days, revision)';
 EXECUTE format('ALTER TABLE platform.tenant_tariff_versions DROP CONSTRAINT %I',n);
END $$;
ALTER TABLE platform.tenant_tariff_versions
 ADD UNIQUE NULLS NOT DISTINCT(tenant_id,module_id,period,custom_days,revision),
 ADD CHECK(tenant_id IS NOT NULL OR batch_id IS NULL);
ALTER TABLE ops.audit_events DROP CONSTRAINT audit_events_pkey,
 ALTER COLUMN tenant_id DROP NOT NULL,
 ADD COLUMN audit_scope_key text GENERATED ALWAYS AS
  (CASE WHEN tenant_id IS NULL THEN 'global' ELSE 'tenant:'||tenant_id::text END) STORED,
 ADD PRIMARY KEY(audit_scope_key,event_id);
-- Existing tenant policies are not changed. Global insertion is narrower than
-- general executor access: actual global version, actor, explicit authority.
CREATE POLICY global_tariff_version_audit ON ops.audit_events
 FOR INSERT TO upc_tariff_executor WITH CHECK(
 tenant_id IS NULL AND event_type='tariff-version-appended'
 AND entity_type='platform.tenant_tariff_versions'
 AND pg_has_role(session_user,'upc_global_tariff_approver','MEMBER')
 AND pg_has_role(session_user,'upc_tariff_approver','MEMBER')
 AND EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id IS NULL AND v.version_id=audit_events.entity_id
 AND v.recorded_by=audit_events.actor_user_id)
 AND EXISTS(SELECT 1 FROM iam.platform_staff_assignments s
 WHERE s.login_role=session_user::name AND s.is_superadmin AND s.revoked_at IS NULL
 AND s.user_id=audit_events.actor_user_id)
 AND iam.current_tenant_id() IS NULL);
GRANT USAGE ON SCHEMA platform TO upc_global_tariff_approver;
CREATE FUNCTION platform.append_global_module_tariff(
 p_module uuid,p_period text,p_days integer,p_expected bigint,p_request uuid,
 p_state text,p_amount numeric,p_currency text,p_unit text,p_fixed numeric,p_percent numeric,
 p_start date,p_end date,p_reason text) RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $global$
 SELECT platform.append_tenant_tariff_internal(NULL::uuid,p_module,p_period,p_days,p_expected,p_request,
 p_state,p_amount,p_currency,p_unit,p_fixed,p_percent,p_start,p_end,p_reason,NULL::uuid)
$global$;
ALTER FUNCTION platform.append_global_module_tariff(uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.append_global_module_tariff(uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.append_global_module_tariff(uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) TO upc_global_tariff_approver;
-- Test-only explicit global reader. No implicit public or tenant base access.
CREATE FUNCTION platform.read_global_module_tariff(p_module uuid,p_period text,p_days integer,p_as_of date)
RETURNS TABLE(version_id uuid,revision bigint,price_state text,amount numeric,currency text,unit text,
 fixed_discount numeric,percent_discount numeric,valid_during daterange)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $global$
BEGIN
 PERFORM platform.require_tariff_approver();
 IF NOT pg_has_role(session_user,'upc_global_tariff_approver','MEMBER') THEN
  RAISE EXCEPTION 'Explicit global tariff authority required' USING ERRCODE='42501'; END IF;
 IF p_module IS NULL OR p_as_of IS NULL OR NOT isfinite(p_as_of) THEN
  RAISE EXCEPTION 'Invalid global tariff scope' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT v.version_id,v.revision,
 CASE WHEN NOT(v.valid_during @> p_as_of) THEN 'expired' ELSE v.price_state END,
 CASE WHEN v.valid_during @> p_as_of THEN v.amount END,v.currency,v.unit,
 CASE WHEN v.valid_during @> p_as_of THEN v.fixed_discount END,
 CASE WHEN v.valid_during @> p_as_of THEN v.percent_discount END,v.valid_during
 FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id IS NULL AND v.module_id=p_module AND v.period=p_period AND v.custom_days=p_days
 AND lower(v.valid_during)<=p_as_of ORDER BY v.revision DESC LIMIT 1;
END $global$;
ALTER FUNCTION platform.read_global_module_tariff(uuid,text,integer,date) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.read_global_module_tariff(uuid,text,integer,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.read_global_module_tariff(uuid,text,integer,date) TO upc_global_tariff_approver;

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
SET SESSION AUTHORIZATION upc_tariff_fixture_tenant;
DO $$ BEGIN
 BEGIN
  PERFORM platform.read_global_module_tariff('c8200000-0000-4000-8000-000000000001','monthly',0,current_date);
  RAISE EXCEPTION 'FAIL tenant global read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 -- Existing tenant audit RLS cannot reveal platform-scope rows, even if a
 -- tenant later has audit permission. Inspect policy preservation below.
 IF EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id IS NULL)
 THEN RAISE EXCEPTION 'FAIL global audit leaked to tenant'; END IF;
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
 RAISE NOTICE 'PASS global authority, shared global audit, failed audit rollback, original tenant rows/policies and financial/grant history unchanged';
END $$;
ROLLBACK;
