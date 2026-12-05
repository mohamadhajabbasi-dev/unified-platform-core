\set ON_ERROR_STOP on
-- Run after concurrency.sh in the disposable service only.
-- Existing committed synthetic rows must remain identical on failed batches.
BEGIN;
DO $fixture$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR
  (SELECT count(*) FROM platform.tenant_tariff_versions)<>4
 THEN RAISE EXCEPTION 'Disposable tariff race fixture required'; END IF;
END $fixture$;
\ir batch.sql
INSERT INTO platform.modules(module_id,module_key,version_label) VALUES
 ('c8200000-0000-4000-8000-000000000002','tariff-fixture-second','test');
CREATE TEMP VIEW batch_financial_current AS SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g)) AS snapshot;

CREATE TEMP TABLE batch_financial_before AS SELECT * FROM batch_financial_current;
CREATE TEMP VIEW batch_write_current AS SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(v) ORDER BY v.version_id) FROM platform.tenant_tariff_versions v),
 (SELECT jsonb_agg(to_jsonb(a) ORDER BY to_jsonb(a)::text) FROM ops.audit_events a)) AS snapshot;
CREATE TEMP TABLE batch_write_before AS SELECT * FROM batch_write_current;

-- Disposable fixture only: fail exactly the second audit, and prove that the
-- first audit and both attempted version rows already existed in the statement.
CREATE FUNCTION ops.tariff_batch_fixture_reject_audit() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $audit$
BEGIN
 IF NEW.event_type='tariff-version-appended'
  AND NEW.entity_type='platform.tenant_tariff_versions'
  AND NEW.tenant_id='c8000000-0000-4000-8000-000000000001'::uuid
  AND EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v
   WHERE v.version_id=NEW.entity_id AND v.tenant_id=NEW.tenant_id
   AND v.request_id='c8400000-0000-4000-8000-000000000002'::uuid)
 THEN
  IF NOT EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v
    JOIN ops.audit_events a ON a.entity_id=v.version_id AND a.tenant_id=v.tenant_id
    WHERE v.tenant_id=NEW.tenant_id AND v.request_id='c8400000-0000-4000-8000-000000000001'::uuid
    AND a.entity_type='platform.tenant_tariff_versions' AND a.event_type='tariff-version-appended')
  THEN RAISE EXCEPTION 'FAIL first line audit missing before second'; END IF;
  RAISE EXCEPTION 'Synthetic second tariff audit failure' USING ERRCODE='P0001';
 END IF;
 RETURN NEW;
END $audit$;
REVOKE ALL ON FUNCTION ops.tariff_batch_fixture_reject_audit() FROM PUBLIC;
CREATE TRIGGER tariff_batch_fixture_reject_audit BEFORE INSERT ON ops.audit_events
 FOR EACH ROW EXECUTE FUNCTION ops.tariff_batch_fixture_reject_audit();

SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $audit$
DECLARE t uuid:='c8000000-0000-4000-8000-000000000001';
 m1 uuid:='c8200000-0000-4000-8000-000000000001'; m2 uuid:='c8200000-0000-4000-8000-000000000002';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; e date:=(d+interval '1 month')::date;
 a jsonb; b jsonb;
BEGIN
 a:=jsonb_build_object('moduleId',m1,'period','monthly','customDays',0,'expectedRevision',3,
 'requestId','c8400000-0000-4000-8000-000000000001','priceState','known','amount',150,
 'currency','IRR','unit','toman','fixedDiscount',NULL,'percentDiscount',10,'startsOn',d,'endsBefore',e,'reason','Batch fixture');
 b:=a||jsonb_build_object('moduleId',m2,'expectedRevision',0,
 'requestId','c8400000-0000-4000-8000-000000000002','amount',200);
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,b));
  RAISE EXCEPTION 'FAIL second audit failure did not occur';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM <> 'Synthetic second tariff audit failure' THEN RAISE; END IF;
 END;
 IF (SELECT revision FROM platform.read_tenant_tariff(t,m1,'monthly',0,d)) IS DISTINCT FROM 3::bigint
 OR EXISTS(SELECT 1 FROM platform.read_tenant_tariff(t,m2,'monthly',0,d))
 THEN RAISE EXCEPTION 'FAIL partial tariff after second audit rejection'; END IF;
END $audit$;
RESET SESSION AUTHORIZATION;
DROP TRIGGER tariff_batch_fixture_reject_audit ON ops.audit_events;
DROP FUNCTION ops.tariff_batch_fixture_reject_audit();
DO $audit$ BEGIN
 IF (SELECT snapshot FROM batch_write_current) IS DISTINCT FROM (SELECT snapshot FROM batch_write_before)
 OR (SELECT snapshot FROM batch_financial_current) IS DISTINCT FROM (SELECT snapshot FROM batch_financial_before)
 THEN RAISE EXCEPTION 'FAIL second audit rollback changed versions, requests, audits or historical financial/grant rows'; END IF;
 RAISE NOTICE 'PASS second-line audit rejection after first audit, exact versions/requests/audits and historical financial/grant rollback';
END $audit$;
-- Existing success below retries the same request IDs, proving they were not consumed.

SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $fixture$
DECLARE t uuid:='c8000000-0000-4000-8000-000000000001';
 m1 uuid:='c8200000-0000-4000-8000-000000000001'; m2 uuid:='c8200000-0000-4000-8000-000000000002';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; e date:=(d+interval '1 month')::date;
 a jsonb; b jsonb; receipt jsonb; retry jsonb;
BEGIN
 a:=jsonb_build_object('moduleId',m1,'period','monthly','customDays',0,'expectedRevision',3,
 'requestId','c8400000-0000-4000-8000-000000000001','priceState','known','amount',150,
 'currency','IRR','unit','toman','fixedDiscount',NULL,'percentDiscount',10,'startsOn',d,'endsBefore',e,'reason','Batch fixture');
 b:=a||jsonb_build_object('moduleId',m2,'expectedRevision',0,
 'requestId','c8400000-0000-4000-8000-000000000002','amount',200);
 -- Second line fails after first line would append: statement must undo both.
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,b||jsonb_build_object('expectedRevision',1)));
  RAISE EXCEPTION 'FAIL stale batch accepted';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 IF (SELECT revision FROM platform.read_tenant_tariff(t,m1,'monthly',0,d)) IS DISTINCT FROM 3::bigint
 OR EXISTS(SELECT 1 FROM platform.read_tenant_tariff(t,m2,'monthly',0,d))
 THEN RAISE EXCEPTION 'FAIL partial stale batch'; END IF;
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,b||jsonb_build_object('fixedDiscount',999)));
  RAISE EXCEPTION 'FAIL invalid second price';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,a));
  RAISE EXCEPTION 'FAIL duplicate batch';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 SELECT jsonb_agg(to_jsonb(r) ORDER BY request_id) INTO receipt
 FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,b)) r;
 IF jsonb_array_length(receipt) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'FAIL batch receipt'; END IF;
 SELECT jsonb_agg(to_jsonb(r) ORDER BY request_id) INTO retry
 FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(b,a)) r;
 IF retry IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'FAIL reordered retry'; END IF;
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,b||jsonb_build_object('requestId',gen_random_uuid(),'expectedRevision',1)));
  RAISE EXCEPTION 'FAIL mixed replay and new request';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch(t,jsonb_build_array(a,b||jsonb_build_object('amount',201)));
  RAISE EXCEPTION 'FAIL conflicting replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 IF (SELECT amount FROM platform.read_tenant_tariff(t,m1,'monthly',0,d)) IS DISTINCT FROM 150::numeric
 OR (SELECT amount FROM platform.read_tenant_tariff(t,m2,'monthly',0,d)) IS DISTINCT FROM 200::numeric
 THEN RAISE EXCEPTION 'FAIL batch readback'; END IF;
 RAISE NOTICE 'PASS atomic batch, invalid second line rollback, duplicate denial, exact reordered replay and mixed/conflicting replay denial';
END $fixture$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_tariff_fixture_staff;
DO $fixture$ BEGIN
 BEGIN
  PERFORM * FROM platform.append_tenant_tariff_batch('c8000000-0000-4000-8000-000000000001','[]');
  RAISE EXCEPTION 'FAIL staff batch authorization';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $fixture$;
RESET SESSION AUTHORIZATION;
DO $fixture$
DECLARE after_snapshot jsonb;
BEGIN
 IF (SELECT count(*) FROM platform.tenant_tariff_versions)<>6
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='platform.tenant_tariff_versions')<>6
 THEN RAISE EXCEPTION 'FAIL batch revision/audit count'; END IF;
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g)) INTO after_snapshot;
 IF after_snapshot IS DISTINCT FROM (SELECT snapshot FROM batch_financial_before)
 THEN RAISE EXCEPTION 'FAIL batch modified historical data'; END IF;
 RAISE NOTICE 'PASS batch shared audit counts and exact historical invariance';
END $fixture$;
ROLLBACK;
