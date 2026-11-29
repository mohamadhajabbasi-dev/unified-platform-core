\set ON_ERROR_STOP on
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1120000-0000-0000-0000-000000000001','oauth-sql-a','Synthetic A'),
 ('a1120000-0000-0000-0000-000000000002','oauth-sql-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1120000-0000-0000-0000-000000000001','test','oauth-sql-member');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1120000-0000-0000-0000-000000000001','b1120000-0000-0000-0000-000000000001'),
 ('a1120000-0000-0000-0000-000000000002','b1120000-0000-0000-0000-000000000001');
INSERT INTO platform.applications(tenant_id,application_id,app_platform,package_key,display_name) VALUES
 ('a1120000-0000-0000-0000-000000000001','c1120000-0000-0000-0000-000000000001','android','test.oauth.a','Synthetic A'),
 ('a1120000-0000-0000-0000-000000000002','c1120000-0000-0000-0000-000000000002','android','test.oauth.b','Synthetic B');
DO $$
DECLARE a uuid:='a1120000-0000-0000-0000-000000000001'; b uuid:='a1120000-0000-0000-0000-000000000002';
 u uuid:='b1120000-0000-0000-0000-000000000001'; ap uuid:='c1120000-0000-0000-0000-000000000001'; bp uuid:='c1120000-0000-0000-0000-000000000002';
 c uuid:='d1120000-0000-0000-0000-000000000001'; d uuid:='d1120000-0000-0000-0000-000000000002';
 s uuid:='e1120000-0000-0000-0000-000000000001'; s2 uuid:='e1120000-0000-0000-0000-000000000002';
BEGIN
 INSERT INTO iam.oauth_clients(tenant_id,application_id,client_registration_id) VALUES(a,ap,c),(a,ap,d),(b,bp,c);
 BEGIN
  INSERT INTO iam.oauth_clients(tenant_id,application_id,client_registration_id) VALUES(a,ap,c);
  RAISE EXCEPTION 'FAIL duplicate client registration';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  INSERT INTO iam.oauth_clients(tenant_id,application_id) VALUES(b,ap);
  RAISE EXCEPTION 'FAIL cross-tenant application reference';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id,oauth_client_registration_id) VALUES(a,u,s,c),(b,u,s,c);
 INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id) VALUES(b,u,s2);
 BEGIN
  UPDATE iam.user_auth_sessions SET oauth_client_registration_id=d WHERE tenant_id=b AND session_id=s2;
  RAISE EXCEPTION 'FAIL cross-tenant session registration';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  DELETE FROM iam.oauth_clients WHERE tenant_id=a AND client_registration_id=c;
  RAISE EXCEPTION 'FAIL referenced registration deletion';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  DELETE FROM platform.applications WHERE tenant_id=a AND application_id=ap;
  RAISE EXCEPTION 'FAIL referenced application deletion';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  UPDATE iam.user_auth_sessions SET oauth_client_registration_id=c WHERE tenant_id=b AND session_id=s2;
  RAISE EXCEPTION 'synthetic rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF NOT EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=b AND user_id=u AND session_id=s2 AND oauth_client_registration_id IS NULL)
 THEN RAISE EXCEPTION 'FAIL optional client binding rollback'; END IF;
 IF NOT iam.record_synthetic_session_revocation(a,u,s) THEN RAISE EXCEPTION 'FAIL first revocation transition'; END IF;
 IF NOT EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=a AND user_id=u AND session_id=s AND oauth_client_registration_id=c AND revocation_recorded_at IS NOT NULL)
 OR NOT EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id=b AND user_id=u AND session_id=s AND oauth_client_registration_id=c AND revocation_recorded_at IS NULL)
 THEN RAISE EXCEPTION 'FAIL registration preservation or revocation isolation'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture']) r(role_name)
 WHERE has_table_privilege(role_name,'iam.oauth_clients','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR has_column_privilege(role_name,'iam.user_auth_sessions','oauth_client_registration_id','SELECT,INSERT,UPDATE,REFERENCES'))
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='iam.oauth_clients'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid='iam.oauth_clients'::regclass)
 THEN RAISE EXCEPTION 'FAIL ACL/RLS'; END IF;
END $$;
CREATE ROLE upc_oauth_probe_112 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_oauth_probe_112;
GRANT USAGE ON SCHEMA iam TO upc_oauth_probe_112;
SET SESSION AUTHORIZATION upc_oauth_probe_112;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM iam.oauth_clients; RAISE EXCEPTION 'FAIL runtime ACL'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
GRANT SELECT,INSERT,UPDATE,DELETE ON iam.oauth_clients,iam.user_auth_sessions TO upc_oauth_probe_112;
SET SESSION AUTHORIZATION upc_oauth_probe_112;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.oauth_clients) OR EXISTS(SELECT 1 FROM iam.user_auth_sessions) THEN RAISE EXCEPTION 'FAIL RLS read'; END IF;
 UPDATE iam.oauth_clients SET recorded_at=clock_timestamp(); IF FOUND THEN RAISE EXCEPTION 'FAIL RLS update'; END IF;
 DELETE FROM iam.oauth_clients; IF FOUND THEN RAISE EXCEPTION 'FAIL RLS delete'; END IF;
 BEGIN
  INSERT INTO iam.oauth_clients(tenant_id,application_id) VALUES('a1120000-0000-0000-0000-000000000001','c1120000-0000-0000-0000-000000000001');
  RAISE EXCEPTION 'FAIL RLS insert';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.memberships WHERE tenant_id='a1120000-0000-0000-0000-000000000001' AND user_id='b1120000-0000-0000-0000-000000000001';
DO $$ BEGIN
 IF (SELECT count(*) FROM iam.oauth_clients WHERE tenant_id IN('a1120000-0000-0000-0000-000000000001','a1120000-0000-0000-0000-000000000002'))<>3
 OR EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id='a1120000-0000-0000-0000-000000000001')
 OR (SELECT count(*) FROM iam.user_auth_sessions WHERE tenant_id='a1120000-0000-0000-0000-000000000002')<>2
 THEN RAISE EXCEPTION 'FAIL membership cascade or independent application registration'; END IF;
END $$;
ROLLBACK;
\echo PASS dormant OAuth application registration: scoped application and session FK, unique identity, rollback, revocation regression, restricted delete, membership cascade and deny-all ACL/RLS
