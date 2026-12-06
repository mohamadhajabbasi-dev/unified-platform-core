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
DO $$
DECLARE v uuid:='d1330000-0000-4000-8000-000000000002'; foreign_v uuid:='d1330000-0000-4000-8000-000000000001';
 color uuid; qty uuid; weight uuid; flag uuid; note uuid; a uuid; prior jsonb; label_row record;
BEGIN
 IF NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Invalid paid fixture'; END IF;
 color:=catalog.register_attribute_definition('color','Color','option',ARRAY['Black','White']);
 qty:=catalog.register_attribute_definition('qty','Quantity','integer',ARRAY[]::text[]);
 weight:=catalog.register_attribute_definition('weight','Weight','decimal',ARRAY[]::text[]);
 flag:=catalog.register_attribute_definition('flag','Flag','boolean',ARRAY[]::text[]);
 note:=catalog.register_attribute_definition('note','Note');
 IF catalog.register_attribute_definition('color','Color','option',ARRAY['Black','White']) IS DISTINCT FROM color
 OR catalog.register_attribute_definition('note','Note') IS DISTINCT FROM note THEN RAISE EXCEPTION 'FAIL exact definition replay'; END IF;
 a:=catalog.set_variant_attribute_value(v,color,'Black');
 SELECT to_jsonb(x) INTO prior FROM catalog.variant_attribute_values x WHERE assignment_id=a;
 IF catalog.set_variant_attribute_value(v,color,'Black') IS DISTINCT FROM a
 OR prior IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.variant_attribute_values x WHERE assignment_id=a) THEN RAISE EXCEPTION 'FAIL exact assignment replay'; END IF;
 PERFORM catalog.set_variant_attribute_value(v,qty,'12');
 PERFORM catalog.set_variant_attribute_value(v,weight,'1.25');
 PERFORM catalog.set_variant_attribute_value(v,flag,'true');
 PERFORM catalog.set_variant_attribute_value(v,note,'Legacy free text');
 BEGIN PERFORM catalog.set_variant_attribute_value(v,color,'Red'); RAISE EXCEPTION 'FAIL option admitted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.set_variant_attribute_value(v,qty,'1.25'); RAISE EXCEPTION 'FAIL integer admitted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.set_variant_attribute_value(v,weight,'NaN'); RAISE EXCEPTION 'FAIL decimal admitted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.set_variant_attribute_value(v,flag,'yes'); RAISE EXCEPTION 'FAIL boolean admitted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.register_attribute_definition('bad','Bad','option',ARRAY['X','X']); RAISE EXCEPTION 'FAIL duplicate option'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.register_attribute_definition('color','Color','option',ARRAY['Red']); RAISE EXCEPTION 'FAIL conflict'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM catalog.register_attribute_definition('color','Color'); RAISE EXCEPTION 'FAIL legacy typed conflict'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM catalog.set_variant_attribute_value(foreign_v,color,'White'); RAISE EXCEPTION 'FAIL foreign variant'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN UPDATE catalog.attribute_definitions SET allowed_options=ARRAY['Red'] WHERE attribute_id=color; RAISE EXCEPTION 'FAIL direct edit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF prior IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.variant_attribute_values x WHERE assignment_id=a) THEN RAISE EXCEPTION 'FAIL denied mutation'; END IF;
 PERFORM catalog.set_variant_attribute_value(v,color,'White');
 PERFORM catalog.register_variant_barcode(v,'00123');
 SELECT * INTO STRICT label_row FROM catalog.variant_label_data(v);
 IF label_row.sku<>'label-test' OR label_row.barcodes<>ARRAY['00123']::text[]
 OR jsonb_array_length(label_row.attributes)<>5 OR NOT label_row.attributes @> '[{"key":"color","kind":"option","value":"White"}]'::jsonb
 OR EXISTS(SELECT 1 FROM catalog.variant_label_data(foreign_v)) THEN RAISE EXCEPTION 'FAIL derived label or tenant isolation'; END IF;
 IF to_jsonb(label_row) IS DISTINCT FROM (SELECT to_jsonb(l) FROM catalog.variant_label_by_barcode('00123') l)
 OR EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('123'))
 OR EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode(NULL))
 OR EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('missing')) THEN RAISE EXCEPTION 'FAIL exact barcode scan projection'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Invalid expired fixture'; END IF;
 BEGIN PERFORM catalog.register_attribute_definition('denied','Denied','option',ARRAY['X']); RAISE EXCEPTION 'FAIL expired typed registration'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM catalog.register_attribute_definition('denied','Denied'); RAISE EXCEPTION 'FAIL expired legacy registration'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM catalog.variant_label_data('d1330000-0000-4000-8000-000000000002')) THEN RAISE EXCEPTION 'FAIL expired foreign label'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('00123')) THEN RAISE EXCEPTION 'FAIL foreign barcode scan'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_admin;
DO $renew$
DECLARE t uuid:='d1320000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid;
BEGIN
 s:=platform.create_subscription(t,'typed-scan-renew',d,d+30,'Synthetic scan renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','typed-scan-renew-paid',1000,'IRR',clock_timestamp());
END $renew$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $$ DECLARE l record; BEGIN
 IF NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL scan renewal'; END IF;
 PERFORM catalog.register_variant_barcode('d1330000-0000-4000-8000-000000000001','00123');
 SELECT * INTO STRICT l FROM catalog.variant_label_by_barcode('00123');
 IF l.variant_id<>'d1330000-0000-4000-8000-000000000001'::uuid OR jsonb_array_length(l.attributes)<>0 THEN RAISE EXCEPTION 'FAIL independent tenant same barcode'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_b;
DO $$ DECLARE l record; BEGIN
 SELECT * INTO STRICT l FROM catalog.variant_label_by_barcode('00123');
 IF l.variant_id<>'d1330000-0000-4000-8000-000000000002'::uuid OR jsonb_array_length(l.attributes)<>5 THEN RAISE EXCEPTION 'FAIL B scan after A reuse'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM catalog.attribute_definitions WHERE tenant_id='d1320000-0000-4000-8000-000000000002')<>5
 OR (SELECT count(*) FROM catalog.variant_attribute_values WHERE tenant_id='d1320000-0000-4000-8000-000000000002')<>5
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id='d1320000-0000-4000-8000-000000000002' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values'))<>11
 OR has_table_privilege('upc_runtime','catalog.attribute_definitions','INSERT,UPDATE,DELETE,TRUNCATE')
 THEN RAISE EXCEPTION 'FAIL canonical rows/audit/ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS typed attributes, exact replay, option validation, derived label, exact barcode scan and tenant boundaries
