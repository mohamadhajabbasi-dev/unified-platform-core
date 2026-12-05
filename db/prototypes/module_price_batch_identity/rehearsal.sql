\set ON_ERROR_STOP on
-- REVIEW-126 / CONVERGENCE-001: adapt the independently tested tariff group
-- identity to the existing quote authority. Disposable transaction only.
-- No final commercial policy, new price table or permanent migration.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regprocedure('iam.current_member_permissions()') IS NULL
 OR (SELECT count(*) FROM platform.tenant_module_price_quotes)<>13
 OR to_regclass('platform.tenant_tariff_versions') IS NOT NULL
 OR EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes WHERE service_dates && daterange('2099-01-01','2099-03-01','[)'))
 THEN RAISE EXCEPTION 'Disposable convergence baseline required'; END IF;
END $guard$;
-- Baseline: line-level retry accepts a subset of a previously recorded group.
SAVEPOINT baseline_group;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $baseline$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000001'; d date:='2099-01-01'; e date:='2099-02-01'; x jsonb; y jsonb; r uuid; original uuid;
BEGIN
 x:=jsonb_build_object('moduleKey','commerce','requestKey','convergence-a','expectedRevision',0,'amount',400,'currency','IRR');
 y:=x||jsonb_build_object('moduleKey','catalog','requestKey','convergence-b','amount',500);
 SELECT z.quote_id INTO STRICT original FROM platform.record_module_price_quote_batch(t,d,e,jsonb_build_array(x,y)) z WHERE z.request_key='convergence-a';
 SELECT z.quote_id INTO STRICT r FROM platform.record_module_price_quote_batch(t,d,e,jsonb_build_array(x)) z;
 IF r IS DISTINCT FROM original THEN RAISE EXCEPTION 'Unexpected baseline subset behavior'; END IF;
END $baseline$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT baseline_group;
\echo OBSERVED quote baseline accepts a subset replay; no durable group identity
-- The following DDL is strictly inside the rolled-back rehearsal. Existing
-- historical migration files and original tests are not changed.
ALTER TABLE platform.tenant_module_price_quotes ADD COLUMN batch_id uuid
 CHECK(batch_id IS NULL OR batch_id<>'00000000-0000-0000-0000-000000000000'::uuid);
CREATE INDEX quote_batch_members_prototype_idx ON platform.tenant_module_price_quotes(tenant_id,batch_id,request_key) WHERE batch_id IS NOT NULL;
CREATE FUNCTION platform.record_module_price_quote_internal(p_tenant uuid,p_key text,p_module text,p_start date,p_end date,p_amount numeric,p_currency text,p_expected_revision bigint,p_batch uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid:=platform.require_billing_admin(); mid uuid; prior platform.tenant_module_price_quotes%ROWTYPE; qid uuid; latest_revision bigint;
BEGIN
 IF p_tenant IS NULL OR p_key IS NULL OR btrim(p_key)<>p_key OR length(p_key) NOT BETWEEN 1 AND 200
 OR p_module IS NULL OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end) OR p_end<=p_start
 OR p_amount IS NULL OR p_amount<=0 OR p_amount='NaN'::numeric OR p_amount>=1e16::numeric OR p_amount<>round(p_amount,4)
 OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$'
 OR p_expected_revision IS NULL OR p_expected_revision<0 OR p_expected_revision=9223372036854775807
 THEN RAISE EXCEPTION 'Invalid module price quote' USING ERRCODE='22023'; END IF;
 SELECT module_id INTO mid FROM platform.modules WHERE module_key=p_module;
 IF NOT FOUND THEN RAISE EXCEPTION 'Module unavailable' USING ERRCODE='23503'; END IF;
 -- Serialize exact request and all revisions of the same tenant/module/term.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-module-quote-request',p_tenant,p_key)::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-module-quote-term',p_tenant,mid,p_start,p_end)::text,0));
 IF platform.require_billing_admin() IS DISTINCT FROM actor THEN
  RAISE EXCEPTION 'Module quote authority changed after lock' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM platform.tenant_module_price_quotes WHERE tenant_id=p_tenant AND request_key=p_key;
 IF FOUND THEN
  IF prior.module_id<>mid OR prior.service_dates<>daterange(p_start,p_end,'[)') OR prior.amount<>p_amount OR prior.currency<>p_currency
  OR prior.revision<>p_expected_revision+1 OR prior.quoted_by<>actor OR prior.batch_id IS DISTINCT FROM p_batch
  THEN RAISE EXCEPTION 'Module quote idempotency conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.quote_id;
 END IF;
 SELECT COALESCE(max(revision),0) INTO latest_revision FROM platform.tenant_module_price_quotes
 WHERE tenant_id=p_tenant AND module_id=mid AND service_dates=daterange(p_start,p_end,'[)');
 IF latest_revision<>p_expected_revision THEN
  RAISE EXCEPTION 'Stale module price revision' USING ERRCODE='40001'; END IF;
 INSERT INTO platform.tenant_module_price_quotes(tenant_id,module_id,request_key,service_dates,revision,amount,currency,quoted_by,batch_id)
 VALUES(p_tenant,mid,p_key,daterange(p_start,p_end,'[)'),p_expected_revision+1,p_amount,p_currency,actor,p_batch) RETURNING quote_id INTO qid;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(p_tenant,actor,'module-price-version-appended','platform.tenant_module_price_quotes',qid);
 RETURN qid;
END $$;

ALTER FUNCTION platform.record_module_price_quote_internal(uuid,text,text,date,date,numeric,text,bigint,uuid) OWNER TO upc_billing_executor;
REVOKE ALL ON FUNCTION platform.record_module_price_quote_internal(uuid,text,text,date,date,numeric,text,bigint,uuid) FROM PUBLIC;
-- Original single-line entry point delegates to the sole append implementation.
CREATE OR REPLACE FUNCTION platform.record_module_price_quote(p_tenant uuid,p_key text,p_module text,p_start date,p_end date,p_amount numeric,p_currency text,p_expected_revision bigint)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $single$
 SELECT platform.record_module_price_quote_internal(p_tenant,p_key,p_module,p_start,p_end,p_amount,p_currency,p_expected_revision,NULL::uuid)
$single$;
-- In this disposable candidate only, replace the original batch signature.
DROP FUNCTION platform.record_module_price_quote_batch(uuid,date,date,jsonb);
CREATE FUNCTION platform.record_module_price_quote_batch(p_tenant uuid,p_start date,p_end date,p_batch uuid,p_lines jsonb)
RETURNS TABLE(request_key text,quote_id uuid,receipt_batch_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE actor uuid:=platform.require_billing_admin(); n integer; group_count integer; matched_count integer; item jsonb; lk bigint; line record;
BEGIN
 IF p_tenant IS NULL OR p_batch IS NULL OR p_batch='00000000-0000-0000-0000-000000000000'::uuid OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start)
 OR NOT isfinite(p_end) OR p_end<=p_start OR p_lines IS NULL OR jsonb_typeof(p_lines)<>'array'
 THEN RAISE EXCEPTION 'Invalid module price batch' USING ERRCODE='22023'; END IF;
 n:=jsonb_array_length(p_lines);
 IF n<1 OR n>40 THEN RAISE EXCEPTION 'Invalid module price batch size' USING ERRCODE='22023'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(item)<>'object' THEN RAISE EXCEPTION 'Invalid module price batch line' USING ERRCODE='22023'; END IF;
  IF NOT(item ?& ARRAY['moduleKey','requestKey','expectedRevision','amount','currency'])
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(item) x(k)
      WHERE x.k NOT IN ('moduleKey','requestKey','expectedRevision','amount','currency'))
   OR EXISTS(SELECT 1 FROM jsonb_each(item) x(k,v)
      WHERE CASE WHEN x.k IN ('amount','expectedRevision') THEN jsonb_typeof(x.v)<>'number'
      ELSE jsonb_typeof(x.v)<>'string' END)
  THEN RAISE EXCEPTION 'Invalid module price batch line shape' USING ERRCODE='22023'; END IF;
  IF btrim(item->>'requestKey')<>item->>'requestKey' OR length(item->>'requestKey') NOT BETWEEN 1 AND 200
   OR (item->>'expectedRevision') !~ '^(0|[1-9][0-9]*)$'
   OR (item->>'expectedRevision')::numeric>=9223372036854775807
  THEN RAISE EXCEPTION 'Invalid module price batch identity/revision' USING ERRCODE='22023'; END IF;
  IF NOT EXISTS(SELECT 1 FROM platform.modules m WHERE m.module_key=item->>'moduleKey')
  THEN RAISE EXCEPTION 'Module unavailable' USING ERRCODE='23503'; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) j(x)
   GROUP BY x->>'requestKey' HAVING count(*)>1)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) j(x) JOIN platform.modules m ON m.module_key=x->>'moduleKey'
   GROUP BY m.module_id HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Duplicate module price batch scope or request' USING ERRCODE='22023'; END IF;
 -- Same lock keys as the single writer; request set first, then stream set,
 -- ordered by actual signed lock ID. Single-writer reacquisition is intentional.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('platform-module-quote-batch',p_tenant,p_batch)::text,0));
 FOR lk IN SELECT DISTINCT hashtextextended(jsonb_build_array('platform-module-quote-request',p_tenant,x->>'requestKey')::text,0)
 FROM jsonb_array_elements(p_lines) j(x) ORDER BY 1 LOOP
  PERFORM pg_advisory_xact_lock(lk);
 END LOOP;
 FOR lk IN SELECT DISTINCT hashtextextended(jsonb_build_array('platform-module-quote-term',p_tenant,m.module_id,p_start,p_end)::text,0)
 FROM jsonb_array_elements(p_lines) j(x) JOIN platform.modules m ON m.module_key=x->>'moduleKey' ORDER BY 1 LOOP
  PERFORM pg_advisory_xact_lock(lk);
 END LOOP;
 IF platform.require_billing_admin() IS DISTINCT FROM actor
 THEN RAISE EXCEPTION 'Module quote batch authority changed after lock' USING ERRCODE='42501'; END IF;
 SELECT count(*) INTO group_count FROM platform.tenant_module_price_quotes q
 WHERE q.tenant_id=p_tenant AND q.batch_id=p_batch;
 SELECT count(*),count(*) FILTER(WHERE q.batch_id=p_batch) INTO n,matched_count
 FROM platform.tenant_module_price_quotes q
 WHERE q.tenant_id=p_tenant AND q.request_key IN (SELECT x->>'requestKey' FROM jsonb_array_elements(p_lines) j(x));
 IF (group_count=0 AND n<>0) OR (group_count<>0 AND
 (group_count<>jsonb_array_length(p_lines) OR n<>group_count OR matched_count<>group_count))
 THEN RAISE EXCEPTION 'Module quote batch identity or membership conflict' USING ERRCODE='23505'; END IF;
 FOR line IN SELECT x FROM jsonb_array_elements(p_lines) j(x)
 JOIN platform.modules m ON m.module_key=x->>'moduleKey' ORDER BY m.module_id LOOP
  request_key:=line.x->>'requestKey';
  quote_id:=platform.record_module_price_quote_internal(p_tenant,request_key,line.x->>'moduleKey',
   p_start,p_end,(line.x->>'amount')::numeric,line.x->>'currency',(line.x->>'expectedRevision')::bigint,p_batch);
  receipt_batch_id:=p_batch;
  RETURN NEXT;
 END LOOP;
END $batch$;

ALTER FUNCTION platform.record_module_price_quote_batch(uuid,date,date,uuid,jsonb) OWNER TO upc_billing_executor;
REVOKE ALL ON FUNCTION platform.record_module_price_quote_batch(uuid,date,date,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.record_module_price_quote_batch(uuid,date,date,uuid,jsonb) TO upc_platform_approver;
CREATE TEMP TABLE convergence_prior AS SELECT to_jsonb(q) row FROM platform.tenant_module_price_quotes q;
CREATE TEMP TABLE convergence_audit_prior AS SELECT to_jsonb(a) row FROM ops.audit_events a;
DO $acl$
BEGIN
 IF has_function_privilege('upc_platform_approver','platform.record_module_price_quote_internal(uuid,text,text,date,date,numeric,text,bigint,uuid)','EXECUTE')
 OR has_function_privilege('upc_runtime','platform.record_module_price_quote_internal(uuid,text,text,date,date,numeric,text,bigint,uuid)','EXECUTE')
 OR has_function_privilege('upc_runtime','platform.record_module_price_quote_batch(uuid,date,date,uuid,jsonb)','EXECUTE')
 OR has_table_privilege('upc_platform_approver','platform.tenant_module_price_quotes','INSERT,UPDATE,DELETE')
 OR NOT (SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid='platform.tenant_module_price_quotes'::regclass)
 THEN RAISE EXCEPTION 'FAIL prototype authority'; END IF;
END $acl$;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $group$
DECLARE a uuid:='b0000000-0000-0000-0000-000000000001'; b uuid:='b0000000-0000-0000-0000-000000000002';
 g1 uuid:='c8950000-0000-4000-8000-000000000001'; g2 uuid:='c8950000-0000-4000-8000-000000000002';
 g3 uuid:='c8950000-0000-4000-8000-000000000003'; d date:='2099-01-01'; e date:='2099-02-01';
 x jsonb; y jsonb; z jsonb; w jsonb; original jsonb; replay jsonb; single_id uuid; k integer;
BEGIN
 x:=jsonb_build_object('moduleKey','commerce','requestKey','convergence-a','expectedRevision',0,'amount',400,'currency','IRR');
 y:=x||jsonb_build_object('moduleKey','catalog','requestKey','convergence-b','amount',500);
 z:=x||jsonb_build_object('moduleKey','inventory','requestKey','convergence-c','amount',600);
 w:=x||jsonb_build_object('moduleKey','sales','requestKey','convergence-d','amount',700);
 SELECT jsonb_agg(to_jsonb(q) ORDER BY q.request_key) INTO original FROM platform.record_module_price_quote_batch(a,d,e,g1,jsonb_build_array(x,y)) q;
 SELECT jsonb_agg(to_jsonb(q) ORDER BY q.request_key) INTO replay FROM platform.record_module_price_quote_batch(a,d,e,g1,jsonb_build_array(y,x)) q;
 IF jsonb_array_length(original) IS DISTINCT FROM 2 OR replay IS DISTINCT FROM original
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(original) j(v) WHERE (v->>'receipt_batch_id')::uuid IS DISTINCT FROM g1)
 THEN RAISE EXCEPTION 'FAIL group identity and exact reordered replay'; END IF;
 PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g2,jsonb_build_array(z,w));
 -- Subset, superset, changed group, regroup, changed payload, mixed group.
 FOR k IN 1..6 LOOP
  BEGIN
   CASE k
    WHEN 1 THEN PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g1,jsonb_build_array(x));
    WHEN 2 THEN PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g1,jsonb_build_array(x,y,z));
    WHEN 3 THEN PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g3,jsonb_build_array(x,y));
    WHEN 4 THEN PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g3,jsonb_build_array(x,z));
    WHEN 5 THEN PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g1,jsonb_build_array(x,y||jsonb_build_object('amount',501)));
    WHEN 6 THEN PERFORM * FROM platform.record_module_price_quote_batch(a,d,e,g2,jsonb_build_array(x,w));
   END CASE;
   RAISE EXCEPTION 'FAIL group conflict case % accepted',k;
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
 END LOOP;
 BEGIN
  PERFORM platform.record_module_price_quote(a,'convergence-a','commerce',d,e,400,'IRR',0);
  RAISE EXCEPTION 'FAIL single replay of grouped line accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 single_id:=platform.record_module_price_quote(a,'convergence-single','commerce',e,e+20,800,'IRR',0);
 IF platform.record_module_price_quote(a,'convergence-single','commerce',e,e+20,800,'IRR',0) IS DISTINCT FROM single_id
 THEN RAISE EXCEPTION 'FAIL ordinary single replay'; END IF;
 BEGIN
  PERFORM * FROM platform.record_module_price_quote_batch(a,e,e+20,g3,jsonb_build_array(x||jsonb_build_object('requestKey','convergence-single','amount',800)));
  RAISE EXCEPTION 'FAIL single regroup accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 PERFORM * FROM platform.record_module_price_quote_batch(b,d,e,g1,jsonb_build_array(x,y));
 IF (SELECT count(*) FROM platform.list_module_price_quotes(a,d,e))<>4
 OR (SELECT count(*) FROM platform.list_module_price_quotes(b,d,e))<>2
 THEN RAISE EXCEPTION 'FAIL independent tenant group'; END IF;
END $group$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_staff;
DO $deny$ BEGIN
 BEGIN
  PERFORM * FROM platform.record_module_price_quote_batch('b0000000-0000-0000-0000-000000000001','2099-01-01','2099-02-01','c8950000-0000-4000-8000-000000000001','[]');
  RAISE EXCEPTION 'FAIL unauthorized staff';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM platform.tenant_module_price_quotes)<>(SELECT count(*)+7 FROM convergence_prior)
 OR (SELECT count(*) FROM ops.audit_events)<>(SELECT count(*)+7 FROM convergence_audit_prior)
 OR EXISTS(SELECT row FROM convergence_prior EXCEPT SELECT to_jsonb(q) FROM platform.tenant_module_price_quotes q)
 OR EXISTS(SELECT row FROM convergence_audit_prior EXCEPT SELECT to_jsonb(a) FROM ops.audit_events a)
 OR (SELECT count(*) FROM platform.tenant_module_price_quotes WHERE batch_id IS NOT NULL)<>6
 OR EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes q WHERE q.request_key LIKE 'convergence-%'
 AND (SELECT count(*) FROM ops.audit_events a WHERE a.tenant_id=q.tenant_id AND a.entity_id=q.quote_id AND a.actor_user_id=q.quoted_by
 AND a.event_type='module-price-version-appended' AND a.entity_type='platform.tenant_module_price_quotes')<>1)
 THEN RAISE EXCEPTION 'FAIL exact historical rows or audit cardinality'; END IF;
END $verify$;
\echo PASS one quote authority with durable tenant batch identity, exact reordered replay, six group conflicts, single/group separation and exact shared audit
ROLLBACK;
\echo PASS convergence hypothesis rolled back; no numbered migration or new table
