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
CREATE TEMP TABLE bulk_prior AS SELECT tenant_id,price_id,amount,minimum_quantity,valid_during FROM catalog.price_entries WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002');
CREATE TEMP TABLE bulk_outbox_prior AS SELECT count(*) n FROM ops.outbox_events WHERE tenant_id='e1390000-0000-4000-8000-000000000002' AND event_kind='catalog.price_entry.changed';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE ids uuid[]; next_ids uuid[]; m jsonb; m2 jsonb; fixed jsonb; at1 timestamptz:=transaction_timestamp()+interval '1 day'; at2 timestamptz:=transaction_timestamp()+interval '2 days'; n integer;
BEGIN
 SELECT array_agg(price_id ORDER BY price_id) INTO ids FROM catalog.price_entries WHERE tenant_id=iam.current_tenant_id();
 IF cardinality(ids)<>5 THEN RAISE EXCEPTION 'FAIL fixture count'; END IF;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[ids[1]],'percent',10,'IRR',10000,at1);
  RAISE EXCEPTION 'FAIL original without discount rejected'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[ids[1],ids[1]],'percent',10,'IRR',10000,at1);
  RAISE EXCEPTION 'FAIL duplicate ids'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ids,'fixed',10000,'USD',10000,at1);
  RAISE EXCEPTION 'FAIL currency mismatch'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY['e1420000-0000-4000-8000-000000000001'::uuid],'fixed',10000,'IRR',10000,at1);
  RAISE EXCEPTION 'FAIL cross tenant'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ids,'fixed',-2000000,'IRR',10000,at1);
  RAISE EXCEPTION 'FAIL negative'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=iam.current_tenant_id())<>5 THEN RAISE EXCEPTION 'FAIL rejected batch left prices'; END IF;
 m:=catalog.adjust_price_batch(ids,'percent',10,'IRR',10000,at1);
 IF (SELECT count(*) FROM jsonb_object_keys(m))<>5 THEN RAISE EXCEPTION 'FAIL batch receipt'; END IF;
 m2:=catalog.adjust_price_batch(ids,'percent',10,'IRR',10000,at1);
 IF m IS DISTINCT FROM m2 THEN RAISE EXCEPTION 'FAIL desired-state replay'; END IF;
 IF (SELECT array_agg(amount ORDER BY price_id) FROM catalog.price_entries WHERE price_id=ANY(ids)) IS DISTINCT FROM ARRAY[1000000,900000,850000,800000,1200000]::numeric[] THEN RAISE EXCEPTION 'FAIL historical amounts'; END IF;
 IF (SELECT array_agg(e.amount ORDER BY i.ord) FROM unnest(ids) WITH ORDINALITY i(id,ord) JOIN catalog.price_entries e ON e.price_id=(m->>i.id::text)::uuid AND e.tenant_id=iam.current_tenant_id())
    IS DISTINCT FROM ARRAY[1100000,990000,940000,880000,1320000]::numeric[] THEN RAISE EXCEPTION 'FAIL percentage and explicit rounding'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.price_entries WHERE price_id=ANY(ids) AND upper(valid_during) IS DISTINCT FROM at1) THEN RAISE EXCEPTION 'FAIL old period boundaries'; END IF;
 BEGIN PERFORM catalog.adjust_price_batch(ids,'percent',20,'IRR',10000,at1);
  RAISE EXCEPTION 'FAIL stale changed replay'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 SELECT array_agg((m->>i.id::text)::uuid ORDER BY i.ord) INTO next_ids FROM unnest(ids) WITH ORDINALITY i(id,ord);
 fixed:=catalog.adjust_price_batch(next_ids,'fixed',-10000,'IRR',10000,at2);
 IF (SELECT array_agg(e.amount ORDER BY i.ord) FROM unnest(next_ids) WITH ORDINALITY i(id,ord) JOIN catalog.price_entries e ON e.price_id=(fixed->>i.id::text)::uuid AND e.tenant_id=iam.current_tenant_id())
    IS DISTINCT FROM ARRAY[1090000,980000,930000,870000,1310000]::numeric[] THEN RAISE EXCEPTION 'FAIL fixed adjustment'; END IF;
 IF catalog.adjust_price_batch(next_ids,'fixed',-10000,'IRR',10000,at2) IS DISTINCT FROM fixed THEN RAISE EXCEPTION 'FAIL fixed replay'; END IF;
 IF (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=iam.current_tenant_id())<>15 THEN RAISE EXCEPTION 'FAIL duplicate or missing history'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $$ BEGIN
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY['e1420000-0000-4000-8000-000000000001'::uuid],'fixed',10000,'IRR',10000,transaction_timestamp()+interval '1 day');
 RAISE EXCEPTION 'FAIL expired entitlement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants g USING iam.roles r WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='e1390000-0000-4000-8000-000000000002' AND r.role_key='bulk-pair-writer' AND g.permission_key='catalog.price.write';
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $$ BEGIN
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY['e1420000-0000-4000-8000-000000000002'::uuid],'fixed',10000,'IRR',10000,transaction_timestamp()+interval '3 days');
 RAISE EXCEPTION 'FAIL missing pricing permission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM bulk_prior b JOIN catalog.price_entries e USING(tenant_id,price_id)
 WHERE b.amount IS DISTINCT FROM e.amount OR b.minimum_quantity IS DISTINCT FROM e.minimum_quantity OR lower(b.valid_during) IS DISTINCT FROM lower(e.valid_during)
 OR (b.tenant_id='e1390000-0000-4000-8000-000000000001' AND b.valid_during IS DISTINCT FROM e.valid_during))
 OR (SELECT count(*) FROM catalog.price_entries WHERE tenant_id='e1390000-0000-4000-8000-000000000001')<>1
 OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id='e1390000-0000-4000-8000-000000000002' AND event_kind='catalog.price_entry.changed')<>(SELECT n+20 FROM bulk_outbox_prior)
 THEN RAISE EXCEPTION 'FAIL history, independent tenant, or outbox replay'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e
 WHERE p.oid='catalog.adjust_price_batch(uuid[],text,numeric,text,numeric,timestamptz)'::regprocedure AND (p.prosecdef OR e.grantee=0 AND e.privilege_type='EXECUTE'))
 THEN RAISE EXCEPTION 'FAIL invoker/public boundary'; END IF;
END $$;
ROLLBACK;
\echo PASS temporal bulk adjustment, explicit quantum, four prices, atomic rejection, replay, history, entitlement, isolation and existing outbox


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

SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE base uuid:='e1420000-0000-4000-8000-000000000002'; d uuid:='e1420000-0000-4000-8000-000000000003'; c uuid:='e1420000-0000-4000-8000-000000000004'; w uuid:='e1420000-0000-4000-8000-000000000005'; other uuid:='e1420000-0000-4000-8000-000000000006'; foreign_id uuid:='e1420000-0000-4000-8000-000000000001'; at1 timestamptz:=transaction_timestamp()+interval '1 day'; rules jsonb; receipt jsonb; bad jsonb;
BEGIN
 rules:=jsonb_build_object(d::text,jsonb_build_object('basis_price_id',base,'kind','percent','delta',-15),
 c::text,jsonb_build_object('basis_price_id',base,'kind','fixed','delta',-123000),
 w::text,jsonb_build_object('basis_price_id',base,'kind','percent','delta',-30));
 -- 1,000,000 -> 1,100,000 original; dependent targets computed from rounded NEW original.
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[d,c,w],'percent',10,'IRR',10000,at1,rules);
  RAISE EXCEPTION 'FAIL missing source'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 bad:=jsonb_set(rules,ARRAY[d::text,'basis_price_id'],to_jsonb(other));
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[base,d,c,w,other],'percent',10,'IRR',10000,at1,bad);
  RAISE EXCEPTION 'FAIL unrelated variant source'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 bad:=jsonb_set(rules,ARRAY[d::text,'basis_price_id'],to_jsonb(c));
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[base,d,c,w],'percent',10,'IRR',10000,at1,bad);
  RAISE EXCEPTION 'FAIL chained dependent source'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 bad:=jsonb_set(rules,ARRAY[d::text,'basis_price_id'],to_jsonb(foreign_id));
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[base,d,c,w,foreign_id],'percent',10,'IRR',10000,at1,bad);
  RAISE EXCEPTION 'FAIL cross tenant source'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 bad:=jsonb_set(rules,ARRAY[d::text,'delta'],'20'::jsonb);
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[base,d,c,w],'percent',10,'IRR',10000,at1,bad);
  RAISE EXCEPTION 'FAIL discount higher than original'; EXCEPTION WHEN check_violation THEN NULL; END;
 IF (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=iam.current_tenant_id())<>5 THEN RAISE EXCEPTION 'FAIL partial invalid batch'; END IF;
 receipt:=catalog.adjust_price_batch(ARRAY[base,d,c,w],'percent',10,'IRR',10000,at1,rules);
 IF (SELECT array_agg(e.amount ORDER BY i.ord) FROM unnest(ARRAY[base,d,c,w]) WITH ORDINALITY i(id,ord) JOIN catalog.price_entries e ON e.price_id=(receipt->>i.id::text)::uuid AND e.tenant_id=iam.current_tenant_id()) IS DISTINCT FROM ARRAY[1100000,940000,980000,770000]::numeric[] THEN RAISE EXCEPTION 'FAIL dependent price calculation'; END IF;
 IF catalog.adjust_price_batch(ARRAY[base,d,c,w],'percent',10,'IRR',10000,at1,rules) IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'FAIL dependent replay'; END IF;
 bad:=jsonb_set(rules,ARRAY[c::text,'delta'],'-150000'::jsonb);
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[base,d,c,w],'percent',10,'IRR',10000,at1,bad);
  RAISE EXCEPTION 'FAIL changed rule replay'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT array_agg(amount ORDER BY price_id) FROM catalog.price_entries WHERE price_id=ANY(ARRAY[base,d,c,w])) IS DISTINCT FROM ARRAY[1000000,900000,850000,800000]::numeric[] THEN RAISE EXCEPTION 'FAIL old price amounts'; END IF;
 IF (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=iam.current_tenant_id())<>9 THEN RAISE EXCEPTION 'FAIL duplicate dependent price'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS explicit original-dependent fixed and percentage pricing, rounded new basis, no chain/cycle, same tenant/variant, atomic invalid rule rejection, immutable history and desired-state replay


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

SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $test$
DECLARE w uuid:='e1420000-0000-4000-8000-000000000005'; q1 uuid:='e1450000-0000-4000-8000-000000000001'; q2 uuid:='e1450000-0000-4000-8000-000000000002'; v uuid:='e1410000-0000-4000-8000-000000000002'; l uuid; t uuid:=iam.current_tenant_id(); at1 timestamptz:=transaction_timestamp()+interval '1 day'; amounts jsonb; receipt jsonb; nxt uuid; before jsonb;
BEGIN
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='wholesale';
 INSERT INTO catalog.price_quantity_tiers(tenant_id,tier_id,price_id,quantity_range,tier_amount) VALUES
 (t,q1,w,int8range(2,10,'[)'),790000),(t,q2,w,int8range(10,NULL,'[)'),750000);
 SELECT jsonb_agg(to_jsonb(q) ORDER BY tier_id) INTO before FROM catalog.price_quantity_tiers q WHERE price_id=w;
 amounts:=jsonb_build_object(q1::text,830000,q2::text,770000);
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1);
  RAISE EXCEPTION 'FAIL silently omitted tier map'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,jsonb_build_object(q1::text,830000));
  RAISE EXCEPTION 'FAIL omitted tier'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,jsonb_set(amounts,ARRAY[q1::text],'890000'));
  RAISE EXCEPTION 'FAIL tier exceeds new price'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,jsonb_set(amounts,ARRAY[q1::text],'831000'));
  RAISE EXCEPTION 'FAIL off-quantum tier'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,amounts||jsonb_build_object('e1450000-0000-4000-8000-000000000003',770000));
  RAISE EXCEPTION 'FAIL unknown tier'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=t)<>5 THEN RAISE EXCEPTION 'FAIL partial invalid tier batch'; END IF;
 receipt:=catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,amounts);
 nxt:=(receipt->>w::text)::uuid;
 IF NOT EXISTS(SELECT 1 FROM catalog.price_entries WHERE price_id=nxt AND amount=880000 AND minimum_quantity=2) THEN RAISE EXCEPTION 'FAIL new wholesale'; END IF;
 IF (SELECT jsonb_agg(to_jsonb(q) ORDER BY tier_id) FROM catalog.price_quantity_tiers q WHERE price_id=w) IS DISTINCT FROM before THEN RAISE EXCEPTION 'FAIL old tiers rewritten'; END IF;
 IF (SELECT array_agg(tier_amount ORDER BY lower(quantity_range)) FROM catalog.price_quantity_tiers WHERE price_id=nxt) IS DISTINCT FROM ARRAY[830000,770000]::numeric[] OR
 (SELECT array_agg(quantity_range ORDER BY lower(quantity_range)) FROM catalog.price_quantity_tiers WHERE price_id=nxt) IS DISTINCT FROM ARRAY[int8range(2,10,'[)'),int8range(10,NULL,'[)')] THEN RAISE EXCEPTION 'FAIL new tier coverage'; END IF;
 IF (SELECT amount FROM catalog.price_for_quantity(v,l,2,at1-interval '1 second')) IS DISTINCT FROM 790000::numeric OR
 (SELECT amount FROM catalog.price_for_quantity(v,l,2,at1)) IS DISTINCT FROM 830000::numeric OR
 (SELECT amount FROM catalog.price_for_quantity(v,l,10,at1)) IS DISTINCT FROM 770000::numeric THEN RAISE EXCEPTION 'FAIL effective tier selection'; END IF;
 IF catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,amounts) IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'FAIL tier replay'; END IF;
 BEGIN PERFORM catalog.adjust_price_batch(ARRAY[w],'percent',10,'IRR',10000,at1,NULL::jsonb,jsonb_set(amounts,ARRAY[q2::text],'760000'));
  RAISE EXCEPTION 'FAIL conflicting tier replay'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=t)<>6 OR (SELECT count(*) FROM catalog.price_quantity_tiers WHERE tenant_id=t)<>4 THEN RAISE EXCEPTION 'FAIL duplicate price or tiers'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS explicit wholesale tier replacement, quantity selection before and after, historical tier preservation, atomic validation and replay
