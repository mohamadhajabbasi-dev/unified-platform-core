\set ON_ERROR_STOP on
-- Unnumbered provisional retirement candidate. No destructive option or value changes.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR to_regprocedure('catalog.extend_attribute_options(text,text[],text[])') IS NULL OR to_regprocedure('catalog.retire_attribute_option(text,text)') IS NOT NULL THEN RAISE EXCEPTION 'Unexpected retirement baseline'; END IF;
END $$;
ALTER TABLE catalog.attribute_definitions
 ADD COLUMN retired_options text[] COLLATE "C" NOT NULL DEFAULT ARRAY[]::text[],
 ADD CONSTRAINT attribute_retirement_shape CHECK(cardinality(retired_options)=0 OR
   (value_kind='option' AND catalog.attribute_definition_shape_valid('option',retired_options) AND retired_options <@ allowed_options));
CREATE FUNCTION catalog.guard_retired_options() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF TG_OP='INSERT' THEN
  IF cardinality(NEW.retired_options)<>0 THEN RAISE EXCEPTION 'New definition must have no retired options' USING ERRCODE='23514'; END IF;
 ELSIF OLD.retired_options IS DISTINCT FROM NEW.retired_options AND NOT COALESCE(
   cardinality(NEW.retired_options)>cardinality(OLD.retired_options)
   AND NEW.retired_options[1:cardinality(OLD.retired_options)] COLLATE "C"=OLD.retired_options COLLATE "C",false)
 THEN RAISE EXCEPTION 'Retirement history immutable' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION catalog.guard_retired_options() FROM PUBLIC;
CREATE TRIGGER attribute_retirement_guard BEFORE INSERT OR UPDATE OF retired_options ON catalog.attribute_definitions
 FOR EACH ROW EXECUTE FUNCTION catalog.guard_retired_options();
GRANT UPDATE(retired_options) ON catalog.attribute_definitions TO upc_attribute_executor;
CREATE TRIGGER attribute_retirement_audit AFTER UPDATE OF retired_options ON catalog.attribute_definitions
 FOR EACH ROW WHEN(OLD.retired_options COLLATE "C" IS DISTINCT FROM NEW.retired_options COLLATE "C") EXECUTE FUNCTION ops.record_dossier_change();
CREATE FUNCTION catalog.retire_attribute_option(p_key text,p_option text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); d catalog.attribute_definitions%ROWTYPE;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key COLLATE "C" !~ '^[a-z0-9][a-z0-9_.-]{0,79}$'
 OR NOT catalog.attribute_definition_shape_valid('option',ARRAY[p_option]) THEN RAISE EXCEPTION 'Invalid option retirement' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition',t,p_key)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO d FROM catalog.attribute_definitions WHERE tenant_id=t AND attribute_key=p_key COLLATE "C";
 IF NOT FOUND OR d.value_kind<>'option' THEN RAISE EXCEPTION 'Option definition unavailable' USING ERRCODE='23503'; END IF;
 IF NOT (p_option COLLATE "C"=ANY(d.allowed_options)) THEN RAISE EXCEPTION 'Unknown option' USING ERRCODE='22023'; END IF;
 IF p_option COLLATE "C"=ANY(d.retired_options) THEN RETURN d.attribute_id; END IF;
 UPDATE catalog.attribute_definitions SET retired_options=array_append(d.retired_options,p_option) WHERE tenant_id=t AND attribute_id=d.attribute_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Option retirement denied' USING ERRCODE='42501'; END IF;
 RETURN d.attribute_id;
END $$;
ALTER FUNCTION catalog.retire_attribute_option(text,text) OWNER TO upc_attribute_executor;
REVOKE ALL ON FUNCTION catalog.retire_attribute_option(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.retire_attribute_option(text,text) TO upc_runtime;
-- The existing assignment writer keeps its per-pair lock. At actual write, take the same
-- definition lock as registration/extension/retirement, then recheck authorization and state.
CREATE OR REPLACE FUNCTION catalog.guard_typed_attribute_value() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE k text; opts text[]; retired text[]; akey text;
BEGIN
 SELECT d.attribute_key INTO akey FROM catalog.attribute_definitions d WHERE d.tenant_id=NEW.tenant_id AND d.attribute_id=NEW.attribute_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Attribute unavailable' USING ERRCODE='23503'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition',NEW.tenant_id,akey)::text,0));
 IF current_user='upc_attribute_executor' AND
  (iam.current_tenant_id() IS DISTINCT FROM NEW.tenant_id OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
  OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog'))
 THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 SELECT d.value_kind,d.allowed_options,d.retired_options INTO k,opts,retired FROM catalog.attribute_definitions d
 WHERE d.tenant_id=NEW.tenant_id AND d.attribute_id=NEW.attribute_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Attribute unavailable' USING ERRCODE='23503'; END IF;
 IF NOT COALESCE(CASE k
 WHEN 'text' THEN true
 WHEN 'integer' THEN NEW.value_text COLLATE "C" ~ '^-?(0|[1-9][0-9]*)$'
 WHEN 'decimal' THEN NEW.value_text COLLATE "C" ~ '^-?(0|[1-9][0-9]*)([.][0-9]+)?$'
 WHEN 'boolean' THEN NEW.value_text COLLATE "C" IN ('true','false')
 WHEN 'option' THEN NEW.value_text COLLATE "C" = ANY(opts)
 ELSE false END,false) THEN RAISE EXCEPTION 'Invalid typed attribute value' USING ERRCODE='22023'; END IF;
 IF k='option' AND NEW.value_text COLLATE "C"=ANY(retired) THEN
  IF TG_OP='INSERT' THEN RAISE EXCEPTION 'Option retired' USING ERRCODE='22023'; END IF;
  IF OLD.tenant_id IS DISTINCT FROM NEW.tenant_id OR OLD.variant_id IS DISTINCT FROM NEW.variant_id OR OLD.attribute_id IS DISTINCT FROM NEW.attribute_id OR OLD.value_text COLLATE "C" IS DISTINCT FROM NEW.value_text COLLATE "C" THEN RAISE EXCEPTION 'Option retired' USING ERRCODE='22023'; END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER variant_attribute_typed_guard ON catalog.variant_attribute_values;
CREATE TRIGGER variant_attribute_typed_guard BEFORE INSERT OR UPDATE OF tenant_id,variant_id,attribute_id,value_text ON catalog.variant_attribute_values
 FOR EACH ROW EXECUTE FUNCTION catalog.guard_typed_attribute_value();
-- Selector reads the same definition, never offering a retired value. Existing RLS
-- and catalog read permission remain authoritative; this is not a second options store.
CREATE FUNCTION catalog.active_attribute_options(p_attribute uuid)
RETURNS TABLE(option_value text,option_order bigint)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT x.val,x.ord
 FROM catalog.attribute_definitions d
 CROSS JOIN LATERAL unnest(d.allowed_options) WITH ORDINALITY AS x(val,ord)
 WHERE d.tenant_id=iam.current_tenant_id() AND d.attribute_id=p_attribute
 AND d.value_kind='option' AND iam.has_permission('catalog.read') AND platform.module_enabled('catalog')
 AND NOT (x.val COLLATE "C"=ANY(d.retired_options))
 ORDER BY x.ord
$$;
REVOKE ALL ON FUNCTION catalog.active_attribute_options(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.active_attribute_options(uuid) TO upc_runtime;
COMMIT;
