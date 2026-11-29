\set ON_ERROR_STOP on
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1100000-0000-0000-0000-000000000001','session-revoke-sql-a','Synthetic A'),
 ('a1100000-0000-0000-0000-000000000002','session-revoke-sql-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1100000-0000-0000-0000-000000000001','test','session-revoke-sql-a'),
 ('b1100000-0000-0000-0000-000000000002','test','session-revoke-sql-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1100000-0000-0000-0000-000000000001','b1100000-0000-0000-0000-000000000001'),
 ('a1100000-0000-0000-0000-000000000002','b1100000-0000-0000-0000-000000000002');
INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id) VALUES
 ('a1100000-0000-0000-0000-000000000001','b1100000-0000-0000-0000-000000000001','c1100000-0000-0000-0000-000000000001'),
 ('a1100000-0000-0000-0000-000000000002','b1100000-0000-0000-0000-000000000002','c1100000-0000-0000-0000-000000000001');
DO $$
DECLARE a uuid:='a1100000-0000-0000-0000-000000000001'; b uuid:='a1100000-0000-0000-0000-000000000002';
 ua uuid:='b1100000-0000-0000-0000-000000000001'; ub uuid:='b1100000-0000-0000-0000-000000000002'; sid uuid:='c1100000-0000-0000-0000-000000000001';
 marker timestamptz; prior jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(s)-'revocation_recorded_at' ORDER BY tenant_id,session_id) INTO prior FROM iam.user_auth_sessions s;
 IF EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id IN(a,b) AND revocation_recorded_at IS NOT NULL) THEN RAISE EXCEPTION 'FAIL initial marker'; END IF;
 IF iam.record_synthetic_session_revocation(a,ub,sid) OR iam.record_synthetic_session_revocation(b,ua,sid)
 OR iam.record_synthetic_session_revocation(a,ua,gen_random_uuid()) THEN RAISE EXCEPTION 'FAIL mismatched scope'; END IF;
 BEGIN PERFORM iam.record_synthetic_session_revocation(NULL,ua,sid); RAISE EXCEPTION 'FAIL null tenant'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM iam.record_synthetic_session_revocation(a,NULL,sid); RAISE EXCEPTION 'FAIL null member'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM iam.record_synthetic_session_revocation(a,ua,NULL); RAISE EXCEPTION 'FAIL null session'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  IF NOT iam.record_synthetic_session_revocation(a,ua,sid) THEN RAISE EXCEPTION 'FAIL initial transition'; END IF;
  RAISE EXCEPTION 'synthetic rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=a AND revocation_recorded_at IS NOT NULL) THEN RAISE EXCEPTION 'FAIL rollback'; END IF;
 IF NOT iam.record_synthetic_session_revocation(a,ua,sid) THEN RAISE EXCEPTION 'FAIL first transition'; END IF;
 SELECT revocation_recorded_at INTO marker FROM iam.user_auth_sessions WHERE tenant_id=a AND session_id=sid;
 IF marker IS NULL OR iam.record_synthetic_session_revocation(a,ua,sid)
 OR marker IS DISTINCT FROM (SELECT revocation_recorded_at FROM iam.user_auth_sessions WHERE tenant_id=a AND session_id=sid)
 OR EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=b AND revocation_recorded_at IS NOT NULL)
 THEN RAISE EXCEPTION 'FAIL idempotency or isolation'; END IF;
 IF prior IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(s)-'revocation_recorded_at' ORDER BY tenant_id,session_id) FROM iam.user_auth_sessions s)
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture']) AS roles(r)
 WHERE has_function_privilege(r,'iam.record_synthetic_session_revocation(uuid,uuid,uuid)','EXECUTE')
 OR has_table_privilege(r,'iam.user_auth_sessions','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
 OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='iam.record_synthetic_session_revocation(uuid,uuid,uuid)'::regprocedure AND NOT prosecdef AND provolatile='v')
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='iam.user_auth_sessions'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid='iam.user_auth_sessions'::regclass)
 THEN RAISE EXCEPTION 'FAIL historical data or ACL/RLS'; END IF;
END $$;
CREATE ROLE upc_session_revoke_probe_110 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_session_revoke_probe_110;
GRANT USAGE ON SCHEMA iam TO upc_session_revoke_probe_110;
SET SESSION AUTHORIZATION upc_session_revoke_probe_110;
DO $$ BEGIN
 BEGIN PERFORM iam.record_synthetic_session_revocation('a1100000-0000-0000-0000-000000000002','b1100000-0000-0000-0000-000000000002','c1100000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'FAIL runtime execute'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
GRANT EXECUTE ON FUNCTION iam.record_synthetic_session_revocation(uuid,uuid,uuid) TO upc_session_revoke_probe_110;
GRANT SELECT,UPDATE ON iam.user_auth_sessions TO upc_session_revoke_probe_110;
SET SESSION AUTHORIZATION upc_session_revoke_probe_110;
DO $$ BEGIN
 IF iam.record_synthetic_session_revocation('a1100000-0000-0000-0000-000000000002','b1100000-0000-0000-0000-000000000002','c1100000-0000-0000-0000-000000000001') OR EXISTS(SELECT 1 FROM iam.user_auth_sessions)
 THEN RAISE EXCEPTION 'FAIL deny-all invoker RLS'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.memberships WHERE tenant_id='a1100000-0000-0000-0000-000000000001';
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id='a1100000-0000-0000-0000-000000000001')
 OR (SELECT count(*) FROM iam.user_auth_sessions WHERE tenant_id='a1100000-0000-0000-0000-000000000002' AND revocation_recorded_at IS NULL)<>1
 THEN RAISE EXCEPTION 'FAIL membership cascade'; END IF;
END $$;
ROLLBACK;
\echo PASS synthetic session revocation marker: scoped first transition, exact retry, null denial, rollback, deny-all ACL/RLS and membership cascade
