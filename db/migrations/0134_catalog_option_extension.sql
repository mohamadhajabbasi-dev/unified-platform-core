\set ON_ERROR_STOP on
-- Candidate only; forward-port after exact 0133 main gate.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR to_regprocedure('catalog.register_attribute_definition(text,text,text,text[])') IS NULL OR to_regprocedure('catalog.extend_attribute_options(text,text[],text[])') IS NOT NULL THEN
  RAISE EXCEPTION 'Unexpected option extension baseline';
 END IF;
END $$;
-- Append-only: preserve all existing options and their order. No type conversion or removal.
CREATE OR REPLACE FUNCTION catalog.guard_attribute_definition_shape() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF OLD.value_kind IS DISTINCT FROM NEW.value_kind OR
    (OLD.allowed_options IS DISTINCT FROM NEW.allowed_options AND
      NOT COALESCE(OLD.value_kind='option'
       AND catalog.attribute_definition_shape_valid(NEW.value_kind,NEW.allowed_options)
       AND cardinality(NEW.allowed_options)>cardinality(OLD.allowed_options)
       AND NEW.allowed_options[1:cardinality(OLD.allowed_options)] COLLATE "C"=OLD.allowed_options COLLATE "C",false))
 THEN RAISE EXCEPTION 'Attribute type and existing options protected' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE POLICY attribute_executor_extend ON catalog.attribute_definitions FOR UPDATE TO upc_attribute_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'))
 WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
GRANT UPDATE(allowed_options) ON catalog.attribute_definitions TO upc_attribute_executor;
CREATE TRIGGER attribute_definition_options_audit AFTER UPDATE OF allowed_options ON catalog.attribute_definitions
 FOR EACH ROW WHEN(OLD.allowed_options COLLATE "C" IS DISTINCT FROM NEW.allowed_options COLLATE "C") EXECUTE FUNCTION ops.record_dossier_change();
CREATE FUNCTION catalog.extend_attribute_options(p_key text,p_expected text[],p_desired text[]) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); prior catalog.attribute_definitions%ROWTYPE;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key COLLATE "C" !~ '^[a-z0-9][a-z0-9_.-]{0,79}$'
 OR NOT catalog.attribute_definition_shape_valid('option',p_expected)
 OR NOT catalog.attribute_definition_shape_valid('option',p_desired)
 OR cardinality(p_desired)<=cardinality(p_expected)
 OR p_desired[1:cardinality(p_expected)] COLLATE "C" IS DISTINCT FROM p_expected COLLATE "C"
 THEN RAISE EXCEPTION 'Invalid append-only option extension' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition',t,p_key)::text,0));
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Attribute access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM catalog.attribute_definitions WHERE tenant_id=t AND attribute_key=p_key COLLATE "C";
 IF NOT FOUND OR prior.value_kind<>'option' THEN RAISE EXCEPTION 'Option definition unavailable' USING ERRCODE='23503'; END IF;
 IF prior.allowed_options COLLATE "C"=p_desired COLLATE "C" THEN RETURN prior.attribute_id; END IF;
 IF prior.allowed_options COLLATE "C" IS DISTINCT FROM p_expected COLLATE "C" THEN RAISE EXCEPTION 'Stale option definition' USING ERRCODE='23505'; END IF;
 UPDATE catalog.attribute_definitions SET allowed_options=p_desired WHERE tenant_id=t AND attribute_id=prior.attribute_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Attribute update denied' USING ERRCODE='42501'; END IF;
 RETURN prior.attribute_id;
END $$;
ALTER FUNCTION catalog.extend_attribute_options(text,text[],text[]) OWNER TO upc_attribute_executor;
REVOKE ALL ON FUNCTION catalog.extend_attribute_options(text,text[],text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.extend_attribute_options(text,text[],text[]) TO upc_runtime;
COMMIT;
