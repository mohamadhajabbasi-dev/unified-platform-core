\set ON_ERROR_STOP on
-- METADATA-ENTITLEMENT-002. Provisional grouped five-writer expansion, not an accepted migration.
-- Exact predecessor guards derived from pinned 0065/0066/0068/0077/0081 source.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $pre$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR session_user<>'postgres'
 OR to_regprocedure('iam.current_member_permissions()') IS NULL
 OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')<>6
 OR to_regclass('platform.tenant_module_price_quotes') IS NOT NULL
 OR to_regclass('platform.tenant_tariff_versions') IS NOT NULL
 THEN RAISE EXCEPTION 'Disposable independent 0128+security baseline required'; END IF;
END $pre$;
CREATE TEMP TABLE metadata_targets (
 proc regprocedure PRIMARY KEY, module_key text NOT NULL, executor name NOT NULL,
 relation regclass UNIQUE NOT NULL, expected_body text NOT NULL, source_blob text NOT NULL
) ON COMMIT DROP;
INSERT INTO pg_temp.metadata_targets VALUES
('catalog.set_category_parent(uuid,uuid)'::regprocedure,'catalog','upc_category_executor'::name,'catalog.categories'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior uuid; contains_child boolean; reaches_root boolean;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Category access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_child IS NULL THEN RAISE EXCEPTION 'Child required' USING ERRCODE='22023'; END IF;
 -- Every runtime graph mutation serializes on the same tenant key, before reading edges.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-category-tree',t)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Category access denied' USING ERRCODE='42501'; END IF;
 SELECT parent_category_id INTO prior FROM catalog.categories WHERE tenant_id=t AND category_id=p_child;
 IF NOT FOUND THEN RAISE EXCEPTION 'Category unavailable' USING ERRCODE='23503'; END IF;
 IF p_parent IS NOT NULL THEN
  IF NOT EXISTS(SELECT 1 FROM catalog.categories WHERE tenant_id=t AND category_id=p_parent) THEN RAISE EXCEPTION 'Category unavailable' USING ERRCODE='23503'; END IF;
  WITH RECURSIVE ancestors(category_id,parent_category_id) AS (
   SELECT c.category_id,c.parent_category_id FROM catalog.categories c WHERE c.tenant_id=t AND c.category_id=p_parent
   UNION
   SELECT c.category_id,c.parent_category_id FROM catalog.categories c JOIN ancestors a ON c.category_id=a.parent_category_id WHERE c.tenant_id=t
  )
  SELECT COALESCE(bool_or(category_id=p_child),false),COALESCE(bool_or(parent_category_id IS NULL),false)
  INTO contains_child,reaches_root FROM ancestors;
  IF contains_child OR NOT reaches_root THEN RAISE EXCEPTION 'Category cycle or invalid ancestry' USING ERRCODE='23514'; END IF;
 END IF;
 IF prior IS DISTINCT FROM p_parent THEN
  UPDATE catalog.categories SET parent_category_id=p_parent WHERE tenant_id=t AND category_id=p_child;
  IF NOT FOUND THEN RAISE EXCEPTION 'Category update denied' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN p_child;
END $expected$,'c842968fa3f3e0d9bc2063d35d53c783a791ac9e'),
('catalog.register_variant_barcode(uuid,text)'::regprocedure,'catalog','upc_barcode_executor'::name,'catalog.variant_barcodes'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior catalog.variant_barcodes%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Barcode access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_variant IS NULL OR p_code IS NULL OR p_code COLLATE "C" !~ '^[!-~]{1,128}$' THEN RAISE EXCEPTION 'Invalid barcode metadata' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-variant-barcode',t,p_code)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Barcode access denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variants WHERE tenant_id=t AND variant_id=p_variant) THEN RAISE EXCEPTION 'Variant unavailable' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM catalog.variant_barcodes WHERE tenant_id=t AND barcode_code=p_code COLLATE "C";
 IF FOUND THEN
  IF prior.variant_id IS DISTINCT FROM p_variant THEN RAISE EXCEPTION 'Barcode code conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.barcode_id;
 END IF;
 INSERT INTO catalog.variant_barcodes(tenant_id,variant_id,barcode_code) VALUES(t,p_variant,p_code) RETURNING barcode_id INTO result_id;
 RETURN result_id;
END $expected$,'0314ef8d86adb79ef11129f06477ecd83a5ba4d0'),
('inventory.set_reorder_policy(uuid,uuid,bigint,bigint)'::regprocedure,'inventory','upc_reorder_executor'::name,'inventory.reorder_policies'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior inventory.reorder_policies%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('inventory.read') OR NOT iam.has_permission('inventory.reorder.write') OR NOT platform.module_enabled('inventory')
 THEN RAISE EXCEPTION 'Reorder configuration denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_warehouse IS NULL OR p_variant IS NULL OR p_point IS NULL OR p_point<0 OR p_units IS NULL OR p_units<=0
 THEN RAISE EXCEPTION 'Invalid reorder configuration' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('inventory-reorder-policy',t,p_warehouse,p_variant)::text,0));
 IF t IS NULL OR NOT iam.has_permission('inventory.read') OR NOT iam.has_permission('inventory.reorder.write') OR NOT platform.module_enabled('inventory')
 THEN RAISE EXCEPTION 'Reorder configuration denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM inventory.warehouses WHERE tenant_id=t AND warehouse_id=p_warehouse)
 OR NOT EXISTS(SELECT 1 FROM catalog.variants v JOIN catalog.products p USING(tenant_id,product_id)
               WHERE v.tenant_id=t AND v.variant_id=p_variant AND p.kind='physical')
 THEN RAISE EXCEPTION 'Warehouse or physical variant unavailable' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM inventory.reorder_policies
  WHERE tenant_id=t AND warehouse_id=p_warehouse AND variant_id=p_variant;
 IF FOUND THEN
  IF prior.reorder_point IS DISTINCT FROM p_point OR prior.suggested_units IS DISTINCT FROM p_units THEN
   UPDATE inventory.reorder_policies SET reorder_point=p_point,suggested_units=p_units,changed_at=clock_timestamp()
    WHERE tenant_id=t AND policy_id=prior.policy_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Reorder configuration update denied' USING ERRCODE='42501'; END IF;
  END IF;
  RETURN prior.policy_id;
 END IF;
 INSERT INTO inventory.reorder_policies(tenant_id,warehouse_id,variant_id,reorder_point,suggested_units)
 VALUES(t,p_warehouse,p_variant,p_point,p_units) RETURNING policy_id INTO result_id;
 RETURN result_id;
END $expected$,'404c2ed67639d88d63e7d81366147833223f1926'),
('crm.register_sla_policy(text,integer,integer)'::regprocedure,'crm','upc_sla_executor'::name,'crm.sla_policies'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior crm.sla_policies%ROWTYPE; pid uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('crm.engagement.read') OR NOT iam.has_permission('crm.engagement.write') OR NOT platform.module_enabled('crm') OR NOT iam.has_permission('crm.sla.read') OR NOT iam.has_permission('crm.sla.write') THEN RAISE EXCEPTION 'SLA registration denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_response IS NULL OR p_resolution IS NULL OR p_response<=0 OR p_resolution<p_response THEN RAISE EXCEPTION 'Invalid proposed SLA targets' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('crm-sla-policy',t,p_key)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR t IS NULL OR NOT iam.has_permission('crm.engagement.read') OR NOT iam.has_permission('crm.engagement.write') OR NOT platform.module_enabled('crm') OR NOT iam.has_permission('crm.sla.read') OR NOT iam.has_permission('crm.sla.write') THEN RAISE EXCEPTION 'SLA registration denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM crm.sla_policies WHERE tenant_id=t AND policy_key=p_key;
 IF FOUND THEN
  IF prior.response_minutes IS DISTINCT FROM p_response OR prior.resolution_minutes IS DISTINCT FROM p_resolution THEN RAISE EXCEPTION 'SLA policy key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.policy_id;
 END IF;
 INSERT INTO crm.sla_policies(tenant_id,policy_key,response_minutes,resolution_minutes) VALUES(t,p_key,p_response,p_resolution) RETURNING policy_id INTO pid;
 RETURN pid;
END $expected$,'e2c2211a85cb609e482e438fb927232c4ff230a3'),
('sales.register_shipping_zone(text,text)'::regprocedure,'sales','upc_shipzone_executor'::name,'sales.shipping_zones'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior sales.shipping_zones%ROWTYPE; mid uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('sales.read') OR NOT iam.has_permission('sales.shipping_zones.write') OR NOT platform.module_enabled('sales')
 THEN RAISE EXCEPTION 'Shipping zone registration denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
 THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 200 OR p_name !~ '[^[:space:]]' OR p_name ~ '[[:cntrl:]]'
 THEN RAISE EXCEPTION 'Invalid shipping zone identity' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('sales-shipzone-method',t,p_key)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR NOT iam.has_permission('sales.read') OR NOT iam.has_permission('sales.shipping_zones.write') OR NOT platform.module_enabled('sales')
 THEN RAISE EXCEPTION 'Shipping zone registration denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM sales.shipping_zones WHERE tenant_id=t AND zone_key=p_key;
 IF FOUND THEN
  IF prior.display_name IS DISTINCT FROM p_name THEN RAISE EXCEPTION 'Shipping zone key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.zone_id;
 END IF;
 INSERT INTO sales.shipping_zones(tenant_id,zone_key,display_name) VALUES(t,p_key,p_name) RETURNING zone_id INTO mid;
 RETURN mid;
END $expected$,'86f3d81b9ea2d7bc77859d5cce6806d48376ce8f');
CREATE TEMP TABLE metadata_prior_functions ON COMMIT DROP AS
 SELECT p.oid,to_jsonb(p)-'prosrc' AS attributes FROM pg_proc p
 WHERE p.oid IN (SELECT proc FROM pg_temp.metadata_targets);
CREATE TEMP TABLE metadata_prior_policies ON COMMIT DROP AS SELECT * FROM pg_policies;
CREATE TEMP TABLE metadata_prior_paid_acl ON COMMIT DROP AS
 SELECT e.grantor,e.grantee,e.privilege_type,e.is_grantable
 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
 WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure;
DO $guard$
DECLARE f record; src text; needle text; replacement text; role_name name;
BEGIN
 IF (SELECT count(*) FROM pg_proc WHERE proowner IN
      (SELECT oid FROM pg_roles WHERE rolname IN (SELECT executor FROM pg_temp.metadata_targets)))<>5
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN (SELECT executor FROM pg_temp.metadata_targets)
       AND (rolcanlogin OR rolbypassrls OR rolsuper OR pg_has_role('upc_runtime',oid,'MEMBER')))
 THEN RAISE EXCEPTION 'Unexpected executor ownership or membership'; END IF;
 IF EXISTS(SELECT 1 FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid')
 THEN RAISE EXCEPTION 'Existing candidate policy; reassess'; END IF;
 -- Validate every predecessor before any modification.
 FOR f IN SELECT * FROM pg_temp.metadata_targets ORDER BY proc LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f.proc AND p.prosrc=f.expected_body
    AND p.prosecdef AND p.provolatile='v' AND pg_get_userbyid(p.proowner)=f.executor
    AND p.proconfig=ARRAY['search_path=pg_catalog']::text[])
   OR NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=f.relation AND c.relrowsecurity AND c.relforcerowsecurity)
   OR NOT has_function_privilege('upc_runtime',f.proc,'EXECUTE')
   OR NOT has_table_privilege('upc_runtime',f.relation,'SELECT')
   OR (f.relation<>'catalog.categories'::regclass AND has_table_privilege('upc_runtime',f.relation,'INSERT,UPDATE,DELETE,TRUNCATE'))
   OR (f.relation='catalog.categories'::regclass AND (has_column_privilege('upc_runtime',f.relation,'parent_category_id','INSERT') OR has_column_privilege('upc_runtime',f.relation,'parent_category_id','UPDATE')))
   OR has_function_privilege(f.executor,'platform.has_paid_entitlement(text)','EXECUTE')
  THEN RAISE EXCEPTION 'Unexpected exact predecessor, ACL or RLS for % (source %)',f.proc,f.source_blob; END IF;
 END LOOP;
 FOR role_name IN SELECT DISTINCT executor FROM pg_temp.metadata_targets ORDER BY executor LOOP
  EXECUTE format('GRANT EXECUTE ON FUNCTION platform.has_paid_entitlement(text) TO %I',role_name);
 END LOOP;
 FOR f IN SELECT * FROM pg_temp.metadata_targets ORDER BY proc LOOP
  src:=pg_get_functiondef(f.proc);
  needle:=format('NOT platform.module_enabled(%L)',f.module_key);
  replacement:=needle||format(' OR NOT platform.has_paid_entitlement(%L)',f.module_key);
  IF (length(src)-length(replace(src,needle,'')))/length(needle)<>2
   OR src LIKE '%has_paid_entitlement%' THEN RAISE EXCEPTION 'Unexpected gate %',f.proc; END IF;
  EXECUTE replace(src,needle,replacement);
  EXECUTE format('CREATE POLICY candidate_metadata_expanded_paid ON %s AS RESTRICTIVE FOR ALL TO %I USING(platform.has_paid_entitlement(%L)) WITH CHECK(platform.has_paid_entitlement(%L))',f.relation,f.executor,f.module_key,f.module_key);
  IF (SELECT prosrc FROM pg_proc WHERE oid=f.proc) IS DISTINCT FROM replace(f.expected_body,needle,replacement)
  THEN RAISE EXCEPTION 'Unexpected body delta %',f.proc; END IF;
 END LOOP;
 IF EXISTS((SELECT p.oid,to_jsonb(p)-'prosrc' FROM pg_proc p WHERE p.oid IN (SELECT proc FROM pg_temp.metadata_targets)
  EXCEPT ALL SELECT * FROM pg_temp.metadata_prior_functions)
  UNION ALL (SELECT * FROM pg_temp.metadata_prior_functions EXCEPT ALL
  SELECT p.oid,to_jsonb(p)-'prosrc' FROM pg_proc p WHERE p.oid IN (SELECT proc FROM pg_temp.metadata_targets)))
 OR EXISTS((SELECT * FROM pg_policies WHERE policyname<>'candidate_metadata_expanded_paid' EXCEPT ALL SELECT * FROM pg_temp.metadata_prior_policies)
  UNION ALL (SELECT * FROM pg_temp.metadata_prior_policies EXCEPT ALL SELECT * FROM pg_policies WHERE policyname<>'candidate_metadata_expanded_paid'))
 OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid' AND permissive='RESTRICTIVE' AND cmd='ALL')<>5
 THEN RAISE EXCEPTION 'Unexpected function metadata or previous policy delta'; END IF;
 -- Exact paid-predicate grant delta: five named executor roles, no PUBLIC or grant option.
 IF EXISTS(
  (SELECT e.grantor,e.grantee,e.privilege_type,e.is_grantable
    FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
    WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure
   EXCEPT ALL SELECT * FROM pg_temp.metadata_prior_paid_acl)
  EXCEPT ALL
  SELECT p.proowner,r.oid,'EXECUTE'::text,false FROM pg_proc p CROSS JOIN pg_roles r
   WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure AND r.rolname IN (SELECT executor FROM pg_temp.metadata_targets)
 ) OR EXISTS(
  SELECT * FROM pg_temp.metadata_prior_paid_acl EXCEPT ALL
  SELECT e.grantor,e.grantee,e.privilege_type,e.is_grantable
    FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
    WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure
 ) OR EXISTS(SELECT 1 FROM pg_temp.metadata_targets WHERE NOT has_function_privilege(executor,'platform.has_paid_entitlement(text)','EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected paid predicate ACL delta'; END IF;
END $guard$;
COMMIT;
\echo PASS grouped candidate applied: five exact bodies, five scoped restrictive policies, five existing executor grants, old metadata intact
