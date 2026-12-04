\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_crm_review_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_crm_review_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime,upc_identity_writer TO upc_crm_review_a,upc_crm_review_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1270000-0000-0000-0000-000000000001','crm-review-a','Synthetic A'),
 ('a1270000-0000-0000-0000-000000000002','crm-review-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1270000-0000-0000-0000-000000000001','test','crm-review-a'),
 ('b1270000-0000-0000-0000-000000000002','test','crm-review-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1270000-0000-0000-0000-000000000001','b1270000-0000-0000-0000-000000000001'),
 ('a1270000-0000-0000-0000-000000000002','b1270000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_crm_review_a','a1270000-0000-0000-0000-000000000001','b1270000-0000-0000-0000-000000000001'),
 ('upc_crm_review_b','a1270000-0000-0000-0000-000000000002','b1270000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1270000-0000-0000-0000-000000000001','c1270000-0000-0000-0000-000000000001','crm-review-writer'),
 ('a1270000-0000-0000-0000-000000000002','c1270000-0000-0000-0000-000000000002','crm-review-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,permission_key FROM iam.roles CROSS JOIN iam.permissions
 WHERE role_key='crm-review-writer' AND permission_key IN ('crm.read','crm.write');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id)
 WHERE r.role_key='crm-review-writer';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic CRM review' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a1270000-0000-0000-0000-000000000001','a1270000-0000-0000-0000-000000000002') AND p.module_key='crm';

SET SESSION AUTHORIZATION upc_crm_review_a;
DO $test$
DECLARE ca uuid; cb uuid;
BEGIN
 ca:=crm.resolve_verified_customer('channel','test','anchor','Synthetic A');
 cb:=crm.resolve_verified_customer('channel','test','second','Synthetic second');
 IF ca=cb OR crm.link_verified_identity(ca,'channel','test','alias')<>ca
 OR crm.resolve_verified_customer('channel','test','alias','Synthetic ignored')<>ca THEN RAISE EXCEPTION 'FAIL identity reuse'; END IF;
 BEGIN
  PERFORM crm.link_verified_identity(cb,'channel','test','alias');
  RAISE EXCEPTION 'FAIL identity conflict';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM crm.link_verified_identity('00000000-0000-0000-0000-000000000001','channel','test','missing');
  RAISE EXCEPTION 'FAIL missing customer';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  INSERT INTO crm.customers(tenant_id,display_name) VALUES('a1270000-0000-0000-0000-000000000001','Forbidden direct');
  RAISE EXCEPTION 'FAIL direct write';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT count(*) FROM crm.customers)<>2 OR (SELECT count(*) FROM crm.customer_identifiers)<>3 THEN RAISE EXCEPTION 'FAIL A counts'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_crm_review_b;
DO $test$
DECLARE cb uuid;
BEGIN
 cb:=crm.resolve_verified_customer('channel','test','anchor','Synthetic B');
 IF (SELECT count(*) FROM crm.customers)<>1 OR (SELECT count(*) FROM crm.customer_identifiers)<>1 THEN RAISE EXCEPTION 'FAIL B isolation'; END IF;
 IF crm.resolve_verified_customer('channel','test','anchor','Ignored')<>cb THEN RAISE EXCEPTION 'FAIL B replay'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$
BEGIN
 IF (SELECT count(DISTINCT customer_id) FROM crm.customer_identifiers WHERE tenant_id IN ('a1270000-0000-0000-0000-000000000001','a1270000-0000-0000-0000-000000000002') AND normalized_value='anchor')<>2 THEN RAISE EXCEPTION 'FAIL independent identity'; END IF;
 IF (SELECT count(*) FROM pg_proc p WHERE p.oid IN ('crm.resolve_verified_customer(text,text,text,text)'::regprocedure,'crm.link_verified_identity(uuid,text,text,text)'::regprocedure) AND p.prosecdef AND p.proowner='upc_crm_executor'::regrole AND has_function_privilege('upc_identity_writer',p.oid,'EXECUTE') AND NOT has_function_privilege('upc_runtime',p.oid,'EXECUTE'))<>2 THEN RAISE EXCEPTION 'FAIL function ACL'; END IF;
END $test$;
DELETE FROM iam.role_grants WHERE tenant_id='a1270000-0000-0000-0000-000000000001' AND permission_key='crm.write';
SET SESSION AUTHORIZATION upc_crm_review_a;
DO $test$
BEGIN
 BEGIN
  PERFORM crm.resolve_verified_customer('channel','test','anchor','Synthetic');
  RAISE EXCEPTION 'FAIL revoked resolve';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM crm.link_verified_identity((SELECT customer_id FROM crm.customer_identifiers WHERE normalized_value='anchor'),'channel','test','alias');
  RAISE EXCEPTION 'FAIL revoked link';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants VALUES('a1270000-0000-0000-0000-000000000001','c1270000-0000-0000-0000-000000000001','crm.write');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a1270000-0000-0000-0000-000000000001',module_id,false,'b1270000-0000-0000-0000-000000000001','Synthetic module revoke' FROM platform.modules WHERE module_key='crm';
SET SESSION AUTHORIZATION upc_crm_review_a;
DO $test$
BEGIN
 BEGIN
  PERFORM crm.resolve_verified_customer('channel','test','denied-new','Synthetic');
  RAISE EXCEPTION 'FAIL disabled resolve';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM crm.link_verified_identity('00000000-0000-0000-0000-000000000001','channel','test','denied-new');
  RAISE EXCEPTION 'FAIL disabled link';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$
BEGIN
 IF (SELECT count(*) FROM crm.customers WHERE tenant_id IN ('a1270000-0000-0000-0000-000000000001','a1270000-0000-0000-0000-000000000002'))<>3 OR (SELECT count(*) FROM crm.customer_identifiers WHERE tenant_id IN ('a1270000-0000-0000-0000-000000000001','a1270000-0000-0000-0000-000000000002'))<>4 THEN RAISE EXCEPTION 'FAIL rejected identity effects'; END IF;
END $test$;
ROLLBACK;
\echo PASS 0127 CRM identity authorization: exact reuse, conflicting link, tenant isolation, permission/module denial, preserved ACL and no direct write
