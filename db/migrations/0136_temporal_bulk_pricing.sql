\set ON_ERROR_STOP on
-- 0136: bounded synthetic temporal price adjustment with explicit per-batch rules and wholesale tiers.
-- One canonical writer, no new price relation or persistent commercial policy.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR to_regprocedure('catalog.retire_attribute_option(text,text)') IS NULL OR to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamp with time zone)') IS NOT NULL OR to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamp with time zone,jsonb)') IS NOT NULL OR to_regprocedure('catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamp with time zone,jsonb,jsonb)') IS NOT NULL THEN
  RAISE EXCEPTION 'Unexpected temporal price adjustment baseline';
 END IF;
END $$;
CREATE FUNCTION catalog.adjust_price_batch(p_expected_ids uuid[],p_change_kind text,p_delta numeric,p_currency text,p_rounding_quantum numeric,p_effective_at timestamptz,p_rules jsonb,p_tier_amounts jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE
 t uuid:=iam.current_tenant_id(); old_id uuid; e record; successor record; x record;
 plan jsonb:='[]'::jsonb; result jsonb:='{}'::jsonb; next_id uuid;
 raw_amount numeric; remainder numeric; desired numeric; rule jsonb; basis record; basis_raw numeric; basis_amount numeric; rule_delta numeric; rule_kind text; basis_id uuid; old_tier record; tier_value numeric; tier_count integer; replay_count integer:=0; n integer;
 ceiling constant numeric:=9999999999999999.9999;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('catalog.price.write')
 OR NOT platform.module_enabled('catalog') OR NOT platform.has_paid_entitlement('catalog') THEN
  RAISE EXCEPTION 'Pricing administrator required' USING ERRCODE='42501';
 END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_expected_ids IS NULL OR array_ndims(p_expected_ids) IS DISTINCT FROM 1 OR array_lower(p_expected_ids,1) IS DISTINCT FROM 1
 OR cardinality(p_expected_ids) NOT BETWEEN 1 AND 100
 OR cardinality(p_expected_ids)<>(SELECT count(DISTINCT id) FROM unnest(p_expected_ids) u(id))
 OR p_change_kind IS NULL OR p_change_kind NOT IN ('percent','fixed')
 OR p_delta IS NULL OR p_delta=0 OR abs(p_delta)>ceiling OR p_delta<>round(p_delta,4)
 OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$'
 OR p_rounding_quantum IS NULL OR p_rounding_quantum<0.0001 OR p_rounding_quantum>ceiling
 OR p_rounding_quantum<>round(p_rounding_quantum,4)
 OR p_effective_at IS NULL OR NOT isfinite(p_effective_at) THEN
  RAISE EXCEPTION 'Invalid price adjustment request' USING ERRCODE='22023';
 END IF;
 -- Exact existing pricing lock namespace, shared with checkout, temporal writers and constraints.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-pricing',t)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR NOT iam.has_permission('catalog.read')
 OR NOT iam.has_permission('catalog.price.write') OR NOT platform.module_enabled('catalog')
 OR NOT platform.has_paid_entitlement('catalog') THEN
  RAISE EXCEPTION 'Pricing administrator required after lock' USING ERRCODE='42501';
 END IF;
 IF p_rules IS NOT NULL THEN
  IF jsonb_typeof(p_rules)<>'object' OR p_rules='{}'::jsonb THEN
   RAISE EXCEPTION 'Invalid dependent rule map' USING ERRCODE='22023';
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_rules) k(key) WHERE NOT EXISTS(SELECT 1 FROM unnest(p_expected_ids) u(id) WHERE id::text=k.key)) THEN
   RAISE EXCEPTION 'Unknown dependent target' USING ERRCODE='22023';
  END IF;
 END IF;
 IF p_tier_amounts IS NOT NULL THEN
  IF jsonb_typeof(p_tier_amounts)<>'object' OR p_tier_amounts='{}'::jsonb THEN
   RAISE EXCEPTION 'Invalid explicit tier amounts' USING ERRCODE='22023';
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_tier_amounts) k(key)
     WHERE NOT EXISTS(SELECT 1 FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=ANY(p_expected_ids) AND q.tier_id::text=k.key)) THEN
   RAISE EXCEPTION 'Unknown tier target' USING ERRCODE='22023';
  END IF;
 END IF;
 FOR old_id IN SELECT id FROM unnest(p_expected_ids) u(id) ORDER BY id LOOP
  SELECT pe.*,pl.list_key,pl.currency INTO e
  FROM catalog.price_entries pe JOIN catalog.price_lists pl USING(tenant_id,price_list_id)
  JOIN catalog.variants v USING(tenant_id,variant_id)
  JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.product_id=v.product_id
  WHERE pe.tenant_id=t AND pe.price_id=old_id AND pl.is_active AND v.is_active AND p.is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expected price unavailable' USING ERRCODE='22023'; END IF;
  IF e.currency<>p_currency OR e.list_key NOT IN ('original','discounted','colleague','wholesale') THEN
   RAISE EXCEPTION 'Unsupported currency or price kind' USING ERRCODE='22023';
  END IF;
  rule:=p_rules->old_id::text;
  IF rule IS NULL THEN
   raw_amount:=CASE p_change_kind WHEN 'percent' THEN e.amount*(1+p_delta*0.01) ELSE e.amount+p_delta END;
  ELSE
   IF jsonb_typeof(rule)<>'object' THEN RAISE EXCEPTION 'Invalid dependent rule' USING ERRCODE='22023'; END IF;
   IF (SELECT count(*) FROM jsonb_object_keys(rule))<>3 OR NOT (rule ?& ARRAY['basis_price_id','kind','delta'])
    OR jsonb_typeof(rule->'basis_price_id') IS DISTINCT FROM 'string' OR jsonb_typeof(rule->'kind') IS DISTINCT FROM 'string'
    OR jsonb_typeof(rule->'delta') IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'Invalid dependent rule fields' USING ERRCODE='22023';
   END IF;
   IF (rule->>'basis_price_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RAISE EXCEPTION 'Invalid original price ID' USING ERRCODE='22023';
   END IF;
   basis_id:=(rule->>'basis_price_id')::uuid;
   rule_kind:=rule->>'kind'; rule_delta:=(rule->>'delta')::numeric;
   IF e.list_key NOT IN ('discounted','colleague','wholesale') OR basis_id=old_id OR NOT (basis_id=ANY(p_expected_ids))
    OR p_rules ? basis_id::text OR rule_kind NOT IN ('percent','fixed') OR abs(rule_delta)>ceiling OR rule_delta<>round(rule_delta,4) THEN
    RAISE EXCEPTION 'Invalid dependent price relationship' USING ERRCODE='22023';
   END IF;
   SELECT pe.amount,pe.valid_during,pe.variant_id,pl.currency INTO basis
   FROM catalog.price_entries pe JOIN catalog.price_lists pl USING(tenant_id,price_list_id)
   WHERE pe.tenant_id=t AND pe.price_id=basis_id AND pl.list_key='original' AND pl.is_active;
   IF NOT FOUND OR basis.variant_id IS DISTINCT FROM e.variant_id OR basis.currency IS DISTINCT FROM p_currency
    OR lower(basis.valid_during)>=p_effective_at OR lower(e.valid_during)>=p_effective_at
    OR NOT ((basis.valid_during @> p_effective_at AND e.valid_during @> p_effective_at)
       OR (upper(basis.valid_during)=p_effective_at AND upper(e.valid_during)=p_effective_at)) THEN
    RAISE EXCEPTION 'Original basis unavailable for target' USING ERRCODE='22023';
   END IF;
   -- Same direct adjustment and explicit rounding as the original row in this batch.
   basis_raw:=CASE p_change_kind WHEN 'percent' THEN basis.amount*(1+p_delta*0.01) ELSE basis.amount+p_delta END;
   IF basis_raw<0 OR basis_raw>ceiling THEN RAISE EXCEPTION 'Original basis out of range' USING ERRCODE='22023'; END IF;
   remainder:=mod(basis_raw,p_rounding_quantum);
   basis_amount:=basis_raw-remainder+CASE WHEN remainder*2>=p_rounding_quantum THEN p_rounding_quantum ELSE 0 END;
   IF basis_amount>ceiling THEN RAISE EXCEPTION 'Original basis overflow' USING ERRCODE='22023'; END IF;
   raw_amount:=CASE rule_kind WHEN 'percent' THEN basis_amount*(1+rule_delta*0.01) ELSE basis_amount+rule_delta END;
  END IF;
  IF raw_amount<0 OR raw_amount>ceiling THEN RAISE EXCEPTION 'Adjusted amount outside supported range' USING ERRCODE='22023'; END IF;
  remainder:=mod(raw_amount,p_rounding_quantum);
  desired:=raw_amount-remainder+CASE WHEN remainder*2>=p_rounding_quantum THEN p_rounding_quantum ELSE 0 END;
  IF desired>ceiling OR desired=e.amount THEN RAISE EXCEPTION 'Overflow or unchanged amount' USING ERRCODE='22023'; END IF;
  SELECT count(*) INTO tier_count FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=old_id;
  IF tier_count>0 AND (e.list_key<>'wholesale' OR p_tier_amounts IS NULL) THEN
   RAISE EXCEPTION 'Explicit replacement amounts required for every wholesale tier' USING ERRCODE='22023';
  END IF;
  FOR old_tier IN SELECT q.* FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=old_id ORDER BY q.tier_id LOOP
   IF jsonb_typeof(p_tier_amounts->old_tier.tier_id::text) IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'Missing or invalid tier amount' USING ERRCODE='22023';
   END IF;
   tier_value:=(p_tier_amounts->>old_tier.tier_id::text)::numeric;
   IF tier_value<0 OR tier_value>desired OR tier_value<>round(tier_value,4) OR mod(tier_value,p_rounding_quantum)<>0 THEN
    RAISE EXCEPTION 'Tier amount outside new wholesale price or explicit quantum' USING ERRCODE='22023';
   END IF;
  END LOOP;
  IF lower(e.valid_during)>=p_effective_at THEN RAISE EXCEPTION 'Stale or invalid effective boundary' USING ERRCODE='22023'; END IF;
  IF upper(e.valid_during)=p_effective_at THEN
   SELECT pe.price_id,pe.amount,pe.minimum_quantity INTO successor FROM catalog.price_entries pe
   WHERE pe.tenant_id=t AND pe.variant_id=e.variant_id AND pe.price_list_id=e.price_list_id AND lower(pe.valid_during)=p_effective_at;
   IF NOT FOUND OR successor.amount IS DISTINCT FROM desired OR successor.minimum_quantity IS DISTINCT FROM e.minimum_quantity
    OR (SELECT count(*) FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=successor.price_id)<>tier_count
    OR EXISTS(SELECT 1 FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=old_id
      AND NOT EXISTS(SELECT 1 FROM catalog.price_quantity_tiers n WHERE n.tenant_id=t AND n.price_id=successor.price_id
       AND n.quantity_range=q.quantity_range AND n.tier_amount=(p_tier_amounts->>q.tier_id::text)::numeric)) THEN
    RAISE EXCEPTION 'Conflicting historical successor' USING ERRCODE='22023';
   END IF;
   next_id:=successor.price_id;
   replay_count:=replay_count+1;
  ELSE
   IF NOT (e.valid_during @> p_effective_at) OR p_effective_at<transaction_timestamp() THEN
    RAISE EXCEPTION 'Stale price or backdated change' USING ERRCODE='22023';
   END IF;
   next_id:=gen_random_uuid();
   plan:=plan||jsonb_build_array(jsonb_build_object('old_id',old_id,'new_id',next_id,'variant_id',e.variant_id,
      'price_list_id',e.price_list_id,'amount',desired,'minimum_quantity',e.minimum_quantity,'kind',e.list_key,'old_upper',upper(e.valid_during)));
  END IF;
  result:=result||jsonb_build_object(old_id::text,next_id);
 END LOOP;
 -- All-new or all desired-state replay; never accept a partially stale batch.
 IF replay_count=cardinality(p_expected_ids) THEN RETURN result; END IF;
 IF replay_count<>0 THEN RAISE EXCEPTION 'Mixed replay and new prices' USING ERRCODE='22023'; END IF;
 -- Close dependent discount periods before original periods, then insert originals before discounts.
 -- Existing exclusion and four-price guards reject unsupported schedules atomically.
 FOR x IN SELECT * FROM jsonb_to_recordset(plan) AS q(old_id uuid,new_id uuid,variant_id uuid,price_list_id uuid,
   amount numeric,minimum_quantity bigint,kind text,old_upper timestamptz)
   ORDER BY CASE kind WHEN 'discounted' THEN 0 ELSE 1 END,old_id LOOP
  UPDATE catalog.price_entries SET valid_during=tstzrange(lower(valid_during),p_effective_at,'[)')
  WHERE tenant_id=t AND price_id=x.old_id AND valid_during @> p_effective_at;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'Price period changed or denied' USING ERRCODE='42501'; END IF;
 END LOOP;
 FOR x IN SELECT * FROM jsonb_to_recordset(plan) AS q(old_id uuid,new_id uuid,variant_id uuid,price_list_id uuid,
   amount numeric,minimum_quantity bigint,kind text,old_upper timestamptz)
   ORDER BY CASE kind WHEN 'original' THEN 0 WHEN 'discounted' THEN 2 ELSE 1 END,old_id LOOP
  INSERT INTO catalog.price_entries(tenant_id,price_id,variant_id,price_list_id,amount,minimum_quantity,valid_during)
   VALUES(t,x.new_id,x.variant_id,x.price_list_id,x.amount,x.minimum_quantity,tstzrange(p_effective_at,x.old_upper,'[)'));
  INSERT INTO catalog.price_quantity_tiers(tenant_id,price_id,quantity_range,tier_amount)
   SELECT t,x.new_id,q.quantity_range,(p_tier_amounts->>q.tier_id::text)::numeric
   FROM catalog.price_quantity_tiers q WHERE q.tenant_id=t AND q.price_id=x.old_id ORDER BY q.tier_id;
 END LOOP;
 RETURN result;
END $fn$;


REVOKE ALL ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb,jsonb) TO upc_runtime;
CREATE FUNCTION catalog.adjust_price_batch(p_expected_ids uuid[],p_change_kind text,p_delta numeric,p_currency text,p_rounding_quantum numeric,p_effective_at timestamptz,p_rules jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT catalog.adjust_price_batch(p_expected_ids,p_change_kind,p_delta,p_currency,p_rounding_quantum,p_effective_at,p_rules,NULL::jsonb)
$$;

REVOKE ALL ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz,jsonb) TO upc_runtime;
CREATE FUNCTION catalog.adjust_price_batch(p_expected_ids uuid[],p_change_kind text,p_delta numeric,p_currency text,p_rounding_quantum numeric,p_effective_at timestamptz)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT catalog.adjust_price_batch(p_expected_ids,p_change_kind,p_delta,p_currency,p_rounding_quantum,p_effective_at,NULL::jsonb)
$$;

REVOKE ALL ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz) TO upc_runtime;
COMMIT;
