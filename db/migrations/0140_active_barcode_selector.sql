-- 0140: operational exact barcode lookup; historical label projection unchanged.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE FUNCTION catalog.active_variant_label_by_barcode(p_code text)
RETURNS TABLE(product_id uuid,variant_id uuid,product_name text,variant_name text,sku text,product_active boolean,variant_active boolean,barcodes text[],attributes jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT l.* FROM catalog.variant_label_by_barcode(p_code) l
 WHERE iam.current_tenant_id() IS NOT NULL
 AND iam.has_permission('catalog.read') AND platform.module_enabled('catalog')
 AND platform.has_paid_entitlement('catalog')
 AND l.product_active AND l.variant_active
$$;
REVOKE ALL ON FUNCTION catalog.active_variant_label_by_barcode(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.active_variant_label_by_barcode(text) TO upc_runtime;
COMMIT;
