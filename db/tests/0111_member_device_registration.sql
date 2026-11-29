\set ON_ERROR_STOP on
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1111000-0000-0000-0000-000000000001','device-sql-a','Synthetic A'),
 ('a1111000-0000-0000-0000-000000000002','device-sql-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1111000-0000-0000-0000-000000000001','test','device-sql-a'),
 ('b1111000-0000-0000-0000-000000000002','test','device-sql-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1111000-0000-0000-0000-000000000001','b1111000-0000-0000-0000-000000000001'),
 ('a1111000-0000-0000-0000-000000000001','b1111000-0000-0000-0000-000000000002'),
 ('a1111000-0000-0000-0000-000000000002','b1111000-0000-0000-0000-000000000001');
DO $$
DECLARE a uuid:='a1111000-0000-0000-0000-000000000001'; b uuid:='a1111000-0000-0000-0000-000000000002';
 u uuid:='b1111000-0000-0000-0000-000000000001'; v uuid:='b1111000-0000-0000-0000-000000000002';
 d uuid:='c1111000-0000-0000-0000-000000000001'; e uuid:='c1111000-0000-0000-0000-000000000002';
 s uuid:='d1111000-0000-0000-0000-000000000001'; s2 uuid:='d1111000-0000-0000-0000-000000000002';
BEGIN
 INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES(a,u,d),(b,u,d),(a,v,e);
 BEGIN
  INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES(a,u,d);
  RAISE EXCEPTION 'FAIL duplicate device association';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES(b,v,d);
  RAISE EXCEPTION 'FAIL missing membership';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id,device_registration_id) VALUES(a,u,s,d),(b,u,s,d);
 INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id) VALUES(a,v,s2);
 BEGIN
  UPDATE iam.user_auth_sessions SET device_registration_id=d WHERE tenant_id=a AND session_id=s2;
  RAISE EXCEPTION 'FAIL cross-member binding';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  UPDATE iam.user_auth_sessions SET device_registration_id=e WHERE tenant_id=b AND session_id=s;
  RAISE EXCEPTION 'FAIL cross-tenant binding';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  DELETE FROM iam.member_device_registrations WHERE tenant_id=a AND user_id=u AND registration_id=d;
  RAISE EXCEPTION 'FAIL deletion of referenced association';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  UPDATE iam.user_auth_sessions SET device_registration_id=e WHERE tenant_id=a AND session_id=s2;
  RAISE EXCEPTION 'synthetic rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF NOT EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=a AND user_id=v AND session_id=s2 AND device_registration_id IS NULL)
 THEN RAISE EXCEPTION 'FAIL optional device binding rollback'; END IF;
 -- Execute the volatile mutation separately from snapshot-based read assertions.
 IF NOT iam.record_synthetic_session_revocation(a,u,s)
 THEN RAISE EXCEPTION 'FAIL first revocation transition'; END IF;
 IF NOT EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=a AND user_id=u AND session_id=s AND device_registration_id=d AND revocation_recorded_at IS NOT NULL)
 THEN RAISE EXCEPTION 'FAIL revoked session binding preservation'; END IF;
 IF NOT EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=b AND user_id=u AND session_id=s AND device_registration_id=d AND revocation_recorded_at IS NULL)
 THEN RAISE EXCEPTION 'FAIL independent tenant revocation isolation'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture']) r(role_name)
 WHERE has_table_privilege(role_name,'iam.member_device_registrations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR has_column_privilege(role_name,'iam.user_auth_sessions','device_registration_id','SELECT,INSERT,UPDATE,REFERENCES'))
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='iam.member_device_registrations'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid='iam.member_device_registrations'::regclass)
 THEN RAISE EXCEPTION 'FAIL ACL/RLS'; END IF;
END $$;
CREATE ROLE upc_device_probe_111 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_device_probe_111;
GRANT USAGE ON SCHEMA iam TO upc_device_probe_111;
GRANT SELECT,INSERT,UPDATE,DELETE ON iam.member_device_registrations,iam.user_auth_sessions TO upc_device_probe_111;
SET SESSION AUTHORIZATION upc_device_probe_111;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.member_device_registrations) OR EXISTS(SELECT 1 FROM iam.user_auth_sessions) THEN RAISE EXCEPTION 'FAIL RLS read'; END IF;
 DELETE FROM iam.member_device_registrations; IF FOUND THEN RAISE EXCEPTION 'FAIL RLS delete'; END IF;
 BEGIN
  INSERT INTO iam.member_device_registrations(tenant_id,user_id) VALUES('a1111000-0000-0000-0000-000000000001','b1111000-0000-0000-0000-000000000001');
  RAISE EXCEPTION 'FAIL RLS insert';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.memberships WHERE tenant_id='a1111000-0000-0000-0000-000000000001' AND user_id='b1111000-0000-0000-0000-000000000001';
DO $$ BEGIN
 IF (SELECT count(*) FROM iam.member_device_registrations WHERE tenant_id IN('a1111000-0000-0000-0000-000000000001','a1111000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM iam.user_auth_sessions WHERE tenant_id IN('a1111000-0000-0000-0000-000000000001','a1111000-0000-0000-0000-000000000002'))<>2
 OR EXISTS(SELECT 1 FROM iam.member_device_registrations WHERE tenant_id='a1111000-0000-0000-0000-000000000001' AND user_id='b1111000-0000-0000-0000-000000000001')
 OR EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id='a1111000-0000-0000-0000-000000000001' AND user_id='b1111000-0000-0000-0000-000000000001')
 THEN RAISE EXCEPTION 'FAIL scoped membership cascade'; END IF;
END $$;
ROLLBACK;
\echo PASS dormant device association: unique scope, same-member session FK, rollback, revocation regression, membership cascade and deny-all ACL/RLS
