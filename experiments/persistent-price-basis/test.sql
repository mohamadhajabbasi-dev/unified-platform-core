-- Append to first 0136 synthetic fixture within BEGIN.
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; v2 uuid:='e1410000-0000-4000-8000-000000000003';
 base uuid:='e1420000-0000-4000-8000-000000000002'; base2 uuid:='e1420000-0000-4000-8000-000000000006';
 at_time timestamptz:=transaction_timestamp()+interval '1 day'; result jsonb; replay jsonb; old_facts jsonb; after_facts jsonb; first_rule uuid; t uuid:=iam.current_tenant_id();
BEGIN
 first_rule:=catalog.configure_price_basis_rule(v,'discounted','original','percent',-15,10000);
 IF catalog.configure_price_basis_rule(v,'discounted','original','percent',-15,10000) IS DISTINCT FROM first_rule THEN RAISE EXCEPTION 'FAIL exact rule replay'; END IF;
 PERFORM catalog.configure_price_basis_rule(v,'colleague','original','fixed',-123000,10000);
 PERFORM catalog.configure_price_basis_rule(v,'wholesale','original','percent',-30,10000);
 IF (SELECT count(*) FROM catalog.price_basis_rules)<>3 THEN RAISE EXCEPTION 'FAIL three persisted rules'; END IF;
 BEGIN
  PERFORM catalog.configure_price_basis_rule(v,'discounted','original','percent',-20,10000);
  RAISE EXCEPTION 'FAIL conflicting rule';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM catalog.configure_price_basis_rule(v,'original','discounted','percent',10,10000);
  RAISE EXCEPTION 'FAIL circular basis';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  INSERT INTO catalog.price_basis_rules SELECT * FROM catalog.price_basis_rules LIMIT 1;
  RAISE EXCEPTION 'FAIL direct rule write';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO catalog.price_quantity_tiers(tenant_id,tier_id,price_id,quantity_range,tier_amount) VALUES
 (t,'e1450000-0000-4000-8000-000000000001','e1420000-0000-4000-8000-000000000005',int8range(2,10,'[)'),790000),
 (t,'e1450000-0000-4000-8000-000000000002','e1420000-0000-4000-8000-000000000005',int8range(10,NULL,'[)'),750000);
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO old_facts FROM catalog.price_entries p;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000001',ARRAY[base,base2],'percent',10,'IRR',10000,at_time);
  RAISE EXCEPTION 'FAIL missing explicit tiers';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000001',ARRAY[base,base2],'percent',10,'IRR',1000,at_time);
  RAISE EXCEPTION 'FAIL mismatched quantum';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO after_facts FROM catalog.price_entries p;
 IF old_facts IS DISTINCT FROM after_facts THEN RAISE EXCEPTION 'FAIL atomic rejection'; END IF;
 result:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000001',ARRAY[base,base2],'percent',10,'IRR',10000,at_time,jsonb_build_object('e1450000-0000-4000-8000-000000000001',740000,'e1450000-0000-4000-8000-000000000002',700000));
 IF (SELECT count(*) FROM jsonb_object_keys(result))<>5 THEN RAISE EXCEPTION 'FAIL automatic expansion'; END IF;
 IF EXISTS(SELECT 1 FROM (VALUES(v,'original',1100000::numeric),(v,'discounted',940000),(v,'colleague',980000),(v,'wholesale',770000),(v2,'original',1320000)) x(variant_id,kind,amount)
  WHERE NOT EXISTS(SELECT 1 FROM catalog.price_entries p JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE p.variant_id=x.variant_id AND l.list_key=x.kind AND p.valid_during @> at_time AND p.amount=x.amount)) THEN RAISE EXCEPTION 'FAIL calculated amounts'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.price_entries WHERE price_id=base AND amount=1000000 AND upper(valid_during)=at_time)
 OR NOT EXISTS(SELECT 1 FROM catalog.price_quantity_tiers WHERE tier_id='e1450000-0000-4000-8000-000000000002' AND tier_amount=750000)
 OR NOT EXISTS(SELECT 1 FROM catalog.price_quantity_tiers WHERE price_id=(result->>'e1420000-0000-4000-8000-000000000005')::uuid AND tier_amount=700000)
 THEN RAISE EXCEPTION 'FAIL historical or successor tier'; END IF;
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO old_facts FROM catalog.price_entries p;
 replay:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000001',ARRAY[base,base2],'percent',10,'IRR',10000,at_time,jsonb_build_object('e1450000-0000-4000-8000-000000000001',740000,'e1450000-0000-4000-8000-000000000002',700000));
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO after_facts FROM catalog.price_entries p;
 IF replay IS DISTINCT FROM result OR old_facts IS DISTINCT FROM after_facts THEN RAISE EXCEPTION 'FAIL exact replay'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='catalog.price_basis_rules' AND tenant_id='e1390000-0000-4000-8000-000000000002')<>3 THEN RAISE EXCEPTION 'FAIL configuration audit count'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM catalog.price_basis_rules) THEN RAISE EXCEPTION 'FAIL rule visibility'; END IF;
 BEGIN
  PERFORM catalog.configure_price_basis_rule('e1410000-0000-4000-8000-000000000002','discounted','original','percent',-15,10000);
  RAISE EXCEPTION 'FAIL expired access';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
\echo PASS persisted original basis, automatic three dependent prices, explicit tiers, independent variant, thousand-toman rounding, conflict/invalid/atomic rejection, tenant gate, audit and exact replay
ROLLBACK;
