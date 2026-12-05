-- PROTOTYPE ONLY: not a numbered migration, not production-approved.
-- Run only inside a disposable UPC fixture transaction; rollback is mandatory.
DO $$ BEGIN
 IF current_database() <> 'upc_greenfield_test'
 OR current_setting('upc.tariff_prototype',true) IS DISTINCT FROM 'fixture-only'
 THEN RAISE EXCEPTION 'Disposable tariff fixture required'; END IF;
END $$;

CREATE ROLE upc_tariff_executor NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_tariff_approver NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_global_tariff_approver NOLOGIN NOSUPERUSER NOBYPASSRLS;
-- Explicit tenant override versions only. No global tariff, product mapping,
-- copied module catalog, financial ledger or automatic entitlement.
CREATE TABLE platform.tenant_tariff_versions (
 tenant_id uuid NOT NULL REFERENCES core.tenants(tenant_id),
 version_id uuid NOT NULL DEFAULT gen_random_uuid(),
 module_id uuid NOT NULL REFERENCES platform.modules(module_id),
 -- Inert until the separate rollback-only commercial subject hypothesis.
 commercial_product_id uuid CONSTRAINT module_only_tariff CHECK(commercial_product_id IS NULL),
 period text NOT NULL CHECK(period IN ('monthly','quarterly','semiannual','yearly','custom')),
 custom_days integer NOT NULL CHECK((period='custom' AND custom_days BETWEEN 1 AND 3660)
 OR (period<>'custom' AND custom_days=0)),
 revision bigint NOT NULL CHECK(revision>0),
 request_id uuid NOT NULL,
 batch_id uuid CHECK(batch_id IS NULL OR batch_id<>'00000000-0000-0000-0000-000000000000'::uuid),
 price_state text NOT NULL CHECK(price_state IN ('known','unknown','quote-required','withdrawn')),
 amount numeric(20,4),
 currency text NOT NULL CHECK(currency ~ '^[A-Z]{3}$'),
 unit text NOT NULL CHECK((currency='IRR' AND unit IN ('rial','toman')) OR (currency<>'IRR' AND unit='major')),
 fixed_discount numeric(20,4),
 percent_discount numeric(7,4),
 valid_during daterange NOT NULL CHECK(NOT isempty(valid_during) AND NOT lower_inf(valid_during)
 AND NOT upper_inf(valid_during) AND isfinite(lower(valid_during)) AND isfinite(upper(valid_during))),
 reason text NOT NULL CHECK(btrim(reason)=reason AND length(reason) BETWEEN 1 AND 500 AND reason !~ '[[:cntrl:]]'),
 recorded_by uuid NOT NULL REFERENCES core.users(user_id),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,version_id),
 UNIQUE(tenant_id,request_id),
 UNIQUE(tenant_id,module_id,period,custom_days,revision),
 CHECK ((price_state='known' AND amount IS NOT NULL AND amount>=0 AND amount<>'NaN'::numeric)
 OR (price_state<>'known' AND amount IS NULL AND fixed_discount IS NULL AND percent_discount IS NULL)),
 CHECK (fixed_discount IS NULL OR (fixed_discount>=0 AND fixed_discount<=amount AND fixed_discount<>'NaN'::numeric)),
 CHECK (percent_discount IS NULL OR (percent_discount BETWEEN 0 AND 100 AND percent_discount<>'NaN'::numeric)),
 CHECK (fixed_discount IS NULL OR percent_discount IS NULL)
);
CREATE INDEX tenant_tariff_batch_members_idx ON platform.tenant_tariff_versions(tenant_id,batch_id,request_id) WHERE batch_id IS NOT NULL;
ALTER TABLE platform.tenant_tariff_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE platform.tenant_tariff_versions FORCE ROW LEVEL SECURITY;
REVOKE ALL ON platform.tenant_tariff_versions FROM PUBLIC;
CREATE POLICY tariff_executor_read ON platform.tenant_tariff_versions
 FOR SELECT TO upc_tariff_executor USING(true);
CREATE POLICY tariff_executor_append ON platform.tenant_tariff_versions
 FOR INSERT TO upc_tariff_executor WITH CHECK(true);
GRANT USAGE ON SCHEMA platform,iam,ops TO upc_tariff_executor;
GRANT USAGE ON SCHEMA platform TO upc_tariff_approver;
GRANT EXECUTE ON FUNCTION iam.current_tenant_id() TO upc_tariff_executor;
GRANT SELECT ON iam.platform_staff_assignments,platform.modules TO upc_tariff_executor;
GRANT SELECT,INSERT ON platform.tenant_tariff_versions TO upc_tariff_executor;
-- Reuse existing audit table. Only this narrow executor may add this event,
-- and the row must reference its own exact newly recorded tenant version.
GRANT INSERT ON ops.audit_events TO upc_tariff_executor;
CREATE POLICY tariff_version_audit ON ops.audit_events FOR INSERT TO upc_tariff_executor WITH CHECK(
 event_type='tariff-version-appended' AND entity_type='platform.tenant_tariff_versions'
 AND EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id=audit_events.tenant_id AND v.version_id=audit_events.entity_id
 AND v.recorded_by=audit_events.actor_user_id)
 AND EXISTS(SELECT 1 FROM iam.platform_staff_assignments s
 WHERE s.login_role=session_user::name AND s.is_superadmin AND s.revoked_at IS NULL
 AND s.user_id=audit_events.actor_user_id)
);

CREATE FUNCTION platform.require_tariff_approver() RETURNS uuid
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE actor uuid;
BEGIN
 SELECT user_id INTO actor FROM iam.platform_staff_assignments
 WHERE login_role=session_user::name AND is_superadmin AND revoked_at IS NULL;
 IF actor IS NULL OR iam.current_tenant_id() IS NOT NULL
 OR NOT pg_has_role(session_user,'upc_tariff_approver','MEMBER') THEN
  RAISE EXCEPTION 'Explicit platform tariff approval authority required' USING ERRCODE='42501';
 END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN
  RAISE EXCEPTION 'Tariff writes require READ COMMITTED' USING ERRCODE='25000'; END IF;
 RETURN actor;
END $$;
ALTER FUNCTION platform.require_tariff_approver() OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.require_tariff_approver() FROM PUBLIC;

CREATE FUNCTION platform.append_tenant_tariff_internal(
 p_tenant uuid,p_module uuid,p_period text,p_days integer,p_expected bigint,p_request uuid,
 p_state text,p_amount numeric,p_currency text,p_unit text,p_fixed numeric,p_percent numeric,
 p_start date,p_end date,p_reason text,p_batch uuid,p_product uuid DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid:=platform.require_tariff_approver(); prior platform.tenant_tariff_versions%ROWTYPE;
 current_revision bigint; v_id uuid;
BEGIN
 -- NULL is reserved for an explicitly authorized global prototype wrapper.
 IF p_tenant IS NULL AND (p_batch IS NOT NULL OR NOT pg_has_role(session_user,'upc_global_tariff_approver','MEMBER')) THEN
  RAISE EXCEPTION 'Explicit global tariff authority required' USING ERRCODE='42501'; END IF;
 IF (p_module IS NULL)=(p_product IS NULL)
 OR (p_product IS NOT NULL AND p_batch IS NOT NULL)
 OR p_module='00000000-0000-0000-0000-000000000000'::uuid
 OR p_product='00000000-0000-0000-0000-000000000000'::uuid
 OR p_request IS NULL OR p_expected IS NULL
 OR p_request='00000000-0000-0000-0000-000000000000'::uuid
 OR p_batch='00000000-0000-0000-0000-000000000000'::uuid
 OR p_expected<0 OR p_expected=9223372036854775807 OR p_period IS NULL OR p_days IS NULL
 OR p_period NOT IN ('monthly','quarterly','semiannual','yearly','custom')
 OR (p_period='custom' AND p_days NOT BETWEEN 1 AND 3660)
 OR (p_period<>'custom' AND p_days<>0)
 OR p_state IS NULL OR p_state NOT IN ('known','unknown','quote-required','withdrawn')
 OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR p_unit IS NULL
 OR (p_currency='IRR' AND p_unit NOT IN ('rial','toman')) OR (p_currency<>'IRR' AND p_unit<>'major')
 OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end) OR p_end<=p_start
 OR p_reason IS NULL OR btrim(p_reason)<>p_reason OR length(p_reason) NOT BETWEEN 1 AND 500 OR p_reason ~ '[[:cntrl:]]'
 OR (p_state='known' AND (p_amount IS NULL OR p_amount='NaN'::numeric OR p_amount<0 OR p_amount>=1e16::numeric OR p_amount<>round(p_amount,4)))
 OR (p_state<>'known' AND (p_amount IS NOT NULL OR p_fixed IS NOT NULL OR p_percent IS NOT NULL))
 OR (p_fixed IS NOT NULL AND (p_fixed='NaN'::numeric OR p_fixed<0 OR p_fixed>p_amount OR p_fixed<>round(p_fixed,4)))
 OR (p_percent IS NOT NULL AND (p_percent='NaN'::numeric OR p_percent NOT BETWEEN 0 AND 100 OR p_percent<>round(p_percent,4)))
 OR (p_fixed IS NOT NULL AND p_percent IS NOT NULL)
 THEN RAISE EXCEPTION 'Invalid tariff proposal' USING ERRCODE='22023'; END IF;
 -- Stable lock order: tenant/request, then exact tariff stream.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-request',p_tenant,p_request)::text,0));
 IF p_product IS NULL THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-stream',p_tenant,p_module,p_period,p_days)::text,0));
 ELSE
  PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('commercial-product-tariff-stream',p_tenant,p_product,p_period,p_days)::text,0));
 END IF;
 IF platform.require_tariff_approver() IS DISTINCT FROM actor THEN
  RAISE EXCEPTION 'Tariff authority changed after lock' USING ERRCODE='42501'; END IF;
 IF p_tenant IS NULL AND NOT pg_has_role(session_user,'upc_global_tariff_approver','MEMBER') THEN
  RAISE EXCEPTION 'Global tariff authority changed after lock' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM platform.tenant_tariff_versions WHERE tenant_id IS NOT DISTINCT FROM p_tenant AND request_id=p_request;
 IF FOUND THEN
  IF ROW(prior.batch_id,prior.module_id,prior.commercial_product_id,prior.period,prior.custom_days,prior.revision,prior.recorded_by,prior.price_state,
    prior.amount,prior.currency,prior.unit,prior.fixed_discount,prior.percent_discount,prior.valid_during,prior.reason)
    IS DISTINCT FROM ROW(p_batch,p_module,p_product,p_period,p_days,p_expected+1,actor,p_state,p_amount,p_currency,p_unit,
    p_fixed,p_percent,daterange(p_start,p_end,'[)'),p_reason)
  THEN RAISE EXCEPTION 'Tariff request conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.version_id;
 END IF;
 IF p_start < (clock_timestamp() AT TIME ZONE 'UTC')::date THEN
  RAISE EXCEPTION 'Ordinary tariff backdating prohibited' USING ERRCODE='22023'; END IF;
 IF p_end <> (CASE p_period
  WHEN 'monthly' THEN (p_start+interval '1 month')::date
  WHEN 'quarterly' THEN (p_start+interval '3 months')::date
  WHEN 'semiannual' THEN (p_start+interval '6 months')::date
  WHEN 'yearly' THEN (p_start+interval '1 year')::date
  ELSE p_start+p_days END)
 THEN RAISE EXCEPTION 'Tariff period mismatch' USING ERRCODE='22023'; END IF;
 SELECT COALESCE(max(revision),0) INTO current_revision FROM platform.tenant_tariff_versions
 WHERE tenant_id IS NOT DISTINCT FROM p_tenant AND module_id IS NOT DISTINCT FROM p_module
 AND commercial_product_id IS NOT DISTINCT FROM p_product AND period=p_period AND custom_days=p_days;
 IF current_revision<>p_expected THEN
  RAISE EXCEPTION 'Stale tariff revision' USING ERRCODE='40001'; END IF;
 -- No cross-period aggregation or implicit grant; highest effective revision
 -- supersedes earlier revisions. A future version cannot take effect early.
 INSERT INTO platform.tenant_tariff_versions(tenant_id,module_id,commercial_product_id,period,custom_days,revision,request_id,batch_id,
 price_state,amount,currency,unit,fixed_discount,percent_discount,valid_during,reason,recorded_by)
 VALUES(p_tenant,p_module,p_product,p_period,p_days,p_expected+1,p_request,p_batch,p_state,p_amount,p_currency,p_unit,
 p_fixed,p_percent,daterange(p_start,p_end,'[)'),p_reason,actor)
 RETURNING version_id INTO v_id;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(p_tenant,actor,'tariff-version-appended','platform.tenant_tariff_versions',v_id);
 RETURN v_id;
END $$;
ALTER FUNCTION platform.append_tenant_tariff_internal(uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text,uuid,uuid)
 OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.append_tenant_tariff_internal(uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text,uuid,uuid) FROM PUBLIC,upc_tariff_approver;

-- Standalone requests cannot replay a group member.
CREATE FUNCTION platform.append_tenant_tariff(
 p_tenant uuid,p_module uuid,p_period text,p_days integer,p_expected bigint,p_request uuid,
 p_state text,p_amount numeric,p_currency text,p_unit text,p_fixed numeric,p_percent numeric,
 p_start date,p_end date,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $single$
BEGIN
 IF p_tenant IS NULL THEN RAISE EXCEPTION 'Tenant scope required' USING ERRCODE='22023'; END IF;
 RETURN platform.append_tenant_tariff_internal(p_tenant,p_module,p_period,p_days,p_expected,p_request,
 p_state,p_amount,p_currency,p_unit,p_fixed,p_percent,p_start,p_end,p_reason,NULL::uuid);
END $single$;
ALTER FUNCTION platform.append_tenant_tariff(uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text)
 OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.append_tenant_tariff(uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.append_tenant_tariff(uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) TO upc_tariff_approver;

-- Admin-only historical selection. Select latest revision that has started,
-- then evaluate expiry/withdrawal; never resurrect an older override.
CREATE FUNCTION platform.read_tenant_tariff(p_tenant uuid,p_module uuid,p_period text,p_days integer,p_as_of date)
RETURNS TABLE(version_id uuid,revision bigint,price_state text,amount numeric,currency text,unit text,
 fixed_discount numeric,percent_discount numeric,valid_during daterange)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 PERFORM platform.require_tariff_approver();
 IF p_tenant IS NULL OR p_module IS NULL OR p_as_of IS NULL OR NOT isfinite(p_as_of) THEN
  RAISE EXCEPTION 'Invalid tariff scope' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT v.version_id,v.revision,
 CASE WHEN NOT (v.valid_during @> p_as_of) THEN 'expired' ELSE v.price_state END,
 CASE WHEN v.valid_during @> p_as_of THEN v.amount END,v.currency,v.unit,
 CASE WHEN v.valid_during @> p_as_of THEN v.fixed_discount END,
 CASE WHEN v.valid_during @> p_as_of THEN v.percent_discount END,v.valid_during
 FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id=p_tenant AND v.module_id=p_module AND v.period=p_period AND v.custom_days=p_days
 AND lower(v.valid_during)<=p_as_of ORDER BY v.revision DESC LIMIT 1;
END $$;
ALTER FUNCTION platform.read_tenant_tariff(uuid,uuid,text,integer,date) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.read_tenant_tariff(uuid,uuid,text,integer,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.read_tenant_tariff(uuid,uuid,text,integer,date) TO upc_tariff_approver;
