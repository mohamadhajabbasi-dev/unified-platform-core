-- 0110: synthetic session revocation marker only; never runtime authorization.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
ALTER TABLE iam.user_auth_sessions ADD COLUMN revocation_recorded_at timestamptz;
COMMENT ON COLUMN iam.user_auth_sessions.revocation_recorded_at IS 'Synthetic first revocation marker recording time; not token invalidation, commit ordering or enforcement. NULL means no marker, not a valid session.';
CREATE FUNCTION iam.record_synthetic_session_revocation(p_tenant uuid,p_user uuid,p_session uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF p_tenant IS NULL OR p_user IS NULL OR p_session IS NULL THEN
  RAISE EXCEPTION 'Tenant, member and session required' USING ERRCODE='22023';
 END IF;
 UPDATE iam.user_auth_sessions s SET revocation_recorded_at=clock_timestamp()
 WHERE s.tenant_id=p_tenant AND s.user_id=p_user AND s.session_id=p_session AND s.revocation_recorded_at IS NULL;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION iam.record_synthetic_session_revocation(uuid,uuid,uuid) FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
COMMENT ON FUNCTION iam.record_synthetic_session_revocation(uuid,uuid,uuid) IS 'Privileged disposable synthetic marker only; true on first transition, false on absent/mismatched/already marked row. No login, token, authorization, expiry, retention or audit policy; no runtime grants. Caller transaction controls durability.';
COMMIT;
