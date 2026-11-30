\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_asset_admin_113 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_asset_writer_113 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver TO upc_asset_admin_113;
GRANT upc_runtime TO upc_asset_writer_113;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1130000-0000-0000-0000-000000000001','asset-a','Synthetic A'),('a1130000-0000-0000-0000-000000000002','asset-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1130000-0000-0000-0000-000000000001','test','asset-admin'),('b1130000-0000-0000-0000-000000000002','test','asset-writer');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_asset_admin_113','b1130000-0000-0000-0000-000000000001',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('a1130000-0000-0000-0000-000000000001','b1130000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES('upc_asset_writer_113','a1130000-0000-0000-0000-000000000001','b1130000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('a1130000-0000-0000-0000-000000000001','asset-writer');
INSERT INTO iam.role_grants(tenant_id,role_id,permission_key)
 SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='asset-writer' AND p.permission_key IN ('catalog.read','catalog.write');
INSERT INTO iam.membership_roles(tenant_id,user_id,role_id)
 SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r ON r.tenant_id=m.tenant_id WHERE r.role_key='asset-writer';
SET SESSION AUTHORIZATION upc_asset_admin_113;
SELECT platform.record_module_decision('a1130000-0000-0000-0000-000000000001','catalog',true,NULL,'Synthetic approval');
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1130000-0000-0000-0000-000000000001','c1130000-0000-0000-0000-000000000001','Synthetic A','physical'),
 ('a1130000-0000-0000-0000-000000000001','c1130000-0000-0000-0000-000000000002','Synthetic A2','physical'),
 ('a1130000-0000-0000-0000-000000000002','c1130000-0000-0000-0000-000000000001','Synthetic B','physical');
INSERT INTO content.assets(tenant_id,asset_id) VALUES
 ('a1130000-0000-0000-0000-000000000001','d1130000-0000-0000-0000-000000000001'),
 ('a1130000-0000-0000-0000-000000000002','d1130000-0000-0000-0000-000000000001'),
 ('a1130000-0000-0000-0000-000000000002','d1130000-0000-0000-0000-000000000002');
SET SESSION AUTHORIZATION upc_asset_writer_113;
INSERT INTO catalog.product_media(tenant_id,media_id,product_id,kind,storage_ref) VALUES
 (iam.current_tenant_id(),'e1130000-0000-0000-0000-000000000001','c1130000-0000-0000-0000-000000000001','image','synthetic/legacy');
DO $$ BEGIN
 IF (SELECT count(*) FROM catalog.product_media WHERE asset_id IS NULL)<>1 THEN RAISE EXCEPTION 'FAIL legacy media insert'; END IF;
 BEGIN
  INSERT INTO catalog.product_media(tenant_id,product_id,kind,storage_ref,asset_id) VALUES
  (iam.current_tenant_id(),'c1130000-0000-0000-0000-000000000001','image','synthetic/denied','d1130000-0000-0000-0000-000000000001');
  RAISE EXCEPTION 'FAIL runtime asset binding';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE catalog.product_media SET asset_id='d1130000-0000-0000-0000-000000000001';
  RAISE EXCEPTION 'FAIL runtime asset update';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM content.assets; RAISE EXCEPTION 'FAIL runtime registry ACL'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$
DECLARE a uuid:='a1130000-0000-0000-0000-000000000001'; b uuid:='a1130000-0000-0000-0000-000000000002';
 p uuid:='c1130000-0000-0000-0000-000000000001'; p2 uuid:='c1130000-0000-0000-0000-000000000002';
 d uuid:='d1130000-0000-0000-0000-000000000001'; db uuid:='d1130000-0000-0000-0000-000000000002';
 before_count bigint; prior text;
BEGIN
 BEGIN INSERT INTO content.assets(tenant_id,asset_id) VALUES(a,d); RAISE EXCEPTION 'FAIL duplicate identity'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN INSERT INTO content.assets(tenant_id,asset_id) VALUES(a,'00000000-0000-0000-0000-000000000000'); RAISE EXCEPTION 'FAIL zero identity'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN INSERT INTO content.assets(tenant_id,asset_id) VALUES('a1130000-0000-0000-0000-000000000099',d); RAISE EXCEPTION 'FAIL missing tenant'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 SELECT count(*) INTO before_count FROM ops.outbox_events WHERE tenant_id=a AND event_kind='catalog.product_media.changed';
 SELECT storage_ref INTO STRICT prior FROM catalog.product_media WHERE tenant_id=a AND media_id='e1130000-0000-0000-0000-000000000001';
 BEGIN UPDATE catalog.product_media SET asset_id=db WHERE tenant_id=a; RAISE EXCEPTION 'FAIL foreign asset'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  UPDATE catalog.product_media SET asset_id=d WHERE tenant_id=a;
  RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM catalog.product_media WHERE tenant_id=a AND asset_id IS NOT NULL)
 OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=a AND event_kind='catalog.product_media.changed')<>before_count THEN RAISE EXCEPTION 'FAIL association rollback'; END IF;
 UPDATE catalog.product_media SET asset_id=d WHERE tenant_id=a;
 UPDATE catalog.product_media SET asset_id=d WHERE tenant_id=a;
 IF (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=a AND event_kind='catalog.product_media.changed')<>before_count+1 THEN RAISE EXCEPTION 'FAIL canonical outbox link/noop'; END IF;
 BEGIN INSERT INTO catalog.product_media(tenant_id,product_id,kind,storage_ref,asset_id) VALUES(a,p,'image','synthetic/duplicate',d); RAISE EXCEPTION 'FAIL duplicate product asset'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN DELETE FROM content.assets WHERE tenant_id=a AND asset_id=d; RAISE EXCEPTION 'FAIL referenced asset delete'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO catalog.product_media(tenant_id,product_id,kind,storage_ref,asset_id) VALUES(a,p2,'image','synthetic/reuse',d),(b,p,'image','synthetic/independent',d);
 IF (SELECT count(*) FROM content.assets WHERE asset_id=d)<>2
 OR (SELECT count(*) FROM catalog.product_media WHERE tenant_id=a AND asset_id=d)<>2
 OR (SELECT count(*) FROM catalog.product_media WHERE tenant_id=b AND asset_id=d)<>1
 OR (SELECT storage_ref FROM catalog.product_media WHERE tenant_id=a AND media_id='e1130000-0000-0000-0000-000000000001') IS DISTINCT FROM prior THEN RAISE EXCEPTION 'FAIL scoped reuse or old locator'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture']) r WHERE has_table_privilege(r,'content.assets','SELECT,INSERT,UPDATE,DELETE'))
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='content.assets'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='content' AND tablename='assets')
 THEN RAISE EXCEPTION 'FAIL asset registry permissions'; END IF;
END $$;
GRANT USAGE ON SCHEMA content TO upc_asset_writer_113;
GRANT SELECT,INSERT,UPDATE,DELETE ON content.assets TO upc_asset_writer_113;
SET SESSION AUTHORIZATION upc_asset_writer_113;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM content.assets) THEN RAISE EXCEPTION 'FAIL forced RLS read'; END IF;
 UPDATE content.assets SET recorded_at=clock_timestamp(); IF FOUND THEN RAISE EXCEPTION 'FAIL RLS update'; END IF;
 DELETE FROM content.assets; IF FOUND THEN RAISE EXCEPTION 'FAIL RLS delete'; END IF;
 BEGIN INSERT INTO content.assets(tenant_id,asset_id) VALUES(iam.current_tenant_id(),'d1130000-0000-0000-0000-000000000003'); RAISE EXCEPTION 'FAIL RLS insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT count(*) FROM catalog.product_media WHERE asset_id='d1130000-0000-0000-0000-000000000001')<>2 THEN RAISE EXCEPTION 'FAIL scoped existing media read'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS synthetic asset identity: scoped reuse, old media insert, runtime binding denied, FK and uniqueness, rollback/no-op outbox, default-deny registry and restricted delete
