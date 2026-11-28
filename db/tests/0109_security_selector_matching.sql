\set ON_ERROR_STOP on
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1090000-0000-0000-0000-000000000001','selector-sql-a','Synthetic A'),('a1090000-0000-0000-0000-000000000002','selector-sql-b','Synthetic B'),('a1090000-0000-0000-0000-000000000003','selector-sql-empty','Synthetic empty');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network) VALUES
 ('a1090000-0000-0000-0000-000000000001','b1090000-0000-0000-0000-000000000001','192.0.2.0/24'),
 ('a1090000-0000-0000-0000-000000000001','b1090000-0000-0000-0000-000000000002','192.0.2.128/25'),
 ('a1090000-0000-0000-0000-000000000001','b1090000-0000-0000-0000-000000000003','2001:db8::/32'),
 ('a1090000-0000-0000-0000-000000000001','b1090000-0000-0000-0000-000000000004','2001:db8::1/128'),
 ('a1090000-0000-0000-0000-000000000002','b1090000-0000-0000-0000-000000000001','192.0.2.0/24');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES
 ('a1090000-0000-0000-0000-000000000001','b1090000-0000-0000-0000-000000000005','ZZ'),('a1090000-0000-0000-0000-000000000002','b1090000-0000-0000-0000-000000000006','ZZ');

DO $$
DECLARE a uuid:='a1090000-0000-0000-0000-000000000001'; b uuid:='a1090000-0000-0000-0000-000000000002'; empty_t uuid:='a1090000-0000-0000-0000-000000000003';
 p1 uuid:='b1090000-0000-0000-0000-000000000001'; p2 uuid:='b1090000-0000-0000-0000-000000000002'; p3 uuid:='b1090000-0000-0000-0000-000000000003'; p4 uuid:='b1090000-0000-0000-0000-000000000004'; pc uuid:='b1090000-0000-0000-0000-000000000005'; pcb uuid:='b1090000-0000-0000-0000-000000000006';
 before_rows jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,policy_id) INTO before_rows FROM iam.security_policies x;
 IF (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,'192.0.2.255','ZZ')) IS DISTINCT FROM ARRAY[p1,p2,pc]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,'192.0.2.128',NULL)) IS DISTINCT FROM ARRAY[p1,p2]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,'192.0.2.0',NULL)) IS DISTINCT FROM ARRAY[p1]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,'192.0.2.127',NULL)) IS DISTINCT FROM ARRAY[p1]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,'2001:db8::1',NULL)) IS DISTINCT FROM ARRAY[p3,p4]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,'2001:db8:ffff::1',NULL)) IS DISTINCT FROM ARRAY[p3]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(a,NULL,'ZZ')) IS DISTINCT FROM ARRAY[pc]
 OR (SELECT array_agg(policy_id ORDER BY policy_id) FROM iam.match_synthetic_source_selectors(b,'192.0.2.255','ZZ')) IS DISTINCT FROM ARRAY[p1,pcb]
 THEN RAISE EXCEPTION 'FAIL containment, boundary, overlap or tenant scope'; END IF;
 IF EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors(a,'192.0.3.0','XY'))
 OR EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors(a,'2001:db9::1',NULL))
 OR EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors(a,'::ffff:192.0.2.1',NULL))
 OR EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors(a,NULL,NULL))
 OR EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors(empty_t,'192.0.2.1','ZZ'))
 OR EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors(gen_random_uuid(),'192.0.2.1','ZZ'))
 THEN RAISE EXCEPTION 'FAIL nonmatch or absent source'; END IF;
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors(NULL,'192.0.2.1','ZZ'); RAISE EXCEPTION 'FAIL null tenant'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors(a,'192.0.2.1/24',NULL); RAISE EXCEPTION 'FAIL network input'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors(a,'2001:db8::/32',NULL); RAISE EXCEPTION 'FAIL IPv6 network input'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors(a,NULL,'zz'); RAISE EXCEPTION 'FAIL lowercase'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors(a,NULL,'ZZ '); RAISE EXCEPTION 'FAIL whitespace'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors(a,NULL,''); RAISE EXCEPTION 'FAIL empty country'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF before_rows IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,policy_id) FROM iam.security_policies x)
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture']) AS roles(r)
 WHERE has_function_privilege(r,'iam.match_synthetic_source_selectors(uuid,inet,text)','EXECUTE') OR has_table_privilege(r,'iam.security_policies','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
 OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='iam.match_synthetic_source_selectors(uuid,inet,text)'::regprocedure AND NOT prosecdef AND provolatile='s')
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='iam.security_policies'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid='iam.security_policies'::regclass)
 OR EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id IN(a,b,empty_t))
 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id IN(a,b,empty_t))
 OR EXISTS(SELECT 1 FROM ops.outbox_events WHERE tenant_id IN(a,b,empty_t))
 THEN RAISE EXCEPTION 'FAIL mutation or ACL/RLS'; END IF;
END $$;
CREATE ROLE upc_selector_probe_109 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_selector_probe_109;
GRANT USAGE ON SCHEMA iam TO upc_selector_probe_109;
SET SESSION AUTHORIZATION upc_selector_probe_109;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM iam.match_synthetic_source_selectors('a1090000-0000-0000-0000-000000000001','192.0.2.1','ZZ'); RAISE EXCEPTION 'FAIL runtime execute'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
-- Even an accidental fixture execute and table grant cannot bypass forced deny-all RLS.
GRANT EXECUTE ON FUNCTION iam.match_synthetic_source_selectors(uuid,inet,text) TO upc_selector_probe_109;
GRANT SELECT ON iam.security_policies TO upc_selector_probe_109;
SET SESSION AUTHORIZATION upc_selector_probe_109;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors('a1090000-0000-0000-0000-000000000001','192.0.2.255','ZZ'))
 OR EXISTS(SELECT 1 FROM iam.match_synthetic_source_selectors('a1090000-0000-0000-0000-000000000002','192.0.2.255','ZZ'))
 THEN RAISE EXCEPTION 'FAIL RLS via invoker'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS synthetic source selector matching: host-only IPv4/IPv6, overlaps, country syntax, null and no-match, scoped read-only and deny-all RLS
