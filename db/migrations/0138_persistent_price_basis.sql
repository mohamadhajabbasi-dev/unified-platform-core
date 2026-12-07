\set ON_ERROR_STOP on
-- Unnumbered provisional rule metadata, never a second price master.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regclass('catalog.price_basis_rules') IS NOT NULL
 OR to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb,jsonb)') IS NULL
 OR (SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_price_paid_insert','direct_price_paid_update'))<>5
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_pricing_executor' AND (rolcanlogin OR rolsuper OR rolbypassrls OR pg_has_role('upc_runtime',oid,'MEMBER')))
 THEN RAISE EXCEPTION 'Unexpected price basis predecessor'; END IF;
END $$;
CREATE TABLE catalog.price_basis_rules(
 tenant_id uuid NOT NULL,
 variant_id uuid NOT NULL,
 target_list_id uuid NOT NULL,
 basis_list_id uuid NOT NULL,
 adjustment_kind text NOT NULL CHECK(adjustment_kind IN ('fixed','percent')),
 delta numeric(20,4) NOT NULL CHECK(delta<>'NaN'::numeric),
 rounding_quantum numeric(20,4) NOT NULL CHECK(rounding_quantum>0 AND rounding_quantum<>'NaN'::numeric),
 revision bigint NOT NULL DEFAULT 1 CHECK(revision>0),
 is_active boolean NOT NULL DEFAULT true,
 tier_rules jsonb NOT NULL DEFAULT '{}'::jsonb CHECK(jsonb_typeof(tier_rules)='object'),
 PRIMARY KEY(tenant_id,variant_id,target_list_id,revision),
 FOREIGN KEY(tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,variant_id),
 FOREIGN KEY(tenant_id,target_list_id) REFERENCES catalog.price_lists(tenant_id,price_list_id),
 FOREIGN KEY(tenant_id,basis_list_id) REFERENCES catalog.price_lists(tenant_id,price_list_id),
 CHECK(target_list_id<>basis_list_id)
);
ALTER TABLE catalog.price_basis_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.price_basis_rules FORCE ROW LEVEL SECURITY;
CREATE POLICY price_basis_read ON catalog.price_basis_rules FOR SELECT TO upc_runtime,upc_pricing_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
CREATE POLICY price_basis_insert ON catalog.price_basis_rules FOR INSERT TO upc_pricing_executor
 WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
GRANT SELECT ON catalog.price_basis_rules TO upc_runtime,upc_pricing_executor;
GRANT INSERT ON catalog.price_basis_rules TO upc_pricing_executor;
CREATE TRIGGER price_basis_audit AFTER INSERT ON catalog.price_basis_rules
 FOR EACH ROW EXECUTE FUNCTION ops.record_dossier_change();
-- Initial registration remains exact-replay only. Explicit compare-and-append revisions below preserve history; no override or financial precedence policy is activated.
CREATE FUNCTION catalog.configure_price_basis_rule(p_variant uuid,p_target text,p_basis text,p_kind text,p_delta numeric,p_quantum numeric) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); target catalog.price_lists%ROWTYPE; basis catalog.price_lists%ROWTYPE; old catalog.price_basis_rules%ROWTYPE;
 ceiling constant numeric:=9999999999999999.9999;
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_variant IS NULL OR p_target IS NULL OR p_target NOT IN ('discounted','colleague','wholesale') OR p_basis IS DISTINCT FROM 'original'
 OR p_kind IS NULL OR p_kind NOT IN ('fixed','percent') OR p_delta IS NULL OR abs(p_delta)>ceiling OR p_delta<>round(p_delta,4)
 OR p_quantum IS NULL OR p_quantum<0.0001 OR p_quantum>ceiling OR p_quantum<>round(p_quantum,4)
 THEN RAISE EXCEPTION 'Invalid bounded basis rule' USING ERRCODE='22023'; END IF;
 PERFORM catalog.lock_prices(t);
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied after lock' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variants v JOIN catalog.products p USING(tenant_id,product_id) WHERE v.tenant_id=t AND v.variant_id=p_variant AND v.is_active AND p.is_active) THEN RAISE EXCEPTION 'Variant unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO target FROM catalog.price_lists WHERE tenant_id=t AND list_key=p_target AND is_active;
 IF NOT FOUND THEN RAISE EXCEPTION 'Target list unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO basis FROM catalog.price_lists WHERE tenant_id=t AND list_key=p_basis AND is_active;
 IF NOT FOUND OR basis.currency IS DISTINCT FROM target.currency THEN RAISE EXCEPTION 'Basis list unavailable or currency mismatch' USING ERRCODE='22023'; END IF;
 SELECT * INTO old FROM catalog.price_basis_rules WHERE tenant_id=t AND variant_id=p_variant AND target_list_id=target.price_list_id ORDER BY revision DESC LIMIT 1;
 IF FOUND THEN
  IF old.is_active AND (old.basis_list_id,old.adjustment_kind,old.delta,old.rounding_quantum) IS NOT DISTINCT FROM (basis.price_list_id,p_kind,p_delta,p_quantum) THEN RETURN target.price_list_id; END IF;
  RAISE EXCEPTION 'Conflicting immutable rule; override not supported' USING ERRCODE='23505';
 END IF;
 INSERT INTO catalog.price_basis_rules(tenant_id,variant_id,target_list_id,basis_list_id,adjustment_kind,delta,rounding_quantum) VALUES(t,p_variant,target.price_list_id,basis.price_list_id,p_kind,p_delta,p_quantum);
 RETURN target.price_list_id;
END $fn$;
ALTER FUNCTION catalog.configure_price_basis_rule(uuid,text,text,text,numeric,numeric) OWNER TO upc_pricing_executor;
REVOKE ALL ON FUNCTION catalog.configure_price_basis_rule(uuid,text,text,text,numeric,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.configure_price_basis_rule(uuid,text,text,text,numeric,numeric) TO upc_runtime;
-- Provisional metadata lifecycle only: compare-and-append, no retroactive repricing.
-- Deactivation copies the prior formula exactly; a subsequent revision must
-- explicitly supply its desired state. The same lock serializes rule and price writes.
CREATE FUNCTION catalog.revise_price_basis_rule(p_variant uuid,p_target text,p_expected_revision bigint,p_active boolean,p_kind text,p_delta numeric,p_quantum numeric) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); old catalog.price_basis_rules%ROWTYPE; prior catalog.price_basis_rules%ROWTYPE;
 ceiling constant numeric:=9999999999999999.9999;
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_variant IS NULL OR p_target IS NULL OR p_target NOT IN ('discounted','colleague','wholesale') OR p_expected_revision IS NULL OR p_expected_revision<1 OR p_expected_revision=9223372036854775807 OR p_active IS NULL
 OR p_kind IS NULL OR p_kind NOT IN ('fixed','percent') OR p_delta IS NULL OR abs(p_delta)>ceiling OR p_delta<>round(p_delta,4)
 OR p_quantum IS NULL OR p_quantum<0.0001 OR p_quantum>ceiling OR p_quantum<>round(p_quantum,4)
 THEN RAISE EXCEPTION 'Invalid rule revision request' USING ERRCODE='22023'; END IF;
 PERFORM catalog.lock_prices(t);
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied after lock' USING ERRCODE='42501'; END IF;
 SELECT b.* INTO old FROM catalog.price_basis_rules b JOIN catalog.price_lists l ON l.tenant_id=b.tenant_id AND l.price_list_id=b.target_list_id
 WHERE b.tenant_id=t AND b.variant_id=p_variant AND l.list_key=p_target ORDER BY b.revision DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'Rule unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO prior FROM catalog.price_basis_rules WHERE tenant_id=t AND variant_id=p_variant AND target_list_id=old.target_list_id AND revision=p_expected_revision;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown expected revision' USING ERRCODE='22023'; END IF;
 IF NOT p_active AND (prior.adjustment_kind,prior.delta,prior.rounding_quantum) IS DISTINCT FROM (p_kind,p_delta,p_quantum) THEN RAISE EXCEPTION 'Deactivation must preserve prior formula' USING ERRCODE='22023'; END IF;
 IF old.revision=p_expected_revision+1 AND (old.is_active,old.adjustment_kind,old.delta,old.rounding_quantum) IS NOT DISTINCT FROM (p_active,p_kind,p_delta,p_quantum) THEN RETURN old.revision; END IF;
 IF old.revision<>p_expected_revision THEN RAISE EXCEPTION 'Stale rule revision' USING ERRCODE='22023'; END IF;
 IF (old.is_active,old.adjustment_kind,old.delta,old.rounding_quantum) IS NOT DISTINCT FROM (p_active,p_kind,p_delta,p_quantum) THEN RETURN old.revision; END IF;
 IF p_active AND NOT EXISTS(SELECT 1 FROM catalog.variants v JOIN catalog.products p USING(tenant_id,product_id) JOIN catalog.price_lists target ON target.tenant_id=v.tenant_id AND target.price_list_id=old.target_list_id JOIN catalog.price_lists basis ON basis.tenant_id=v.tenant_id AND basis.price_list_id=old.basis_list_id WHERE v.tenant_id=t AND v.variant_id=p_variant AND v.is_active AND p.is_active AND target.is_active AND basis.is_active AND basis.list_key='original' AND target.currency=basis.currency) THEN RAISE EXCEPTION 'Rule references unavailable' USING ERRCODE='22023'; END IF;
 INSERT INTO catalog.price_basis_rules(tenant_id,variant_id,target_list_id,basis_list_id,adjustment_kind,delta,rounding_quantum,revision,is_active,tier_rules)
 VALUES(t,p_variant,old.target_list_id,old.basis_list_id,p_kind,p_delta,p_quantum,old.revision+1,p_active,old.tier_rules);
 RETURN old.revision+1;
END $fn$;
ALTER FUNCTION catalog.revise_price_basis_rule(uuid,text,bigint,boolean,text,numeric,numeric) OWNER TO upc_pricing_executor;
REVOKE ALL ON FUNCTION catalog.revise_price_basis_rule(uuid,text,bigint,boolean,text,numeric,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.revise_price_basis_rule(uuid,text,bigint,boolean,text,numeric,numeric) TO upc_runtime;
-- Explicit per-quantity-range formula metadata; no automatic/default commercial
-- tier policy. Ranges are taken from the canonical wholesale price tiers.
-- Empty object explicitly removes automatic tier formulas, not tier facts.
CREATE FUNCTION catalog.configure_price_basis_tiers(p_variant uuid,p_expected_revision bigint,p_wholesale_price uuid,p_rules jsonb) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); old catalog.price_basis_rules%ROWTYPE; prior catalog.price_basis_rules%ROWTYPE; q record; item jsonb; delta_value numeric;
 ceiling constant numeric:=9999999999999999.9999;
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_variant IS NULL OR p_wholesale_price IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1 OR p_expected_revision=9223372036854775807 OR jsonb_typeof(p_rules) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid tier configuration' USING ERRCODE='22023'; END IF;
 PERFORM catalog.lock_prices(t);
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied after lock' USING ERRCODE='42501'; END IF;
 SELECT b.* INTO old FROM catalog.price_basis_rules b JOIN catalog.price_lists l ON l.tenant_id=b.tenant_id AND l.price_list_id=b.target_list_id
 WHERE b.tenant_id=t AND b.variant_id=p_variant AND l.list_key='wholesale' ORDER BY b.revision DESC LIMIT 1;
 IF NOT FOUND OR NOT old.is_active THEN RAISE EXCEPTION 'Active wholesale formula required' USING ERRCODE='22023'; END IF;
 SELECT * INTO prior FROM catalog.price_basis_rules WHERE tenant_id=t AND variant_id=p_variant AND target_list_id=old.target_list_id AND revision=p_expected_revision;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown expected revision' USING ERRCODE='22023'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) JOIN catalog.variants v USING(tenant_id,variant_id) JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.product_id=v.product_id WHERE e.tenant_id=t AND e.variant_id=p_variant AND e.price_id=p_wholesale_price AND e.price_list_id=old.target_list_id AND l.is_active AND v.is_active AND p.is_active AND (upper_inf(e.valid_during) OR upper(e.valid_during)>transaction_timestamp())) THEN RAISE EXCEPTION 'Expected wholesale price unavailable' USING ERRCODE='22023'; END IF;
 IF p_rules<>'{}'::jsonb THEN
  IF (SELECT count(*) FROM jsonb_object_keys(p_rules))<>(SELECT count(*) FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=p_wholesale_price) THEN RAISE EXCEPTION 'Explicit tier formulas must cover every range' USING ERRCODE='22023'; END IF;
  FOR q IN SELECT quantity_range FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=p_wholesale_price LOOP
   item:=p_rules->q.quantity_range::text;
   IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR NOT (item ?& ARRAY['kind','delta']) OR (SELECT count(*) FROM jsonb_object_keys(item))<>2 OR jsonb_typeof(item->'kind') IS DISTINCT FROM 'string' OR item->>'kind' NOT IN ('fixed','percent') OR jsonb_typeof(item->'delta') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid explicit tier formula' USING ERRCODE='22023'; END IF;
   delta_value:=(item->>'delta')::numeric;
   IF abs(delta_value)>ceiling OR delta_value<>round(delta_value,4) THEN RAISE EXCEPTION 'Tier formula delta out of range' USING ERRCODE='22023'; END IF;
  END LOOP;
 END IF;
 IF old.revision=p_expected_revision+1 AND old.tier_rules=p_rules AND (old.is_active,old.adjustment_kind,old.delta,old.rounding_quantum) IS NOT DISTINCT FROM (prior.is_active,prior.adjustment_kind,prior.delta,prior.rounding_quantum) THEN RETURN old.revision; END IF;
 IF old.revision<>p_expected_revision THEN RAISE EXCEPTION 'Stale rule revision' USING ERRCODE='22023'; END IF;
 IF old.tier_rules=p_rules THEN RETURN old.revision; END IF;
 INSERT INTO catalog.price_basis_rules(tenant_id,variant_id,target_list_id,basis_list_id,adjustment_kind,delta,rounding_quantum,revision,is_active,tier_rules)
 VALUES(t,p_variant,old.target_list_id,old.basis_list_id,old.adjustment_kind,old.delta,old.rounding_quantum,old.revision+1,old.is_active,p_rules);
 RETURN old.revision+1;
END $fn$;
ALTER FUNCTION catalog.configure_price_basis_tiers(uuid,bigint,uuid,jsonb) OWNER TO upc_pricing_executor;
REVOKE ALL ON FUNCTION catalog.configure_price_basis_tiers(uuid,bigint,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.configure_price_basis_tiers(uuid,bigint,uuid,jsonb) TO upc_runtime;
-- Command receipts are not a price master: only immutable input and successor IDs.
-- There is no generic pricing-command receipt in the existing schema. Keep it
-- private to the established NOLOGIN executor and commit it with the price write.
CREATE TABLE catalog.price_basis_batch_receipts(
 tenant_id uuid NOT NULL REFERENCES core.tenants(tenant_id),
 request_id uuid NOT NULL,
 request_payload jsonb NOT NULL CHECK(jsonb_typeof(request_payload)='object'),
 successor_ids jsonb NOT NULL CHECK(jsonb_typeof(successor_ids)='object'),
 PRIMARY KEY(tenant_id,request_id)
);
ALTER TABLE catalog.price_basis_batch_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.price_basis_batch_receipts FORCE ROW LEVEL SECURITY;
CREATE POLICY price_basis_receipt_read ON catalog.price_basis_batch_receipts FOR SELECT TO upc_pricing_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
CREATE POLICY price_basis_receipt_insert ON catalog.price_basis_batch_receipts FOR INSERT TO upc_pricing_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
REVOKE ALL ON catalog.price_basis_batch_receipts FROM PUBLIC,upc_runtime;
GRANT SELECT,INSERT ON catalog.price_basis_batch_receipts TO upc_pricing_executor;
-- Preserve the existing canonical invoker writer. Only its exact DML columns
-- are available through this guarded definer entrypoint; no new write role.
GRANT EXECUTE ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb,jsonb) TO upc_pricing_executor;
GRANT UPDATE(valid_during),INSERT(tenant_id,price_id,variant_id,price_list_id,amount,minimum_quantity,valid_during) ON catalog.price_entries TO upc_pricing_executor;
GRANT INSERT(tenant_id,price_id,quantity_range,tier_amount) ON catalog.price_quantity_tiers TO upc_pricing_executor;
CREATE POLICY price_basis_executor_period ON catalog.price_entries FOR UPDATE TO upc_pricing_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog')) WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
CREATE POLICY price_basis_executor_entry ON catalog.price_entries FOR INSERT TO upc_pricing_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
CREATE POLICY price_basis_executor_tier ON catalog.price_quantity_tiers FOR INSERT TO upc_pricing_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('catalog.read') AND iam.has_permission('catalog.price.write') AND platform.module_enabled('catalog') AND platform.has_paid_entitlement('catalog'));
-- Load persisted relationships under the SAME tenant pricing lock, then delegate
-- all actual temporal price mutations to the existing canonical 0136 writer.
CREATE FUNCTION catalog.adjust_configured_price_batch(p_request_id uuid,p_expected_original_ids uuid[],p_kind text,p_delta numeric,p_currency text,p_quantum numeric,p_at timestamptz,p_tier_amounts jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); base_id uuid; e record; r record; target_id uuid; expanded uuid[]:=p_expected_original_ids; rules jsonb:='{}'::jsonb; payload jsonb; receipt catalog.price_basis_batch_receipts%ROWTYPE; result jsonb; effective_tiers jsonb:=coalesce(p_tier_amounts,'{}'::jsonb); tier_row record; item jsonb; base_amount numeric; raw_amount numeric; remainder numeric; tier_value numeric; group_ids uuid[]; chunk_ids uuid[]:=ARRAY[]::uuid[]; chunks jsonb:='[]'::jsonb; chunk jsonb; chunk_rules jsonb; chunk_tiers jsonb;
 ceiling constant numeric:=9999999999999999.9999;
BEGIN
 IF t IS NULL OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_request_id IS NULL OR p_at IS NULL OR NOT isfinite(p_at) OR p_expected_original_ids IS NULL OR array_ndims(p_expected_original_ids) IS DISTINCT FROM 1 OR array_lower(p_expected_original_ids,1) IS DISTINCT FROM 1 OR cardinality(p_expected_original_ids) NOT BETWEEN 1 AND 1000
 OR cardinality(p_expected_original_ids)<>(SELECT count(DISTINCT id) FROM unnest(p_expected_original_ids) u(id))
 THEN RAISE EXCEPTION 'Invalid expected original IDs' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-pricing',t)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price rule access denied after lock' USING ERRCODE='42501'; END IF;
 -- Canonicalize UUID-set order and absolute timestamp; JSONB comparison
 -- makes exact retries independent of list order, session time zone and rule edits.
 payload:=jsonb_build_object('original_ids',(SELECT jsonb_agg(id ORDER BY id) FROM unnest(p_expected_original_ids) u(id)),
  'kind',p_kind,'delta',p_delta,'currency',p_currency,'quantum',p_quantum,'effective_epoch',extract(epoch FROM p_at),'tiers',p_tier_amounts);
 SELECT * INTO receipt FROM catalog.price_basis_batch_receipts WHERE tenant_id=t AND request_id=p_request_id;
 IF FOUND THEN
  IF receipt.request_payload IS DISTINCT FROM payload THEN RAISE EXCEPTION 'Conflicting price batch request ID' USING ERRCODE='22023'; END IF;
  RETURN receipt.successor_ids;
 END IF;
 IF p_at<transaction_timestamp() THEN RAISE EXCEPTION 'New configured price request cannot be backdated' USING ERRCODE='22023'; END IF;
 IF p_tier_amounts IS NOT NULL AND (jsonb_typeof(p_tier_amounts)<>'object' OR p_tier_amounts='{}'::jsonb) THEN RAISE EXCEPTION 'Invalid explicit tier amounts' USING ERRCODE='22023'; END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('fixed','percent') OR p_delta IS NULL OR p_delta=0 OR abs(p_delta)>ceiling OR p_delta<>round(p_delta,4) OR p_quantum IS NULL OR p_quantum<0.0001 OR p_quantum>ceiling OR p_quantum<>round(p_quantum,4) THEN RAISE EXCEPTION 'Invalid price adjustment request' USING ERRCODE='22023'; END IF;
 FOREACH base_id IN ARRAY p_expected_original_ids LOOP
  group_ids:=ARRAY[base_id];
  SELECT pe.*,l.currency INTO e FROM catalog.price_entries pe JOIN catalog.price_lists l USING(tenant_id,price_list_id)
   WHERE pe.tenant_id=t AND pe.price_id=base_id AND l.list_key='original' AND l.is_active;
  IF NOT FOUND OR e.currency IS DISTINCT FROM p_currency OR NOT (e.valid_during @> p_at) OR lower(e.valid_during)>=p_at THEN RAISE EXCEPTION 'Expected original unavailable or stale' USING ERRCODE='22023'; END IF;
  FOR r IN SELECT b.*,l.is_active AS target_active,l.currency,l.list_key FROM catalog.price_basis_rules b JOIN catalog.price_lists l ON l.tenant_id=b.tenant_id AND l.price_list_id=b.target_list_id
   WHERE b.tenant_id=t AND b.variant_id=e.variant_id AND b.is_active
     AND NOT EXISTS(SELECT 1 FROM catalog.price_basis_rules newer WHERE newer.tenant_id=b.tenant_id AND newer.variant_id=b.variant_id AND newer.target_list_id=b.target_list_id AND newer.revision>b.revision)
   ORDER BY b.target_list_id LOOP
   IF r.basis_list_id IS DISTINCT FROM e.price_list_id OR r.rounding_quantum IS DISTINCT FROM p_quantum OR NOT r.target_active OR r.currency IS DISTINCT FROM p_currency OR r.list_key NOT IN ('discounted','colleague','wholesale')
   THEN RAISE EXCEPTION 'Persisted rule inconsistent with request' USING ERRCODE='22023'; END IF;
   SELECT pe.price_id INTO target_id FROM catalog.price_entries pe WHERE pe.tenant_id=t AND pe.variant_id=e.variant_id AND pe.price_list_id=r.target_list_id AND pe.valid_during @> p_at AND lower(pe.valid_during)<p_at;
   IF NOT FOUND THEN RAISE EXCEPTION 'Target period must cover effective instant' USING ERRCODE='22023'; END IF;
   IF target_id=ANY(expanded) OR cardinality(expanded)>=1000 THEN RAISE EXCEPTION 'Duplicate or oversized expanded batch' USING ERRCODE='22023'; END IF;
   IF r.tier_rules<>'{}'::jsonb THEN
    IF r.list_key<>'wholesale' OR (SELECT count(*) FROM jsonb_object_keys(r.tier_rules))<>(SELECT count(*) FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=target_id) THEN RAISE EXCEPTION 'Configured tier ranges changed' USING ERRCODE='22023'; END IF;
    -- Match 0136 rounding of the newly adjusted original; never round
    -- an already rounded wholesale amount or silently derive a tier policy.
    raw_amount:=CASE p_kind WHEN 'percent' THEN e.amount*(1+p_delta*0.01) ELSE e.amount+p_delta END;
    IF raw_amount<0 OR raw_amount>ceiling THEN RAISE EXCEPTION 'Original basis out of range' USING ERRCODE='22023'; END IF;
    remainder:=mod(raw_amount,p_quantum);
    base_amount:=raw_amount-remainder+CASE WHEN remainder*2>=p_quantum THEN p_quantum ELSE 0 END;
    IF base_amount>ceiling THEN RAISE EXCEPTION 'Original basis overflow' USING ERRCODE='22023'; END IF;
    FOR tier_row IN SELECT tier_id,quantity_range FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=target_id ORDER BY tier_id LOOP
     item:=r.tier_rules->tier_row.quantity_range::text;
     IF item IS NULL THEN RAISE EXCEPTION 'Configured tier ranges changed' USING ERRCODE='22023'; END IF;
     IF effective_tiers ? tier_row.tier_id::text THEN RAISE EXCEPTION 'Manual amount conflicts with configured tier formula' USING ERRCODE='22023'; END IF;
     raw_amount:=CASE item->>'kind' WHEN 'percent' THEN base_amount*(1+(item->>'delta')::numeric*0.01) ELSE base_amount+(item->>'delta')::numeric END;
     IF raw_amount<0 OR raw_amount>ceiling THEN RAISE EXCEPTION 'Configured tier amount out of range' USING ERRCODE='22023'; END IF;
     remainder:=mod(raw_amount,p_quantum);
     tier_value:=raw_amount-remainder+CASE WHEN remainder*2>=p_quantum THEN p_quantum ELSE 0 END;
     effective_tiers:=effective_tiers||jsonb_build_object(tier_row.tier_id::text,tier_value);
    END LOOP;
   END IF;
   expanded:=array_append(expanded,target_id);
   group_ids:=array_append(group_ids,target_id);
   rules:=rules||jsonb_build_object(target_id::text,jsonb_build_object('basis_price_id',base_id,'kind',r.adjustment_kind,'delta',r.delta));
  END LOOP;
  -- Do not split one variant's original/dependent group across calls to
  -- the canonical 0136 writer. All calls share the lock and transaction.
  IF cardinality(chunk_ids)+cardinality(group_ids)>100 THEN
   chunks:=chunks||jsonb_build_array(to_jsonb(chunk_ids));
   chunk_ids:=ARRAY[]::uuid[];
  END IF;
  chunk_ids:=chunk_ids||group_ids;
 END LOOP;
 IF cardinality(chunk_ids)>0 THEN chunks:=chunks||jsonb_build_array(to_jsonb(chunk_ids)); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(effective_tiers) k(key)
    WHERE NOT EXISTS(SELECT 1 FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=ANY(expanded) AND q.tier_id::text=k.key)) THEN
  RAISE EXCEPTION 'Unknown tier target' USING ERRCODE='22023';
 END IF;
 result:='{}'::jsonb;
 FOR chunk IN SELECT value FROM jsonb_array_elements(chunks) LOOP
  SELECT array_agg(value::uuid) INTO chunk_ids FROM jsonb_array_elements_text(chunk);
  SELECT jsonb_object_agg(k.key,k.value) INTO chunk_rules FROM jsonb_each(rules) k
   WHERE k.key IN (SELECT id::text FROM unnest(chunk_ids) u(id));
  SELECT jsonb_object_agg(k.key,k.value) INTO chunk_tiers FROM jsonb_each(effective_tiers) k
   WHERE EXISTS(SELECT 1 FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=ANY(chunk_ids) AND q.tier_id::text=k.key);
  result:=result||catalog.adjust_price_batch(chunk_ids,p_kind,p_delta,p_currency,p_quantum,p_at,chunk_rules,chunk_tiers);
 END LOOP;
 INSERT INTO catalog.price_basis_batch_receipts(tenant_id,request_id,request_payload,successor_ids) VALUES(t,p_request_id,payload,result);
 RETURN result;
END $fn$;
ALTER FUNCTION catalog.adjust_configured_price_batch(uuid,uuid[],text,numeric,text,numeric,timestamptz,jsonb) OWNER TO upc_pricing_executor;
REVOKE ALL ON FUNCTION catalog.adjust_configured_price_batch(uuid,uuid[],text,numeric,text,numeric,timestamptz,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.adjust_configured_price_batch(uuid,uuid[],text,numeric,text,numeric,timestamptz,jsonb) TO upc_runtime;
-- All tenant writer paths must use the configured batch for active rule
-- references. The only exemption is the established isolated NOLOGIN executor,
-- whose actual price DML is confined to the guarded canonical batch entrypoint.
-- Existing four-price guards, lock trigger, RLS and ACL remain active.
CREATE FUNCTION catalog.guard_configured_price_writer() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); row_data jsonb; variant uuid; list_id uuid; price uuid; blocked boolean;
BEGIN
 -- Trusted maintenance without a tenant principal is outside tenant writer paths.
 IF t IS NOT NULL THEN
  IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
  PERFORM catalog.lock_prices(t);
  IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('catalog.price.write') IS DISTINCT FROM true OR platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Price writer access denied after lock' USING ERRCODE='42501'; END IF;
  IF TG_TABLE_NAME='price_lists' AND TG_OP='UPDATE' THEN
   IF (OLD.tenant_id,OLD.price_list_id,OLD.list_key,OLD.currency,OLD.is_active) IS NOT DISTINCT FROM (NEW.tenant_id,NEW.price_list_id,NEW.list_key,NEW.currency,NEW.is_active) THEN RETURN NEW; END IF;
  END IF;
  FOREACH row_data IN ARRAY ARRAY[CASE WHEN TG_OP<>'INSERT' THEN to_jsonb(OLD) END,CASE WHEN TG_OP<>'DELETE' THEN to_jsonb(NEW) END] LOOP
   IF row_data IS NULL THEN CONTINUE; END IF;
   IF (row_data->>'tenant_id')::uuid IS DISTINCT FROM t THEN RAISE EXCEPTION 'Price writer tenant mismatch' USING ERRCODE='42501'; END IF;
   variant:=NULL; list_id:=NULL;
   IF TG_TABLE_NAME='price_entries' THEN
    variant:=(row_data->>'variant_id')::uuid; list_id:=(row_data->>'price_list_id')::uuid;
   ELSIF TG_TABLE_NAME='price_quantity_tiers' THEN
    price:=(row_data->>'price_id')::uuid;
    SELECT e.variant_id,e.price_list_id INTO variant,list_id FROM catalog.price_entries e WHERE e.tenant_id=t AND e.price_id=price;
    IF NOT FOUND THEN RAISE EXCEPTION 'Price tier parent unavailable' USING ERRCODE='42501'; END IF;
   ELSIF TG_TABLE_NAME='price_lists' THEN
    list_id:=(row_data->>'price_list_id')::uuid;
   ELSE RAISE EXCEPTION 'Unexpected configured price trigger relation';
   END IF;
   SELECT EXISTS(SELECT 1 FROM catalog.price_basis_rules b
    WHERE b.tenant_id=t AND (variant IS NULL OR b.variant_id=variant)
      AND list_id IN (b.basis_list_id,b.target_list_id) AND b.is_active
      AND NOT EXISTS(SELECT 1 FROM catalog.price_basis_rules n WHERE n.tenant_id=b.tenant_id AND n.variant_id=b.variant_id AND n.target_list_id=b.target_list_id AND n.revision>b.revision))
    INTO blocked;
   IF blocked THEN RAISE EXCEPTION 'Active price formula requires configured batch writer' USING ERRCODE='42501'; END IF;
  END LOOP;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $fn$;
ALTER FUNCTION catalog.guard_configured_price_writer() OWNER TO upc_pricing_executor;
REVOKE ALL ON FUNCTION catalog.guard_configured_price_writer() FROM PUBLIC,upc_runtime;
CREATE TRIGGER a_price_basis_entry_writer_guard BEFORE INSERT OR UPDATE OR DELETE ON catalog.price_entries
 FOR EACH ROW WHEN (current_user<>'upc_pricing_executor'::name) EXECUTE FUNCTION catalog.guard_configured_price_writer();
CREATE TRIGGER a_price_basis_tier_writer_guard BEFORE INSERT OR UPDATE OR DELETE ON catalog.price_quantity_tiers
 FOR EACH ROW WHEN (current_user<>'upc_pricing_executor'::name) EXECUTE FUNCTION catalog.guard_configured_price_writer();
CREATE TRIGGER a_price_basis_list_writer_guard BEFORE UPDATE OR DELETE ON catalog.price_lists
 FOR EACH ROW WHEN (current_user<>'upc_pricing_executor'::name) EXECUTE FUNCTION catalog.guard_configured_price_writer();
COMMIT;
