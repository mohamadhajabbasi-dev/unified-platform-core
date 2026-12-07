\set ON_ERROR_STOP on
-- Use the committed CI-only fixture, add synthetic variants, then roll back.
BEGIN;
CREATE TEMP TABLE basis_boundary(ordinal int PRIMARY KEY,variant_id uuid NOT NULL,base_id uuid NOT NULL) ON COMMIT DROP;
INSERT INTO basis_boundary SELECT n,gen_random_uuid(),gen_random_uuid() FROM generate_series(1,251) n;
GRANT SELECT ON basis_boundary TO upc_bulk_pair_b;
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT 'e1390000-0000-4000-8000-000000000002',variant_id,'e1400000-0000-4000-8000-000000000002','boundary-'||ordinal,'Synthetic boundary '||ordinal FROM basis_boundary;
INSERT INTO catalog.price_entries(tenant_id,price_id,variant_id,price_list_id,amount,valid_during)
 SELECT l.tenant_id,x.base_id,x.variant_id,l.price_list_id,1000000,tstzrange(transaction_timestamp()-interval '3 years',NULL,'[)')
 FROM basis_boundary x JOIN catalog.price_lists l ON l.tenant_id='e1390000-0000-4000-8000-000000000002' AND l.list_key='original';
INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,minimum_quantity,valid_during)
 SELECT l.tenant_id,x.variant_id,l.price_list_id,
 CASE l.list_key WHEN 'discounted' THEN 900000 WHEN 'colleague' THEN 850000 ELSE 800000 END,
 CASE l.list_key WHEN 'wholesale' THEN 2 ELSE 1 END,
 tstzrange(transaction_timestamp()-interval '2 years',CASE l.list_key WHEN 'discounted' THEN transaction_timestamp()+interval '10 days' WHEN 'wholesale' THEN transaction_timestamp()+interval '20 days' ELSE NULL END,'[)')
 FROM basis_boundary x JOIN catalog.price_lists l ON l.tenant_id='e1390000-0000-4000-8000-000000000002' AND l.list_key IN ('discounted','colleague','wholesale');
CREATE TEMP TABLE boundary_prior ON COMMIT DROP AS SELECT e.* FROM catalog.price_entries e JOIN basis_boundary x USING(variant_id);
GRANT SELECT ON boundary_prior TO upc_bulk_pair_b;
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE fixture_row record; ids uuid[]; first250 uuid[]; result jsonb; last_base uuid; at_time timestamptz:=transaction_timestamp()+interval '1 day'; before_rows jsonb; after_rows jsonb; fail_ids uuid[]; fail_variant uuid;
BEGIN
 FOR fixture_row IN SELECT * FROM pg_temp.basis_boundary ORDER BY ordinal LOOP
  PERFORM catalog.configure_price_basis_rule(fixture_row.variant_id,'discounted','original','percent',-15,10000);
  PERFORM catalog.configure_price_basis_rule(fixture_row.variant_id,'colleague','original','fixed',-123000,10000);
  PERFORM catalog.configure_price_basis_rule(fixture_row.variant_id,'wholesale','original','percent',-30,10000);
 END LOOP;
 SELECT array_agg(base_id ORDER BY ordinal),array_agg(base_id ORDER BY ordinal) FILTER(WHERE ordinal<=250) INTO ids,first250 FROM pg_temp.basis_boundary;
 SELECT base_id INTO last_base FROM pg_temp.basis_boundary WHERE ordinal=251;
 SELECT jsonb_agg(to_jsonb(e) ORDER BY price_id) INTO before_rows FROM catalog.price_entries e JOIN pg_temp.basis_boundary x USING(variant_id);
 -- The 26th variant falls in the second canonical chunk. Its invalid
 -- discount must roll back earlier successful chunks and command receipt.
 SELECT array_agg(base_id ORDER BY ordinal) INTO fail_ids FROM pg_temp.basis_boundary WHERE ordinal<=26;
 SELECT variant_id INTO fail_variant FROM pg_temp.basis_boundary WHERE ordinal=26;
 IF catalog.revise_price_basis_rule(fail_variant,'discounted',1,true,'percent',20,10000)<>2 THEN RAISE EXCEPTION 'FAIL configure late-chunk fault'; END IF;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000025',fail_ids,'percent',10,'IRR',10000,at_time);
  RAISE EXCEPTION 'FAIL invalid late chunk accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 IF catalog.revise_price_basis_rule(fail_variant,'discounted',2,true,'percent',-15,10000)<>3 THEN RAISE EXCEPTION 'FAIL restore late-chunk fixture'; END IF;
 SELECT jsonb_agg(to_jsonb(e) ORDER BY price_id) INTO after_rows FROM catalog.price_entries e JOIN pg_temp.basis_boundary x USING(variant_id);
 IF before_rows IS DISTINCT FROM after_rows THEN RAISE EXCEPTION 'FAIL late-chunk failure left prices'; END IF;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000021',ids,'percent',10,'IRR',10000,at_time);
  RAISE EXCEPTION 'FAIL oversized expanded batch accepted';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%oversized expanded batch%' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000022',ARRAY[last_base],'percent',10,'IRR',10000,transaction_timestamp()+interval '11 days');
  RAISE EXCEPTION 'FAIL absent target period accepted';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%Target period must cover effective instant%' THEN RAISE; END IF;
 END;
 SELECT jsonb_agg(to_jsonb(e) ORDER BY price_id) INTO after_rows FROM catalog.price_entries e JOIN pg_temp.basis_boundary x USING(variant_id);
 IF before_rows IS DISTINCT FROM after_rows THEN RAISE EXCEPTION 'FAIL rejected windows or oversized request changed rows'; END IF;
 result:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000023',first250,'percent',10,'IRR',10000,at_time);
 IF (SELECT count(*) FROM jsonb_object_keys(result))<>1000 THEN RAISE EXCEPTION 'FAIL expanded exact 1000 receipt'; END IF;
 IF (SELECT count(*) FROM catalog.price_entries e JOIN pg_temp.basis_boundary x USING(variant_id) WHERE x.ordinal<=250 AND lower(e.valid_during)=at_time)<>1000 THEN RAISE EXCEPTION 'FAIL 1000 successors'; END IF;
 IF EXISTS(SELECT 1 FROM pg_temp.boundary_prior old JOIN pg_temp.basis_boundary x USING(variant_id)
  JOIN catalog.price_entries historical USING(tenant_id,price_id)
  LEFT JOIN catalog.price_entries successor ON successor.tenant_id=old.tenant_id AND successor.price_id=(result->>old.price_id::text)::uuid
  JOIN catalog.price_lists l ON l.tenant_id=old.tenant_id AND l.price_list_id=old.price_list_id
  WHERE x.ordinal<=250 AND (historical.amount IS DISTINCT FROM old.amount OR lower(historical.valid_during) IS DISTINCT FROM lower(old.valid_during)
   OR upper(historical.valid_during) IS DISTINCT FROM at_time OR successor.price_id IS NULL OR successor.variant_id IS DISTINCT FROM old.variant_id
   OR successor.price_list_id IS DISTINCT FROM old.price_list_id OR lower(successor.valid_during) IS DISTINCT FROM at_time
   OR upper(successor.valid_during) IS DISTINCT FROM upper(old.valid_during) OR successor.minimum_quantity IS DISTINCT FROM old.minimum_quantity
   OR successor.amount IS DISTINCT FROM CASE l.list_key WHEN 'original' THEN 1100000 WHEN 'discounted' THEN 940000 WHEN 'colleague' THEN 980000 ELSE 770000 END::numeric))
 THEN RAISE EXCEPTION 'FAIL unequal period history or successor bounds and amounts'; END IF;
 IF EXISTS(SELECT 1 FROM pg_temp.boundary_prior old JOIN pg_temp.basis_boundary x USING(variant_id) JOIN catalog.price_entries e USING(tenant_id,price_id) WHERE x.ordinal=251 AND old.valid_during IS DISTINCT FROM e.valid_during)
 OR (SELECT count(*) FROM catalog.price_entries e JOIN pg_temp.basis_boundary x USING(variant_id) WHERE x.ordinal=251)<>4 THEN RAISE EXCEPTION 'FAIL excluded variant changed'; END IF;
 IF catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000023',first250,'percent',10,'IRR',10000,at_time) IS DISTINCT FROM result THEN RAISE EXCEPTION 'FAIL exact receipt replay'; END IF;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000024',first250,'percent',10,'IRR',10000,at_time);
  RAISE EXCEPTION 'FAIL stale original with new request ID';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%Expected original unavailable or stale%' THEN RAISE; END IF;
 END;
END $test$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM catalog.price_basis_batch_receipts WHERE request_id IN ('e1460000-0000-4000-8000-000000000021','e1460000-0000-4000-8000-000000000022','e1460000-0000-4000-8000-000000000023','e1460000-0000-4000-8000-000000000024','e1460000-0000-4000-8000-000000000025'))<>1 THEN RAISE EXCEPTION 'FAIL failed-request receipt or missing accepted receipt'; END IF;
END $$;
\echo PASS unequal basis/target start and end windows preserve historical and successor bounds; uncovered target and stale new request rejected; 1000 expanded rows accepted atomically in canonical chunks, 1004 rejected without writes; late second-chunk check violation rolls back first chunk
ROLLBACK;
