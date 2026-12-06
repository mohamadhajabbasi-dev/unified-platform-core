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
\set mode fixed
-- Appended to the unchanged 0136 first synthetic fixture (already inside BEGIN).
SELECT set_config('upc_test.price_gate_mode', :'mode', false);
INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name) VALUES
 ('e1390000-0000-4000-8000-000000000001','discounted','IRR','A discount'),
 ('e1390000-0000-4000-8000-000000000001','wholesale','IRR','A wholesale');
INSERT INTO catalog.price_entries(tenant_id,price_id,variant_id,price_list_id,amount,minimum_quantity,valid_during)
 SELECT tenant_id,'e1420000-0000-4000-8000-000000000007','e1410000-0000-4000-8000-000000000001',price_list_id,650000,2,tstzrange('2020-01-01',NULL,'[)')
 FROM catalog.price_lists WHERE tenant_id='e1390000-0000-4000-8000-000000000001' AND list_key='wholesale';
CREATE TEMP VIEW price_gate_facts AS
 SELECT 'lists' AS kind,to_jsonb(x) AS row FROM catalog.price_lists x WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'entries',to_jsonb(x) FROM catalog.price_entries x WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'tiers',to_jsonb(x) FROM catalog.price_quantity_tiers x WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002')
 UNION ALL SELECT 'outbox',to_jsonb(x) FROM ops.outbox_events x WHERE tenant_id IN ('e1390000-0000-4000-8000-000000000001','e1390000-0000-4000-8000-000000000002');
CREATE TEMP TABLE price_gate_prior AS SELECT * FROM price_gate_facts;
-- Security invoker test-only function: each valid attempted statement rolls back
-- in its own subtransaction, preserving facts even on the intentionally vulnerable baseline.
CREATE SCHEMA price_gate_probe;
REVOKE ALL ON SCHEMA price_gate_probe FROM PUBLIC;
CREATE FUNCTION price_gate_probe.probe_price_writes(p_paid boolean) RETURNS integer LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE t uuid:=iam.current_tenant_id(); v uuid:='e1410000-0000-4000-8000-000000000001';
 cmd text; n integer; allowed integer:=0; mode text:=current_setting('upc_test.price_gate_mode');
BEGIN
 IF t IS DISTINCT FROM 'e1390000-0000-4000-8000-000000000001'::uuid
 OR platform.has_paid_entitlement('catalog') IS DISTINCT FROM p_paid
 OR platform.module_enabled('catalog') IS DISTINCT FROM true
 OR NOT iam.has_permission('catalog.price.write') THEN RAISE EXCEPTION 'Invalid entitlement fixture'; END IF;
 IF (SELECT count(*) FROM catalog.price_lists WHERE tenant_id=t)<>3
 OR (SELECT count(*) FROM catalog.price_entries WHERE tenant_id=t)<>2 THEN RAISE EXCEPTION 'Historical read or isolation failed'; END IF;
 FOREACH cmd IN ARRAY ARRAY[
 format('INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name) VALUES(%L,''colleague'',''IRR'',''Probe colleague'')',t),
 format('UPDATE catalog.price_lists SET name=''Probe rename'' WHERE tenant_id=%L AND list_key=''original''',t),
 format('INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during) SELECT tenant_id,%L,price_list_id,600000,tstzrange(''2020-01-01'',NULL,''[)'') FROM catalog.price_lists WHERE tenant_id=%L AND list_key=''discounted''',v,t),
 format('UPDATE catalog.price_entries SET valid_during=tstzrange(lower(valid_during),transaction_timestamp()+interval ''1 day'',''[)'') WHERE tenant_id=%L AND price_id=''e1420000-0000-4000-8000-000000000001''',t),
 format('INSERT INTO catalog.price_quantity_tiers(tenant_id,price_id,quantity_range,tier_amount) VALUES(%L,''e1420000-0000-4000-8000-000000000007'',int8range(2,10,''[)''),600000)',t)
 ] LOOP
  BEGIN
   EXECUTE cmd; GET DIAGNOSTICS n=ROW_COUNT;
   IF n NOT IN (0,1) THEN RAISE EXCEPTION 'Unexpected affected rows %',n; END IF;
   IF n=1 THEN allowed:=allowed+1; END IF;
   RAISE SQLSTATE 'PZ001' USING MESSAGE='Probe rollback';
  EXCEPTION WHEN SQLSTATE 'PZ001' THEN NULL; WHEN insufficient_privilege THEN NULL;
  END;
 END LOOP;
 IF p_paid AND allowed<>5 THEN RAISE EXCEPTION 'FAIL paid paths: %/5',allowed; END IF;
 IF NOT p_paid AND mode='fixed' AND allowed<>0 THEN RAISE EXCEPTION 'FAIL denied paths: %/5 admitted',allowed; END IF;
 IF NOT p_paid AND mode='baseline' AND allowed=0 THEN RAISE EXCEPTION 'Baseline gap not reproduced; do not promote candidate'; END IF;
 RAISE NOTICE 'PRICE_GATE mode=% paid=% admitted=%/5 (all attempted effects rolled back)',mode,p_paid,allowed;
 RETURN allowed;
END $$;
-- Invoke as mapped ordinary login; the probe does not elevate privileges.
REVOKE ALL ON FUNCTION price_gate_probe.probe_price_writes(boolean) FROM PUBLIC;
GRANT USAGE ON SCHEMA price_gate_probe TO upc_bulk_pair_a;
GRANT EXECUTE ON FUNCTION price_gate_probe.probe_price_writes(boolean) TO upc_bulk_pair_a;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
SELECT price_gate_probe.probe_price_writes(false);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_admin;
DO $$ DECLARE t uuid:='e1390000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; BEGIN
 s:=platform.create_subscription(t,'price-gate-renew',d,d+30,'Synthetic renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 PERFORM platform.issue_subscription_invoice(t,s,d+7);
END $$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS renewal_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id)
 WHERE s.tenant_id='e1390000-0000-4000-8000-000000000001' AND s.request_key='price-gate-renew' \gset
SET SESSION AUTHORIZATION upc_bulk_pair_a;
SELECT price_gate_probe.probe_price_writes(false);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_admin;
SELECT platform.record_billing_payment('e1390000-0000-4000-8000-000000000001',:'renewal_invoice','synthetic','platform','price-gate-renew-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
SELECT price_gate_probe.probe_price_writes(true);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM price_gate_facts EXCEPT ALL SELECT * FROM price_gate_prior)
 UNION ALL (SELECT * FROM price_gate_prior EXCEPT ALL SELECT * FROM price_gate_facts))
 THEN RAISE EXCEPTION 'FAIL historical price or outbox facts changed'; END IF;
END $$;
\echo PASS exact historical prices, tiers, lists and outbox preserved
ROLLBACK;
