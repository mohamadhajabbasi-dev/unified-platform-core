\set ON_ERROR_STOP on
-- REVIEW-125: read-only catalog evidence on the disposable committed 0131 baseline.
-- Text matches are direct lexical hints, NOT effective authorization or transitive proofs.
BEGIN READ ONLY;
DO $guard$
BEGIN
 IF current_database() <> 'upc_greenfield_test'
 OR to_regprocedure('iam.current_member_permissions()') IS NULL
 OR to_regrole('upc_runtime') IS NULL
 THEN RAISE EXCEPTION 'access surface requires disposable 0131 baseline'; END IF;
 IF (SELECT count(*) FROM pg_policies WHERE (schemaname,tablename) IN
 (('catalog','products'),('inventory','warehouses'),('content','articles'),('sales','orders'))) < 4
 THEN RAISE EXCEPTION 'missing expected baseline policies'; END IF;
END $guard$;
\echo ACCESS_SURFACE_BEGIN
SELECT 'RELATION|' || jsonb_build_object(
 'schema',n.nspname,'name',c.relname,'kind',c.relkind,'owner',pg_get_userbyid(c.relowner),
 'rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity,
 'runtime_select',has_any_column_privilege('upc_runtime',c.oid,'SELECT'),
 'runtime_insert',has_any_column_privilege('upc_runtime',c.oid,'INSERT'),
 'runtime_update',has_any_column_privilege('upc_runtime',c.oid,'UPDATE'),
 'runtime_delete',has_table_privilege('upc_runtime',c.oid,'DELETE'))::text
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
AND c.relkind IN ('r','p','v','m','f')
ORDER BY n.nspname,c.relname;

SELECT 'POLICY|' || jsonb_build_object(
 'schema',schemaname,'table',tablename,'policy',policyname,'mode',permissive,
 'roles',roles,'command',cmd,'using',qual,'check',with_check,
 'paid_direct',concat_ws(' ',qual,with_check) ~* 'has_paid_entitlement',
 'approval_direct',concat_ws(' ',qual,with_check) ~* 'module_enabled',
 'permission_direct',concat_ws(' ',qual,with_check) ~* 'has_permission',
 'eligible_direct',concat_ws(' ',qual,with_check) ~* '(commerce_eligible|app_eligible)')::text
FROM pg_policies
WHERE schemaname !~ '^pg_' AND schemaname <> 'information_schema'
ORDER BY schemaname,tablename,policyname;

SELECT 'VIEW|' || jsonb_build_object('schema',n.nspname,'name',c.relname,
 'options',c.reloptions,'definition',pg_get_viewdef(c.oid,true))::text
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
AND c.relkind IN ('v','m')
ORDER BY n.nspname,c.relname;

SELECT 'ROUTINE|' || jsonb_build_object(
 'schema',n.nspname,'name',p.proname,'arguments',pg_get_function_identity_arguments(p.oid),
 'owner',pg_get_userbyid(p.proowner),'security_definer',p.prosecdef,
 'runtime_execute',has_function_privilege('upc_runtime',p.oid,'EXECUTE'),
 'config',p.proconfig,'acl',p.proacl::text,
 'paid_direct',p.prosrc ~* 'has_paid_entitlement',
 'approval_direct',p.prosrc ~* 'module_enabled',
 'permission_direct',p.prosrc ~* 'has_permission',
 'eligible_direct',p.prosrc ~* '(commerce_eligible|app_eligible)')::text
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
AND p.prokind IN ('f','p')
ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);

SELECT 'PERMISSION|' || permission_key FROM iam.permissions ORDER BY permission_key;
\echo ACCESS_SURFACE_END
ROLLBACK;
\echo PASS read-only access surface inventory collected; lexical flags are not runtime authorization proof
