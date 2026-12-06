-- Scoped direct-runtime master writes: preserve SELECT policies and all executor roles.
BEGIN;
SET LOCAL search_path=pg_catalog;
CREATE TEMP TABLE direct_master_prior_policies ON COMMIT DROP AS SELECT * FROM pg_policies;
DO $guard$
DECLARE x record; rel regclass; p record; ins integer; upd integer;
BEGIN
 IF NOT has_function_privilege('upc_runtime','platform.has_paid_entitlement(text)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_runtime' AND (rolsuper OR rolbypassrls OR rolcanlogin))
 THEN RAISE EXCEPTION 'Unexpected runtime paid predicate ACL/role'; END IF;
 FOR x IN SELECT * FROM (VALUES
 ('catalog','products','catalog','catalog_insert','catalog_update','catalog.read','catalog.write','name'),
 ('inventory','warehouses','inventory','warehouse_insert','warehouse_update','inventory.read','inventory.warehouse.write','name'),
 ('content','articles','content','canonical_insert','content_update','content.read','content.write','title')
 ) v(sch,tbl,module,insert_policy,update_policy,read_permission,write_permission,mutable_column) LOOP
  rel:=format('%I.%I',x.sch,x.tbl)::regclass;
  IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=rel AND relrowsecurity AND relforcerowsecurity)
   OR NOT has_table_privilege('upc_runtime',rel,'INSERT')
   OR NOT has_column_privilege('upc_runtime',rel,x.mutable_column,'UPDATE')
   OR has_table_privilege('upc_runtime',rel,'DELETE,TRUNCATE')
  THEN RAISE EXCEPTION 'Unexpected table ACL/RLS %',rel; END IF;
  SELECT count(*) FILTER(WHERE cmd='INSERT'),count(*) FILTER(WHERE cmd='UPDATE')
   INTO ins,upd FROM pg_policies
   WHERE schemaname=x.sch AND tablename=x.tbl AND 'upc_runtime'::name=ANY(roles) AND cmd IN ('INSERT','UPDATE','ALL');
  IF ins<>1 OR upd<>1 OR EXISTS(SELECT 1 FROM pg_policies WHERE schemaname=x.sch AND tablename=x.tbl
    AND ('upc_runtime'::name=ANY(roles) OR 'public'::name=ANY(roles)) AND cmd='ALL')
  THEN RAISE EXCEPTION 'Unexpected prior write policy set %',rel; END IF;
  FOR p IN SELECT * FROM pg_policies WHERE schemaname=x.sch AND tablename=x.tbl AND policyname IN (x.insert_policy,x.update_policy) LOOP
   IF p.permissive<>'PERMISSIVE' OR p.roles<>ARRAY['upc_runtime'::name]
     OR p.cmd<>(CASE WHEN p.policyname=x.insert_policy THEN 'INSERT' ELSE 'UPDATE' END)
     OR p.with_check NOT LIKE '%current_tenant_id%'
     OR p.with_check NOT LIKE '%'||quote_literal(x.read_permission)||'%'
     OR p.with_check NOT LIKE '%'||quote_literal(x.write_permission)||'%'
     OR p.with_check NOT LIKE '%module_enabled%' OR p.with_check NOT LIKE '%'||quote_literal(x.module)||'%'
     OR p.with_check LIKE '%has_paid_entitlement%'
     OR (p.cmd='UPDATE' AND p.qual IS DISTINCT FROM p.with_check)
   THEN RAISE EXCEPTION 'Unexpected predecessor %/%',rel,p.policyname; END IF;
  END LOOP;
  IF (SELECT count(*) FROM pg_policies WHERE schemaname=x.sch AND tablename=x.tbl
   AND policyname IN (x.insert_policy,x.update_policy))<>2
  THEN RAISE EXCEPTION 'Expected both predecessor policies %',rel; END IF;
  EXECUTE format('CREATE POLICY direct_master_paid_insert ON %s AS RESTRICTIVE FOR INSERT TO upc_runtime WITH CHECK(platform.has_paid_entitlement(%L))',rel,x.module);
  EXECUTE format('CREATE POLICY direct_master_paid_update ON %s AS RESTRICTIVE FOR UPDATE TO upc_runtime USING(platform.has_paid_entitlement(%L)) WITH CHECK(platform.has_paid_entitlement(%L))',rel,x.module,x.module);
 END LOOP;
 IF (SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_master_paid_insert','direct_master_paid_update'))<>6
 OR EXISTS((SELECT * FROM pg_policies WHERE policyname NOT IN ('direct_master_paid_insert','direct_master_paid_update') EXCEPT ALL SELECT * FROM pg_temp.direct_master_prior_policies)
 UNION ALL (SELECT * FROM pg_temp.direct_master_prior_policies EXCEPT ALL SELECT * FROM pg_policies WHERE policyname NOT IN ('direct_master_paid_insert','direct_master_paid_update')))
 THEN RAISE EXCEPTION 'Unexpected policy delta'; END IF;
END $guard$;
COMMIT;
