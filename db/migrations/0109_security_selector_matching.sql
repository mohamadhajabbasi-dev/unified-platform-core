-- 0109: read-only synthetic source selector matching; never authorization.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE FUNCTION iam.match_synthetic_source_selectors(p_tenant uuid,p_source_ip inet,p_source_country text)
RETURNS TABLE(policy_id uuid,source_network cidr,source_country text)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF p_tenant IS NULL THEN RAISE EXCEPTION 'Tenant required' USING ERRCODE='22023'; END IF;
 IF p_source_ip IS NOT NULL AND masklen(p_source_ip)<>(CASE family(p_source_ip) WHEN 4 THEN 32 ELSE 128 END) THEN
  RAISE EXCEPTION 'Host address required' USING ERRCODE='22023';
 END IF;
 IF p_source_country IS NOT NULL AND (length(p_source_country)<>2 OR p_source_country COLLATE "C" !~ '^[A-Z]{2}$') THEN
  RAISE EXCEPTION 'Synthetic country must be two uppercase ASCII letters' USING ERRCODE='22023';
 END IF;
 RETURN QUERY SELECT s.policy_id,s.source_network,s.source_country FROM iam.security_policies s
 WHERE s.tenant_id=p_tenant AND (
  (p_source_ip IS NOT NULL AND s.source_network IS NOT NULL AND family(p_source_ip)=family(s.source_network) AND p_source_ip <<= s.source_network::inet)
  OR (p_source_country IS NOT NULL AND s.source_country=p_source_country))
 ORDER BY s.policy_id;
END $$;
REVOKE ALL ON FUNCTION iam.match_synthetic_source_selectors(uuid,inet,text) FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
COMMENT ON FUNCTION iam.match_synthetic_source_selectors(uuid,inet,text) IS 'Privileged disposable read-only prototype: all matching scoped selectors, no priority, allow/deny, trusted IP/geolocation, country validity or authentication. NULL input omits that dimension; both absent or unknown tenant yields no rows, never authorization. IPv4/IPv6 distinct; no mapped-address normalization. Statement snapshot only.';
COMMIT;
