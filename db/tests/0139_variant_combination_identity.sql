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
DECLARE t uuid:=iam.current_tenant_id(); v uuid:='d1330000-0000-4000-8000-000000000002'; p uuid; p2 uuid; c uuid; weight uuid; note uuid; other uuid; nv uuid; vals jsonb; prior jsonb;
BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id=v;
 c:=catalog.register_attribute_definition('color','Color','option',ARRAY['Black','White']);
 weight:=catalog.register_attribute_definition('weight','Weight','decimal',ARRAY[]::text[]);
 note:=catalog.register_attribute_definition('note','Note');
 BEGIN PERFORM catalog.configure_product_identity(p,ARRAY[c,weight]); RAISE EXCEPTION 'FAIL incomplete identity enabled'; EXCEPTION WHEN check_violation THEN NULL; END;
 IF EXISTS(SELECT 1 FROM catalog.product_identity_attributes WHERE product_id=p) THEN RAISE EXCEPTION 'FAIL partial identity registration'; END IF;
 PERFORM catalog.set_variant_attribute_value(v,c,'Black');
 PERFORM catalog.set_variant_attribute_value(v,weight,'1.00');
 PERFORM catalog.set_variant_attribute_value(v,note,'description');
 INSERT INTO catalog.variants(tenant_id,product_id,sku,name) VALUES(t,p,'legacy-duplicate','Legacy duplicate') RETURNING variant_id INTO other;
 PERFORM catalog.set_variant_attribute_value(other,c,'Black');
 PERFORM catalog.set_variant_attribute_value(other,weight,'1.0');
 BEGIN PERFORM catalog.configure_product_identity(p,ARRAY[c,weight]); RAISE EXCEPTION 'FAIL existing equivalent numeric duplicate'; EXCEPTION WHEN unique_violation THEN NULL; END;
 PERFORM catalog.set_variant_attribute_value(other,c,'White');
 IF catalog.configure_product_identity(p,ARRAY[c,weight])<>p OR catalog.configure_product_identity(p,ARRAY[weight,c])<>p THEN RAISE EXCEPTION 'FAIL identity configuration/replay'; END IF;
 BEGIN PERFORM catalog.configure_product_identity(p,ARRAY[note]); RAISE EXCEPTION 'FAIL identity replacement'; EXCEPTION WHEN unique_violation THEN NULL; END;
 SELECT jsonb_agg(to_jsonb(x) ORDER BY assignment_id) INTO prior FROM catalog.variant_attribute_values x WHERE variant_id=v;
 BEGIN PERFORM catalog.set_variant_attribute_value(v,c,'White'); RAISE EXCEPTION 'FAIL legacy identity mutation'; EXCEPTION WHEN check_violation THEN NULL; END;
 IF prior IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(x) ORDER BY assignment_id) FROM catalog.variant_attribute_values x WHERE variant_id=v) THEN RAISE EXCEPTION 'FAIL denied identity change'; END IF;
 PERFORM catalog.set_variant_attribute_value(v,c,'Black');
 PERFORM catalog.set_variant_attribute_value(v,note,'changed description');
 BEGIN INSERT INTO catalog.variants(tenant_id,product_id,sku,name) VALUES(t,p,'direct-bypass','Bypass'); RAISE EXCEPTION 'FAIL direct variant bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 vals:=jsonb_build_object(c::text,'Black',weight::text,'1.000');
 BEGIN PERFORM catalog.create_identity_variant(p,'dupe-combo','Duplicate combination',vals); RAISE EXCEPTION 'FAIL canonical numeric duplicate'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM catalog.create_identity_variant(p,'partial-combo','Incomplete',jsonb_build_object(c::text,'Black')); RAISE EXCEPTION 'FAIL partial create'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF EXISTS(SELECT 1 FROM catalog.variants WHERE sku IN ('dupe-combo','partial-combo','direct-bypass')) THEN RAISE EXCEPTION 'FAIL rejected variant persisted'; END IF;
 nv:=catalog.create_identity_variant(p,'new-combo','Unique combination',jsonb_build_object(c::text,'Black',weight::text,'2.00'));
 IF (SELECT count(*) FROM catalog.variant_attribute_values WHERE variant_id=nv)<>2 THEN RAISE EXCEPTION 'FAIL new canonical assignments'; END IF;
 UPDATE catalog.variants SET is_active=false WHERE variant_id=nv;
 UPDATE catalog.products SET is_active=false WHERE product_id=p;
 BEGIN PERFORM catalog.create_identity_variant(p,'inactive-product','Inactive product',jsonb_build_object(c::text,'White',weight::text,'2')); RAISE EXCEPTION 'FAIL create under inactive product'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN UPDATE catalog.variants SET is_active=true WHERE variant_id=nv; RAISE EXCEPTION 'FAIL inactive parent reactivation'; EXCEPTION WHEN check_violation THEN NULL; END;
 UPDATE catalog.products SET is_active=true WHERE product_id=p;
 UPDATE catalog.variants SET is_active=true WHERE variant_id=nv;
 UPDATE catalog.variants SET is_active=false WHERE variant_id=nv;
 IF EXISTS(SELECT 1 FROM catalog.variants WHERE sku='inactive-product') THEN RAISE EXCEPTION 'FAIL inactive product created row'; END IF;
 BEGIN PERFORM catalog.create_identity_variant(p,'inactive-duplicate','Duplicate inactive',jsonb_build_object(c::text,'Black',weight::text,'2')); RAISE EXCEPTION 'FAIL inactive identity reused'; EXCEPTION WHEN unique_violation THEN NULL; END;
 INSERT INTO catalog.products(tenant_id,name,kind) VALUES(t,'Separate identity product','physical') RETURNING product_id INTO p2;
 PERFORM catalog.configure_product_identity(p2,ARRAY[c,weight]);
 PERFORM catalog.create_identity_variant(p2,'independent-combo','Independent product',vals);
 IF (SELECT count(*) FROM catalog.product_identity_attributes WHERE product_id=p)<>2 OR (SELECT count(*) FROM catalog.variants WHERE product_id=p)<>3 THEN RAISE EXCEPTION 'FAIL canonical product/variant identity counts'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $$ BEGIN
 BEGIN PERFORM catalog.configure_product_identity('d1330000-0000-4000-8000-000000000002',ARRAY[gen_random_uuid()]); RAISE EXCEPTION 'FAIL expired identity config'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM catalog.create_identity_variant('d1330000-0000-4000-8000-000000000002','denied','Denied','{}'); RAISE EXCEPTION 'FAIL expired variant create'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM catalog.product_identity_attributes) THEN RAISE EXCEPTION 'FAIL cross tenant identity read'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
\echo PASS opt-in product identity, missing and numeric-equivalent duplicate rejection, atomic creation, immutable identity, descriptive update, independent product and tenant gates
ROLLBACK;
