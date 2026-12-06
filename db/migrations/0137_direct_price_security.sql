-- 0137: five direct price write policies and existing pricing lock authorization recheck.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $guard$
DECLARE x record; rel regclass; p record;
BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb,jsonb)') IS NULL
 OR NOT has_function_privilege('upc_runtime','platform.has_paid_entitlement(text)','EXECUTE') THEN
  RAISE EXCEPTION 'Unexpected pricing entitlement baseline';
 END IF;
 FOR x IN SELECT * FROM (VALUES
 ('price_lists','INSERT','catalog_insert'),
 ('price_lists','UPDATE','catalog_update'),
 ('price_entries','INSERT','catalog_insert'),
 ('price_entries','UPDATE','catalog_update'),
 ('price_quantity_tiers','INSERT','catalog_detail_insert')
 ) v(tbl,cmd,prior) LOOP
  rel:=format('catalog.%I',x.tbl)::regclass;
  IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=rel AND relrowsecurity AND relforcerowsecurity) THEN
   RAISE EXCEPTION 'Missing forced RLS: %',rel;
  END IF;
  SELECT * INTO STRICT p FROM pg_policies WHERE schemaname='catalog' AND tablename=x.tbl AND policyname=x.prior;
  IF p.permissive<>'PERMISSIVE' OR p.cmd<>x.cmd OR p.roles<>ARRAY['upc_runtime'::name]
   OR p.with_check NOT LIKE '%catalog.price.write%' OR p.with_check NOT LIKE '%module_enabled%'
   OR p.with_check LIKE '%has_paid_entitlement%' THEN
   RAISE EXCEPTION 'Unexpected predecessor %/%',rel,x.prior;
  END IF;
  IF x.cmd='INSERT' THEN
   EXECUTE format('CREATE POLICY direct_price_paid_insert ON %s AS RESTRICTIVE FOR INSERT TO upc_runtime WITH CHECK(platform.has_paid_entitlement(''catalog''))',rel);
  ELSE
   EXECUTE format('CREATE POLICY direct_price_paid_update ON %s AS RESTRICTIVE FOR UPDATE TO upc_runtime USING(platform.has_paid_entitlement(''catalog'')) WITH CHECK(platform.has_paid_entitlement(''catalog''))',rel);
  END IF;
 END LOOP;
END $guard$;
-- Same transaction: preserve trigger identity and revalidate after the existing lock.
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
