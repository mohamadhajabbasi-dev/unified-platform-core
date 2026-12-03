\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_shiplink_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_shiplink_b LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_shiplink_reader LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_shiplink_none LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_shiplink_unmapped LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_shiplink_a,upc_shiplink_b,upc_shiplink_reader,upc_shiplink_none,upc_shiplink_unmapped;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1210000-0000-0000-0000-000000000001','shiplink-a','Synthetic A'),
 ('a1210000-0000-0000-0000-000000000002','shiplink-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject)
 SELECT ('b1210000-0000-0000-0000-00000000000'||i)::uuid,'test','shiplink-'||i FROM generate_series(1,4) i;
INSERT INTO iam.memberships(tenant_id,user_id)
 SELECT CASE WHEN i=2 THEN 'a1210000-0000-0000-0000-000000000002'::uuid ELSE 'a1210000-0000-0000-0000-000000000001'::uuid END,
 ('b1210000-0000-0000-0000-00000000000'||i)::uuid FROM generate_series(1,4) i;
INSERT INTO iam.db_principals(login_role,tenant_id,user_id)
 SELECT (ARRAY['upc_shiplink_a','upc_shiplink_b','upc_shiplink_reader','upc_shiplink_none'])[i]::name,
 CASE WHEN i=2 THEN 'a1210000-0000-0000-0000-000000000002'::uuid ELSE 'a1210000-0000-0000-0000-000000000001'::uuid END,
 ('b1210000-0000-0000-0000-00000000000'||i)::uuid FROM generate_series(1,4) i;
INSERT INTO iam.roles(tenant_id,role_id,role_key)
 SELECT tenant_id,('c1210000-0000-0000-0000-00000000000'||right(user_id::text,1))::uuid,'shiplink-'||right(user_id::text,1)
 FROM iam.memberships WHERE tenant_id IN ('a1210000-0000-0000-0000-000000000001','a1210000-0000-0000-0000-000000000002');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r
 ON r.tenant_id=m.tenant_id AND r.role_key='shiplink-'||right(m.user_id::text,1)
 WHERE m.tenant_id IN ('a1210000-0000-0000-0000-000000000001','a1210000-0000-0000-0000-000000000002');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.tenant_id IN ('a1210000-0000-0000-0000-000000000001','a1210000-0000-0000-0000-000000000002') AND (
 (r.role_key IN ('shiplink-1','shiplink-2') AND p.permission_key IN ('sales.read','sales.shipping_zones.write','sales.shipping.write','ops.audit.read'))
 OR (r.role_key='shiplink-3' AND p.permission_key='sales.read') OR (r.role_key='shiplink-4' AND p.permission_key='sales.shipping_zones.write'));
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1210000-0000-0000-0000-000000000001','Synthetic shipping approval'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('shiplink-a','shiplink-b') AND m.module_key='sales';
SET SESSION AUTHORIZATION upc_shiplink_a;
SELECT sales.register_shipping_method('method-1','Synthetic A method 1');
SELECT sales.register_shipping_method('method-2','Synthetic A method 2');
SELECT sales.register_shipping_zone('zone-1','Synthetic A zone 1');
SELECT sales.register_shipping_zone('zone-2','Synthetic A zone 2');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_shiplink_b;
SELECT sales.register_shipping_method('method-1','Synthetic B method 1');
SELECT sales.register_shipping_method('method-2','Synthetic B method 2');
SELECT sales.register_shipping_zone('zone-1','Synthetic B zone 1');
SELECT sales.register_shipping_zone('zone-2','Synthetic B zone 2');
RESET SESSION AUTHORIZATION;
-- 0121 TEST START
DO $$
DECLARE a uuid:='a1210000-0000-0000-0000-000000000001'; b uuid:='a1210000-0000-0000-0000-000000000002';
 am1 uuid; am2 uuid; az1 uuid; az2 uuid; bm1 uuid; bz1 uuid; before_facts jsonb; after_facts jsonb;
BEGIN
 SELECT method_id INTO STRICT am1 FROM sales.shipping_methods WHERE tenant_id=a AND method_key='method-1';
 SELECT method_id INTO STRICT am2 FROM sales.shipping_methods WHERE tenant_id=a AND method_key='method-2';
 SELECT zone_id INTO STRICT az1 FROM sales.shipping_zones WHERE tenant_id=a AND zone_key='zone-1';
 SELECT zone_id INTO STRICT az2 FROM sales.shipping_zones WHERE tenant_id=a AND zone_key='zone-2';
 SELECT method_id INTO STRICT bm1 FROM sales.shipping_methods WHERE tenant_id=b AND method_key='method-1';
 SELECT zone_id INTO STRICT bz1 FROM sales.shipping_zones WHERE tenant_id=b AND zone_key='zone-1';
 SELECT jsonb_build_array(
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,method_id) FROM sales.shipping_methods t WHERE tenant_id IN(a,b)),
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,zone_id) FROM sales.shipping_zones t WHERE tenant_id IN(a,b)),
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,event_id) FROM ops.audit_events t WHERE tenant_id IN(a,b))
 ) INTO before_facts;
 INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,am1,az1),(a,am1,az2),(a,am2,az1),(b,bm1,bz1);
 BEGIN INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,am1,az1); RAISE EXCEPTION 'FAIL duplicate association'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,bm1,az1); RAISE EXCEPTION 'FAIL foreign method'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,am1,bz1); RAISE EXCEPTION 'FAIL foreign zone'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,NULL,az1); RAISE EXCEPTION 'FAIL null method'; EXCEPTION WHEN not_null_violation THEN NULL; END;
 BEGIN INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,am1,NULL); RAISE EXCEPTION 'FAIL null zone'; EXCEPTION WHEN not_null_violation THEN NULL; END;
 BEGIN DELETE FROM sales.shipping_methods WHERE tenant_id=a AND method_id=am1; RAISE EXCEPTION 'FAIL orphan method'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN DELETE FROM sales.shipping_zones WHERE tenant_id=a AND zone_id=az1; RAISE EXCEPTION 'FAIL orphan zone'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN INSERT INTO sales.shipping_method_zones(tenant_id,method_id,zone_id) VALUES(a,am2,az2); RAISE EXCEPTION 'synthetic rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 SELECT jsonb_build_array(
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,method_id) FROM sales.shipping_methods t WHERE tenant_id IN(a,b)),
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,zone_id) FROM sales.shipping_zones t WHERE tenant_id IN(a,b)),
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,event_id) FROM ops.audit_events t WHERE tenant_id IN(a,b))
 ) INTO after_facts;
 IF before_facts IS DISTINCT FROM after_facts
 OR (SELECT count(*) FROM sales.shipping_method_zones WHERE tenant_id IN(a,b))<>4
 OR EXISTS(SELECT 1 FROM sales.orders WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM sales.payments WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM inventory.stock_ledger WHERE tenant_id IN(a,b))
 OR EXISTS(SELECT 1 FROM ops.outbox_events WHERE tenant_id IN(a,b))
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='sales.shipping_method_zones'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid='sales.shipping_method_zones'::regclass)
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture','upc_shipping_executor','upc_shipzone_executor','upc_sales_executor']) AS roles(r) WHERE has_table_privilege(r,'sales.shipping_method_zones','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
 THEN RAISE EXCEPTION 'FAIL dormant association, ACL/RLS or prior facts'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_shiplink_a;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM sales.shipping_method_zones; RAISE EXCEPTION 'FAIL runtime read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO sales.shipping_method_zones SELECT m.tenant_id,m.method_id,z.zone_id FROM sales.shipping_methods m JOIN sales.shipping_zones z USING(tenant_id) LIMIT 1; RAISE EXCEPTION 'FAIL runtime write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
-- Deliberate temporary grants in rolled-back acceptance test: RLS must still deny.
GRANT SELECT,INSERT,UPDATE,DELETE ON sales.shipping_method_zones TO upc_shiplink_a,upc_shiplink_b,upc_shiplink_unmapped;
SET SESSION AUTHORIZATION upc_shiplink_a;
DO $$ BEGIN
 IF iam.current_tenant_id() IS DISTINCT FROM 'a1210000-0000-0000-0000-000000000001'::uuid OR EXISTS(SELECT 1 FROM sales.shipping_method_zones) THEN RAISE EXCEPTION 'FAIL deny-all RLS'; END IF;
 BEGIN INSERT INTO sales.shipping_method_zones SELECT m.tenant_id,m.method_id,z.zone_id FROM sales.shipping_methods m JOIN sales.shipping_zones z USING(tenant_id) LIMIT 1; RAISE EXCEPTION 'FAIL RLS write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE sales.shipping_method_zones SET recorded_at=clock_timestamp(); IF FOUND THEN RAISE EXCEPTION 'FAIL RLS update'; END IF;
 DELETE FROM sales.shipping_method_zones; IF FOUND THEN RAISE EXCEPTION 'FAIL RLS delete'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_shiplink_b;
DO $$ BEGIN IF iam.current_tenant_id() IS DISTINCT FROM 'a1210000-0000-0000-0000-000000000002'::uuid OR EXISTS(SELECT 1 FROM sales.shipping_method_zones) THEN RAISE EXCEPTION 'FAIL other tenant RLS'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_shiplink_unmapped;
DO $$ BEGIN IF iam.current_tenant_id() IS NOT NULL OR EXISTS(SELECT 1 FROM sales.shipping_method_zones) THEN RAISE EXCEPTION 'FAIL unmapped RLS'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SELECT count(*) AS upc_base_table_count FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN ('r','p') AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web');
ROLLBACK;
\echo PASS dormant shipping method-zone association: composite FKs, independent pairs and tenants, rollback, deny-all RLS, unchanged parents/audit and no order effect
