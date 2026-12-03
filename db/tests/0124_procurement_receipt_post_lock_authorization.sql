\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_rec0124_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_rec0124_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_rec0124_a,upc_rec0124_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1240000-0000-0000-0000-000000000001','rec0124-a','Synthetic A'),
 ('a1240000-0000-0000-0000-000000000002','rec0124-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1240000-0000-0000-0000-000000000001','test','rec0124-a'),
 ('b1240000-0000-0000-0000-000000000002','test','rec0124-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1240000-0000-0000-0000-000000000001','b1240000-0000-0000-0000-000000000001'),
 ('a1240000-0000-0000-0000-000000000002','b1240000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_rec0124_a','a1240000-0000-0000-0000-000000000001','b1240000-0000-0000-0000-000000000001'),
 ('upc_rec0124_b','a1240000-0000-0000-0000-000000000002','b1240000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'rec0124-editor' FROM core.tenants WHERE tenant_key IN ('rec0124-a','rec0124-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='rec0124-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','procurement.order.write','procurement.receive','catalog.read','inventory.read','inventory.receive');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='rec0124-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic procurement receipt/cancellation authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002') AND p.module_key IN ('procurement','catalog','inventory');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1240000-0000-0000-0000-000000000001','c1240000-0000-0000-0000-000000000001','Synthetic physical A','physical'),
 ('a1240000-0000-0000-0000-000000000002','c1240000-0000-0000-0000-000000000002','Synthetic physical B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1240000-0000-0000-0000-000000000001','d1240000-0000-0000-0000-000000000001','c1240000-0000-0000-0000-000000000001','synthetic-a','A'),
 ('a1240000-0000-0000-0000-000000000002','d1240000-0000-0000-0000-000000000002','c1240000-0000-0000-0000-000000000002','synthetic-b','B');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('a1240000-0000-0000-0000-000000000001','e1240000-0000-0000-0000-000000000001','main','A'),
 ('a1240000-0000-0000-0000-000000000002','e1240000-0000-0000-0000-000000000002','main','B');
SET SESSION AUTHORIZATION upc_rec0124_a;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic A supplier');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_rec0124_b;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic B supplier');
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('upc_rec0124_a','upc_rec0124_b') AND (rolsuper OR rolbypassrls))
 OR NOT has_function_privilege('upc_rec0124_a','procurement.cancel_purchase(uuid)','EXECUTE')
 OR NOT has_function_privilege('upc_rec0124_a','procurement.receive_purchase_allocated(uuid,text,text,jsonb)','EXECUTE')
 OR NOT has_function_privilege('upc_rec0124_a','procurement.receive_purchase(uuid,text,text)','EXECUTE')
 OR has_function_privilege('upc_rec0124_a','inventory.post_allocated_receipt(uuid,uuid,uuid,uuid,bigint,text)','EXECUTE')
 THEN RAISE EXCEPTION 'INVALID FIXTURE: ordinary runtime ACL boundary'; END IF;
END $$;
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner WHERE p.oid IN ('procurement.cancel_purchase(uuid)'::regprocedure,'procurement.receive_purchase_allocated(uuid,text,text,jsonb)'::regprocedure) AND r.rolname='upc_procurement_executor' AND p.prosecdef AND p.provolatile='v' AND p.proconfig=ARRAY['search_path=pg_catalog'])<>2
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) x WHERE p.oid IN ('procurement.cancel_purchase(uuid)'::regprocedure,'procurement.receive_purchase_allocated(uuid,text,text,jsonb)'::regprocedure) AND x.grantee=0 AND x.privilege_type='EXECUTE')
 OR (SELECT count(*) FROM pg_class WHERE oid IN ('procurement.purchase_orders'::regclass,'procurement.purchase_items'::regclass,'procurement.goods_receipts'::regclass,'procurement.receipt_items'::regclass,'inventory.stock_ledger'::regclass) AND relrowsecurity AND relforcerowsecurity)<>5
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['procurement.purchase_orders','procurement.purchase_items','procurement.goods_receipts','procurement.receipt_items','inventory.stock_ledger']) r(rel) WHERE has_table_privilege('upc_runtime',r.rel,'INSERT,UPDATE,DELETE'))
 THEN RAISE EXCEPTION 'FAIL procurement receipt/cancel owner/ACL/RLS contract'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_rec0124_a;
SELECT set_config('upc_test.rec_a_cancel',procurement.issue_purchase('cancel',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1240000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)))::text,true);
SELECT set_config('upc_test.rec_a_receipt',procurement.issue_purchase('receipt',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1240000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)))::text,true);
SELECT set_config('upc_test.rec_a_ready',procurement.issue_purchase('ready',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1240000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)))::text,true);
SELECT procurement.cancel_purchase(current_setting('upc_test.rec_a_cancel')::uuid);
SELECT set_config('upc_test.rec_a_rid',procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2)))::text,true);
DO $$ BEGIN
 IF procurement.cancel_purchase(current_setting('upc_test.rec_a_cancel')::uuid) IS DISTINCT FROM current_setting('upc_test.rec_a_cancel')::uuid OR procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))) IS DISTINCT FROM current_setting('upc_test.rec_a_rid')::uuid OR procurement.receive_purchase(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay') IS DISTINCT FROM current_setting('upc_test.rec_a_rid')::uuid THEN RAISE EXCEPTION 'FAIL positive replay/wrapper'; END IF;
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_a_receipt')::uuid); RAISE EXCEPTION 'FAIL cancel received'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_cancel')::uuid,'receipt-cancelled','delivery-cancelled',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receive cancelled'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-different',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL conflicting receipt replay'; EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_rec0124_b;
SELECT set_config('upc_test.rec_b_cancel',procurement.issue_purchase('cancel',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1240000-0000-0000-0000-000000000002','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2,'unit_cost',100)))::text,true);
SELECT set_config('upc_test.rec_b_receipt',procurement.issue_purchase('receipt',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1240000-0000-0000-0000-000000000002','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2,'unit_cost',100)))::text,true);
SELECT set_config('upc_test.rec_b_ready',procurement.issue_purchase('ready',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1240000-0000-0000-0000-000000000002','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2,'unit_cost',100)))::text,true);
SELECT procurement.cancel_purchase(current_setting('upc_test.rec_b_cancel')::uuid);
SELECT set_config('upc_test.rec_b_rid',procurement.receive_purchase_allocated(current_setting('upc_test.rec_b_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2)))::text,true);
DO $$ BEGIN
 IF procurement.cancel_purchase(current_setting('upc_test.rec_b_cancel')::uuid) IS DISTINCT FROM current_setting('upc_test.rec_b_cancel')::uuid OR procurement.receive_purchase_allocated(current_setting('upc_test.rec_b_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2))) IS DISTINCT FROM current_setting('upc_test.rec_b_rid')::uuid OR procurement.receive_purchase(current_setting('upc_test.rec_b_receipt')::uuid,'receipt-replay','delivery-replay') IS DISTINCT FROM current_setting('upc_test.rec_b_rid')::uuid THEN RAISE EXCEPTION 'FAIL positive replay/wrapper'; END IF;
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_b_receipt')::uuid); RAISE EXCEPTION 'FAIL cancel received'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_b_cancel')::uuid,'receipt-cancelled','delivery-cancelled',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2))); RAISE EXCEPTION 'FAIL receive cancelled'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_b_receipt')::uuid,'receipt-replay','delivery-different',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000002','quantity',2))); RAISE EXCEPTION 'FAIL conflicting receipt replay'; EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND permission_key='procurement.order.write' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND role_key='rec0124-editor');
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_a_ready')::uuid); RAISE EXCEPTION 'FAIL cancel procurement.order.write denial 1'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_a_cancel')::uuid); RAISE EXCEPTION 'FAIL cancel procurement.order.write denial 2'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'procurement.order.write' FROM iam.roles WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND role_key='rec0124-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1240000-0000-0000-0000-000000000001',module_id,false,'b1240000-0000-0000-0000-000000000001','Synthetic 0124 revoke' FROM platform.modules WHERE module_key='procurement';
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_a_ready')::uuid); RAISE EXCEPTION 'FAIL cancel procurement denial 1'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_a_cancel')::uuid); RAISE EXCEPTION 'FAIL cancel procurement denial 2'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1240000-0000-0000-0000-000000000001',module_id,true,'b1240000-0000-0000-0000-000000000001','Synthetic 0124 restore' FROM platform.modules WHERE module_key='procurement';
DELETE FROM iam.role_grants WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND permission_key='procurement.receive' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND role_key='rec0124-editor');
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt procurement.receive denial 1'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt procurement.receive denial 2'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new'); RAISE EXCEPTION 'FAIL receipt procurement.receive denial 3'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay'); RAISE EXCEPTION 'FAIL receipt procurement.receive denial 4'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'procurement.receive' FROM iam.roles WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND role_key='rec0124-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1240000-0000-0000-0000-000000000001',module_id,false,'b1240000-0000-0000-0000-000000000001','Synthetic 0124 revoke' FROM platform.modules WHERE module_key='procurement';
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt procurement denial 1'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt procurement denial 2'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new'); RAISE EXCEPTION 'FAIL receipt procurement denial 3'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay'); RAISE EXCEPTION 'FAIL receipt procurement denial 4'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1240000-0000-0000-0000-000000000001',module_id,true,'b1240000-0000-0000-0000-000000000001','Synthetic 0124 restore' FROM platform.modules WHERE module_key='procurement';
DELETE FROM iam.role_grants WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND permission_key='inventory.receive' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND role_key='rec0124-editor');
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt inventory.receive denial 1'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt inventory.receive denial 2'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new'); RAISE EXCEPTION 'FAIL receipt inventory.receive denial 3'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay'); RAISE EXCEPTION 'FAIL receipt inventory.receive denial 4'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'inventory.receive' FROM iam.roles WHERE tenant_id='a1240000-0000-0000-0000-000000000001' AND role_key='rec0124-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1240000-0000-0000-0000-000000000001',module_id,false,'b1240000-0000-0000-0000-000000000001','Synthetic 0124 revoke' FROM platform.modules WHERE module_key='inventory';
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt inventory denial 1'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL receipt inventory denial 2'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_ready')::uuid,'receipt-new','delivery-new'); RAISE EXCEPTION 'FAIL receipt inventory denial 3'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay'); RAISE EXCEPTION 'FAIL receipt inventory denial 4'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1240000-0000-0000-0000-000000000001',module_id,true,'b1240000-0000-0000-0000-000000000001','Synthetic 0124 restore' FROM platform.modules WHERE module_key='inventory';
SET SESSION AUTHORIZATION upc_rec0124_a;
DO $$ BEGIN
 IF procurement.cancel_purchase(current_setting('upc_test.rec_a_cancel')::uuid) IS DISTINCT FROM current_setting('upc_test.rec_a_cancel')::uuid OR procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_receipt')::uuid,'receipt-replay','delivery-replay',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))) IS DISTINCT FROM current_setting('upc_test.rec_a_rid')::uuid THEN RAISE EXCEPTION 'FAIL restored gate retry'; END IF;
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_b_ready')::uuid); RAISE EXCEPTION 'FAIL cross tenant cancel'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_b_ready')::uuid,'receipt-cross','delivery-cross',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'FAIL cross tenant receipt'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM procurement.cancel_purchase(current_setting('upc_test.rec_a_ready')::uuid); RAISE EXCEPTION 'rollback fixture' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 BEGIN PERFORM procurement.receive_purchase_allocated(current_setting('upc_test.rec_a_ready')::uuid,'receipt-rollback','delivery-rollback',jsonb_build_array(jsonb_build_object('variant_id','d1240000-0000-0000-0000-000000000001','quantity',2))); RAISE EXCEPTION 'rollback fixture' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN
 IF (SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))<>6
 OR (SELECT count(*) FROM procurement.purchase_orders WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002') AND cancelled_at IS NOT NULL)<>2
 OR (SELECT count(*) FROM procurement.purchase_items WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))<>6
 OR (SELECT count(*) FROM procurement.goods_receipts WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM procurement.receipt_items WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM inventory.stock_ledger WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))<>2
 OR (SELECT sum(quantity_delta) FROM inventory.stock_ledger WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002')) IS DISTINCT FROM 4::numeric
 OR EXISTS(SELECT 1 FROM finance.supplier_invoices WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))
 OR EXISTS(SELECT 1 FROM finance.journal_entries WHERE tenant_id IN ('a1240000-0000-0000-0000-000000000001','a1240000-0000-0000-0000-000000000002'))
 THEN RAISE EXCEPTION 'FAIL rejected operations changed lifecycle facts'; END IF;
END $$;
SELECT count(*) AS upc_base_table_count FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web');
ROLLBACK;
\echo PASS procurement receipt/cancel authorization: ACL/RLS, six gates new and replay, wrapper, independent tenants, rollback and one stock movement per receipt
