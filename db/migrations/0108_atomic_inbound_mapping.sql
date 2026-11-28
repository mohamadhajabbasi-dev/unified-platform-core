-- 0108: test-only atomic inbound identity and canonical variant mapping.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE FUNCTION ops.process_synthetic_inbound_variant(p_tenant uuid,p_connection uuid,p_source_event uuid,p_external_variant uuid,p_variant uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF p_tenant IS NULL OR p_connection IS NULL OR p_source_event IS NULL OR p_external_variant IS NULL OR p_variant IS NULL THEN
  RAISE EXCEPTION 'Invalid synthetic inbound mapping arguments' USING ERRCODE='22023';
 END IF;
 -- Reserved adapter for isolated fixtures, not an operational trust decision.
 IF NOT EXISTS(SELECT 1 FROM ops.integration_connections c WHERE c.tenant_id=p_tenant AND c.connection_id=p_connection AND c.adapter_key='synthetic-inbound-mapping') THEN
  RAISE EXCEPTION 'Unknown synthetic mapping connection in scope' USING ERRCODE='22023';
 END IF;
 -- A duplicate identity does not imply the original payload or effect was equivalent.
 IF NOT ops.record_synthetic_inbound_identity(p_tenant,p_connection,p_source_event) THEN RETURN false; END IF;
 -- A conflicting or invalid mapping propagates its error, rolling the new identity back.
 PERFORM ops.record_synthetic_external_variant_mapping(p_tenant,p_connection,p_external_variant,p_variant);
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION ops.process_synthetic_inbound_variant(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
COMMENT ON FUNCTION ops.process_synthetic_inbound_variant(uuid,uuid,uuid,uuid,uuid) IS 'Privileged disposable prototype; true for new scoped identity and accepted canonical mapping, false for already registered identity without effect. Mapping conflict/FK failure rolls identity back. No payload equivalence, provider verification, catalog mutation, operational grant or external sync. Earlier identity-only primitive is outside effect contract.';
COMMIT;
