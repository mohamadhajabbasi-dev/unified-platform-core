\set ON_ERROR_STOP on
-- Independent commercial PRODUCT subscription subject vs feature MODULE.
-- A reversible hypothesis, not an adopted new product registry or mapping.
-- Run only after final synthetic global concurrency suite.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR (SELECT count(*) FROM platform.tenant_tariff_versions)<>16
 OR (SELECT count(*) FROM platform.tenant_tariff_versions WHERE tenant_id IS NULL)<>3
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions WHERE commercial_product_id IS NOT NULL)
 OR to_regclass('platform.commercial_products') IS NOT NULL
 THEN RAISE EXCEPTION 'Disposable product subject fixture required'; END IF;
END $$;
CREATE TEMP TABLE before_versions AS SELECT to_jsonb(v) AS row FROM platform.tenant_tariff_versions v;
CREATE TEMP TABLE before_audits AS SELECT to_jsonb(a) AS row FROM ops.audit_events a;
CREATE TEMP VIEW historical AS SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY module_id) FROM platform.modules m),
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,subscription_id) FROM platform.subscriptions s),
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM platform.subscription_invoices i),
 (SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,billing_payment_id) FROM platform.billing_payments p),
 (SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subscription_id,module_id) FROM platform.subscription_modules m),
 (SELECT jsonb_agg(to_jsonb(g) ORDER BY decision_id) FROM platform.tenant_module_grants g)) AS snapshot;
CREATE TEMP TABLE before_history AS SELECT * FROM historical;
-- Distinct business identity from module, merchandise, and purchased term.
-- Synthetic keys only: no copy of external catalog or inferred product mapping.
-- If an adopted canonical product identity is found, replace this hypothesis
-- with that relation; do not adopt a second product master.
CREATE TABLE platform.commercial_products(
 commercial_product_id uuid PRIMARY KEY,
 product_key text NOT NULL UNIQUE CHECK(product_key ~ '^[a-z][a-z0-9_.-]+$')
);
ALTER TABLE platform.commercial_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE platform.commercial_products FORCE ROW LEVEL SECURITY;
REVOKE ALL ON platform.commercial_products FROM PUBLIC;
CREATE POLICY product_tariff_identity_read ON platform.commercial_products FOR SELECT TO upc_tariff_executor USING(true);
GRANT SELECT ON platform.commercial_products TO upc_tariff_executor;
INSERT INTO platform.commercial_products VALUES
 ('c8200000-0000-4000-8000-000000000001','synthetic-product-a'),
 ('c8920000-0000-4000-8000-000000000002','synthetic-product-b');
-- The first synthetic product intentionally has the same UUID as a real
-- fixture module: distinct typed foreign keys, no ambiguous subject.
ALTER TABLE platform.tenant_tariff_versions
 DROP CONSTRAINT module_only_tariff,
 ALTER COLUMN module_id DROP NOT NULL,
 ADD FOREIGN KEY(commercial_product_id) REFERENCES platform.commercial_products(commercial_product_id),
 ADD CHECK((module_id IS NULL)<>(commercial_product_id IS NULL)),
 ADD CHECK(commercial_product_id IS NULL OR batch_id IS NULL);
DO $$ DECLARE n name; BEGIN
 SELECT conname INTO STRICT n FROM pg_constraint
 WHERE conrelid='platform.tenant_tariff_versions'::regclass AND contype='u'
 AND pg_get_constraintdef(oid)='UNIQUE NULLS NOT DISTINCT (tenant_id, module_id, period, custom_days, revision)';
 EXECUTE format('ALTER TABLE platform.tenant_tariff_versions DROP CONSTRAINT %I',n);
END $$;
ALTER TABLE platform.tenant_tariff_versions
 ADD UNIQUE NULLS NOT DISTINCT(tenant_id,module_id,commercial_product_id,period,custom_days,revision);
-- Explicit subject and scope. No implicit global on missing tenant parameter.
-- Reuse the SAME private append contract, price validation, audit, revision
-- and idempotency; module batches cannot accept product subjects.
CREATE FUNCTION platform.append_commercial_product_tariff(
 p_scope text,p_tenant uuid,p_product uuid,p_period text,p_days integer,p_expected bigint,p_request uuid,
 p_state text,p_amount numeric,p_currency text,p_unit text,p_fixed numeric,p_percent numeric,
 p_start date,p_end date,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $product$
BEGIN
 PERFORM platform.require_tariff_approver();
 IF p_scope IS NULL OR p_scope NOT IN ('global','tenant')
 OR (p_scope='global')<>(p_tenant IS NULL) OR p_product IS NULL
 THEN RAISE EXCEPTION 'Invalid explicit commercial product scope' USING ERRCODE='22023'; END IF;
 RETURN platform.append_tenant_tariff_internal(p_tenant,NULL::uuid,p_period,p_days,p_expected,p_request,
 p_state,p_amount,p_currency,p_unit,p_fixed,p_percent,p_start,p_end,p_reason,NULL::uuid,p_product);
END $product$;
ALTER FUNCTION platform.append_commercial_product_tariff(text,uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.append_commercial_product_tariff(text,uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.append_commercial_product_tariff(text,uuid,uuid,text,integer,bigint,uuid,text,numeric,text,text,numeric,numeric,date,date,text) TO upc_tariff_approver;
CREATE FUNCTION platform.read_commercial_product_tariff(p_scope text,p_tenant uuid,p_product uuid,p_period text,p_days integer,p_as_of date)
RETURNS TABLE(version_id uuid,revision bigint,price_state text,amount numeric,currency text,unit text,
 fixed_discount numeric,percent_discount numeric,valid_during daterange)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $product$
BEGIN
 PERFORM platform.require_tariff_approver();
 IF p_scope IS NULL OR p_scope NOT IN ('global','tenant')
 OR (p_scope='global')<>(p_tenant IS NULL) OR p_product IS NULL OR p_as_of IS NULL OR NOT isfinite(p_as_of)
 THEN RAISE EXCEPTION 'Invalid explicit commercial product scope' USING ERRCODE='22023'; END IF;
 IF p_scope='global' AND NOT pg_has_role(session_user,'upc_global_tariff_approver','MEMBER') THEN
  RAISE EXCEPTION 'Explicit global tariff authority required' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT v.version_id,v.revision,
 CASE WHEN NOT(v.valid_during @> p_as_of) THEN 'expired' ELSE v.price_state END,
 CASE WHEN v.valid_during @> p_as_of THEN v.amount END,v.currency,v.unit,
 CASE WHEN v.valid_during @> p_as_of THEN v.fixed_discount END,
 CASE WHEN v.valid_during @> p_as_of THEN v.percent_discount END,v.valid_during
 FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id IS NOT DISTINCT FROM p_tenant AND v.commercial_product_id=p_product
 AND v.module_id IS NULL AND v.period=p_period AND v.custom_days=p_days
 AND lower(v.valid_during)<=p_as_of ORDER BY v.revision DESC LIMIT 1;
END $product$;
ALTER FUNCTION platform.read_commercial_product_tariff(text,uuid,uuid,text,integer,date) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.read_commercial_product_tariff(text,uuid,uuid,text,integer,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.read_commercial_product_tariff(text,uuid,uuid,text,integer,date) TO upc_tariff_approver;

SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $test$
DECLARE p uuid:='c8200000-0000-4000-8000-000000000001';
 p2 uuid:='c8920000-0000-4000-8000-000000000002';
 a uuid:='c8000000-0000-4000-8000-000000000001'; b uuid:='c8000000-0000-4000-8000-000000000002';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; e date:=(d+interval '1 month')::date;
 req uuid:='c8930000-0000-4000-8000-000000000001'; g uuid; t uuid; z uuid;
BEGIN
 BEGIN
  PERFORM platform.append_commercial_product_tariff('tenant',NULL,p,'monthly',0,0,req,'known',1000,'IRR','toman',NULL,NULL,d,e,'Scope');
  RAISE EXCEPTION 'FAIL implicit global scope';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 g:=platform.append_commercial_product_tariff('global',NULL,p,'monthly',0,0,req,'known',1000,'IRR','toman',NULL,10,d,e,'Product base');
 IF platform.append_commercial_product_tariff('global',NULL,p,'monthly',0,0,req,'known',1000.0000,'IRR','toman',NULL,10,d,e,'Product base') IS DISTINCT FROM g
 THEN RAISE EXCEPTION 'FAIL product exact replay'; END IF;
 t:=platform.append_commercial_product_tariff('tenant',a,p,'monthly',0,0,req,'known',800,'IRR','toman',50,NULL,d,e,'Product override');
 z:=platform.append_commercial_product_tariff('tenant',b,p,'monthly',0,0,req,'known',0,'IRR','toman',NULL,NULL,d,e,'Product explicit zero');
 PERFORM platform.append_commercial_product_tariff('global',NULL,p2,'monthly',0,0,gen_random_uuid(),'known',2000,'IRR','toman',NULL,NULL,d,e,'Second product');
 IF g=t OR g=z OR t=z
 OR (SELECT amount FROM platform.read_commercial_product_tariff('global',NULL,p,'monthly',0,d)) IS DISTINCT FROM 1000::numeric
 OR (SELECT amount FROM platform.read_commercial_product_tariff('tenant',a,p,'monthly',0,d)) IS DISTINCT FROM 800::numeric
 OR (SELECT amount FROM platform.read_commercial_product_tariff('tenant',b,p,'monthly',0,d)) IS DISTINCT FROM 0::numeric
 OR (SELECT amount FROM platform.read_commercial_product_tariff('global',NULL,p2,'monthly',0,d)) IS DISTINCT FROM 2000::numeric
 OR (SELECT amount FROM platform.read_global_module_tariff(p,'monthly',0,d)) IS DISTINCT FROM 304::numeric
 OR (SELECT amount FROM platform.read_tenant_tariff(a,p,'monthly',0,d)) IS DISTINCT FROM 158::numeric
 OR EXISTS(SELECT 1 FROM platform.read_commercial_product_tariff('tenant',a,p2,'monthly',0,d))
 THEN RAISE EXCEPTION 'FAIL typed product/module or tenant scope'; END IF;
 BEGIN
  PERFORM platform.append_global_module_tariff(p,'monthly',0,3,req,'known',1000,'IRR','toman',NULL,10,d,e,'Product base');
  RAISE EXCEPTION 'FAIL cross-kind request replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM platform.append_commercial_product_tariff('global',NULL,gen_random_uuid(),'monthly',0,0,gen_random_uuid(),'known',100,'IRR','toman',NULL,NULL,d,e,'Missing product');
  RAISE EXCEPTION 'FAIL noncanonical product';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  PERFORM platform.append_commercial_product_tariff('global',NULL,p,'monthly',0,0,gen_random_uuid(),'known',900,'IRR','toman',NULL,NULL,d,e,'Stale');
  RAISE EXCEPTION 'FAIL stale product';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  PERFORM platform.append_commercial_product_tariff('global',NULL,p,'monthly',0,0,req,'known',1001,'IRR','toman',NULL,10,d,e,'Product base');
  RAISE EXCEPTION 'FAIL changed product replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 IF (SELECT price_state FROM platform.read_commercial_product_tariff('global',NULL,p,'monthly',0,e)) IS DISTINCT FROM 'expired'
 THEN RAISE EXCEPTION 'FAIL expired product'; END IF;
 RAISE NOTICE 'PASS typed product/module separation even with same UUID, global and per-tenant product prices, explicit zero, independent products, exact replay, cross-kind conflict, unknown FK and stale denial';
END $test$;
RESET SESSION AUTHORIZATION;
REVOKE upc_global_tariff_approver FROM upc_tariff_fixture_admin;
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $$ DECLARE p uuid:='c8200000-0000-4000-8000-000000000001'; d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; BEGIN
 BEGIN
  PERFORM platform.append_commercial_product_tariff('global',NULL,p,'monthly',0,1,gen_random_uuid(),'known',900,'IRR','toman',NULL,NULL,d,(d+interval '1 month')::date,'No authority');
  RAISE EXCEPTION 'FAIL missing global role';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM platform.read_commercial_product_tariff('global',NULL,p,'monthly',0,d);
  RAISE EXCEPTION 'FAIL missing global read role';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
GRANT upc_global_tariff_approver TO upc_tariff_fixture_admin;
SET SESSION AUTHORIZATION upc_tariff_fixture_tenant;
DO $$ BEGIN
 BEGIN
  PERFORM platform.read_commercial_product_tariff('tenant','c8000000-0000-4000-8000-000000000001','c8200000-0000-4000-8000-000000000001','monthly',0,current_date);
  RAISE EXCEPTION 'FAIL tenant privilege';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM count(*) FROM platform.commercial_products;
  RAISE EXCEPTION 'FAIL tenant registry access';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
CREATE FUNCTION ops.product_tariff_fixture_reject() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN IF NEW.tenant_id IS NULL THEN RAISE EXCEPTION 'Synthetic product audit failure'; END IF; RETURN NEW; END $$;
CREATE TRIGGER product_tariff_fixture_reject BEFORE INSERT ON ops.audit_events FOR EACH ROW EXECUTE FUNCTION ops.product_tariff_fixture_reject();
SET SESSION AUTHORIZATION upc_tariff_fixture_admin;
DO $$ DECLARE d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date+1; BEGIN
 BEGIN
  PERFORM platform.append_commercial_product_tariff('global',NULL,'c8200000-0000-4000-8000-000000000001','monthly',0,1,
   'c8930000-0000-4000-8000-000000000099','known',1100,'IRR','toman',NULL,NULL,d,(d+interval '1 month')::date,'Failed audit');
  RAISE EXCEPTION 'FAIL synthetic audit did not reject';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Synthetic product audit failure' THEN RAISE; END IF; END;
END $$;
RESET SESSION AUTHORIZATION;
DROP TRIGGER product_tariff_fixture_reject ON ops.audit_events;
DROP FUNCTION ops.product_tariff_fixture_reject();
DO $$ BEGIN
 IF (SELECT count(*) FROM platform.tenant_tariff_versions)<>20
 OR (SELECT count(*) FROM platform.tenant_tariff_versions WHERE commercial_product_id IS NOT NULL)<>4
 OR (SELECT count(*) FROM ops.audit_events)<>(SELECT count(*)+4 FROM before_audits)
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions WHERE request_id='c8930000-0000-4000-8000-000000000099')
 OR EXISTS(SELECT row FROM before_versions EXCEPT SELECT to_jsonb(v) FROM platform.tenant_tariff_versions v WHERE commercial_product_id IS NULL)
 OR EXISTS(SELECT to_jsonb(v) FROM platform.tenant_tariff_versions v WHERE commercial_product_id IS NULL EXCEPT SELECT row FROM before_versions)
 OR EXISTS(SELECT row FROM before_audits EXCEPT SELECT to_jsonb(a) FROM ops.audit_events a)
 OR EXISTS(SELECT 1 FROM platform.tenant_tariff_versions v WHERE commercial_product_id IS NOT NULL
 AND (SELECT count(*) FROM ops.audit_events a WHERE a.tenant_id IS NOT DISTINCT FROM v.tenant_id AND a.entity_id=v.version_id
 AND a.actor_user_id=v.recorded_by AND a.event_type='tariff-version-appended' AND a.entity_type='platform.tenant_tariff_versions')<>1)
 OR (SELECT snapshot FROM before_history) IS DISTINCT FROM (SELECT snapshot FROM historical)
 THEN RAISE EXCEPTION 'FAIL product audit, rollback or unchanged historical facts'; END IF;
 RAISE NOTICE 'PASS product authority and shared audit rollback, original module catalog, tariff versions, audits, billing and grants unchanged';
END $$;
ROLLBACK;
