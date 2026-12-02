\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_party_upgrade_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_party_upgrade_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_party_upgrade_a,upc_party_upgrade_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a2180000-0000-0000-0000-000000000001','party-upgrade-a','Synthetic A'),
 ('a2180000-0000-0000-0000-000000000002','party-upgrade-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b2180000-0000-0000-0000-000000000001','test','party-upgrade-a'),
 ('b2180000-0000-0000-0000-000000000002','test','party-upgrade-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a2180000-0000-0000-0000-000000000001','b2180000-0000-0000-0000-000000000001'),
 ('a2180000-0000-0000-0000-000000000002','b2180000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_party_upgrade_a','a2180000-0000-0000-0000-000000000001','b2180000-0000-0000-0000-000000000001'),
 ('upc_party_upgrade_b','a2180000-0000-0000-0000-000000000002','b2180000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key)
 SELECT tenant_id,'party-upgrade-editor' FROM core.tenants WHERE tenant_key IN ('party-upgrade-a','party-upgrade-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='party-upgrade-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','crm.read');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id)
 WHERE r.role_key='party-upgrade-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic party race' FROM iam.memberships m
 CROSS JOIN platform.modules p WHERE m.tenant_id IN ('a2180000-0000-0000-0000-000000000001','a2180000-0000-0000-0000-000000000002')
 AND p.module_key IN ('procurement','crm');
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES
 ('a2180000-0000-0000-0000-000000000001','c2180000-0000-0000-0000-000000000001','Synthetic linked A1'),
 ('a2180000-0000-0000-0000-000000000001','c2180000-0000-0000-0000-000000000002','Synthetic linked A2');
SET SESSION AUTHORIZATION upc_party_upgrade_a;
SELECT procurement.register_counterparty('existing-standalone',NULL,'Synthetic existing party');
SELECT procurement.register_counterparty('existing-linked','c2180000-0000-0000-0000-000000000001',NULL);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_party_upgrade_b;
SELECT procurement.register_counterparty('existing-standalone',NULL,'Synthetic independent party');
RESET SESSION AUTHORIZATION;
-- 0118 TEST START
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner
   WHERE p.oid='procurement.register_counterparty(text,uuid,text)'::regprocedure
   AND r.rolname='upc_procurement_executor' AND p.prosecdef AND p.provolatile='v'
   AND p.proconfig=ARRAY['search_path=pg_catalog']) THEN
   RAISE EXCEPTION 'FAIL counterparty function security attributes';
 END IF;
 IF NOT has_function_privilege('upc_runtime','procurement.register_counterparty(text,uuid,text)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a
 WHERE p.oid='procurement.register_counterparty(text,uuid,text)'::regprocedure AND a.grantee=0 AND a.privilege_type='EXECUTE')
 OR has_table_privilege('upc_runtime','procurement.counterparties','INSERT')
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='procurement.counterparties'::regclass AND relrowsecurity AND relforcerowsecurity)
 THEN RAISE EXCEPTION 'FAIL counterparty ACL/RLS'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_party_upgrade_a;
DO $$ DECLARE s uuid; c uuid; BEGIN
 SELECT counterparty_id INTO STRICT s FROM procurement.counterparties WHERE party_key='existing-standalone';
 SELECT counterparty_id INTO STRICT c FROM procurement.counterparties WHERE party_key='existing-linked';
 IF procurement.register_counterparty('existing-standalone',NULL,'Synthetic existing party') IS DISTINCT FROM s
 OR procurement.register_counterparty('existing-linked','c2180000-0000-0000-0000-000000000001',NULL) IS DISTINCT FROM c
 OR (SELECT count(*) FROM procurement.counterparties)<>2
 THEN RAISE EXCEPTION 'FAIL exact existing identity or tenant isolation'; END IF;
 BEGIN
  PERFORM procurement.register_counterparty('existing-standalone',NULL,'Different');
  RAISE EXCEPTION 'FAIL accepted conflicting payload';
 EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a2180000-0000-0000-0000-000000000001' AND permission_key='procurement.supplier.write';
SET SESSION AUTHORIZATION upc_party_upgrade_a;
DO $$ BEGIN
 BEGIN
  PERFORM procurement.register_counterparty('existing-standalone',NULL,'Synthetic existing party');
  RAISE EXCEPTION 'FAIL revoked replay';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM procurement.register_counterparty('new-forbidden',NULL,'Synthetic forbidden');
  RAISE EXCEPTION 'FAIL revoked admission';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT count(*) FROM procurement.counterparties)<>2 THEN RAISE EXCEPTION 'FAIL rejected admission changed rows'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS counterparty authorization: preserved identity/replay/conflict, isolation, security attributes and denied admission
