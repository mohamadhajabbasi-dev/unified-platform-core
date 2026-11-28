\set ON_ERROR_STOP on
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1080000-0000-0000-0000-000000000001','inbound-sql-a','Synthetic A'),('a1080000-0000-0000-0000-000000000002','inbound-sql-b','Synthetic B');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1080000-0000-0000-0000-000000000001','b1080000-0000-0000-0000-000000000001','Synthetic A','physical'),('a1080000-0000-0000-0000-000000000002','b1080000-0000-0000-0000-000000000002','Synthetic B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1080000-0000-0000-0000-000000000001','e1080000-0000-0000-0000-000000000001','b1080000-0000-0000-0000-000000000001','inbound-1','Synthetic'),('a1080000-0000-0000-0000-000000000001','e1080000-0000-0000-0000-000000000002','b1080000-0000-0000-0000-000000000001','inbound-2','Synthetic'),('a1080000-0000-0000-0000-000000000002','e1080000-0000-0000-0000-000000000003','b1080000-0000-0000-0000-000000000002','inbound-1','Synthetic');
INSERT INTO ops.integration_connections(tenant_id,connection_id,connection_key,adapter_key) VALUES
 ('a1080000-0000-0000-0000-000000000001','c1080000-0000-0000-0000-000000000001','one','synthetic-inbound-mapping'),('a1080000-0000-0000-0000-000000000001','c1080000-0000-0000-0000-000000000002','two','synthetic-inbound-mapping'),
 ('a1080000-0000-0000-0000-000000000002','c1080000-0000-0000-0000-000000000003','one','synthetic-inbound-mapping'),('a1080000-0000-0000-0000-000000000001','c1080000-0000-0000-0000-000000000004','other','synthetic');

DO $$
DECLARE a uuid:='a1080000-0000-0000-0000-000000000001'; b uuid:='a1080000-0000-0000-0000-000000000002';
 c uuid:='c1080000-0000-0000-0000-000000000001'; c2 uuid:='c1080000-0000-0000-0000-000000000002'; cb uuid:='c1080000-0000-0000-0000-000000000003'; cx uuid:='c1080000-0000-0000-0000-000000000004';
 v uuid:='e1080000-0000-0000-0000-000000000001'; v2 uuid:='e1080000-0000-0000-0000-000000000002'; vb uuid:='e1080000-0000-0000-0000-000000000003';
 ev uuid:='d1080000-0000-0000-0000-000000000001'; ev2 uuid:='d1080000-0000-0000-0000-000000000002'; ev3 uuid:='d1080000-0000-0000-0000-000000000003'; ev4 uuid:='d1080000-0000-0000-0000-000000000004'; ev5 uuid:='d1080000-0000-0000-0000-000000000005';
 ext uuid:='f1080000-0000-0000-0000-000000000001'; ext2 uuid:='f1080000-0000-0000-0000-000000000002'; oldmap jsonb; oldin jsonb; facts jsonb;
BEGIN
 SELECT jsonb_build_array(
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,product_id) FROM catalog.products x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,variant_id) FROM catalog.variants x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM catalog.price_entries x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM inventory.stock_ledger x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,event_id) FROM ops.outbox_events x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,connection_id) FROM ops.integration_connections x)) INTO facts;
 IF ops.process_synthetic_inbound_variant(a,c,ev,ext,v) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL initial atomic effect'; END IF;
 SELECT to_jsonb(x) INTO STRICT oldmap FROM ops.external_variant_mappings x WHERE tenant_id=a AND connection_id=c AND external_variant_id=ext;
 SELECT to_jsonb(x) INTO STRICT oldin FROM ops.inbound_inbox x WHERE tenant_id=a AND connection_id=c AND source_event_id=ev;
 IF ops.process_synthetic_inbound_variant(a,c,ev,ext,v) IS DISTINCT FROM false
 OR ops.process_synthetic_inbound_variant(a,c,ev,ext2,v2) IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL repeated identity'; END IF;
 IF EXISTS(SELECT 1 FROM ops.external_variant_mappings WHERE tenant_id=a AND connection_id=c AND external_variant_id=ext2) THEN RAISE EXCEPTION 'FAIL reused identity effect'; END IF;
 IF ops.process_synthetic_inbound_variant(a,c,ev2,ext,v) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL new event existing mapping'; END IF;
 BEGIN PERFORM ops.process_synthetic_inbound_variant(a,c,ev3,ext,v2); RAISE EXCEPTION 'FAIL conflicting mapping'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM ops.process_synthetic_inbound_variant(a,c,ev3,ext2,vb); RAISE EXCEPTION 'FAIL foreign target'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM ops.process_synthetic_inbound_variant(a,c,ev3,ext2,gen_random_uuid()); RAISE EXCEPTION 'FAIL missing target'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 IF EXISTS(SELECT 1 FROM ops.inbound_inbox WHERE tenant_id=a AND connection_id=c AND source_event_id=ev3) THEN RAISE EXCEPTION 'FAIL identity survived mapping error'; END IF;
 BEGIN
  IF ops.process_synthetic_inbound_variant(a,c,ev3,ext2,v2) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL rollback fixture'; END IF;
  RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM ops.inbound_inbox WHERE tenant_id=a AND connection_id=c AND source_event_id=ev3)
 OR EXISTS(SELECT 1 FROM ops.external_variant_mappings WHERE tenant_id=a AND connection_id=c AND external_variant_id=ext2) THEN RAISE EXCEPTION 'FAIL rollback atomicity'; END IF;
 IF ops.process_synthetic_inbound_variant(a,c,ev3,ext2,v2) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL retry after rollback'; END IF;
 IF ops.process_synthetic_inbound_variant(a,c2,ev,ext,v2) IS DISTINCT FROM true OR ops.process_synthetic_inbound_variant(b,cb,ev,ext,vb) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL independent scopes'; END IF;
 IF ops.record_synthetic_inbound_identity(a,c,ev4) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL old identity fixture'; END IF;
 IF ops.process_synthetic_inbound_variant(a,c,ev4,gen_random_uuid(),v) IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL old identity bypass'; END IF;
 BEGIN PERFORM ops.process_synthetic_inbound_variant(a,cb,ev5,ext,v); RAISE EXCEPTION 'FAIL foreign connection'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM ops.process_synthetic_inbound_variant(a,cx,ev5,ext,v); RAISE EXCEPTION 'FAIL nonfixture adapter'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM ops.process_synthetic_inbound_variant(a,c,ev5,NULL,v); RAISE EXCEPTION 'FAIL null external'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM ops.inbound_inbox WHERE tenant_id IN(a,b))<>6
 OR (SELECT count(*) FROM ops.external_variant_mappings WHERE tenant_id IN(a,b))<>4
 OR oldmap IS DISTINCT FROM (SELECT to_jsonb(x) FROM ops.external_variant_mappings x WHERE tenant_id=a AND connection_id=c AND external_variant_id=ext)
 OR oldin IS DISTINCT FROM (SELECT to_jsonb(x) FROM ops.inbound_inbox x WHERE tenant_id=a AND connection_id=c AND source_event_id=ev)
 OR facts IS DISTINCT FROM jsonb_build_array(
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,product_id) FROM catalog.products x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,variant_id) FROM catalog.variants x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM catalog.price_entries x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM inventory.stock_ledger x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,event_id) FROM ops.outbox_events x),
  (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,connection_id) FROM ops.integration_connections x))
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_identity_writer','upc_platform_approver','upc_outbox_capture']) AS roles(r)
 WHERE has_function_privilege(r,'ops.process_synthetic_inbound_variant(uuid,uuid,uuid,uuid,uuid)','EXECUTE'))
 OR EXISTS(SELECT 1 FROM pg_proc WHERE oid='ops.process_synthetic_inbound_variant(uuid,uuid,uuid,uuid,uuid)'::regprocedure AND prosecdef)
 OR (SELECT count(*) FROM pg_class WHERE oid IN('ops.inbound_inbox'::regclass,'ops.external_variant_mappings'::regclass) AND relrowsecurity AND relforcerowsecurity)<>2
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid IN('ops.inbound_inbox'::regclass,'ops.external_variant_mappings'::regclass))
 THEN RAISE EXCEPTION 'FAIL counts, scope, unchanged facts or ACL/RLS'; END IF;
END $$;
CREATE ROLE upc_inbound_probe_108 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA ops TO upc_inbound_probe_108;
SET SESSION AUTHORIZATION upc_inbound_probe_108;
DO $$ BEGIN
 BEGIN PERFORM ops.process_synthetic_inbound_variant(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid());
 RAISE EXCEPTION 'FAIL public execute'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS atomic synthetic inbound mapping: rollback identity on mapping failure, replay no effect, scoped independence, canonical facts and deny-all ACL/RLS
