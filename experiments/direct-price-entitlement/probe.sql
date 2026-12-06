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
