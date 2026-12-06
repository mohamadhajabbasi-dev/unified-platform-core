\set ON_ERROR_STOP on
-- 0133: typed catalog attributes and canonical barcode label projection. Technical type/option contract is provisional;
-- no production policy, symbology, locale, printer, or final combination identity decision.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid'
      AND tablename IN ('attribute_definitions','variant_attribute_values')
      AND roles=ARRAY['upc_attribute_executor'::name])<>2
 OR to_regprocedure('catalog.register_attribute_definition(text,text,text,text[])') IS NOT NULL
 OR NOT has_function_privilege('upc_attribute_executor','platform.has_paid_entitlement(text)','EXECUTE')
 THEN RAISE EXCEPTION 'Unexpected attribute predecessor'; END IF;
END $$;
CREATE FUNCTION catalog.attribute_definition_shape_valid(p_kind text,p_options text[])
RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT COALESCE(p_kind IN ('text','integer','decimal','boolean','option') AND p_options IS NOT NULL AND
 CASE WHEN p_kind='option' THEN array_ndims(p_options)=1 AND array_lower(p_options,1)=1
  AND cardinality(p_options) BETWEEN 1 AND 128
  AND NOT EXISTS(SELECT 1 FROM unnest(p_options) AS v(x) WHERE x IS NULL OR length(x) NOT BETWEEN 1 AND 512 OR x !~ '[^[:space:]]' OR x ~ '[[:cntrl:]]')
  AND cardinality(p_options)=(SELECT count(DISTINCT x COLLATE "C") FROM unnest(p_options) AS v(x))
 ELSE cardinality(p_options)=0 END,false)
$$;
REVOKE ALL ON FUNCTION catalog.attribute_definition_shape_valid(text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.attribute_definition_shape_valid(text,text[]) TO upc_attribute_executor;
ALTER TABLE catalog.attribute_definitions
 ADD COLUMN value_kind text COLLATE "C" NOT NULL DEFAULT 'text',
 ADD COLUMN allowed_options text[] COLLATE "C" NOT NULL DEFAULT ARRAY[]::text[],
 ADD CONSTRAINT attribute_definition_shape_check CHECK(catalog.attribute_definition_shape_valid(value_kind,allowed_options));
-- Metadata is immutable after creation. Existing values remain exact text; no second value store.
CREATE FUNCTION catalog.guard_attribute_definition_shape() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF OLD.value_kind IS DISTINCT FROM NEW.value_kind OR OLD.allowed_options IS DISTINCT FROM NEW.allowed_options THEN
  RAISE EXCEPTION 'Attribute type/options immutable in this candidate' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION catalog.guard_attribute_definition_shape() FROM PUBLIC;
CREATE TRIGGER attribute_definition_shape_guard BEFORE UPDATE OF value_kind,allowed_options ON catalog.attribute_definitions
 FOR EACH ROW EXECUTE FUNCTION catalog.guard_attribute_definition_shape();
CREATE FUNCTION catalog.guard_typed_attribute_value() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE k text; opts text[];
BEGIN
 SELECT d.value_kind,d.allowed_options INTO k,opts FROM catalog.attribute_definitions d
 WHERE d.tenant_id=NEW.tenant_id AND d.attribute_id=NEW.attribute_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Attribute unavailable' USING ERRCODE='23503'; END IF;
 IF NOT COALESCE(CASE k
 WHEN 'text' THEN true
 WHEN 'integer' THEN NEW.value_text COLLATE "C" ~ '^-?(0|[1-9][0-9]*)$'
 WHEN 'decimal' THEN NEW.value_text COLLATE "C" ~ '^-?(0|[1-9][0-9]*)([.][0-9]+)?$'
 WHEN 'boolean' THEN NEW.value_text COLLATE "C" IN ('true','false')
 WHEN 'option' THEN NEW.value_text COLLATE "C" = ANY(opts)
 ELSE false END,false) THEN RAISE EXCEPTION 'Invalid typed attribute value' USING ERRCODE='22023'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION catalog.guard_typed_attribute_value() FROM PUBLIC;
CREATE TRIGGER variant_attribute_typed_guard BEFORE INSERT OR UPDATE OF tenant_id,attribute_id,value_text ON catalog.variant_attribute_values
 FOR EACH ROW EXECUTE FUNCTION catalog.guard_typed_attribute_value();
GRANT INSERT(value_kind,allowed_options) ON catalog.attribute_definitions TO upc_attribute_executor;
-- One authoritative registration writer; original two-argument API forwards to it.
CREATE FUNCTION catalog.register_attribute_definition(p_key text,p_name text,p_kind text,p_options text[]) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); prior catalog.attribute_definitions%ROWTYPE; result_id uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key COLLATE "C" !~ '^[a-z0-9][a-z0-9_.-]{0,79}$'
 OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 120 OR p_name !~ '[^[:space:]]' OR p_name ~ '[[:cntrl:]]'
 OR NOT catalog.attribute_definition_shape_valid(p_kind,p_options) THEN RAISE EXCEPTION 'Invalid attribute definition' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition',t,p_key)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM catalog.attribute_definitions WHERE tenant_id=t AND attribute_key=p_key COLLATE "C";
 IF FOUND THEN
  IF prior.display_name COLLATE "C" IS DISTINCT FROM p_name COLLATE "C" OR prior.value_kind IS DISTINCT FROM p_kind COLLATE "C"
   OR prior.allowed_options IS DISTINCT FROM p_options COLLATE "C" THEN RAISE EXCEPTION 'Attribute key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.attribute_id;
 END IF;
 INSERT INTO catalog.attribute_definitions(tenant_id,attribute_key,display_name,value_kind,allowed_options)
 VALUES(t,p_key,p_name,p_kind,p_options) RETURNING attribute_id INTO result_id;
 RETURN result_id;
END $$;
ALTER FUNCTION catalog.register_attribute_definition(text,text,text,text[]) OWNER TO upc_attribute_executor;
REVOKE ALL ON FUNCTION catalog.register_attribute_definition(text,text,text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.register_attribute_definition(text,text,text,text[]) TO upc_runtime;
CREATE OR REPLACE FUNCTION catalog.register_attribute_definition(p_key text,p_name text) RETURNS uuid
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT catalog.register_attribute_definition(p_key,p_name,'text',ARRAY[]::text[])
$$;
-- Derived label source: no label master, no implicit price, no physical print claim.
CREATE FUNCTION catalog.variant_label_data(p_variant uuid)
RETURNS TABLE(product_id uuid,variant_id uuid,product_name text,variant_name text,sku text,product_active boolean,variant_active boolean,barcodes text[],attributes jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT p.product_id,v.variant_id,p.name,v.name,v.sku,p.is_active,v.is_active,
 COALESCE((SELECT array_agg(b.barcode_code ORDER BY b.barcode_code COLLATE "C") FROM catalog.variant_barcodes b
 WHERE b.tenant_id=v.tenant_id AND b.variant_id=v.variant_id),ARRAY[]::text[]),
 COALESCE((SELECT jsonb_agg(jsonb_build_object('key',d.attribute_key,'name',d.display_name,'kind',d.value_kind,'value',a.value_text) ORDER BY d.attribute_key COLLATE "C")
 FROM catalog.variant_attribute_values a JOIN catalog.attribute_definitions d USING(tenant_id,attribute_id)
 WHERE a.tenant_id=v.tenant_id AND a.variant_id=v.variant_id),'[]'::jsonb)
 FROM catalog.variants v JOIN catalog.products p USING(tenant_id,product_id)
 WHERE v.tenant_id=iam.current_tenant_id() AND v.variant_id=p_variant
$$;
REVOKE ALL ON FUNCTION catalog.variant_label_data(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.variant_label_data(uuid) TO upc_runtime;
-- Exact barcode lookup delegates to the same canonical label projection.
-- No alternate product master, no implicit price, no cross-tenant search.
CREATE FUNCTION catalog.variant_label_by_barcode(p_code text)
RETURNS TABLE(product_id uuid,variant_id uuid,product_name text,variant_name text,sku text,product_active boolean,variant_active boolean,barcodes text[],attributes jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT l.*
 FROM catalog.variant_barcodes b
 CROSS JOIN LATERAL catalog.variant_label_data(b.variant_id) l
 WHERE b.tenant_id=iam.current_tenant_id() AND b.barcode_code COLLATE "C"=p_code COLLATE "C"
$$;
REVOKE ALL ON FUNCTION catalog.variant_label_by_barcode(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.variant_label_by_barcode(text) TO upc_runtime;
COMMIT;
