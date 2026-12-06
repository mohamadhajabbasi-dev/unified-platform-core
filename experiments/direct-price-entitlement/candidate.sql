-- Unnumbered disposable candidate; not an applied migration or a final pricing policy.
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
COMMIT;
