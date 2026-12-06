\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE f record; b text; needle text;
BEGIN
 FOR f IN SELECT * FROM (VALUES
 ('catalog.register_attribute_definition(text,text,text,text[])','catalog.attribute_definitions','upc_attribute_executor','catalog','candidate_metadata_paid','ALL'),
 ('catalog.set_variant_attribute_value(uuid,uuid,text)','catalog.variant_attribute_values','upc_attribute_executor','catalog','candidate_metadata_paid','ALL'),
 ('crm.register_customer_tag(text,text)','crm.customer_tags','upc_tag_executor','crm','candidate_metadata_paid','ALL'),
 ('crm.set_customer_tag(uuid,uuid,boolean)','crm.customer_tag_links','upc_tag_executor','crm','candidate_metadata_paid','ALL'),
 ('sales.register_shipping_method(text,text)','sales.shipping_methods','upc_shipping_executor','sales','candidate_metadata_paid','ALL'),
 ('content.capture_article_revision(uuid)','content.article_revisions','upc_revision_executor','content','candidate_metadata_paid','ALL'),
 ('catalog.set_category_parent(uuid,uuid)','catalog.categories','upc_category_executor','catalog','candidate_metadata_expanded_paid','ALL'),
 ('catalog.register_variant_barcode(uuid,text)','catalog.variant_barcodes','upc_barcode_executor','catalog','candidate_metadata_expanded_paid','ALL'),
 ('inventory.set_reorder_policy(uuid,uuid,bigint,bigint)','inventory.reorder_policies','upc_reorder_executor','inventory','candidate_metadata_expanded_paid','ALL'),
 ('crm.register_sla_policy(text,integer,integer)','crm.sla_policies','upc_sla_executor','crm','candidate_metadata_expanded_paid','ALL'),
 ('sales.register_shipping_zone(text,text)','sales.shipping_zones','upc_shipzone_executor','sales','candidate_metadata_expanded_paid','ALL'),
 ('catalog.initialize_standard_prices(text)','catalog.price_lists','upc_pricing_executor','catalog','candidate_shared_metadata_insert_paid','INSERT'),
 ('crm.register_service_queue(text,text)','crm.service_queues','upc_queue_executor','crm','candidate_shared_metadata_insert_paid','INSERT')
 ) AS v(signature,relation,executor,module_key,policy_name,command) LOOP
  SELECT p.prosrc INTO STRICT b FROM pg_proc p WHERE p.oid=f.signature::regprocedure
    AND p.prosecdef AND p.provolatile='v' AND pg_get_userbyid(p.proowner)=f.executor
    AND p.proconfig=ARRAY['search_path=pg_catalog']::text[];
  needle:=format('platform.has_paid_entitlement(%L)',f.module_key);
  IF (length(b)-length(replace(b,needle,'')))/length(needle)<>2
   OR NOT has_function_privilege(f.executor,'platform.has_paid_entitlement(text)','EXECUTE')
   OR NOT has_function_privilege('upc_runtime',f.signature::regprocedure,'EXECUTE')
   OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=f.relation::regclass AND relrowsecurity AND relforcerowsecurity)
   OR NOT EXISTS(SELECT 1 FROM pg_policies p WHERE (p.schemaname||'.'||p.tablename)=f.relation
       AND p.policyname=f.policy_name AND p.permissive='RESTRICTIVE' AND p.cmd=f.command
       AND p.roles=ARRAY[f.executor::name] AND p.with_check LIKE '%has_paid_entitlement%' AND p.with_check LIKE '%'||quote_literal(f.module_key)||'%'
       AND ((f.command='INSERT' AND p.qual IS NULL) OR (f.command='ALL' AND p.qual LIKE '%has_paid_entitlement%' AND p.qual LIKE '%'||quote_literal(f.module_key)||'%')))
  THEN RAISE EXCEPTION 'FAIL exact current metadata gate: %',f.signature; END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='catalog.register_attribute_definition(text,text)'::regprocedure
    AND p.prosecdef AND p.provolatile='v' AND pg_get_userbyid(p.proowner)='upc_attribute_executor'
    AND p.proconfig=ARRAY['search_path=pg_catalog']::text[]
    AND btrim(p.prosrc,E' \n\r\t')= 'SELECT catalog.register_attribute_definition(p_key,p_name,''text'',ARRAY[]::text[])')
 THEN RAISE EXCEPTION 'FAIL exact legacy wrapper source/owner/search_path'; END IF;
 IF NOT has_function_privilege('upc_runtime','catalog.register_attribute_definition(text,text)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
   WHERE p.oid IN ('catalog.register_attribute_definition(text,text)'::regprocedure,'catalog.register_attribute_definition(text,text,text,text[])'::regprocedure,'catalog.variant_label_data(uuid)'::regprocedure,'catalog.variant_label_by_barcode(text)'::regprocedure)
   AND e.grantee=0 AND e.privilege_type='EXECUTE')
 THEN RAISE EXCEPTION 'FAIL wrapper/label execute ACL'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='catalog.variant_label_data(uuid)'::regprocedure AND NOT p.prosecdef AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=pg_catalog']::text[])
 THEN RAISE EXCEPTION 'FAIL current attribute wrapper/label security boundary'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='catalog.variant_label_by_barcode(text)'::regprocedure AND NOT p.prosecdef AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=pg_catalog']::text[])
 OR NOT has_function_privilege('upc_runtime','catalog.variant_label_by_barcode(text)','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL barcode label invoker boundary'; END IF;
 IF (SELECT count(*) FROM pg_policies WHERE policyname IN ('candidate_metadata_paid','candidate_metadata_expanded_paid','candidate_shared_metadata_insert_paid'))<>13
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
  WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure AND e.grantee=0 AND e.privilege_type='EXECUTE')
 THEN RAISE EXCEPTION 'FAIL scoped policy or PUBLIC boundary'; END IF;
END $test$;
ROLLBACK;
\echo PASS current 13 metadata gates, exact legacy forwarding contract and invoker label boundary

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
