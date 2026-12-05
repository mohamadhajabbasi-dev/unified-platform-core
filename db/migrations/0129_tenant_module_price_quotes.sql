-- 0129: synthetic explicit-term tenant module price quotes, not billed amounts.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE TABLE platform.tenant_module_price_quotes (
 tenant_id uuid NOT NULL REFERENCES core.tenants(tenant_id),
 quote_id uuid NOT NULL DEFAULT gen_random_uuid(),
 revision bigint NOT NULL CHECK(revision>0),
 module_id uuid NOT NULL REFERENCES platform.modules(module_id),
 request_key text NOT NULL CHECK(btrim(request_key)=request_key AND length(request_key) BETWEEN 1 AND 200),
 service_dates daterange NOT NULL CHECK(NOT isempty(service_dates) AND NOT lower_inf(service_dates) AND NOT upper_inf(service_dates)
 AND isfinite(lower(service_dates)) AND isfinite(upper(service_dates))),
 amount numeric(20,4) NOT NULL CHECK(amount>0 AND amount<>'NaN'::numeric),
 currency text NOT NULL CHECK(currency ~ '^[A-Z]{3}$'),
 quoted_by uuid NOT NULL REFERENCES core.users(user_id),
 quoted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,quote_id), UNIQUE(tenant_id,request_key),
 UNIQUE(tenant_id,module_id,service_dates,revision)
);
-- The stream uniqueness index also supports latest revision lookup.
COMMENT ON TABLE platform.tenant_module_price_quotes IS 'Append-only synthetic proposed price per existing tenant/module/exact service term; no automatic billing, entitlement, renewal, proration or retroactive fee change.';
ALTER TABLE platform.tenant_module_price_quotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE platform.tenant_module_price_quotes FORCE ROW LEVEL SECURITY;
REVOKE ALL ON platform.tenant_module_price_quotes FROM PUBLIC;
CREATE POLICY quote_executor_read ON platform.tenant_module_price_quotes FOR SELECT TO upc_billing_executor USING(true);
CREATE POLICY quote_executor_insert ON platform.tenant_module_price_quotes FOR INSERT TO upc_billing_executor WITH CHECK(true);
GRANT SELECT,INSERT ON platform.tenant_module_price_quotes TO upc_billing_executor;
-- Shared audit: no new ledger or approver role. This is the only intentional
-- additive change to the existing audit table's privileges and policies.
GRANT USAGE ON SCHEMA ops TO upc_billing_executor;
GRANT INSERT ON ops.audit_events TO upc_billing_executor;
CREATE POLICY module_quote_audit_insert ON ops.audit_events FOR INSERT TO upc_billing_executor
 WITH CHECK(event_type='module-price-version-appended' AND entity_type='platform.tenant_module_price_quotes'
 AND EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes q
 WHERE q.tenant_id=audit_events.tenant_id AND q.quote_id=audit_events.entity_id
 AND q.quoted_by=audit_events.actor_user_id)
 AND EXISTS(SELECT 1 FROM iam.platform_staff_assignments a
 WHERE a.login_role=session_user::name AND a.is_superadmin AND a.revoked_at IS NULL
 AND a.user_id=audit_events.actor_user_id)
 AND iam.current_tenant_id() IS NULL);
CREATE FUNCTION platform.record_module_price_quote(p_tenant uuid,p_key text,p_module text,p_start date,p_end date,p_amount numeric,p_currency text,p_expected_revision bigint)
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
  OR prior.revision<>p_expected_revision+1 OR prior.quoted_by<>actor
  THEN RAISE EXCEPTION 'Module quote idempotency conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.quote_id;
 END IF;
 SELECT COALESCE(max(revision),0) INTO latest_revision FROM platform.tenant_module_price_quotes
 WHERE tenant_id=p_tenant AND module_id=mid AND service_dates=daterange(p_start,p_end,'[)');
 IF latest_revision<>p_expected_revision THEN
  RAISE EXCEPTION 'Stale module price revision' USING ERRCODE='40001'; END IF;
 INSERT INTO platform.tenant_module_price_quotes(tenant_id,module_id,request_key,service_dates,revision,amount,currency,quoted_by)
 VALUES(p_tenant,mid,p_key,daterange(p_start,p_end,'[)'),p_expected_revision+1,p_amount,p_currency,actor) RETURNING quote_id INTO qid;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(p_tenant,actor,'module-price-version-appended','platform.tenant_module_price_quotes',qid);
 RETURN qid;
END $$;
CREATE FUNCTION platform.list_module_price_quotes(p_tenant uuid,p_start date,p_end date)
RETURNS TABLE(module_key text,quote_id uuid,amount numeric,currency text,quoted_at timestamptz,revision bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 PERFORM platform.require_billing_admin();
 IF p_tenant IS NULL OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end) OR p_end<=p_start
 THEN RAISE EXCEPTION 'Invalid quote scope' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT DISTINCT ON (m.module_key) m.module_key,q.quote_id,q.amount,q.currency,q.quoted_at,q.revision
 FROM platform.tenant_module_price_quotes q JOIN platform.modules m USING(module_id)
 WHERE q.tenant_id=p_tenant AND q.service_dates=daterange(p_start,p_end,'[)')
 ORDER BY m.module_key,q.revision DESC;
END $$;
ALTER FUNCTION platform.record_module_price_quote(uuid,text,text,date,date,numeric,text,bigint) OWNER TO upc_billing_executor;
ALTER FUNCTION platform.list_module_price_quotes(uuid,date,date) OWNER TO upc_billing_executor;
REVOKE ALL ON FUNCTION platform.record_module_price_quote(uuid,text,text,date,date,numeric,text,bigint),platform.list_module_price_quotes(uuid,date,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.record_module_price_quote(uuid,text,text,date,date,numeric,text,bigint),platform.list_module_price_quotes(uuid,date,date) TO upc_platform_approver;

-- One batch for one tenant and exact service term; all writes delegate to the
-- same canonical single-line writer. Line-level replay, not a batch ledger.
CREATE FUNCTION platform.record_module_price_quote_batch(p_tenant uuid,p_start date,p_end date,p_lines jsonb)
RETURNS TABLE(request_key text,quote_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE actor uuid:=platform.require_billing_admin(); n integer; item jsonb; lk bigint; line record;
BEGIN
 IF p_tenant IS NULL OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start)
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
 SELECT count(*) INTO n FROM platform.tenant_module_price_quotes q
 WHERE q.tenant_id=p_tenant AND q.request_key IN (SELECT x->>'requestKey' FROM jsonb_array_elements(p_lines) j(x));
 IF n<>0 AND n<>jsonb_array_length(p_lines)
 THEN RAISE EXCEPTION 'Partial module price batch replay' USING ERRCODE='23505'; END IF;
 FOR line IN SELECT x FROM jsonb_array_elements(p_lines) j(x)
 JOIN platform.modules m ON m.module_key=x->>'moduleKey' ORDER BY m.module_id LOOP
  request_key:=line.x->>'requestKey';
  quote_id:=platform.record_module_price_quote(p_tenant,request_key,line.x->>'moduleKey',
   p_start,p_end,(line.x->>'amount')::numeric,line.x->>'currency',(line.x->>'expectedRevision')::bigint);
  RETURN NEXT;
 END LOOP;
END $batch$;
ALTER FUNCTION platform.record_module_price_quote_batch(uuid,date,date,jsonb) OWNER TO upc_billing_executor;
REVOKE ALL ON FUNCTION platform.record_module_price_quote_batch(uuid,date,date,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.record_module_price_quote_batch(uuid,date,date,jsonb) TO upc_platform_approver;

-- Bounded revision history, using the existing immutable stream. No tenant
-- runtime exposure and no independent price storage.
CREATE FUNCTION platform.list_module_price_quote_history(p_tenant uuid,p_module text,p_start date,p_end date,p_before_revision bigint,p_limit integer)
RETURNS TABLE(quote_id uuid,revision bigint,amount numeric,currency text,quoted_by uuid,quoted_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $history$
BEGIN
 PERFORM platform.require_billing_admin();
 IF p_tenant IS NULL OR p_module IS NULL OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start)
 OR NOT isfinite(p_end) OR p_end<=p_start OR (p_before_revision IS NOT NULL AND p_before_revision<1)
 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Invalid module price history scope' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT q.quote_id,q.revision,q.amount,q.currency,q.quoted_by,q.quoted_at
 FROM platform.tenant_module_price_quotes q JOIN platform.modules m USING(module_id)
 WHERE q.tenant_id=p_tenant AND m.module_key=p_module AND q.service_dates=daterange(p_start,p_end,'[)')
 AND (p_before_revision IS NULL OR q.revision<p_before_revision)
 ORDER BY q.revision DESC LIMIT p_limit;
END $history$;
ALTER FUNCTION platform.list_module_price_quote_history(uuid,text,date,date,bigint,integer) OWNER TO upc_billing_executor;
REVOKE ALL ON FUNCTION platform.list_module_price_quote_history(uuid,text,date,date,bigint,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.list_module_price_quote_history(uuid,text,date,date,bigint,integer) TO upc_platform_approver;
COMMIT;
