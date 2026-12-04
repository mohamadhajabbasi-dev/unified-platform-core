-- 0128: read-only projection of currently paid module keys and independent approval.
-- No new price, grant, entitlement rule, menu policy, or master table.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF to_regprocedure('platform.has_paid_entitlement(text)') IS NULL OR to_regprocedure('platform.module_enabled(text)') IS NULL THEN
  RAISE EXCEPTION 'Canonical entitlement predicates required';
 END IF;
END $$;
CREATE FUNCTION platform.current_paid_module_status()
RETURNS TABLE(module_key text,approval_enabled boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT m.module_key,platform.module_enabled(m.module_key)
 FROM platform.modules m
 WHERE platform.has_paid_entitlement(m.module_key)
 ORDER BY m.module_key
$$;
ALTER FUNCTION platform.current_paid_module_status() OWNER TO upc_policy_reader;
REVOKE ALL ON FUNCTION platform.current_paid_module_status() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.current_paid_module_status() TO upc_runtime;
COMMENT ON FUNCTION platform.current_paid_module_status() IS 'Synthetic current paid module keys for mapped tenant session and existing independent approval flag; no pricing, billing details, product mapping, access to features or final UI policy.';
COMMIT;
