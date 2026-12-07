\set ON_ERROR_STOP on
-- Isolated provisional explicit tier formulas, no default pricing policy.
BEGIN;
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; base uuid; wholesale uuid; at_time timestamptz; t uuid:=iam.current_tenant_id(); rules jsonb:='{"[2,10)":{"kind":"percent","delta":-35},"[10,)":{"kind":"fixed","delta":-530000}}'; result jsonb; before_rows jsonb; after_rows jsonb; qid uuid; req uuid:='e1460000-0000-4000-8000-000000000030';
BEGIN
 SELECT e.price_id,lower(e.valid_during)+interval '1 day' INTO STRICT base,at_time FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND l.list_key='original' AND upper_inf(e.valid_during);
 SELECT e.price_id INTO STRICT wholesale FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND l.list_key='wholesale' AND upper_inf(e.valid_during);
 SELECT tier_id INTO STRICT qid FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=wholesale AND lower(quantity_range)=2;
 BEGIN
  PERFORM catalog.configure_price_basis_tiers(v,1,wholesale,'{"[2,10)":{"kind":"percent","delta":-35}}');
  RAISE EXCEPTION 'FAIL incomplete tier rules';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF catalog.configure_price_basis_tiers(v,1,wholesale,rules)<>2 THEN RAISE EXCEPTION 'FAIL tier config revision'; END IF;
 IF catalog.configure_price_basis_tiers(v,1,wholesale,rules)<>2 THEN RAISE EXCEPTION 'FAIL tier config replay'; END IF;
 BEGIN
  PERFORM catalog.configure_price_basis_tiers(v,1,wholesale,'{}');
  RAISE EXCEPTION 'FAIL stale tier configuration';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 SELECT jsonb_agg(to_jsonb(e) ORDER BY price_id) INTO before_rows FROM catalog.price_entries e;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch(req,ARRAY[base],'percent',10,'IRR',10000,at_time,jsonb_build_object(qid::text,800000));
  RAISE EXCEPTION 'FAIL manual overwrite configured tier';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%Manual amount conflicts%' THEN RAISE; END IF;
 END;
 -- Explicit positive deltas are not silently clamped to wholesale;
 -- canonical 0136 validation must reject the entire batch.
 IF catalog.configure_price_basis_tiers(v,2,wholesale,'{"[2,10)":{"kind":"fixed","delta":10000},"[10,)":{"kind":"fixed","delta":-530000}}')<>3 THEN RAISE EXCEPTION 'FAIL invalid value candidate revision'; END IF;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch(req,ARRAY[base],'percent',10,'IRR',10000,at_time);
  RAISE EXCEPTION 'FAIL tier above wholesale';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%Tier amount outside%' THEN RAISE; END IF;
 END;
 SELECT jsonb_agg(to_jsonb(e) ORDER BY price_id) INTO after_rows FROM catalog.price_entries e;
 IF before_rows IS DISTINCT FROM after_rows THEN RAISE EXCEPTION 'FAIL rejected tier batch changed prices'; END IF;
 IF catalog.configure_price_basis_tiers(v,3,wholesale,rules)<>4 THEN RAISE EXCEPTION 'FAIL restore explicit tier rules'; END IF;
 result:=catalog.adjust_configured_price_batch(req,ARRAY[base],'percent',10,'IRR',10000,at_time);
 IF (SELECT count(*) FROM jsonb_object_keys(result))<>4 THEN RAISE EXCEPTION 'FAIL automatic batch receipt'; END IF;
 IF (SELECT array_agg(tier_amount ORDER BY lower(quantity_range)) FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=(result->>wholesale::text)::uuid) IS DISTINCT FROM ARRAY[860000,800000]::numeric[] THEN RAISE EXCEPTION 'FAIL automatic tier fixed/percent rounding'; END IF;
 IF (SELECT array_agg(tier_amount ORDER BY lower(quantity_range)) FROM catalog.price_quantity_tiers WHERE tenant_id=t AND price_id=wholesale) IS DISTINCT FROM ARRAY[800000,750000]::numeric[] THEN RAISE EXCEPTION 'FAIL historical tiers changed'; END IF;
 IF catalog.configure_price_basis_tiers(v,4,(result->>wholesale::text)::uuid,'{}')<>5 THEN RAISE EXCEPTION 'FAIL explicit tier automation removal'; END IF;
 IF catalog.adjust_configured_price_batch(req,ARRAY[base],'percent',10,'IRR',10000,at_time) IS DISTINCT FROM result THEN RAISE EXCEPTION 'FAIL receipt after tier rule removal'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.price_basis_rules WHERE tenant_id=t AND variant_id=v AND target_list_id=(SELECT price_list_id FROM catalog.price_entries WHERE price_id=wholesale) AND revision=4 AND tier_rules=rules) THEN RAISE EXCEPTION 'FAIL immutable tier rule history'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $$ BEGIN
 BEGIN
  PERFORM catalog.configure_price_basis_tiers('e1410000-0000-4000-8000-000000000002',1,'e1420000-0000-4000-8000-000000000005','{}');
  RAISE EXCEPTION 'FAIL unauthorized tier formula';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
\echo PASS explicitly configured wholesale tier fixed and percent formulas, rounding and historical tiers, invalid/override/unauthorized rejection, immutable revision and receipt after removal
ROLLBACK;
