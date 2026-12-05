-- Disposable delegated role prototype, NOT a numbered migration or final policy.
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
END $guard$;
INSERT INTO iam.permissions VALUES('tenant.members.roles.assign','Synthetic bounded assignment of existing business roles');
CREATE ROLE upc_member_role_executor NOLOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA iam,platform,ops TO upc_member_role_executor;
GRANT EXECUTE ON FUNCTION iam.current_tenant_id(),iam.current_user_id(),iam.has_permission(text),platform.module_enabled(text),platform.has_paid_entitlement(text) TO upc_member_role_executor;
GRANT SELECT(tenant_id,user_id) ON iam.memberships TO upc_member_role_executor;
GRANT SELECT(tenant_id,role_id) ON iam.roles TO upc_member_role_executor;
GRANT SELECT ON iam.role_grants,iam.membership_roles TO upc_member_role_executor;
GRANT INSERT,DELETE ON iam.membership_roles TO upc_member_role_executor;
-- Preserve the existing shared audit ledger; provisional related identity for the role.
ALTER TABLE ops.audit_events ADD COLUMN related_entity_id uuid;
GRANT INSERT(tenant_id,actor_user_id,event_type,entity_type,entity_id,related_entity_id) ON ops.audit_events TO upc_member_role_executor;
CREATE POLICY delegated_role_audit_insert ON ops.audit_events FOR INSERT TO upc_member_role_executor
 WITH CHECK(tenant_id=iam.current_tenant_id() AND actor_user_id=iam.current_user_id()
 AND event_type IN ('member-role-assigned','member-role-removed') AND entity_type='iam.membership_roles'
 AND entity_id<>actor_user_id AND related_entity_id IS NOT NULL
 AND EXISTS(SELECT 1 FROM iam.memberships m WHERE m.tenant_id=ops.audit_events.tenant_id AND m.user_id=ops.audit_events.entity_id)
 AND EXISTS(SELECT 1 FROM iam.roles r WHERE r.tenant_id=ops.audit_events.tenant_id AND r.role_id=ops.audit_events.related_entity_id));
CREATE FUNCTION iam.set_synthetic_member_business_role(p_user uuid,p_role uuid,p_assign boolean)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id(); perm text; module text; changed integer;
 scope_map constant jsonb:='{"catalog.read":"catalog","catalog.write":"catalog","crm.read":"crm","web.analytics.read":"commerce","app.analytics.read":"app.analytics","inventory.read":"inventory","inventory.warehouse.write":"inventory","sales.read":"sales","content.read":"content","content.write":"content"}'::jsonb;
BEGIN
 IF t IS NULL OR actor IS NULL OR NOT iam.has_permission('tenant.members.read')
 OR NOT iam.has_permission('tenant.members.roles.read') OR NOT iam.has_permission('tenant.members.roles.assign')
 THEN RAISE EXCEPTION 'Delegated role authority required' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN
  RAISE EXCEPTION 'Role assignment requires READ COMMITTED' USING ERRCODE='25000'; END IF;
 IF p_user IS NULL OR p_role IS NULL OR p_assign IS NULL THEN
  RAISE EXCEPTION 'Invalid member role request' USING ERRCODE='22023'; END IF;
 IF p_user=actor THEN RAISE EXCEPTION 'Self assignment or removal prohibited' USING ERRCODE='42501'; END IF;
 -- One tenant graph lock serializes all calls to this API; bootstrap is separate.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-member-role',t)::text,0));
 IF iam.current_tenant_id() IS DISTINCT FROM t OR iam.current_user_id() IS DISTINCT FROM actor
 OR NOT iam.has_permission('tenant.members.read') OR NOT iam.has_permission('tenant.members.roles.read')
 OR NOT iam.has_permission('tenant.members.roles.assign')
 THEN RAISE EXCEPTION 'Delegated role authority changed after lock' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM iam.memberships m WHERE m.tenant_id=t AND m.user_id=p_user)
 OR NOT EXISTS(SELECT 1 FROM iam.roles r WHERE r.tenant_id=t AND r.role_id=p_role)
 THEN RAISE EXCEPTION 'Member or role not available in tenant' USING ERRCODE='42501'; END IF;
 -- No empty, administrative, billing or unclassified role; no modifying a target
 -- whose existing role-derived permissions are outside this narrow business allowlist.
 IF NOT EXISTS(SELECT 1 FROM iam.role_grants g WHERE g.tenant_id=t AND g.role_id=p_role)
 OR EXISTS(SELECT 1 FROM iam.role_grants g WHERE g.tenant_id=t AND g.role_id=p_role
 AND NOT(scope_map ? g.permission_key))
 OR EXISTS(SELECT 1 FROM iam.membership_roles mr JOIN iam.role_grants g USING(tenant_id,role_id)
 WHERE mr.tenant_id=t AND mr.user_id=p_user AND NOT(scope_map ? g.permission_key))
 THEN RAISE EXCEPTION 'Role or target outside synthetic delegation scope' USING ERRCODE='42501'; END IF;
 FOR perm IN SELECT g.permission_key FROM iam.role_grants g WHERE g.tenant_id=t AND g.role_id=p_role LOOP
  IF NOT iam.has_permission(perm) THEN RAISE EXCEPTION 'Actor lacks delegated permission' USING ERRCODE='42501'; END IF;
  module:=scope_map->>perm;
  -- New grants require paid and approved module. Removals can proceed after disable.
  IF p_assign AND (NOT platform.has_paid_entitlement(module) OR NOT platform.module_enabled(module)) THEN
   RAISE EXCEPTION 'Module not currently purchased and approved' USING ERRCODE='42501'; END IF;
 END LOOP;
 IF p_assign THEN
  INSERT INTO iam.membership_roles(tenant_id,user_id,role_id) VALUES(t,p_user,p_role) ON CONFLICT DO NOTHING;
 ELSE
  DELETE FROM iam.membership_roles mr WHERE mr.tenant_id=t AND mr.user_id=p_user AND mr.role_id=p_role;
 END IF;
 GET DIAGNOSTICS changed=ROW_COUNT;
 IF changed=0 THEN RETURN false; END IF;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id,related_entity_id)
 VALUES(t,actor,CASE WHEN p_assign THEN 'member-role-assigned' ELSE 'member-role-removed' END,'iam.membership_roles',p_user,p_role);
 RETURN true;
END $fn$;
ALTER FUNCTION iam.set_synthetic_member_business_role(uuid,uuid,boolean) OWNER TO upc_member_role_executor;
REVOKE ALL ON FUNCTION iam.set_synthetic_member_business_role(uuid,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iam.set_synthetic_member_business_role(uuid,uuid,boolean) TO upc_runtime;
COMMIT;
