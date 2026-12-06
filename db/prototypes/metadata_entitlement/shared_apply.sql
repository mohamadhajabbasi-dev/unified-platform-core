\set ON_ERROR_STOP on
-- METADATA-ENTITLEMENT-003: shared-executor creation only, not adopted migration.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR session_user<>'postgres'
 OR to_regclass('platform.tenant_module_price_quotes') IS NOT NULL
 OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')<>6
 OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid')<>5
 THEN RAISE EXCEPTION 'Independent eleven-writer baseline required'; END IF;
END $$;
CREATE TEMP TABLE shared_targets(proc regprocedure PRIMARY KEY,executor name,relation regclass,module_key text,old_body text,new_body text) ON COMMIT DROP;
INSERT INTO shared_targets VALUES
('catalog.initialize_standard_prices(text)'::regprocedure,'upc_pricing_executor','catalog.price_lists'::regclass,'catalog',$old$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.price.write') OR NOT platform.module_enabled('catalog')
 THEN RAISE EXCEPTION 'Pricing administrator required' USING ERRCODE='42501'; END IF;
 IF p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' THEN RAISE EXCEPTION 'Invalid currency' USING ERRCODE='22023'; END IF;
 PERFORM catalog.lock_prices(t);
 IF EXISTS(SELECT 1 FROM catalog.price_lists WHERE tenant_id=t AND list_key IN ('original','discounted','colleague','wholesale') AND currency<>p_currency)
 THEN RAISE EXCEPTION 'Standard currency mismatch' USING ERRCODE='23514'; END IF;
 INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name)
 SELECT t,k,p_currency,k FROM unnest(ARRAY['original','discounted','colleague','wholesale']) k
 ON CONFLICT(tenant_id,list_key) DO NOTHING;
END $old$,$new$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.price.write') OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog')
 THEN RAISE EXCEPTION 'Pricing administrator required' USING ERRCODE='42501'; END IF;
 IF p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' THEN RAISE EXCEPTION 'Invalid currency' USING ERRCODE='22023'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 PERFORM catalog.lock_prices(t);
 IF t IS DISTINCT FROM iam.current_tenant_id() OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.price.write') OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog')
 THEN RAISE EXCEPTION 'Pricing administrator required' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.price_lists WHERE tenant_id=t AND list_key IN ('original','discounted','colleague','wholesale') AND currency<>p_currency)
 THEN RAISE EXCEPTION 'Standard currency mismatch' USING ERRCODE='23514'; END IF;
 INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name)
 SELECT t,k,p_currency,k FROM unnest(ARRAY['original','discounted','colleague','wholesale']) k
 ON CONFLICT(tenant_id,list_key) DO NOTHING;
END $new$),
('crm.register_service_queue(text,text)'::regprocedure,'upc_queue_executor','crm.service_queues'::regclass,'crm',$old$
DECLARE t uuid:=iam.current_tenant_id(); prior crm.service_queues%ROWTYPE; q uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('crm.engagement.read') OR NOT iam.has_permission('crm.engagement.write') OR NOT iam.has_permission('crm.queues.write') OR NOT platform.module_enabled('crm') THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 120 OR p_name !~ '[^[:space:]]'
 THEN RAISE EXCEPTION 'Invalid queue metadata' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('crm-service-queue',t,p_key)::text,0));
 IF t IS NULL OR NOT iam.has_permission('crm.engagement.read') OR NOT iam.has_permission('crm.engagement.write') OR NOT iam.has_permission('crm.queues.write') OR NOT platform.module_enabled('crm') THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM crm.service_queues WHERE tenant_id=t AND queue_key=p_key;
 IF FOUND THEN
  IF prior.display_name IS DISTINCT FROM p_name THEN RAISE EXCEPTION 'Queue key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.queue_id;
 END IF;
 INSERT INTO crm.service_queues(tenant_id,queue_key,display_name) VALUES(t,p_key,p_name) RETURNING queue_id INTO q;
 RETURN q;
END $old$,$new$
DECLARE t uuid:=iam.current_tenant_id(); prior crm.service_queues%ROWTYPE; q uuid;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('crm.engagement.read') OR NOT iam.has_permission('crm.engagement.write') OR NOT iam.has_permission('crm.queues.write') OR NOT platform.module_enabled('crm') OR NOT platform.has_paid_entitlement('crm') THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_.-]{0,79}$' OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 120 OR p_name !~ '[^[:space:]]'
 THEN RAISE EXCEPTION 'Invalid queue metadata' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('crm-service-queue',t,p_key)::text,0));
 IF t IS NULL OR NOT iam.has_permission('crm.engagement.read') OR NOT iam.has_permission('crm.engagement.write') OR NOT iam.has_permission('crm.queues.write') OR NOT platform.module_enabled('crm') OR NOT platform.has_paid_entitlement('crm') THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM crm.service_queues WHERE tenant_id=t AND queue_key=p_key;
 IF FOUND THEN
  IF prior.display_name IS DISTINCT FROM p_name THEN RAISE EXCEPTION 'Queue key conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.queue_id;
 END IF;
 INSERT INTO crm.service_queues(tenant_id,queue_key,display_name) VALUES(t,p_key,p_name) RETURNING queue_id INTO q;
 RETURN q;
END $new$);
CREATE TEMP TABLE shared_proc_prior ON COMMIT DROP AS SELECT oid,to_jsonb(p) AS facts FROM pg_proc p WHERE oid IN (SELECT proc FROM shared_targets) OR proowner IN (SELECT oid FROM pg_roles WHERE rolname IN ('upc_pricing_executor','upc_queue_executor')) OR oid='platform.has_paid_entitlement(text)'::regprocedure;
CREATE TEMP TABLE shared_policy_prior ON COMMIT DROP AS SELECT * FROM pg_policies;
CREATE TEMP TABLE shared_acl_prior ON COMMIT DROP AS SELECT e.* FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure;
DO $guard$
DECLARE f record; src text;
BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('upc_pricing_executor','upc_queue_executor') AND (rolcanlogin OR rolbypassrls OR rolsuper OR pg_has_role('upc_runtime',oid,'MEMBER')))
 OR EXISTS(SELECT 1 FROM pg_policies WHERE policyname='candidate_shared_metadata_insert_paid')
 THEN RAISE EXCEPTION 'Unexpected shared executor or policy'; END IF;
 FOR f IN SELECT * FROM shared_targets LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE oid=f.proc AND prosrc=f.old_body AND prosecdef AND provolatile='v' AND pg_get_userbyid(proowner)=f.executor AND proconfig=ARRAY['search_path=pg_catalog']::text[])
   OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=f.relation AND relrowsecurity AND relforcerowsecurity)
   OR NOT has_function_privilege('upc_runtime',f.proc,'EXECUTE')
   OR has_function_privilege(f.executor,'platform.has_paid_entitlement(text)','EXECUTE')
  THEN RAISE EXCEPTION 'Unexpected predecessor %',f.proc; END IF;
 END LOOP;
 FOR f IN SELECT * FROM shared_targets LOOP
  EXECUTE format('GRANT EXECUTE ON FUNCTION platform.has_paid_entitlement(text) TO %I',f.executor);
  src:=pg_get_functiondef(f.proc);
  IF strpos(src,f.old_body)=0 THEN RAISE EXCEPTION 'Missing predecessor body'; END IF;
  EXECUTE replace(src,f.old_body,f.new_body);
  -- INSERT only: shared readers, ticket assignment and pricing resolution retain existing policies.
  EXECUTE format('CREATE POLICY candidate_shared_metadata_insert_paid ON %s AS RESTRICTIVE FOR INSERT TO %I WITH CHECK(platform.has_paid_entitlement(%L))',f.relation,f.executor,f.module_key);
  IF (SELECT prosrc FROM pg_proc WHERE oid=f.proc) IS DISTINCT FROM f.new_body THEN RAISE EXCEPTION 'Unexpected body delta'; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM shared_proc_prior x JOIN pg_proc p USING(oid) WHERE x.oid<>'platform.has_paid_entitlement(text)'::regprocedure AND
  CASE WHEN x.oid IN (SELECT proc FROM shared_targets) THEN (x.facts-'prosrc') IS DISTINCT FROM (to_jsonb(p)-'prosrc') ELSE x.facts IS DISTINCT FROM to_jsonb(p) END)
 OR EXISTS(SELECT 1 FROM shared_proc_prior x JOIN pg_proc p USING(oid) WHERE x.oid='platform.has_paid_entitlement(text)'::regprocedure AND (x.facts-'proacl') IS DISTINCT FROM (to_jsonb(p)-'proacl'))
 OR EXISTS((SELECT * FROM pg_policies WHERE policyname<>'candidate_shared_metadata_insert_paid' EXCEPT ALL SELECT * FROM shared_policy_prior) UNION ALL (SELECT * FROM shared_policy_prior EXCEPT ALL SELECT * FROM pg_policies WHERE policyname<>'candidate_shared_metadata_insert_paid'))
 OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_shared_metadata_insert_paid' AND permissive='RESTRICTIVE' AND cmd='INSERT')<>2
 OR EXISTS((SELECT e.* FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure EXCEPT ALL SELECT * FROM shared_acl_prior) EXCEPT ALL SELECT p.proowner,r.oid,'EXECUTE'::text,false FROM pg_proc p CROSS JOIN pg_roles r WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure AND r.rolname IN ('upc_pricing_executor','upc_queue_executor'))
 OR EXISTS(SELECT * FROM shared_acl_prior EXCEPT ALL SELECT e.* FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e WHERE p.oid='platform.has_paid_entitlement(text)'::regprocedure)
 OR EXISTS(SELECT 1 FROM shared_targets WHERE NOT has_function_privilege(executor,'platform.has_paid_entitlement(text)','EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected shared function/ACL/RLS delta'; END IF;
END $guard$;
COMMIT;
\echo PASS shared creation-only candidate; two exact writers, two INSERT-only policies, other shared functions unchanged
