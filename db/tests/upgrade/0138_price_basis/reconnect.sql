\set ON_ERROR_STOP on
-- Independent psql connection after the complete fixture COMMIT.
BEGIN;
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; base uuid:='e1420000-0000-4000-8000-000000000002'; base2 uuid:='e1420000-0000-4000-8000-000000000006';
 at_time timestamptz; expected jsonb; actual jsonb; before_rows jsonb; after_rows jsonb;
BEGIN
 IF (SELECT count(*) FROM catalog.price_basis_rules WHERE revision=1 AND is_active)<>3 THEN RAISE EXCEPTION 'FAIL committed rules'; END IF;
 SELECT upper(valid_during) INTO STRICT at_time FROM catalog.price_entries WHERE price_id=base;
 SELECT jsonb_object_agg(old.price_id::text,n.price_id) INTO expected FROM catalog.price_entries old JOIN catalog.price_entries n ON n.tenant_id=old.tenant_id AND n.variant_id=old.variant_id AND n.price_list_id=old.price_list_id AND lower(n.valid_during)=at_time
 WHERE upper(old.valid_during)=at_time;
 IF (SELECT count(*) FROM jsonb_object_keys(expected))<>5 THEN RAISE EXCEPTION 'FAIL persisted successors'; END IF;
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO before_rows FROM catalog.price_entries p;
 actual:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000001',ARRAY[base,base2],'percent',10,'IRR',10000,at_time,jsonb_build_object('e1450000-0000-4000-8000-000000000001',740000,'e1450000-0000-4000-8000-000000000002',700000));
 IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'FAIL replay across committed connection'; END IF;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000002',ARRAY[(expected->>base2::text)::uuid],'fixed',1,'IRR',10000,at_time+interval '1 day');
  RAISE EXCEPTION 'FAIL unchanged rounded amount should reject atomically under existing contract';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%unchanged amount%' THEN RAISE; END IF;
 END;
 IF catalog.revise_price_basis_rule(v,'discounted',1,true,'percent',-20,10000)<>2 THEN RAISE EXCEPTION 'FAIL revision'; END IF;
 IF catalog.revise_price_basis_rule(v,'discounted',1,true,'percent',-20,10000)<>2 THEN RAISE EXCEPTION 'FAIL revision replay'; END IF;
 BEGIN
  PERFORM catalog.revise_price_basis_rule(v,'discounted',1,true,'percent',-25,10000);
  RAISE EXCEPTION 'FAIL stale revision';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF catalog.revise_price_basis_rule(v,'discounted',2,false,'percent',-20,10000)<>3 THEN RAISE EXCEPTION 'FAIL deactivate'; END IF;
 IF catalog.revise_price_basis_rule(v,'discounted',3,true,'percent',-20,10000)<>4 THEN RAISE EXCEPTION 'FAIL reactivate'; END IF;
 IF (SELECT count(*) FROM catalog.price_basis_rules WHERE variant_id=v)<>6 OR NOT EXISTS(SELECT 1 FROM catalog.price_basis_rules WHERE variant_id=v AND revision=1 AND delta=-15 AND is_active) THEN RAISE EXCEPTION 'FAIL immutable version history'; END IF;
 -- Add a rule to the other variant after the original request completed.
 PERFORM catalog.configure_price_basis_rule('e1410000-0000-4000-8000-000000000003','discounted','original','percent',-10,10000);
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO after_rows FROM catalog.price_entries p;
 IF before_rows IS DISTINCT FROM after_rows THEN RAISE EXCEPTION 'FAIL replay or metadata-only revision mutated historical prices'; END IF;
 BEGIN
  UPDATE catalog.price_basis_rules SET delta=0 WHERE variant_id=v;
  RAISE EXCEPTION 'FAIL direct revision';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $$ BEGIN
 BEGIN
  PERFORM catalog.revise_price_basis_rule('e1410000-0000-4000-8000-000000000002','discounted',1,true,'percent',-20,10000);
  RAISE EXCEPTION 'FAIL cross tenant revision';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='catalog.price_basis_rules' AND tenant_id='e1390000-0000-4000-8000-000000000002')<>7 THEN RAISE EXCEPTION 'FAIL committed rule revision audit'; END IF;
END $$;
COMMIT;
\echo PASS committed formula and successor replay on separate connection, immutable compare-and-append revision and audit, direct denial, rounded no-change atomic rejection
