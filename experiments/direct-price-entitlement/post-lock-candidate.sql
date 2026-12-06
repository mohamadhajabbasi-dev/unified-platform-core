-- Unnumbered disposable candidate: recheck the existing direct pricing lock boundary.
BEGIN;
SET LOCAL search_path=pg_catalog;
CREATE TEMP TABLE price_lock_before ON COMMIT DROP AS
 SELECT oid,proowner,proacl,proconfig,prosecdef,provolatile FROM pg_proc WHERE oid='catalog.lock_price_statement()'::regprocedure;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR (SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_price_paid_insert','direct_price_paid_update'))<>5
 OR NOT EXISTS(SELECT 1 FROM pg_temp.price_lock_before WHERE proowner='upc_price_constraint_reader'::regrole AND prosecdef AND provolatile='v' AND proconfig=ARRAY['search_path=pg_catalog'])
 OR (SELECT count(*) FROM pg_trigger WHERE tgfoid='catalog.lock_price_statement()'::regprocedure AND NOT tgisinternal)<>3
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_price_constraint_reader' AND (rolcanlogin OR rolsuper OR rolbypassrls))
 THEN RAISE EXCEPTION 'Unexpected price lock predecessor'; END IF;
END $$;
-- Least privilege: only schema lookup and three established boolean predicates
-- for the existing non-login constraint reader, not billing table access.
GRANT USAGE ON SCHEMA platform TO upc_price_constraint_reader;
GRANT EXECUTE ON FUNCTION iam.has_permission(text),platform.module_enabled(text),platform.has_paid_entitlement(text) TO upc_price_constraint_reader;
CREATE OR REPLACE FUNCTION catalog.lock_price_statement() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF t IS NOT NULL THEN
  PERFORM catalog.lock_prices(t);
  IF t IS DISTINCT FROM iam.current_tenant_id()
    OR iam.has_permission('catalog.read') IS DISTINCT FROM true
    OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true
    OR platform.module_enabled('catalog') IS DISTINCT FROM true
    OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN
   RAISE EXCEPTION 'Pricing authorization denied after lock' USING ERRCODE='42501';
  END IF;
 END IF;
 RETURN NULL;
END $$;
DO $$ BEGIN
 IF EXISTS((SELECT oid,proowner,proacl,proconfig,prosecdef,provolatile FROM pg_proc WHERE oid='catalog.lock_price_statement()'::regprocedure EXCEPT ALL SELECT * FROM pg_temp.price_lock_before)
 UNION ALL (SELECT * FROM pg_temp.price_lock_before EXCEPT ALL SELECT oid,proowner,proacl,proconfig,prosecdef,provolatile FROM pg_proc WHERE oid='catalog.lock_price_statement()'::regprocedure))
 THEN RAISE EXCEPTION 'Unexpected trigger function identity or ACL change'; END IF;
END $$;
COMMIT;
