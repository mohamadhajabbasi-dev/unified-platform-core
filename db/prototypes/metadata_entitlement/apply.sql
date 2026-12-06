\set ON_ERROR_STOP on
-- METADATA-ENTITLEMENT-001. Provisional grouped six-writer candidate, not an accepted migration.
-- Exact predecessor guards derived from pinned 0063/0067/0069/0074 source.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $pre$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR session_user<>'postgres'
 OR to_regprocedure('iam.current_member_permissions()') IS NULL
 OR to_regclass('platform.tenant_module_price_quotes') IS NOT NULL
 OR to_regclass('platform.tenant_tariff_versions') IS NOT NULL
 THEN RAISE EXCEPTION 'Disposable independent 0128+security baseline required'; END IF;
END $pre$;
CREATE TEMP TABLE metadata_targets (
 proc regprocedure PRIMARY KEY, module_key text NOT NULL, executor name NOT NULL,
 relation regclass UNIQUE NOT NULL, expected_body text NOT NULL, source_blob text NOT NULL
) ON COMMIT DROP;
INSERT INTO pg_temp.metadata_targets VALUES
('catalog.register_attribute_definition(text,text)'::regprocedure,'catalog','upc_attribute_executor'::name,'catalog.attribute_definitions'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior catalog.attribute_definitions%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key COLLATE "C" !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 120 OR p_name !~ '[^[:space:]]' OR p_name ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'Invalid attribute definition' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition',t,p_key)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM catalog.attribute_definitions WHERE tenant_id=t AND attribute_key=p_key COLLATE "C";
 IF FOUND THEN
  IF prior.display_name COLLATE "C" IS DISTINCT FROM p_name COLLATE "C" THEN RAISE EXCEPTION 'Attribute key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.attribute_id;
 END IF;
 INSERT INTO catalog.attribute_definitions(tenant_id,attribute_key,display_name) VALUES(t,p_key,p_name) RETURNING attribute_id INTO result_id;
 RETURN result_id;
END $expected$,'62bb799b621323d9ea8b4a7b5f58a6e38e2c75e7'),
('catalog.set_variant_attribute_value(uuid,uuid,text)'::regprocedure,'catalog','upc_attribute_executor'::name,'catalog.variant_attribute_values'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior catalog.variant_attribute_values%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_variant IS NULL OR p_attribute IS NULL OR p_value IS NULL OR length(p_value) NOT BETWEEN 1 AND 512 OR p_value !~ '[^[:space:]]' OR p_value ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'Invalid attribute assignment' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-variant-attribute',t,p_variant,p_attribute)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variants WHERE tenant_id=t AND variant_id=p_variant) OR NOT EXISTS(SELECT 1 FROM catalog.attribute_definitions WHERE tenant_id=t AND attribute_id=p_attribute) THEN RAISE EXCEPTION 'Variant or attribute unavailable' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM catalog.variant_attribute_values WHERE tenant_id=t AND variant_id=p_variant AND attribute_id=p_attribute;
 IF FOUND THEN
  IF prior.value_text COLLATE "C" IS DISTINCT FROM p_value COLLATE "C" THEN
   UPDATE catalog.variant_attribute_values SET value_text=p_value,changed_at=clock_timestamp() WHERE tenant_id=t AND assignment_id=prior.assignment_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Attribute update denied' USING ERRCODE='42501'; END IF;
  END IF;
  RETURN prior.assignment_id;
 END IF;
 INSERT INTO catalog.variant_attribute_values(tenant_id,variant_id,attribute_id,value_text) VALUES(t,p_variant,p_attribute,p_value) RETURNING assignment_id INTO result_id;
 RETURN result_id;
END $expected$,'62bb799b621323d9ea8b4a7b5f58a6e38e2c75e7'),
('crm.register_customer_tag(text,text)'::regprocedure,'crm','upc_tag_executor'::name,'crm.customer_tags'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); old_tag crm.customer_tags%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('crm.read') OR NOT iam.has_permission('crm.tags.read') OR NOT iam.has_permission('crm.tags.write') OR NOT platform.module_enabled('crm')
 THEN RAISE EXCEPTION 'Customer tag access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 120 OR p_name !~ '[^[:space:]]'
 THEN RAISE EXCEPTION 'Invalid tag metadata' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('crm-tag-key',t,p_key)::text,0));
 IF NOT iam.has_permission('crm.read') OR NOT iam.has_permission('crm.tags.read') OR NOT iam.has_permission('crm.tags.write') OR NOT platform.module_enabled('crm')
 THEN RAISE EXCEPTION 'Customer tag access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO old_tag FROM crm.customer_tags WHERE tenant_id=t AND tag_key=p_key;
 IF FOUND THEN
  IF old_tag.display_name IS DISTINCT FROM p_name THEN RAISE EXCEPTION 'Tag key conflict' USING ERRCODE='23505'; END IF;
  RETURN old_tag.tag_id;
 END IF;
 INSERT INTO crm.customer_tags(tenant_id,tag_key,display_name) VALUES(t,p_key,p_name) RETURNING tag_id INTO result_id;
 RETURN result_id;
END $expected$,'63d0fba14193cc3959428d0804947eb18e2b032e'),
('crm.set_customer_tag(uuid,uuid,boolean)'::regprocedure,'crm','upc_tag_executor'::name,'crm.customer_tag_links'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); old_link crm.customer_tag_links%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('crm.read') OR NOT iam.has_permission('crm.tags.read') OR NOT iam.has_permission('crm.tags.write') OR NOT platform.module_enabled('crm')
 THEN RAISE EXCEPTION 'Customer tag access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_customer IS NULL OR p_tag IS NULL OR p_active IS NULL THEN RAISE EXCEPTION 'Customer, tag and state required' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('crm-tag-link',t,p_customer,p_tag)::text,0));
 IF NOT iam.has_permission('crm.read') OR NOT iam.has_permission('crm.tags.read') OR NOT iam.has_permission('crm.tags.write') OR NOT platform.module_enabled('crm')
 THEN RAISE EXCEPTION 'Customer tag access denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM crm.customers WHERE tenant_id=t AND customer_id=p_customer)
 OR NOT EXISTS(SELECT 1 FROM crm.customer_tags WHERE tenant_id=t AND tag_id=p_tag)
 THEN RAISE EXCEPTION 'Customer or tag unavailable' USING ERRCODE='23503'; END IF;
 SELECT * INTO old_link FROM crm.customer_tag_links WHERE tenant_id=t AND customer_id=p_customer AND tag_id=p_tag;
 IF FOUND THEN
  IF old_link.is_active IS DISTINCT FROM p_active THEN
   UPDATE crm.customer_tag_links SET is_active=p_active,changed_at=clock_timestamp() WHERE tenant_id=t AND link_id=old_link.link_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Customer tag update denied' USING ERRCODE='42501'; END IF;
  END IF;
  RETURN old_link.link_id;
 END IF;
 IF NOT p_active THEN RETURN NULL; END IF;
 INSERT INTO crm.customer_tag_links(tenant_id,customer_id,tag_id) VALUES(t,p_customer,p_tag) RETURNING link_id INTO result_id;
 RETURN result_id;
END $expected$,'63d0fba14193cc3959428d0804947eb18e2b032e'),
('sales.register_shipping_method(text,text)'::regprocedure,'sales','upc_shipping_executor'::name,'sales.shipping_methods'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); prior sales.shipping_methods%ROWTYPE; mid uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('sales.read') OR NOT iam.has_permission('sales.shipping.write') OR NOT platform.module_enabled('sales')
 THEN RAISE EXCEPTION 'Shipping method registration denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
 THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 200 OR p_name !~ '[^[:space:]]' OR p_name ~ '[[:cntrl:]]'
 THEN RAISE EXCEPTION 'Invalid shipping method identity' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('sales-shipping-method',t,p_key)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR NOT iam.has_permission('sales.read') OR NOT iam.has_permission('sales.shipping.write') OR NOT platform.module_enabled('sales')
 THEN RAISE EXCEPTION 'Shipping method registration denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM sales.shipping_methods WHERE tenant_id=t AND method_key=p_key;
 IF FOUND THEN
  IF prior.display_name IS DISTINCT FROM p_name THEN RAISE EXCEPTION 'Shipping method key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.method_id;
 END IF;
 INSERT INTO sales.shipping_methods(tenant_id,method_key,display_name) VALUES(t,p_key,p_name) RETURNING method_id INTO mid;
 RETURN mid;
END $expected$,'0b7be0d78f51317a15e20012fdb77c21168cd9f9'),
('content.capture_article_revision(uuid)'::regprocedure,'content','upc_revision_executor'::name,'content.article_revisions'::regclass,$expected$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id(); payload jsonb; digest_value bytea; previous content.article_revisions%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR actor IS NULL OR NOT iam.has_permission('content.read') OR NOT platform.module_enabled('content') OR NOT iam.has_permission('content.revisions.read') OR NOT iam.has_permission('content.write') OR NOT iam.has_permission('content.revisions.capture') THEN RAISE EXCEPTION 'Revision access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_article IS NULL THEN RAISE EXCEPTION 'Article required' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('content-article-revision',t,p_article)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR actor IS DISTINCT FROM iam.current_user_id() OR t IS NULL OR actor IS NULL OR NOT iam.has_permission('content.read') OR NOT platform.module_enabled('content') OR NOT iam.has_permission('content.revisions.read') OR NOT iam.has_permission('content.write') OR NOT iam.has_permission('content.revisions.capture')
 THEN RAISE EXCEPTION 'Revision access denied' USING ERRCODE='42501'; END IF;
 -- Capture a single consistent committed text state (or own transaction state); no auto-versioning of direct edits.
 SELECT jsonb_build_object('slug',slug,'title',title,'excerpt',excerpt,'body',body,'seo_title',seo_title,'seo_description',seo_description,'focus_keyword',focus_keyword,'cover_asset_ref',cover_asset_ref)
 INTO payload FROM content.articles WHERE tenant_id=t AND article_id=p_article;
 IF NOT FOUND THEN RAISE EXCEPTION 'Article unavailable' USING ERRCODE='23503'; END IF;
 digest_value:=sha256(convert_to(payload::text,'UTF8'));
 SELECT * INTO previous FROM content.article_revisions WHERE tenant_id=t AND article_id=p_article AND snapshot_digest=digest_value;
 IF FOUND THEN
  IF previous.snapshot IS DISTINCT FROM payload THEN RAISE EXCEPTION 'Snapshot digest conflict' USING ERRCODE='23505'; END IF;
  RETURN previous.revision_id;
 END IF;
 INSERT INTO content.article_revisions(tenant_id,article_id,captured_by,snapshot,snapshot_digest)
 VALUES(t,p_article,actor,payload,digest_value) RETURNING revision_id INTO result_id;
 RETURN result_id;
END $expected$,'9793683109df6adfae20f7392ffd4161e0edafea');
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
      (SELECT oid FROM pg_roles WHERE rolname IN (SELECT executor FROM pg_temp.metadata_targets)))<>6
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN (SELECT executor FROM pg_temp.metadata_targets)
       AND (rolcanlogin OR rolbypassrls OR rolsuper OR pg_has_role('upc_runtime',oid,'MEMBER')))
 THEN RAISE EXCEPTION 'Unexpected executor ownership or membership'; END IF;
 IF EXISTS(SELECT 1 FROM pg_policies WHERE policyname='candidate_metadata_paid')
 THEN RAISE EXCEPTION 'Existing candidate policy; reassess'; END IF;
 -- Validate every predecessor before any modification.
 FOR f IN SELECT * FROM pg_temp.metadata_targets ORDER BY proc LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f.proc AND p.prosrc=f.expected_body
    AND p.prosecdef AND p.provolatile='v' AND pg_get_userbyid(p.proowner)=f.executor
    AND p.proconfig=ARRAY['search_path=pg_catalog']::text[])
   OR NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=f.relation AND c.relrowsecurity AND c.relforcerowsecurity)
   OR NOT has_function_privilege('upc_runtime',f.proc,'EXECUTE')
   OR NOT has_table_privilege('upc_runtime',f.relation,'SELECT')
   OR has_table_privilege('upc_runtime',f.relation,'INSERT,UPDATE,DELETE,TRUNCATE')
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
  EXECUTE format('CREATE POLICY candidate_metadata_paid ON %s AS RESTRICTIVE FOR ALL TO %I USING(platform.has_paid_entitlement(%L)) WITH CHECK(platform.has_paid_entitlement(%L))',f.relation,f.executor,f.module_key,f.module_key);
  IF (SELECT prosrc FROM pg_proc WHERE oid=f.proc) IS DISTINCT FROM replace(f.expected_body,needle,replacement)
  THEN RAISE EXCEPTION 'Unexpected body delta %',f.proc; END IF;
 END LOOP;
 IF EXISTS((SELECT p.oid,to_jsonb(p)-'prosrc' FROM pg_proc p WHERE p.oid IN (SELECT proc FROM pg_temp.metadata_targets)
  EXCEPT ALL SELECT * FROM pg_temp.metadata_prior_functions)
  UNION ALL (SELECT * FROM pg_temp.metadata_prior_functions EXCEPT ALL
  SELECT p.oid,to_jsonb(p)-'prosrc' FROM pg_proc p WHERE p.oid IN (SELECT proc FROM pg_temp.metadata_targets)))
 OR EXISTS((SELECT * FROM pg_policies WHERE policyname<>'candidate_metadata_paid' EXCEPT ALL SELECT * FROM pg_temp.metadata_prior_policies)
  UNION ALL (SELECT * FROM pg_temp.metadata_prior_policies EXCEPT ALL SELECT * FROM pg_policies WHERE policyname<>'candidate_metadata_paid'))
 OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid' AND permissive='RESTRICTIVE' AND cmd='ALL')<>6
 THEN RAISE EXCEPTION 'Unexpected function metadata or previous policy delta'; END IF;
 -- Exact paid-predicate grant delta: four named executor roles, no PUBLIC or grant option.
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
\echo PASS grouped candidate applied: six exact bodies, six scoped restrictive policies, four existing executor grants, old metadata intact
