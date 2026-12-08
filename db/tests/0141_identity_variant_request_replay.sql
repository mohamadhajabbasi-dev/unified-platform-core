\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_master_write_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_master_write_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_master_write_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_master_write_admin;
GRANT upc_runtime TO upc_master_write_a,upc_master_write_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('d1320000-0000-4000-8000-000000000001','master-write-a','Synthetic A'),('d1320000-0000-4000-8000-000000000002','master-write-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('d1320000-0000-4000-8000-000000000011','test','master-write-a'),('d1320000-0000-4000-8000-000000000012','test','master-write-b'),('d1320000-0000-4000-8000-000000000013','test','master-write-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_master_write_admin','d1320000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000011'),('d1320000-0000-4000-8000-000000000002','d1320000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_master_write_a','d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000011'),('upc_master_write_b','d1320000-0000-4000-8000-000000000002','d1320000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('d1320000-0000-4000-8000-000000000001','master-writer'),('d1320000-0000-4000-8000-000000000002','master-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.warehouse.write','content.read','content.write','platform.billing.read']) p WHERE role_key='master-writer';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='master-writer';
SET SESSION AUTHORIZATION upc_master_write_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['d1320000-0000-4000-8000-000000000001'::uuid,'d1320000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'master-write-initial',CASE WHEN t='d1320000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='d1320000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','master-write-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1320000-0000-4000-8000-000000000001','Historical product','physical'),('d1320000-0000-4000-8000-000000000002','Historical product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1320000-0000-4000-8000-000000000001','master-history','Historical warehouse'),('d1320000-0000-4000-8000-000000000002','master-history','Historical warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1320000-0000-4000-8000-000000000001','master-history','Historical article','Synthetic'),('d1320000-0000-4000-8000-000000000002','master-history','Historical article','Synthetic');

INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,CASE WHEN tenant_id='d1320000-0000-4000-8000-000000000001' THEN 'd1330000-0000-4000-8000-000000000001'::uuid ELSE 'd1330000-0000-4000-8000-000000000002'::uuid END,product_id,'label-test','Variant'
 FROM catalog.products WHERE tenant_id IN ('d1320000-0000-4000-8000-000000000001','d1320000-0000-4000-8000-000000000002');

SET SESSION AUTHORIZATION upc_master_write_b;
DO $test$
DECLARE t uuid:=iam.current_tenant_id(); p uuid; c uuid; w uuid; v uuid; x uuid; vals jsonb; request uuid:='a1410000-0000-4000-8000-000000000001'; prior jsonb;
BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id='d1330000-0000-4000-8000-000000000002';
 c:=catalog.register_attribute_definition('color','Color','option',ARRAY['Black','White']);
 w:=catalog.register_attribute_definition('weight','Weight','decimal',ARRAY[]::text[]);
 PERFORM catalog.set_variant_attribute_value('d1330000-0000-4000-8000-000000000002',c,'Black');
 PERFORM catalog.set_variant_attribute_value('d1330000-0000-4000-8000-000000000002',w,'1.00');
 PERFORM catalog.configure_product_identity(p,ARRAY[c,w]);
 vals:=jsonb_build_object(c::text,'White',w::text,'2.00');
 v:=catalog.create_identity_variant(request,p,'replay-new','New variant',vals);
 IF v IS NULL OR catalog.create_identity_variant(request,p,'replay-new','New variant',jsonb_build_object(w::text,'2.00',c::text,'White')) IS DISTINCT FROM v THEN RAISE EXCEPTION 'FAIL identity receipt replay'; END IF;
 BEGIN PERFORM catalog.create_identity_variant(request,p,'replay-new','Changed name',vals); RAISE EXCEPTION 'FAIL request conflict'; EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Conflicting identity variant request ID' THEN RAISE; END IF; END;
 BEGIN PERFORM catalog.create_identity_variant(request,p,'replay-new','New variant',jsonb_build_object(c::text,'White',w::text,'2.0')); RAISE EXCEPTION 'FAIL lexical request conflict'; EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Conflicting identity variant request ID' THEN RAISE; END IF; END;
 BEGIN PERFORM catalog.create_identity_variant('a1410000-0000-4000-8000-000000000002',p,'dupe-combo','Duplicate',jsonb_build_object(c::text,'White',w::text,'2.0')); RAISE EXCEPTION 'FAIL duplicate combination'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM catalog.create_identity_variant('a1410000-0000-4000-8000-000000000003',p,'incomplete','Incomplete',jsonb_build_object(c::text,'White')); RAISE EXCEPTION 'FAIL incomplete'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM catalog.variant_attribute_values WHERE variant_id=v)<>2 OR EXISTS(SELECT 1 FROM catalog.variants WHERE sku IN ('dupe-combo','incomplete')) THEN RAISE EXCEPTION 'FAIL canonical creation/rollback'; END IF;
 UPDATE catalog.variants SET is_active=false WHERE variant_id=v;
 UPDATE catalog.products SET is_active=false WHERE product_id=p;
 SELECT to_jsonb(z) INTO prior FROM catalog.variants z WHERE variant_id=v;
 IF catalog.create_identity_variant(request,p,'replay-new','New variant',vals) IS DISTINCT FROM v OR prior IS DISTINCT FROM (SELECT to_jsonb(z) FROM catalog.variants z WHERE variant_id=v) THEN RAISE EXCEPTION 'FAIL historical receipt reactivated variant'; END IF;
 BEGIN PERFORM count(*) FROM catalog.identity_variant_request_receipts; RAISE EXCEPTION 'FAIL raw receipt read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE catalog.identity_variant_request_receipts SET request_payload='{}'; RAISE EXCEPTION 'FAIL raw receipt write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $test$ BEGIN
 BEGIN PERFORM catalog.create_identity_variant('a1410000-0000-4000-8000-000000000001','d1330000-0000-4000-8000-000000000002','replay-new','New variant','{}'); RAISE EXCEPTION 'FAIL expired receipt admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$ BEGIN
 IF (SELECT count(*) FROM catalog.identity_variant_request_receipts)<>1 OR (SELECT count(*) FROM catalog.variants WHERE sku='replay-new')<>1 OR EXISTS(SELECT 1 FROM catalog.identity_variant_request_receipts WHERE request_id IN ('a1410000-0000-4000-8000-000000000002','a1410000-0000-4000-8000-000000000003')) THEN RAISE EXCEPTION 'FAIL durable receipt atomicity'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='catalog.identity_variant_request_receipts'::regclass AND relrowsecurity AND relforcerowsecurity) OR has_table_privilege('upc_runtime','catalog.identity_variant_request_receipts','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('upc_attribute_executor','catalog.identity_variant_request_receipts','UPDATE,DELETE') THEN RAISE EXCEPTION 'FAIL receipt ACL/RLS'; END IF;
END $test$;
\echo PASS identity request durable exact replay, lexical conflict, failed create rollback, historical inactive result, paid scope and private immutable receipt
ROLLBACK;
