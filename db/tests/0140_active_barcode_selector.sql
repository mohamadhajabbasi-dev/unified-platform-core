\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_barcode_pair_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_barcode_pair_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_barcode_pair_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_barcode_pair_admin;
GRANT upc_runtime TO upc_barcode_pair_a,upc_barcode_pair_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('e1400000-0000-4000-8000-000000000001','barcode-pair-a','Synthetic A'),('e1400000-0000-4000-8000-000000000002','barcode-pair-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('e1400000-0000-4000-8000-000000000011','test','barcode-pair-a'),('e1400000-0000-4000-8000-000000000012','test','barcode-pair-b'),('e1400000-0000-4000-8000-000000000013','test','barcode-pair-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_barcode_pair_admin','e1400000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000011'),('e1400000-0000-4000-8000-000000000002','e1400000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_barcode_pair_a','e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000011'),('upc_barcode_pair_b','e1400000-0000-4000-8000-000000000002','e1400000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('e1400000-0000-4000-8000-000000000001','barcode-pair-writer'),('e1400000-0000-4000-8000-000000000002','barcode-pair-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.warehouse.write','content.read','content.write','platform.billing.read']) p WHERE role_key='barcode-pair-writer' AND tenant_id IN ('e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000002');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='barcode-pair-writer' AND m.tenant_id IN ('e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000002');
SET SESSION AUTHORIZATION upc_barcode_pair_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['e1400000-0000-4000-8000-000000000001'::uuid,'e1400000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'barcode-pair-initial',CASE WHEN t='e1400000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='e1400000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','barcode-pair-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('e1400000-0000-4000-8000-000000000001','Historical product','physical'),('e1400000-0000-4000-8000-000000000002','Historical product','physical');

INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,CASE WHEN tenant_id='e1400000-0000-4000-8000-000000000001' THEN 'e1400001-0000-4000-8000-000000000001'::uuid ELSE 'e1400001-0000-4000-8000-000000000002'::uuid END,product_id,'label-test','Variant'
 FROM catalog.products WHERE tenant_id IN ('e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000002');

SET SESSION AUTHORIZATION upc_barcode_pair_b;
DO $$ DECLARE l jsonb; a uuid; BEGIN
 IF NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL paid fixture'; END IF;
 a:=catalog.register_attribute_definition('barcode-color','Color');
 PERFORM catalog.set_variant_attribute_value('e1400001-0000-4000-8000-000000000002',a,'Synthetic blue');
 PERFORM catalog.register_variant_barcode('e1400001-0000-4000-8000-000000000002','001Ab');
 PERFORM catalog.register_variant_barcode('e1400001-0000-4000-8000-000000000002','002Ab');
 SELECT to_jsonb(x) INTO STRICT l FROM catalog.variant_label_by_barcode('001Ab') x;
 IF l IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.active_variant_label_by_barcode('001Ab') x)
 OR l IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.active_variant_label_by_barcode('002Ab') x)
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('1Ab'))
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001ab'))
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode(NULL))
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('missing')) THEN RAISE EXCEPTION 'FAIL exact active alias'; END IF;
 UPDATE catalog.variants SET is_active=false WHERE variant_id='e1400001-0000-4000-8000-000000000002';
 IF EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab'))
 OR NOT EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('001Ab') WHERE NOT variant_active AND product_active) THEN RAISE EXCEPTION 'FAIL inactive variant historical separation'; END IF;
 UPDATE catalog.variants SET is_active=true WHERE variant_id='e1400001-0000-4000-8000-000000000002';
 UPDATE catalog.products SET is_active=false WHERE product_id=(SELECT product_id FROM catalog.variants WHERE variant_id='e1400001-0000-4000-8000-000000000002');
 IF EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab'))
 OR NOT EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('001Ab') WHERE NOT product_active AND variant_active) THEN RAISE EXCEPTION 'FAIL inactive parent historical separation'; END IF;
 UPDATE catalog.products SET is_active=true WHERE product_id=(SELECT product_id FROM catalog.variants WHERE variant_id='e1400001-0000-4000-8000-000000000002');
 IF l IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.active_variant_label_by_barcode('001Ab') x) THEN RAISE EXCEPTION 'FAIL restored product activity'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
-- Test-only temporal fixture: move the synthetic paid term into the past.
-- Savepoint restores every financial fact; no runtime grant or policy is altered.
SAVEPOINT own_alias_expiry;
DO $expiry$ DECLARE d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; BEGIN
 UPDATE platform.subscriptions SET service_dates=daterange(d-30,d,'[)')
 WHERE tenant_id='e1400000-0000-4000-8000-000000000002' AND request_key='barcode-pair-initial';
 IF NOT FOUND THEN RAISE EXCEPTION 'FAIL expired own-alias fixture'; END IF;
END $expiry$;
SET SESSION AUTHORIZATION upc_barcode_pair_b;
DO $expiry$ BEGIN
 IF platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog')
 OR NOT EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('001Ab') WHERE product_active AND variant_active)
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab'))
 THEN RAISE EXCEPTION 'FAIL expired own alias vs historical read'; END IF;
END $expiry$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_admin;
DO $expiry$ DECLARE t uuid:='e1400000-0000-4000-8000-000000000002'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'barcode-pair-own-renewal',d,d+30,'Synthetic renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
END $expiry$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_b;
DO $expiry$ BEGIN
 IF platform.has_paid_entitlement('catalog')
 OR NOT EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('001Ab'))
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab')) THEN RAISE EXCEPTION 'FAIL unpaid own alias'; END IF;
END $expiry$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_admin;
DO $expiry$ DECLARE t uuid:='e1400000-0000-4000-8000-000000000002'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'barcode-pair-own-renewal',d,d+30,'Synthetic renewal',1000,'IRR');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','barcode-pair-own-renewal-paid-b',1000,'IRR',clock_timestamp());
END $expiry$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_b;
DO $expiry$ BEGIN
 IF NOT platform.has_paid_entitlement('catalog')
 OR NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab') WHERE variant_id='e1400001-0000-4000-8000-000000000002')
 OR (SELECT to_jsonb(x) FROM catalog.active_variant_label_by_barcode('001Ab') x) IS DISTINCT FROM (SELECT to_jsonb(x) FROM catalog.variant_label_by_barcode('001Ab') x)
 THEN RAISE EXCEPTION 'FAIL own alias paid renewal'; END IF;
END $expiry$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT own_alias_expiry;
RELEASE SAVEPOINT own_alias_expiry;
\echo PASS own historical barcode denied operationally at expiry and unpaid renewal; same alias available after payment
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_a;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog')
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab')) THEN RAISE EXCEPTION 'FAIL expired/foreign fixture'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_admin;
DO $$ DECLARE t uuid:='e1400000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'barcode-pair-renewal',d,d+30,'Synthetic renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','barcode-pair-renewal-paid-a',1000,'IRR',clock_timestamp());
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_a;
DO $$ BEGIN
 PERFORM catalog.register_variant_barcode('e1400001-0000-4000-8000-000000000001','001Ab');
 IF NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab') WHERE variant_id='e1400001-0000-4000-8000-000000000001')
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('002Ab')) THEN RAISE EXCEPTION 'FAIL tenant independent alias'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants g USING iam.roles r WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='e1400000-0000-4000-8000-000000000001' AND r.role_key='barcode-pair-writer' AND g.permission_key='catalog.write';
SET SESSION AUTHORIZATION upc_barcode_pair_a;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab')) THEN RAISE EXCEPTION 'FAIL reader'; END IF; END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants g USING iam.roles r WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='e1400000-0000-4000-8000-000000000001' AND r.role_key='barcode-pair-writer' AND g.permission_key='catalog.read';
SET SESSION AUTHORIZATION upc_barcode_pair_a;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab')) OR EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('001Ab')) THEN RAISE EXCEPTION 'FAIL denied reader'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_admin;
SELECT platform.record_module_decision('e1400000-0000-4000-8000-000000000002','catalog',false,NULL,'Synthetic disable');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_b;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab')) OR EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('001Ab')) THEN RAISE EXCEPTION 'FAIL disabled module'; END IF; END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_admin;
SELECT platform.record_module_decision('e1400000-0000-4000-8000-000000000002','catalog',true,NULL,'Synthetic enable');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_barcode_pair_b;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('001Ab') WHERE variant_id='e1400001-0000-4000-8000-000000000002') THEN RAISE EXCEPTION 'FAIL module restored'; END IF; END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM catalog.variant_barcodes WHERE tenant_id IN ('e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000002'))<>3
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='catalog.variant_barcodes' AND tenant_id IN ('e1400000-0000-4000-8000-000000000001','e1400000-0000-4000-8000-000000000002'))<>3
 OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='catalog.active_variant_label_by_barcode(text)'::regprocedure AND NOT p.prosecdef AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR NOT has_function_privilege('upc_runtime','catalog.active_variant_label_by_barcode(text)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid='catalog.active_variant_label_by_barcode(text)'::regprocedure AND a.grantee=0 AND a.privilege_type='EXECUTE')
 THEN RAISE EXCEPTION 'FAIL alias count/audit/invoker ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS active barcode selector exact aliases, historical inactive flags, paid renewal, tenant and read/module gates
