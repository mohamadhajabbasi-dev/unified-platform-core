\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_fin0123_auth_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin0123_auth_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_fin0123_auth_a,upc_fin0123_auth_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1230000-0000-0000-0000-000000000001','fin0123-a','Synthetic A'),
 ('a1230000-0000-0000-0000-000000000002','fin0123-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1230000-0000-0000-0000-000000000001','test','fin0123-a'),
 ('b1230000-0000-0000-0000-000000000002','test','fin0123-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1230000-0000-0000-0000-000000000001','b1230000-0000-0000-0000-000000000001'),
 ('a1230000-0000-0000-0000-000000000002','b1230000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_fin0123_auth_a','a1230000-0000-0000-0000-000000000001','b1230000-0000-0000-0000-000000000001'),
 ('upc_fin0123_auth_b','a1230000-0000-0000-0000-000000000002','b1230000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'fin0123-editor' FROM core.tenants WHERE tenant_key IN ('fin0123-a','fin0123-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='fin0123-editor' AND p.permission_key IN ('procurement.read','procurement.supplier.write','procurement.order.write','procurement.receive','catalog.read','inventory.read','inventory.receive','finance.read','finance.accounts.write','finance.period.manage','finance.post.purchase','finance.post.supplier_settlement');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='fin0123-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic supplier finance authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002') AND p.module_key IN ('procurement','catalog','inventory','finance');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('a1230000-0000-0000-0000-000000000001','c1230000-0000-0000-0000-000000000001','Synthetic physical A','physical'),
 ('a1230000-0000-0000-0000-000000000002','c1230000-0000-0000-0000-000000000002','Synthetic physical B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('a1230000-0000-0000-0000-000000000001','d1230000-0000-0000-0000-000000000001','c1230000-0000-0000-0000-000000000001','synthetic-a','A'),
 ('a1230000-0000-0000-0000-000000000002','d1230000-0000-0000-0000-000000000002','c1230000-0000-0000-0000-000000000002','synthetic-b','B');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES
 ('a1230000-0000-0000-0000-000000000001','e1230000-0000-0000-0000-000000000001','main','A'),
 ('a1230000-0000-0000-0000-000000000002','e1230000-0000-0000-0000-000000000002','main','B');
SET SESSION AUTHORIZATION upc_fin0123_auth_a;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic A supplier');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_auth_b;
SELECT procurement.register_counterparty('supplier',NULL,'Synthetic B supplier');
RESET SESSION AUTHORIZATION;
CREATE ROLE upc_fin0123_invoice_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin0123_invoice_b LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin0123_payment_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_fin0123_payment_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_fin0123_invoice_a,upc_fin0123_invoice_b,upc_fin0123_payment_a,upc_fin0123_payment_b;
GRANT upc_supplier_document_verifier TO upc_fin0123_invoice_a,upc_fin0123_invoice_b;
GRANT upc_supplier_payment_verifier TO upc_fin0123_payment_a,upc_fin0123_payment_b;
INSERT INTO iam.db_principals(login_role,tenant_id,user_id)
 SELECT v.login_role::name,p.tenant_id,p.user_id FROM (VALUES
 ('upc_fin0123_invoice_a','upc_fin0123_auth_a'),('upc_fin0123_payment_a','upc_fin0123_auth_a'),
 ('upc_fin0123_invoice_b','upc_fin0123_auth_b'),('upc_fin0123_payment_b','upc_fin0123_auth_b')) v(login_role,source_role)
 JOIN iam.db_principals p ON p.login_role=v.source_role::name;
DO $$
DECLARE inv regprocedure:='finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)';
 pay regprocedure:='finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)';
BEGIN
 IF NOT has_function_privilege('upc_fin0123_invoice_a',inv,'EXECUTE')
 OR has_function_privilege('upc_fin0123_invoice_a',pay,'EXECUTE')
 OR NOT has_function_privilege('upc_fin0123_payment_a',pay,'EXECUTE')
 OR has_function_privilege('upc_fin0123_payment_a',inv,'EXECUTE')
 OR has_function_privilege('upc_fin0123_auth_a',inv,'EXECUTE')
 OR has_function_privilege('upc_fin0123_auth_a',pay,'EXECUTE')
 THEN RAISE EXCEPTION 'INVALID FIXTURE: verifier ACL boundary'; END IF;
END $$;
SELECT set_config('upc_test.fin_date',(clock_timestamp() AT TIME ZONE 'UTC')::date::text,true),set_config('upc_test.fin_paid',clock_timestamp()::text,true);
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner WHERE p.oid IN ('finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)'::regprocedure,'finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)'::regprocedure) AND r.rolname='upc_finance_executor' AND p.prosecdef AND p.provolatile='v' AND p.proconfig=ARRAY['search_path=pg_catalog'])<>2
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) x WHERE p.oid IN ('finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)'::regprocedure,'finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)'::regprocedure) AND x.grantee=0 AND x.privilege_type='EXECUTE')
 OR (SELECT count(*) FROM pg_class WHERE oid IN ('finance.supplier_invoices'::regclass,'finance.supplier_settlements'::regclass,'finance.journal_entries'::regclass,'finance.journal_lines'::regclass) AND relrowsecurity AND relforcerowsecurity)<>4
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['finance.supplier_invoices','finance.supplier_settlements','finance.journal_entries','finance.journal_lines']) r(rel) WHERE has_table_privilege('upc_runtime',r.rel,'INSERT,UPDATE,DELETE'))
 THEN RAISE EXCEPTION 'FAIL supplier finance ownership/ACL/RLS contract'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_fin0123_auth_a;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
(iam.current_tenant_id(),'f1230000-0000-0000-0001-000000000001','inventory','Inventory','asset','IRR'),
(iam.current_tenant_id(),'f1230000-0000-0000-0002-000000000001','payable','Payable','liability','IRR'),
(iam.current_tenant_id(),'f1230000-0000-0000-0003-000000000001','cash','Cash','asset','IRR');
SELECT finance.open_period('Synthetic period',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+30);
SELECT set_config('upc_test.fin_a_replay_po',procurement.issue_purchase('replay',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1230000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1230000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)))::text,true);
SELECT procurement.receive_purchase(current_setting('upc_test.fin_a_replay_po')::uuid,'receipt-replay','delivery-replay');
SELECT set_config('upc_test.fin_a_ready_po',procurement.issue_purchase('ready',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1230000-0000-0000-0000-000000000001','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1230000-0000-0000-0000-000000000001','quantity',2,'unit_cost',100)))::text,true);
SELECT procurement.receive_purchase(current_setting('upc_test.fin_a_ready_po')::uuid,'receipt-ready','delivery-ready');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_invoice_a;
SELECT set_config('upc_test.fin_a_iid',finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001')::text,true);
DO $$ BEGIN
 IF finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001') IS DISTINCT FROM current_setting('upc_test.fin_a_iid')::uuid THEN RAISE EXCEPTION 'FAIL invoice exact replay'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_payment_a;
SELECT set_config('upc_test.fin_a_sid',finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001')::text,true);
DO $$ BEGIN
 IF finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001') IS DISTINCT FROM current_setting('upc_test.fin_a_sid')::uuid THEN RAISE EXCEPTION 'FAIL settlement exact replay'; END IF;
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','OVERPAY',151,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'FAIL overpay'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_auth_b;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
(iam.current_tenant_id(),'f1230000-0000-0000-0001-000000000002','inventory','Inventory','asset','IRR'),
(iam.current_tenant_id(),'f1230000-0000-0000-0002-000000000002','payable','Payable','liability','IRR'),
(iam.current_tenant_id(),'f1230000-0000-0000-0003-000000000002','cash','Cash','asset','IRR');
SELECT finance.open_period('Synthetic period',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+30);
SELECT set_config('upc_test.fin_b_replay_po',procurement.issue_purchase('replay',(SELECT counterparty_id FROM procurement.counterparties WHERE party_key='supplier'),'e1230000-0000-0000-0000-000000000002','IRR',jsonb_build_array(jsonb_build_object('variant_id','d1230000-0000-0000-0000-000000000002','quantity',2,'unit_cost',100)))::text,true);
SELECT procurement.receive_purchase(current_setting('upc_test.fin_b_replay_po')::uuid,'receipt-replay','delivery-replay');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_invoice_b;
SELECT set_config('upc_test.fin_b_iid',finance.record_supplier_invoice(current_setting('upc_test.fin_b_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000002','f1230000-0000-0000-0002-000000000002')::text,true);
DO $$ BEGIN
 IF finance.record_supplier_invoice(current_setting('upc_test.fin_b_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000002','f1230000-0000-0000-0002-000000000002') IS DISTINCT FROM current_setting('upc_test.fin_b_iid')::uuid THEN RAISE EXCEPTION 'FAIL invoice exact replay'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_payment_b;
SELECT set_config('upc_test.fin_b_sid',finance.record_supplier_settlement(current_setting('upc_test.fin_b_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000002')::text,true);
DO $$ BEGIN
 IF finance.record_supplier_settlement(current_setting('upc_test.fin_b_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000002') IS DISTINCT FROM current_setting('upc_test.fin_b_sid')::uuid THEN RAISE EXCEPTION 'FAIL settlement exact replay'; END IF;
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_b_iid')::uuid,'bank','synthetic','OVERPAY',151,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000002'); RAISE EXCEPTION 'FAIL overpay'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND permission_key='finance.post.purchase' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND role_key='fin0123-editor');
SET SESSION AUTHORIZATION upc_fin0123_invoice_a;
DO $$ BEGIN
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_ready_po')::uuid,'NEW',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice finance.post.purchase new'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice finance.post.purchase replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.post.purchase' FROM iam.roles WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND role_key='fin0123-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1230000-0000-0000-0000-000000000001',module_id,false,'b1230000-0000-0000-0000-000000000001','Synthetic 0123 revoke' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_fin0123_invoice_a;
DO $$ BEGIN
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_ready_po')::uuid,'NEW',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice finance new'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice finance replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1230000-0000-0000-0000-000000000001',module_id,true,'b1230000-0000-0000-0000-000000000001','Synthetic 0123 restore' FROM platform.modules WHERE module_key='finance';
DELETE FROM iam.role_grants WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND permission_key='procurement.read' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND role_key='fin0123-editor');
SET SESSION AUTHORIZATION upc_fin0123_invoice_a;
DO $$ BEGIN
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_ready_po')::uuid,'NEW',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice procurement.read new'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice procurement.read replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'procurement.read' FROM iam.roles WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND role_key='fin0123-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1230000-0000-0000-0000-000000000001',module_id,false,'b1230000-0000-0000-0000-000000000001','Synthetic 0123 revoke' FROM platform.modules WHERE module_key='procurement';
SET SESSION AUTHORIZATION upc_fin0123_invoice_a;
DO $$ BEGIN
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_ready_po')::uuid,'NEW',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice procurement new'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL invoice procurement replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1230000-0000-0000-0000-000000000001',module_id,true,'b1230000-0000-0000-0000-000000000001','Synthetic 0123 restore' FROM platform.modules WHERE module_key='procurement';
DELETE FROM iam.role_grants WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND permission_key='finance.post.supplier_settlement' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND role_key='fin0123-editor');
SET SESSION AUTHORIZATION upc_fin0123_payment_a;
DO $$ BEGIN
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','NEW',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'FAIL settlement finance.post.supplier_settlement new'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'FAIL settlement finance.post.supplier_settlement replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.post.supplier_settlement' FROM iam.roles WHERE tenant_id='a1230000-0000-0000-0000-000000000001' AND role_key='fin0123-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1230000-0000-0000-0000-000000000001',module_id,false,'b1230000-0000-0000-0000-000000000001','Synthetic 0123 revoke' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_fin0123_payment_a;
DO $$ BEGIN
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','NEW',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'FAIL settlement finance new'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'FAIL settlement finance replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1230000-0000-0000-0000-000000000001',module_id,true,'b1230000-0000-0000-0000-000000000001','Synthetic 0123 restore' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_fin0123_invoice_a;
DO $$ BEGIN
 IF finance.record_supplier_invoice(current_setting('upc_test.fin_a_replay_po')::uuid,'REPLAY',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001') IS DISTINCT FROM current_setting('upc_test.fin_a_iid')::uuid THEN RAISE EXCEPTION 'FAIL restored invoice replay'; END IF;
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_b_replay_po')::uuid,'CROSS',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'FAIL cross tenant invoice'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_invoice(current_setting('upc_test.fin_a_ready_po')::uuid,'ROLLBACK',current_setting('upc_test.fin_date')::date,current_setting('upc_test.fin_date')::date+7,200,'IRR',decode(repeat('ab',32),'hex'),'f1230000-0000-0000-0001-000000000001','f1230000-0000-0000-0002-000000000001'); RAISE EXCEPTION 'rollback fixture' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_fin0123_payment_a;
DO $$ BEGIN
 IF finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','REPLAY',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001') IS DISTINCT FROM current_setting('upc_test.fin_a_sid')::uuid THEN RAISE EXCEPTION 'FAIL restored settlement replay'; END IF;
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_b_iid')::uuid,'bank','synthetic','CROSS',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'FAIL cross tenant settlement'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.record_supplier_settlement(current_setting('upc_test.fin_a_iid')::uuid,'bank','synthetic','ROLLBACK',50,'IRR',current_setting('upc_test.fin_paid')::timestamptz,decode(repeat('cd',32),'hex'),'f1230000-0000-0000-0003-000000000001'); RAISE EXCEPTION 'rollback fixture' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.supplier_invoices WHERE tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM finance.supplier_settlements WHERE tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM finance.journal_entries WHERE tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002'))<>4
 OR (SELECT count(*) FROM finance.journal_lines WHERE tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002'))<>8
 OR EXISTS(SELECT 1 FROM finance.journal_lines WHERE tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002') GROUP BY tenant_id,entry_id HAVING sum(amount)<>0 OR count(*)<>2)
 OR (SELECT count(*) FROM procurement.goods_receipts WHERE tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002'))<>3
 OR EXISTS(SELECT 1 FROM finance.supplier_invoices i WHERE i.tenant_id IN ('a1230000-0000-0000-0000-000000000001','a1230000-0000-0000-0000-000000000002') AND (i.amount<>200 OR (SELECT COALESCE(sum(s.amount),0) FROM finance.supplier_settlements s WHERE s.tenant_id=i.tenant_id AND s.invoice_id=i.invoice_id)<>50))
 THEN RAISE EXCEPTION 'FAIL rejected operations changed financial facts'; END IF;
END $$;
SELECT count(*) AS upc_base_table_count FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web');
ROLLBACK;
\echo PASS supplier finance post-lock authorization: verifier ACL/RLS, six gates new and replay, independent tenant, exact retry, rollback and balanced journal
