\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_receipt_test'
 OR NOT EXISTS(SELECT 1 FROM pg_attribute WHERE attrelid='platform.tenant_module_price_quotes'::regclass AND attname='batch_id' AND NOT attisdropped)
 THEN RAISE EXCEPTION 'Disposable receipt clone required'; END IF;
END $$;
CREATE FUNCTION platform.read_module_price_quote_batch_receipt(p_tenant uuid,p_batch uuid)
RETURNS TABLE(request_key text,quote_id uuid,receipt_batch_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $receipt$
DECLARE actor uuid:=platform.require_billing_admin();
BEGIN
 IF current_setting('transaction_read_only')<>'on'
 THEN RAISE EXCEPTION 'Receipt recovery requires READ ONLY transaction' USING ERRCODE='25006'; END IF;
 IF p_tenant IS NULL OR p_batch IS NULL OR p_batch='00000000-0000-0000-0000-000000000000'::uuid
 THEN RAISE EXCEPTION 'Invalid receipt scope' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT q.request_key,q.quote_id,q.batch_id
 FROM platform.tenant_module_price_quotes q
 WHERE q.tenant_id=p_tenant AND q.batch_id=p_batch
 AND NOT EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes x
 WHERE x.tenant_id=p_tenant AND x.batch_id=p_batch AND x.quoted_by<>actor)
 ORDER BY q.request_key;
END $receipt$;
ALTER FUNCTION platform.read_module_price_quote_batch_receipt(uuid,uuid) OWNER TO upc_billing_executor;
REVOKE ALL ON FUNCTION platform.read_module_price_quote_batch_receipt(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.read_module_price_quote_batch_receipt(uuid,uuid) TO upc_platform_approver;
COMMIT;
