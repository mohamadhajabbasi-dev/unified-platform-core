\set ON_ERROR_STOP on
-- Durable command receipt subordinate to the canonical 0139 variant, not a second master.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regprocedure('catalog.create_identity_variant(uuid,text,text,jsonb)') IS NULL
 OR to_regprocedure('catalog.active_variant_label_by_barcode(text)') IS NULL
 OR to_regclass('catalog.identity_variant_request_receipts') IS NOT NULL
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_attribute_executor' AND NOT rolcanlogin AND NOT rolsuper AND NOT rolbypassrls)
 OR pg_has_role('upc_runtime','upc_attribute_executor','MEMBER')
 THEN RAISE EXCEPTION 'Unexpected identity replay predecessor'; END IF;
END $guard$;
CREATE TABLE catalog.identity_variant_request_receipts(
 tenant_id uuid NOT NULL,
 request_id uuid NOT NULL,
 variant_id uuid NOT NULL,
 request_payload jsonb NOT NULL CHECK(jsonb_typeof(request_payload)='object'),
 PRIMARY KEY(tenant_id,request_id),
 UNIQUE(tenant_id,variant_id),
 FOREIGN KEY(tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,variant_id)
);
ALTER TABLE catalog.identity_variant_request_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.identity_variant_request_receipts FORCE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.identity_variant_request_receipts FROM PUBLIC,upc_runtime;
CREATE POLICY identity_variant_receipt_read ON catalog.identity_variant_request_receipts FOR SELECT TO upc_attribute_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
CREATE POLICY identity_variant_receipt_insert ON catalog.identity_variant_request_receipts FOR INSERT TO upc_attribute_executor
 WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
GRANT SELECT,INSERT ON catalog.identity_variant_request_receipts TO upc_attribute_executor;
COMMENT ON TABLE catalog.identity_variant_request_receipts IS 'Immutable tenant-scoped command evidence and original canonical variant result; not current name, SKU, attribute, price or stock source.';
-- Keep the existing four-argument canonical writer unchanged. A new explicit
-- UUID request key opts into durable replay of exactly the original JSON payload.
CREATE FUNCTION catalog.create_identity_variant(p_request uuid,p_product uuid,p_sku text,p_name text,p_values jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); payload jsonb; prior catalog.identity_variant_request_receipts%ROWTYPE; v uuid;
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Identity request access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_request IS NULL OR p_product IS NULL OR p_sku IS NULL OR p_sku<>btrim(p_sku) OR p_sku='' OR p_name IS NULL OR btrim(p_name)='' OR jsonb_typeof(p_values) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid identity request' USING ERRCODE='22023'; END IF;
 payload:=jsonb_build_object('product_id',p_product,'sku',p_sku,'name',p_name,'values',p_values);
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-identity-request',t,p_request)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Identity request access denied after lock' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM catalog.identity_variant_request_receipts WHERE tenant_id=t AND request_id=p_request;
 IF FOUND THEN
  IF prior.request_payload IS DISTINCT FROM payload THEN RAISE EXCEPTION 'Conflicting identity variant request ID' USING ERRCODE='22023'; END IF;
  RETURN prior.variant_id;
 END IF;
 -- Canonical product lock, permission recheck, typed signature, uniqueness and
 -- audit are in 0139. Both the variant and this receipt commit or roll back together.
 v:=catalog.create_identity_variant(p_product,p_sku,p_name,p_values);
 INSERT INTO catalog.identity_variant_request_receipts(tenant_id,request_id,variant_id,request_payload) VALUES(t,p_request,v,payload);
 RETURN v;
END $fn$;
ALTER FUNCTION catalog.create_identity_variant(uuid,uuid,text,text,jsonb) OWNER TO upc_attribute_executor;
REVOKE ALL ON FUNCTION catalog.create_identity_variant(uuid,uuid,text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.create_identity_variant(uuid,uuid,text,text,jsonb) TO upc_runtime;
COMMIT;
