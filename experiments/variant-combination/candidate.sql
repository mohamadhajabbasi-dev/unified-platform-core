\set ON_ERROR_STOP on
-- Provisional opt-in product identity: no duplicate value/SKU/product master.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR to_regclass('catalog.product_identity_attributes') IS NOT NULL
 OR to_regprocedure('catalog.adjust_configured_price_batch(uuid,uuid[],text,numeric,text,numeric,timestamptz,jsonb)') IS NULL
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_attribute_executor' AND (rolcanlogin OR rolsuper OR rolbypassrls OR pg_has_role('upc_runtime',oid,'MEMBER')))
 THEN RAISE EXCEPTION 'Unexpected identity predecessor'; END IF;
END $$;
CREATE TABLE catalog.product_identity_attributes(
 tenant_id uuid NOT NULL,
 product_id uuid NOT NULL,
 attribute_id uuid NOT NULL,
 PRIMARY KEY(tenant_id,product_id,attribute_id),
 FOREIGN KEY(tenant_id,product_id) REFERENCES catalog.products(tenant_id,product_id),
 FOREIGN KEY(tenant_id,attribute_id) REFERENCES catalog.attribute_definitions(tenant_id,attribute_id)
);
ALTER TABLE catalog.product_identity_attributes ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_identity_attributes FORCE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.product_identity_attributes FROM PUBLIC;
CREATE POLICY product_identity_read ON catalog.product_identity_attributes FOR SELECT TO upc_runtime,upc_attribute_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND platform.module_enabled('catalog'));
CREATE POLICY product_identity_insert ON catalog.product_identity_attributes FOR INSERT TO upc_attribute_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
GRANT SELECT ON catalog.product_identity_attributes TO upc_runtime,upc_attribute_executor;
GRANT INSERT ON catalog.product_identity_attributes TO upc_attribute_executor;
GRANT SELECT(product_id,sku,name,is_active) ON catalog.variants TO upc_attribute_executor;
GRANT SELECT(tenant_id,product_id,is_active) ON catalog.products TO upc_attribute_executor;
CREATE POLICY product_identity_dependency ON catalog.products FOR SELECT TO upc_attribute_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog'));
GRANT INSERT(tenant_id,variant_id,product_id,sku,name) ON catalog.variants TO upc_attribute_executor;
CREATE POLICY variant_identity_create ON catalog.variants FOR INSERT TO upc_attribute_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog') AND EXISTS(SELECT 1 FROM catalog.product_identity_attributes a WHERE a.tenant_id=variants.tenant_id AND a.product_id=variants.product_id));
-- The existing canonical assignment writer is retained; take a common
-- product-scoped lock at the actual mutation boundary.
CREATE FUNCTION catalog.guard_variant_identity_row() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE t uuid; p uuid; configured boolean; tenant_writer boolean:=(pg_has_role(current_user,'upc_runtime','MEMBER') AND NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)) OR current_user='upc_attribute_executor';
BEGIN
 IF tenant_writer AND current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required for variant identity serialization' USING ERRCODE='25000'; END IF;
 IF TG_OP='INSERT' THEN t:=NEW.tenant_id; p:=NEW.product_id; ELSE t:=OLD.tenant_id; p:=OLD.product_id; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity',t,p)::text,0));
 IF tenant_writer AND (t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Variant identity access denied after lock' USING ERRCODE='42501'; END IF;
 SELECT EXISTS(SELECT 1 FROM catalog.product_identity_attributes a WHERE a.tenant_id=t AND a.product_id=p) INTO configured;
 IF configured AND tenant_writer AND platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Configured variant requires paid catalog entitlement' USING ERRCODE='42501'; END IF;
 IF TG_OP='INSERT' THEN
  IF configured AND current_user<>'upc_attribute_executor' THEN RAISE EXCEPTION 'Configured identity requires atomic variant creation' USING ERRCODE='42501'; END IF;
  RETURN NEW;
 END IF;
 IF TG_OP='UPDATE' AND (OLD.tenant_id,OLD.product_id,OLD.variant_id) IS NOT DISTINCT FROM (NEW.tenant_id,NEW.product_id,NEW.variant_id) THEN
  IF configured AND NOT OLD.is_active AND NEW.is_active AND NOT EXISTS(SELECT 1 FROM catalog.products x WHERE x.tenant_id=t AND x.product_id=p AND x.is_active) THEN RAISE EXCEPTION 'Cannot reactivate variant of inactive configured product' USING ERRCODE='23514'; END IF;
  RETURN NEW;
 END IF;
 IF configured THEN RAISE EXCEPTION 'Configured variant identity is immutable' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 -- No tenant writer is granted these columns; reject entry into a configured
 -- product even for mapped maintenance with ordinary DML.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity',NEW.tenant_id,NEW.product_id)::text,0));
 IF EXISTS(SELECT 1 FROM catalog.product_identity_attributes a WHERE a.tenant_id=NEW.tenant_id AND a.product_id=NEW.product_id) THEN RAISE EXCEPTION 'Configured variant identity is immutable' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION catalog.guard_variant_identity_row() FROM PUBLIC;
CREATE TRIGGER a_variant_identity_row_guard BEFORE INSERT OR UPDATE OR DELETE ON catalog.variants FOR EACH ROW EXECUTE FUNCTION catalog.guard_variant_identity_row();
-- Product activation participates in the same serialization. No automatic
-- cascade or reassignment; existing variant/price/order rows stay untouched.
CREATE FUNCTION catalog.guard_product_identity_activity() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE tenant_writer boolean:=(pg_has_role(current_user,'upc_runtime','MEMBER') AND NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper));
BEGIN
 IF OLD.is_active IS NOT DISTINCT FROM NEW.is_active THEN RETURN NEW; END IF;
 IF tenant_writer AND current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required for product identity serialization' USING ERRCODE='25000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity',OLD.tenant_id,OLD.product_id)::text,0));
 IF tenant_writer AND (OLD.tenant_id IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Product activity access denied after lock' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION catalog.guard_product_identity_activity() FROM PUBLIC;
CREATE TRIGGER a_product_identity_activity_guard BEFORE UPDATE OF is_active ON catalog.products FOR EACH ROW EXECUTE FUNCTION catalog.guard_product_identity_activity();
CREATE FUNCTION catalog.guard_identity_assignment() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE t uuid; v uuid; p uuid; a uuid;
BEGIN
 IF TG_OP='INSERT' THEN t:=NEW.tenant_id; v:=NEW.variant_id; a:=NEW.attribute_id; ELSE t:=OLD.tenant_id; v:=OLD.variant_id; a:=OLD.attribute_id; END IF;
 SELECT product_id INTO p FROM catalog.variants WHERE tenant_id=t AND variant_id=v;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identity variant unavailable' USING ERRCODE='23503'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity',t,p)::text,0));
 IF current_user='upc_attribute_executor' AND (t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Identity assignment access denied after lock' USING ERRCODE='42501'; END IF;
 IF TG_OP='UPDATE' AND (OLD.tenant_id,OLD.variant_id,OLD.attribute_id) IS DISTINCT FROM (NEW.tenant_id,NEW.variant_id,NEW.attribute_id) THEN RAISE EXCEPTION 'Assignment identity cannot be moved' USING ERRCODE='23514'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.product_identity_attributes x WHERE x.tenant_id=t AND x.product_id=p AND x.attribute_id=a) THEN
  IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Configured identity value cannot be removed' USING ERRCODE='23514'; END IF;
  IF TG_OP='UPDATE' AND OLD.value_text COLLATE "C" IS DISTINCT FROM NEW.value_text COLLATE "C" THEN RAISE EXCEPTION 'Configured identity value cannot be changed' USING ERRCODE='23514'; END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION catalog.guard_identity_assignment() FROM PUBLIC;
CREATE TRIGGER a_variant_identity_assignment_guard BEFORE INSERT OR UPDATE OR DELETE ON catalog.variant_attribute_values FOR EACH ROW EXECUTE FUNCTION catalog.guard_identity_assignment();
-- Derived, not persisted: numeric representations compare by numeric value;
-- text/option exact case-sensitive value is preserved.
CREATE FUNCTION catalog.variant_identity_signature(p_tenant uuid,p_product uuid,p_variant uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
 SELECT CASE WHEN count(*)>0 AND count(v.attribute_id)=count(*) THEN
 jsonb_object_agg(a.attribute_id::text,CASE WHEN d.value_kind IN ('integer','decimal') THEN to_jsonb(v.value_text::numeric) ELSE to_jsonb(v.value_text) END)
 ELSE NULL END
 FROM catalog.product_identity_attributes a JOIN catalog.attribute_definitions d USING(tenant_id,attribute_id)
 LEFT JOIN catalog.variant_attribute_values v ON v.tenant_id=a.tenant_id AND v.attribute_id=a.attribute_id AND v.variant_id=p_variant
 WHERE a.tenant_id=p_tenant AND a.product_id=p_product
$fn$;
REVOKE ALL ON FUNCTION catalog.variant_identity_signature(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.variant_identity_signature(uuid,uuid,uuid) TO upc_attribute_executor;
CREATE FUNCTION catalog.configure_product_identity(p_product uuid,p_attributes uuid[]) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); existing uuid[]; desired uuid[];
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Identity access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_product IS NULL OR array_ndims(p_attributes) IS DISTINCT FROM 1 OR array_lower(p_attributes,1) IS DISTINCT FROM 1 OR cardinality(p_attributes) NOT BETWEEN 1 AND 16 OR cardinality(p_attributes)<>(SELECT count(DISTINCT id) FROM unnest(p_attributes) u(id)) THEN RAISE EXCEPTION 'Invalid explicit identity attribute set' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity',t,p_product)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Identity access denied after lock' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.products WHERE tenant_id=t AND product_id=p_product AND is_active) OR (SELECT count(*) FROM catalog.attribute_definitions WHERE tenant_id=t AND attribute_id=ANY(p_attributes))<>cardinality(p_attributes) THEN RAISE EXCEPTION 'Identity product or definition unavailable' USING ERRCODE='23503'; END IF;
 SELECT array_agg(id ORDER BY id) INTO desired FROM unnest(p_attributes) u(id);
 SELECT array_agg(attribute_id ORDER BY attribute_id) INTO existing FROM catalog.product_identity_attributes WHERE tenant_id=t AND product_id=p_product;
 IF existing IS NOT NULL THEN
  IF existing=desired THEN RETURN p_product; END IF;
  RAISE EXCEPTION 'Conflicting immutable identity definition' USING ERRCODE='23505';
 END IF;
 INSERT INTO catalog.product_identity_attributes(tenant_id,product_id,attribute_id) SELECT t,p_product,id FROM unnest(desired) u(id);
 IF EXISTS(SELECT 1 FROM catalog.variants v WHERE v.tenant_id=t AND v.product_id=p_product AND catalog.variant_identity_signature(t,p_product,v.variant_id) IS NULL) THEN RAISE EXCEPTION 'Existing variant identity incomplete' USING ERRCODE='23514'; END IF;
 IF EXISTS(SELECT catalog.variant_identity_signature(t,p_product,v.variant_id) FROM catalog.variants v WHERE v.tenant_id=t AND v.product_id=p_product GROUP BY 1 HAVING count(*)>1) THEN RAISE EXCEPTION 'Existing duplicate variant combination' USING ERRCODE='23505'; END IF;
 RETURN p_product;
END $fn$;
ALTER FUNCTION catalog.configure_product_identity(uuid,uuid[]) OWNER TO upc_attribute_executor;
REVOKE ALL ON FUNCTION catalog.configure_product_identity(uuid,uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.configure_product_identity(uuid,uuid[]) TO upc_runtime;
-- Reuse the canonical audit relation and existing audit writer role;
-- the specific entity ID is the product rather than a tenant fallback.
CREATE FUNCTION ops.record_product_identity_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id();
BEGIN
 IF t IS NULL OR actor IS NULL OR NEW.tenant_id IS DISTINCT FROM t THEN RAISE EXCEPTION 'Identity audit actor/scope required' USING ERRCODE='42501'; END IF;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id) VALUES(t,actor,'insert','catalog.product_identity_attributes',NEW.product_id);
 RETURN NULL;
END $fn$;
ALTER FUNCTION ops.record_product_identity_change() OWNER TO upc_audit_writer;
REVOKE ALL ON FUNCTION ops.record_product_identity_change() FROM PUBLIC;
CREATE TRIGGER product_identity_audit AFTER INSERT ON catalog.product_identity_attributes FOR EACH ROW EXECUTE FUNCTION ops.record_product_identity_change();
CREATE FUNCTION catalog.create_identity_variant(p_product uuid,p_sku text,p_name text,p_values jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); v uuid:=gen_random_uuid(); a record; n integer; signature jsonb;
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Identity access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_product IS NULL OR p_sku IS NULL OR p_sku<>btrim(p_sku) OR p_sku='' OR p_name IS NULL OR btrim(p_name)='' OR jsonb_typeof(p_values) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid variant creation' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-product-identity',t,p_product)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Identity access denied after lock' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.products WHERE tenant_id=t AND product_id=p_product AND is_active) THEN RAISE EXCEPTION 'Identity product unavailable' USING ERRCODE='23503'; END IF;
 SELECT count(*) INTO n FROM catalog.product_identity_attributes WHERE tenant_id=t AND product_id=p_product;
 IF n=0 OR n<>(SELECT count(*) FROM jsonb_object_keys(p_values)) OR EXISTS(SELECT 1 FROM catalog.product_identity_attributes x WHERE x.tenant_id=t AND x.product_id=p_product AND jsonb_typeof(p_values->x.attribute_id::text) IS DISTINCT FROM 'string') THEN RAISE EXCEPTION 'Complete explicit identity values required' USING ERRCODE='22023'; END IF;
 INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES(t,v,p_product,p_sku,p_name);
 FOR a IN SELECT attribute_id FROM catalog.product_identity_attributes WHERE tenant_id=t AND product_id=p_product ORDER BY attribute_id LOOP
  PERFORM catalog.set_variant_attribute_value(v,a.attribute_id,p_values->>a.attribute_id::text);
 END LOOP;
 signature:=catalog.variant_identity_signature(t,p_product,v);
 IF signature IS NULL THEN RAISE EXCEPTION 'Variant identity incomplete' USING ERRCODE='23514'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.variants x WHERE x.tenant_id=t AND x.product_id=p_product AND x.variant_id<>v AND catalog.variant_identity_signature(t,p_product,x.variant_id)=signature) THEN RAISE EXCEPTION 'Duplicate variant combination' USING ERRCODE='23505'; END IF;
 RETURN v;
END $fn$;
ALTER FUNCTION catalog.create_identity_variant(uuid,text,text,jsonb) OWNER TO upc_attribute_executor;
REVOKE ALL ON FUNCTION catalog.create_identity_variant(uuid,text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.create_identity_variant(uuid,text,text,jsonb) TO upc_runtime;
COMMIT;
