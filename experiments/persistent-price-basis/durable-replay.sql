\set ON_ERROR_STOP on
-- Third physical psql connection after revisions and added rule committed.
BEGIN;
SET SESSION AUTHORIZATION upc_bulk_pair_b;
SET LOCAL TIME ZONE 'Asia/Tehran';
DO $test$
DECLARE base uuid:='e1420000-0000-4000-8000-000000000002'; base2 uuid:='e1420000-0000-4000-8000-000000000006'; request_id uuid:='e1460000-0000-4000-8000-000000000001';
 at_time timestamptz; expected jsonb; actual jsonb; before_rows jsonb; after_rows jsonb; tiers jsonb:=jsonb_build_object('e1450000-0000-4000-8000-000000000001',740000,'e1450000-0000-4000-8000-000000000002',700000);
BEGIN
 SELECT upper(valid_during) INTO STRICT at_time FROM catalog.price_entries WHERE price_id=base;
 SELECT jsonb_object_agg(old.price_id::text,n.price_id) INTO expected FROM catalog.price_entries old JOIN catalog.price_entries n ON n.tenant_id=old.tenant_id AND n.variant_id=old.variant_id AND n.price_list_id=old.price_list_id AND lower(n.valid_during)=at_time WHERE upper(old.valid_during)=at_time;
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO before_rows FROM catalog.price_entries p;
 actual:=catalog.adjust_configured_price_batch(request_id,ARRAY[base2,base],'percent',10,'IRR',10000,at_time,tiers);
 IF actual IS DISTINCT FROM expected OR (SELECT count(*) FROM jsonb_object_keys(actual))<>5 THEN RAISE EXCEPTION 'FAIL durable replay after revision/addition'; END IF;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch(request_id,ARRAY[base,base2],'percent',11,'IRR',10000,at_time,tiers);
  RAISE EXCEPTION 'FAIL conflicting receipt payload';
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM NOT LIKE '%Conflicting price batch request ID%' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000003',ARRAY[base,base2],'percent',10,'IRR',10000,at_time,tiers);
  RAISE EXCEPTION 'FAIL new request on stale price';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM count(*) FROM catalog.price_basis_batch_receipts;
  RAISE EXCEPTION 'FAIL runtime can read raw receipts';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE catalog.price_entries SET valid_during=valid_during WHERE price_id=(expected->>base2::text)::uuid;
  RAISE EXCEPTION 'FAIL new rule direct writer bypass';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM NOT LIKE '%Active price formula requires%' THEN RAISE; END IF;
 END;
 SELECT jsonb_agg(to_jsonb(p) ORDER BY price_id) INTO after_rows FROM catalog.price_entries p;
 IF before_rows IS DISTINCT FROM after_rows THEN RAISE EXCEPTION 'FAIL replay changed prices'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $$ BEGIN
 BEGIN
  PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000001',ARRAY['e1420000-0000-4000-8000-000000000002'::uuid],'percent',10,'IRR',10000,now());
  RAISE EXCEPTION 'FAIL unauthorized receipt replay';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM catalog.price_basis_batch_receipts)<>1 THEN RAISE EXCEPTION 'FAIL duplicate or rejected request receipt'; END IF;
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='catalog.price_basis_rules' AND tenant_id='e1390000-0000-4000-8000-000000000002')<>7 THEN RAISE EXCEPTION 'FAIL replay modified rule audit'; END IF;
END $$;
COMMIT;
\echo PASS durable request receipt across committed revision/addition and reconnect, payload conflict, reordered IDs/timezone, denied raw/expired access, atomic rejection
