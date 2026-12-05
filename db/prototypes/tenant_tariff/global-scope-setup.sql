-- Prototype-only shared scope DDL; caller controls rollback or isolated race service.
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR current_setting('upc.global_tariff_prototype',true) IS DISTINCT FROM 'fixture-only'
 OR (SELECT count(*) FROM platform.tenant_tariff_versions)<>13
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions WHERE tenant_id IS NULL)
 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id IS NULL)
 THEN RAISE EXCEPTION 'Disposable global tariff fixture required'; END IF;
END $$;
-- Real scope discriminator, not a made-up tenant FK. Preserve exactly the old
-- per-tenant identity, including possible identical UUIDs across tenants.
-- No CASCADE: any existing dependent FK makes this candidate fail closed.
ALTER TABLE platform.tenant_tariff_versions DROP CONSTRAINT tenant_tariff_versions_pkey,
 ALTER COLUMN tenant_id DROP NOT NULL,
 ADD COLUMN tariff_scope_key text GENERATED ALWAYS AS
  (CASE WHEN tenant_id IS NULL THEN 'global' ELSE 'tenant:'||tenant_id::text END) STORED,
 ADD PRIMARY KEY(tariff_scope_key,version_id),
 ADD UNIQUE(tenant_id,version_id);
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
 ADD PRIMARY KEY(audit_scope_key,event_id),
 ADD UNIQUE(tenant_id,event_id);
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
