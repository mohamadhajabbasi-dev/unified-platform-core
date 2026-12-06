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
