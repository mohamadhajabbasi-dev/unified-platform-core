-- 0131 provisional read-only tenant role review. No role assignment or delegation policy.
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
END $guard$;
-- Existing tenant.members.read covers personnel settings, not all RBAC details.
-- A separate explicit read permission is seeded but never granted automatically.
INSERT INTO iam.permissions(permission_key,description)
 VALUES('tenant.members.roles.read','Review own tenant member role assignments and permission catalog');
-- Reuse private existing policy reader, with only these column-level additions.
GRANT SELECT(tenant_id,user_id) ON iam.memberships TO upc_policy_reader;
GRANT SELECT(tenant_id,role_id,role_key) ON iam.roles TO upc_policy_reader;
CREATE FUNCTION iam.current_member_permissions()
RETURNS TABLE(permission_key text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
 SELECT DISTINCT rg.permission_key FROM iam.membership_roles mr
 JOIN iam.role_grants rg ON rg.tenant_id=mr.tenant_id AND rg.role_id=mr.role_id
 WHERE mr.tenant_id=iam.current_tenant_id() AND mr.user_id=iam.current_user_id()
 AND iam.has_permission(rg.permission_key)
 ORDER BY rg.permission_key
$fn$;
CREATE FUNCTION iam.list_tenant_members_for_role_review(p_after_user uuid,p_limit integer)
RETURNS TABLE(user_id uuid,role_ids uuid[])
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF t IS NULL OR iam.current_user_id() IS NULL
 OR NOT iam.has_permission('tenant.members.read')
 OR NOT iam.has_permission('tenant.members.roles.read')
 THEN RAISE EXCEPTION 'Tenant member role review required' USING ERRCODE='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Invalid member review page size' USING ERRCODE='22023'; END IF;
 RETURN QUERY
 SELECT m.user_id,ARRAY(SELECT mr.role_id FROM iam.membership_roles mr
 WHERE mr.tenant_id=t AND mr.user_id=m.user_id ORDER BY mr.role_id)
 FROM iam.memberships m
 WHERE m.tenant_id=t AND (p_after_user IS NULL OR m.user_id>p_after_user)
 ORDER BY m.user_id LIMIT p_limit;
END $fn$;
CREATE FUNCTION iam.list_tenant_roles_for_review(p_after_role uuid,p_limit integer)
RETURNS TABLE(role_id uuid,role_key text,permission_keys text[])
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF t IS NULL OR iam.current_user_id() IS NULL
 OR NOT iam.has_permission('tenant.members.read')
 OR NOT iam.has_permission('tenant.members.roles.read')
 THEN RAISE EXCEPTION 'Tenant member role review required' USING ERRCODE='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Invalid role review page size' USING ERRCODE='22023'; END IF;
 RETURN QUERY
 SELECT r.role_id,r.role_key,ARRAY(SELECT rg.permission_key FROM iam.role_grants rg
 WHERE rg.tenant_id=t AND rg.role_id=r.role_id ORDER BY rg.permission_key)
 FROM iam.roles r
 WHERE r.tenant_id=t AND (p_after_role IS NULL OR r.role_id>p_after_role)
 ORDER BY r.role_id LIMIT p_limit;
END $fn$;
ALTER FUNCTION iam.current_member_permissions() OWNER TO upc_policy_reader;
ALTER FUNCTION iam.list_tenant_members_for_role_review(uuid,integer) OWNER TO upc_policy_reader;
ALTER FUNCTION iam.list_tenant_roles_for_review(uuid,integer) OWNER TO upc_policy_reader;
REVOKE ALL ON FUNCTION iam.current_member_permissions(),iam.list_tenant_members_for_role_review(uuid,integer),iam.list_tenant_roles_for_review(uuid,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iam.current_member_permissions(),iam.list_tenant_members_for_role_review(uuid,integer),iam.list_tenant_roles_for_review(uuid,integer) TO upc_runtime;
COMMENT ON FUNCTION iam.current_member_permissions() IS 'Current role-derived permissions only; not module entitlement, resource scope or authorization of an operation.';
COMMENT ON FUNCTION iam.list_tenant_members_for_role_review(uuid,integer) IS 'Provisional read-only own-tenant review, opaque member IDs and role IDs only; no identity/contact disclosure or delegated role write.';
COMMENT ON FUNCTION iam.list_tenant_roles_for_review(uuid,integer) IS 'Provisional read-only own-tenant role catalog and permission keys; not a grantability list.';
COMMIT;
