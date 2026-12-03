\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_flowstruct_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_flowstruct_b LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_flowstruct_unmapped LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_flowstruct_platform LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_flowstruct_a,upc_flowstruct_b,upc_flowstruct_unmapped;
GRANT upc_platform_approver TO upc_flowstruct_platform;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1190000-0000-0000-0000-000000000001','flowstruct-a','Synthetic A'),
 ('a1190000-0000-0000-0000-000000000002','flowstruct-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1190000-0000-0000-0000-000000000001','test','flowstruct-a'),
 ('b1190000-0000-0000-0000-000000000002','test','flowstruct-b'),
 ('b1190000-0000-0000-0000-000000000003','test','flowstruct-platform');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1190000-0000-0000-0000-000000000001','b1190000-0000-0000-0000-000000000001'),
 ('a1190000-0000-0000-0000-000000000002','b1190000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals(login_role,tenant_id,user_id) VALUES
 ('upc_flowstruct_a','a1190000-0000-0000-0000-000000000001','b1190000-0000-0000-0000-000000000001'),
 ('upc_flowstruct_b','a1190000-0000-0000-0000-000000000002','b1190000-0000-0000-0000-000000000002');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES
 ('upc_flowstruct_platform','b1190000-0000-0000-0000-000000000003',true);
INSERT INTO ops.workflow_definitions(tenant_id,workflow_id,workflow_key) VALUES
 ('a1190000-0000-0000-0000-000000000001','d1190000-0000-0000-0000-000000000001','shared-key'),
 ('a1190000-0000-0000-0000-000000000002','d1190000-0000-0000-0000-000000000001','shared-key'),
 ('a1190000-0000-0000-0000-000000000002','d1190000-0000-0000-0000-000000000002','b-only');
-- 0119 TEST START
DO $$
DECLARE a uuid:='a1190000-0000-0000-0000-000000000001'; b uuid:='a1190000-0000-0000-0000-000000000002';
 w uuid:='d1190000-0000-0000-0000-000000000001'; bw uuid:='d1190000-0000-0000-0000-000000000002'; prior jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(d) ORDER BY tenant_id,workflow_id) INTO prior FROM ops.workflow_definitions d WHERE tenant_id IN(a,b);
 INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(a,w,1),(a,w,2),(b,w,1),(b,bw,1);
 INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES
 (a,w,1,'review',1),(a,w,1,'finish',2),(a,w,2,'review',2),(a,w,2,'finish',1),(b,w,1,'review',1);
 BEGIN INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(a,w,1); RAISE EXCEPTION 'FAIL duplicate version'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(a,bw,1); RAISE EXCEPTION 'FAIL cross tenant definition'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(a,w,0); RAISE EXCEPTION 'FAIL invalid version'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(b,w,2,'foreign-version',1); RAISE EXCEPTION 'FAIL cross tenant version'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(a,w,1,'review',3); RAISE EXCEPTION 'FAIL duplicate step key'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(a,w,1,'other',1); RAISE EXCEPTION 'FAIL duplicate layout ordinal'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(a,w,1,'invalid key',3); RAISE EXCEPTION 'FAIL invalid step key'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(a,w,1,'other',0); RAISE EXCEPTION 'FAIL invalid layout ordinal'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(a,w,1,'other',NULL); RAISE EXCEPTION 'FAIL null ordinal'; EXCEPTION WHEN not_null_violation THEN NULL; END;
 BEGIN DELETE FROM ops.workflow_versions WHERE tenant_id=a AND workflow_id=w AND version_no=1; RAISE EXCEPTION 'FAIL orphan steps'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN DELETE FROM ops.workflow_definitions WHERE tenant_id=a AND workflow_id=w; RAISE EXCEPTION 'FAIL orphan version'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(a,w,3);
  INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(a,w,3,'rollback-step',1);
  RAISE EXCEPTION 'synthetic rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF (SELECT count(*) FROM ops.workflow_versions WHERE tenant_id IN(a,b))<>4
 OR (SELECT count(*) FROM ops.workflow_steps WHERE tenant_id IN(a,b))<>5
 OR prior IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(d) ORDER BY tenant_id,workflow_id) FROM ops.workflow_definitions d WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM ops.outbox_events WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM ops.notifications WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM platform.tenant_module_grants WHERE tenant_id IN(a,b))
 OR (SELECT count(*) FROM pg_class WHERE oid IN ('ops.workflow_versions'::regclass,'ops.workflow_steps'::regclass) AND relrowsecurity AND relforcerowsecurity)<>2
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid IN ('ops.workflow_versions'::regclass,'ops.workflow_steps'::regclass))
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_platform_approver','upc_identity_writer','upc_outbox_capture']) AS roles(r) CROSS JOIN unnest(ARRAY['ops.workflow_versions','ops.workflow_steps']) AS rel(t)
 WHERE has_table_privilege(r,t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
 THEN RAISE EXCEPTION 'FAIL structure rollback, source facts or dormant ACL/RLS'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_flowstruct_a;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM ops.workflow_versions; RAISE EXCEPTION 'FAIL runtime version read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM ops.workflow_steps; RAISE EXCEPTION 'FAIL runtime step read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(iam.current_tenant_id(),'d1190000-0000-0000-0000-000000000001',9); RAISE EXCEPTION 'FAIL runtime write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
GRANT USAGE ON SCHEMA ops TO upc_flowstruct_a,upc_flowstruct_b,upc_flowstruct_unmapped,upc_flowstruct_platform;
GRANT SELECT,INSERT,UPDATE,DELETE ON ops.workflow_versions,ops.workflow_steps TO upc_flowstruct_a,upc_flowstruct_b,upc_flowstruct_unmapped,upc_flowstruct_platform;
SET SESSION AUTHORIZATION upc_flowstruct_a;
DO $$ BEGIN
 IF iam.current_tenant_id() IS DISTINCT FROM 'a1190000-0000-0000-0000-000000000001'::uuid
 OR EXISTS(SELECT 1 FROM ops.workflow_versions) OR EXISTS(SELECT 1 FROM ops.workflow_steps)
 THEN RAISE EXCEPTION 'FAIL runtime RLS'; END IF;
 BEGIN INSERT INTO ops.workflow_versions(tenant_id,workflow_id,version_no) VALUES(iam.current_tenant_id(),'d1190000-0000-0000-0000-000000000001',9); RAISE EXCEPTION 'FAIL RLS version write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO ops.workflow_steps(tenant_id,workflow_id,version_no,step_key,layout_ordinal) VALUES(iam.current_tenant_id(),'d1190000-0000-0000-0000-000000000001',1,'denied',9); RAISE EXCEPTION 'FAIL RLS step write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE ops.workflow_versions SET recorded_at=clock_timestamp(); IF FOUND THEN RAISE EXCEPTION 'FAIL RLS update'; END IF;
 DELETE FROM ops.workflow_steps; IF FOUND THEN RAISE EXCEPTION 'FAIL RLS delete'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_flowstruct_b;
DO $$ BEGIN IF iam.current_tenant_id() IS DISTINCT FROM 'a1190000-0000-0000-0000-000000000002'::uuid OR EXISTS(SELECT 1 FROM ops.workflow_versions) OR EXISTS(SELECT 1 FROM ops.workflow_steps) THEN RAISE EXCEPTION 'FAIL other tenant RLS'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_flowstruct_unmapped;
DO $$ BEGIN IF iam.current_tenant_id() IS NOT NULL OR EXISTS(SELECT 1 FROM ops.workflow_versions) OR EXISTS(SELECT 1 FROM ops.workflow_steps) THEN RAISE EXCEPTION 'FAIL unmapped RLS'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_flowstruct_platform;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM ops.workflow_versions) OR EXISTS(SELECT 1 FROM ops.workflow_steps) THEN RAISE EXCEPTION 'FAIL platform RLS bypass'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SELECT count(*) AS upc_base_table_count FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN ('r','p') AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web');
ROLLBACK;
\echo PASS dormant workflow structure: scoped versions and step layout, composite FKs, independent versions and tenants, rollback, deny-all RLS and no domain effects
