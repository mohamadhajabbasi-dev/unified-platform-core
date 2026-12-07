\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_bulk_pair_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_bulk_pair_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_bulk_pair_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_bulk_pair_admin;
GRANT upc_runtime TO upc_bulk_pair_a,upc_bulk_pair_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('e1390000-0000-4000-8000-000000000001','bulk-pair-a','Synthetic A'),('e1390000-0000-4000-8000-000000000002','bulk-pair-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('e1390000-0000-4000-8000-000000000011','test','bulk-pair-a'),('e1390000-0000-4000-8000-000000000012','test','bulk-pair-b'),('e1390000-0000-4000-8000-000000000013','test','bulk-pair-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_bulk_pair_admin','e1390000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000011'),('e1390000-0000-4000-8000-000000000002','e1390000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_bulk_pair_a','e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000011'),('upc_bulk_pair_b','e1390000-0000-4000-8000-000000000002','e1390000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('e1390000-0000-4000-8000-000000000001','bulk-pair-writer'),('e1390000-0000-4000-8000-000000000002','bulk-pair-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','catalog.price.write','platform.billing.read']) p WHERE role_key='bulk-pair-writer' AND tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='bulk-pair-writer' AND m.tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002');
SET SESSION AUTHORIZATION upc_bulk_pair_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['e1390000-0000-4000-8000-000000000001'::uuid,'e1390000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'bulk-pair-initial',CASE WHEN t='e1390000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='e1390000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','bulk-pair-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;

INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('e1390000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000001','Independent A','physical'),
 ('e1390000-0000-4000-8000-000000000002','e1400000-0000-4000-8000-000000000002','Batch B','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('e1390000-0000-4000-8000-000000000001','e1410000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000001','bulk-a','A'),
 ('e1390000-0000-4000-8000-000000000002','e1410000-0000-4000-8000-000000000002','e1400000-0000-4000-8000-000000000002','bulk-b1','B1'),
 ('e1390000-0000-4000-8000-000000000002','e1410000-0000-4000-8000-000000000003','e1400000-0000-4000-8000-000000000002','bulk-b2','B2');
INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name) VALUES('e1390000-0000-4000-8000-000000000001','original','IRR','A original');
INSERT INTO catalog.price_entries(tenant_id,price_id,variant_id,price_list_id,amount,valid_during)
 SELECT tenant_id,'e1420000-0000-4000-8000-000000000001','e1410000-0000-4000-8000-000000000001',price_list_id,700000,tstzrange('2020-01-01',NULL,'[)')
 FROM catalog.price_lists WHERE tenant_id='e1390000-0000-4000-8000-000000000001';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
SELECT catalog.initialize_standard_prices('IRR');
INSERT INTO catalog.price_entries(tenant_id,price_id,variant_id,price_list_id,amount,minimum_quantity,valid_during)
 SELECT l.tenant_id,x.id,x.v,l.price_list_id,x.amount,x.minimum,tstzrange('2020-01-01',NULL,'[)')
 FROM (VALUES
 ('e1420000-0000-4000-8000-000000000002'::uuid,'e1410000-0000-4000-8000-000000000002'::uuid,'original',1000000::numeric,1),
 ('e1420000-0000-4000-8000-000000000003'::uuid,'e1410000-0000-4000-8000-000000000002'::uuid,'discounted',900000::numeric,1),
 ('e1420000-0000-4000-8000-000000000004'::uuid,'e1410000-0000-4000-8000-000000000002'::uuid,'colleague',850000::numeric,1),
 ('e1420000-0000-4000-8000-000000000005'::uuid,'e1410000-0000-4000-8000-000000000002'::uuid,'wholesale',800000::numeric,2),
 ('e1420000-0000-4000-8000-000000000006'::uuid,'e1410000-0000-4000-8000-000000000003'::uuid,'original',1200000::numeric,1)
 ) x(id,v,k,amount,minimum) JOIN catalog.price_lists l ON l.list_key=x.k AND l.tenant_id=iam.current_tenant_id()
 ORDER BY CASE x.k WHEN 'original' THEN 0 ELSE 1 END;
RESET SESSION AUTHORIZATION;
-- Append to first 0136 synthetic fixture within BEGIN.
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; v2 uuid:='e1410000-0000-4000-8000-000000000003';
 base uuid:='e1420000-0000-4000-8000-000000000002'; base2 uuid:='e1420000-0000-4000-8000-000000000006';
 at_time timestamptz:=transaction_timestamp()+interval '1 day'; result jsonb; replay jsonb; old_facts jsonb; after_facts jsonb; first_rule uuid; t uuid:=iam.current_tenant_id();
BEGIN
 INSERT INTO catalog.price_quantity_tiers(tenant_id,tier_id,price_id,quantity_range,tier_amount) VALUES
 (t,'e1450000-0000-4000-8000-000000000001','e1420000-0000-4000-8000-000000000005',int8range(2,10,'[)'),790000),
 (t,'e1450000-0000-4000-8000-000000000002','e1420000-0000-4000-8000-000000000005',int8range(10,NULL,'[)'),750000);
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
 BEGIN
  UPDATE catalog.price_entries SET valid_during=tstzrange(lower(valid_during),at_time,'[)') WHERE price_id=base;
  RAISE EXCEPTION 'FAIL configured original direct update';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM NOT LIKE '%Active price formula requires%' THEN RAISE; END IF;
 END;
 BEGIN
  INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during)
   SELECT t,v,l.price_list_id,1000000,tstzrange(at_time,NULL,'[)') FROM catalog.price_lists l WHERE l.list_key='original';
  RAISE EXCEPTION 'FAIL configured original direct insert';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM NOT LIKE '%Active price formula requires%' THEN RAISE; END IF;
 END;
 BEGIN
  INSERT INTO catalog.price_quantity_tiers(tenant_id,price_id,quantity_range,tier_amount)
   VALUES(t,'e1420000-0000-4000-8000-000000000005',int8range(100,200,'[)'),700000);
  RAISE EXCEPTION 'FAIL configured tier direct insert';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM NOT LIKE '%Active price formula requires%' THEN RAISE; END IF;
 END;
 BEGIN
  UPDATE catalog.price_lists SET is_active=false WHERE list_key='colleague';
  RAISE EXCEPTION 'FAIL configured list deactivation';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM NOT LIKE '%Active price formula requires%' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM catalog.adjust_price_batch(ARRAY[base],'percent',10,'IRR',10000,at_time);
  RAISE EXCEPTION 'FAIL legacy batch bypass';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM NOT LIKE '%Active price formula requires%' THEN RAISE; END IF;
 END;
 -- Unrelated direct price writer remains available before its rule is added.
 UPDATE catalog.price_entries SET valid_during=valid_during WHERE price_id=base2;
 IF NOT FOUND THEN RAISE EXCEPTION 'FAIL unrelated direct writer'; END IF;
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
\echo PASS persisted original basis, automatic three dependent prices, explicit tiers, independent variant, thousand-toman rounding, conflict/invalid/atomic rejection, tenant gate, audit and exact replay; guarded configured direct entry/list/tier and legacy batch denial with unrelated writer preserved
ROLLBACK;
