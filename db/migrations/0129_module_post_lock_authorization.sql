-- 0130 candidate: proven post-lock module approval and purchase authorization correction.
-- Independent greenfield database only; exact predecessor body guard.
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF (SELECT prosrc FROM pg_proc WHERE oid='platform.record_module_decision(uuid,text,boolean,timestamptz,text)'::regprocedure)
 IS DISTINCT FROM $old1$
DECLARE v_actor uuid; v_module uuid; v_decision bigint;
BEGIN
 SELECT user_id INTO v_actor FROM iam.platform_staff_assignments
 WHERE login_role=session_user::name AND is_superadmin AND revoked_at IS NULL;
 IF v_actor IS NULL OR iam.current_tenant_id() IS NOT NULL THEN
   RAISE EXCEPTION 'platform superadmin required' USING ERRCODE='42501';
 END IF;
 IF p_tenant IS NULL OR p_enabled IS NULL OR p_reason IS NULL OR btrim(p_reason)=''
   OR (NOT p_enabled AND p_expires_at IS NOT NULL)
   OR (p_expires_at IS NOT NULL AND p_expires_at <= clock_timestamp()) THEN
   RAISE EXCEPTION 'invalid approval' USING ERRCODE='22023';
 END IF;
 SELECT module_id INTO STRICT v_module FROM platform.modules WHERE module_key=p_module_key;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('module',p_tenant,v_module)::text,0));
 INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,expires_at,reason)
 VALUES(p_tenant,v_module,p_enabled,v_actor,p_expires_at,p_reason)
 RETURNING decision_id INTO v_decision;
 RETURN v_decision;
END $old1$
 OR (SELECT prosrc FROM pg_proc WHERE oid='platform.specify_purchased_module(uuid,uuid,text)'::regprocedure)
 IS DISTINCT FROM $old2$
DECLARE actor uuid:=platform.require_billing_admin(); mid uuid;
BEGIN
 IF p_tenant IS NULL OR p_subscription IS NULL OR p_module IS NULL THEN
  RAISE EXCEPTION 'Subscription and module required' USING ERRCODE='22023'; END IF;
 SELECT module_id INTO mid FROM platform.modules WHERE module_key=p_module;
 IF NOT FOUND THEN RAISE EXCEPTION 'Module unavailable' USING ERRCODE='23503'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-invoice',p_tenant,p_subscription)::text,0));
 IF EXISTS(SELECT 1 FROM platform.subscription_modules WHERE tenant_id=p_tenant AND subscription_id=p_subscription AND module_id=mid)
 THEN RETURN mid; END IF;
 IF EXISTS(SELECT 1 FROM platform.subscription_invoices WHERE tenant_id=p_tenant AND subscription_id=p_subscription)
 THEN RAISE EXCEPTION 'Invoiced term cannot gain purchased modules' USING ERRCODE='23514'; END IF;
 INSERT INTO platform.subscription_modules(tenant_id,subscription_id,module_id,specified_by)
 VALUES(p_tenant,p_subscription,mid,actor);
 RETURN mid;
END $old2$
 THEN RAISE EXCEPTION 'Unexpected current function bodies: reassess before changing'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION platform.record_module_decision(
 p_tenant uuid,p_module_key text,p_enabled boolean,p_expires_at timestamptz,p_reason text
) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $$
DECLARE v_actor uuid; v_module uuid; v_decision bigint; v_after uuid;
BEGIN
 SELECT user_id INTO v_actor FROM iam.platform_staff_assignments
 WHERE login_role=session_user::name AND is_superadmin AND revoked_at IS NULL;
 IF v_actor IS NULL OR iam.current_tenant_id() IS NOT NULL THEN
   RAISE EXCEPTION 'platform superadmin required' USING ERRCODE='42501';
 END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN
  RAISE EXCEPTION 'Module decisions require READ COMMITTED' USING ERRCODE='25000'; END IF;
 IF p_tenant IS NULL OR p_enabled IS NULL OR p_reason IS NULL OR btrim(p_reason)=''
   OR (NOT p_enabled AND p_expires_at IS NOT NULL)
   OR (p_expires_at IS NOT NULL AND p_expires_at <= clock_timestamp()) THEN
   RAISE EXCEPTION 'invalid approval' USING ERRCODE='22023';
 END IF;
 SELECT module_id INTO STRICT v_module FROM platform.modules WHERE module_key=p_module_key;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('module',p_tenant,v_module)::text,0));
 SELECT user_id INTO v_after FROM iam.platform_staff_assignments
 WHERE login_role=session_user::name AND is_superadmin AND revoked_at IS NULL;
 IF v_after IS DISTINCT FROM v_actor OR iam.current_tenant_id() IS NOT NULL THEN
  RAISE EXCEPTION 'platform superadmin required after lock' USING ERRCODE='42501'; END IF;
 INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,expires_at,reason)
 VALUES(p_tenant,v_module,p_enabled,v_actor,p_expires_at,p_reason)
 RETURNING decision_id INTO v_decision;
 RETURN v_decision;
END $$;
CREATE OR REPLACE FUNCTION platform.specify_purchased_module(p_tenant uuid,p_subscription uuid,p_module text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid:=platform.require_billing_admin(); mid uuid;
BEGIN
 IF p_tenant IS NULL OR p_subscription IS NULL OR p_module IS NULL THEN
  RAISE EXCEPTION 'Subscription and module required' USING ERRCODE='22023'; END IF;
 SELECT module_id INTO mid FROM platform.modules WHERE module_key=p_module;
 IF NOT FOUND THEN RAISE EXCEPTION 'Module unavailable' USING ERRCODE='23503'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-invoice',p_tenant,p_subscription)::text,0));
 IF platform.require_billing_admin() IS DISTINCT FROM actor THEN
  RAISE EXCEPTION 'Billing administrator changed after lock' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM platform.subscription_modules WHERE tenant_id=p_tenant AND subscription_id=p_subscription AND module_id=mid)
 THEN RETURN mid; END IF;
 IF EXISTS(SELECT 1 FROM platform.subscription_invoices WHERE tenant_id=p_tenant AND subscription_id=p_subscription)
 THEN RAISE EXCEPTION 'Invoiced term cannot gain purchased modules' USING ERRCODE='23514'; END IF;
 INSERT INTO platform.subscription_modules(tenant_id,subscription_id,module_id,specified_by)
 VALUES(p_tenant,p_subscription,mid,actor);
 RETURN mid;
END $$;
COMMIT;
