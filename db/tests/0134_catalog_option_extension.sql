\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_option_pair_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_option_pair_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_option_pair_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_option_pair_admin;
GRANT upc_runtime TO upc_option_pair_a,upc_option_pair_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('d1360000-0000-4000-8000-000000000001','option-pair-a','Synthetic A'),('d1360000-0000-4000-8000-000000000002','option-pair-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('d1360000-0000-4000-8000-000000000011','test','option-pair-a'),('d1360000-0000-4000-8000-000000000012','test','option-pair-b'),('d1360000-0000-4000-8000-000000000013','test','option-pair-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_option_pair_admin','d1360000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('d1360000-0000-4000-8000-000000000001','d1360000-0000-4000-8000-000000000011'),('d1360000-0000-4000-8000-000000000002','d1360000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_option_pair_a','d1360000-0000-4000-8000-000000000001','d1360000-0000-4000-8000-000000000011'),('upc_option_pair_b','d1360000-0000-4000-8000-000000000002','d1360000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('d1360000-0000-4000-8000-000000000001','option-pair-writer'),('d1360000-0000-4000-8000-000000000002','option-pair-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.warehouse.write','content.read','content.write','platform.billing.read']) p WHERE role_key='option-pair-writer' AND tenant_id IN ('d1360000-0000-4000-8000-000000000001','d1360000-0000-4000-8000-000000000002');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='option-pair-writer' AND m.tenant_id IN ('d1360000-0000-4000-8000-000000000001','d1360000-0000-4000-8000-000000000002');
SET SESSION AUTHORIZATION upc_option_pair_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['d1360000-0000-4000-8000-000000000001'::uuid,'d1360000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'option-pair-initial',CASE WHEN t='d1360000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='d1360000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','option-pair-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1360000-0000-4000-8000-000000000001','Historical product','physical'),('d1360000-0000-4000-8000-000000000002','Historical product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1360000-0000-4000-8000-000000000001','master-history','Historical warehouse'),('d1360000-0000-4000-8000-000000000002','master-history','Historical warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1360000-0000-4000-8000-000000000001','master-history','Historical article','Synthetic'),('d1360000-0000-4000-8000-000000000002','master-history','Historical article','Synthetic');

INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,CASE WHEN tenant_id='d1360000-0000-4000-8000-000000000001' THEN 'd1370000-0000-4000-8000-000000000001'::uuid ELSE 'd1370000-0000-4000-8000-000000000002'::uuid END,product_id,'label-test','Variant'
 FROM catalog.products WHERE tenant_id IN ('d1360000-0000-4000-8000-000000000001','d1360000-0000-4000-8000-000000000002');

SET SESSION AUTHORIZATION upc_option_pair_b;
SELECT catalog.register_attribute_definition('old-color','Historical color') AS old_attribute \gset
SELECT catalog.set_variant_attribute_value('d1370000-0000-4000-8000-000000000002',:'old_attribute','Legacy free text');
SELECT catalog.register_variant_barcode('d1370000-0000-4000-8000-000000000002','000741');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_option_pair_b;
DO $$
DECLARE a uuid; v uuid:='d1370000-0000-4000-8000-000000000002'; x uuid; before_row jsonb; before_label jsonb;
BEGIN
 a:=catalog.register_attribute_definition('extension-color','Extension color','option',ARRAY['Black','White']);
 x:=catalog.set_variant_attribute_value(v,a,'Black');
 SELECT to_jsonb(t) INTO STRICT before_row FROM catalog.variant_attribute_values t WHERE assignment_id=x;
 SELECT to_jsonb(t) INTO STRICT before_label FROM catalog.variant_label_data(v) t;
 IF catalog.extend_attribute_options('extension-color',ARRAY['Black','White'],ARRAY['Black','White','Blue']) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL append'; END IF;
 IF catalog.extend_attribute_options('extension-color',ARRAY['Black','White'],ARRAY['Black','White','Blue']) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL replay'; END IF;
 IF before_row IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_attribute_values t WHERE assignment_id=x)
 OR before_label IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_label_data(v) t)
 THEN RAISE EXCEPTION 'FAIL historical value or label changed'; END IF;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White'],ARRAY['Black','White','Red']); RAISE EXCEPTION 'FAIL stale update'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['White','Blue']); RAISE EXCEPTION 'FAIL removal'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['White','Black','Blue','Red']); RAISE EXCEPTION 'FAIL reorder'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['Black','White','Blue','Blue']); RAISE EXCEPTION 'FAIL duplicate'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN UPDATE catalog.attribute_definitions SET allowed_options=ARRAY['Black','White','Blue','Red'] WHERE attribute_id=a; RAISE EXCEPTION 'FAIL direct edit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('old-color',ARRAY['X'],ARRAY['X','Y']); RAISE EXCEPTION 'FAIL text conversion'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 IF catalog.set_variant_attribute_value(v,a,'Blue') IS DISTINCT FROM x THEN RAISE EXCEPTION 'FAIL new option assignment'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variant_label_data(v) t WHERE t.attributes @> '[{"key":"extension-color","value":"Blue"}]'::jsonb) THEN RAISE EXCEPTION 'FAIL label'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_option_pair_a;
DO $$ BEGIN
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['Black','White','Blue','Red']); RAISE EXCEPTION 'FAIL expired tenant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id='d1360000-0000-4000-8000-000000000002' AND entity_type='catalog.attribute_definitions' AND event_type='update')<>1
 OR (SELECT allowed_options FROM catalog.attribute_definitions WHERE tenant_id='d1360000-0000-4000-8000-000000000002' AND attribute_key='extension-color') IS DISTINCT FROM ARRAY['Black','White','Blue']
 OR has_table_privilege('upc_runtime','catalog.attribute_definitions','UPDATE')
 THEN RAISE EXCEPTION 'FAIL audit, exact options or ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS append-only options, replay, stale conflict, preserved history, new value, denied destructive and expired writes, audit
