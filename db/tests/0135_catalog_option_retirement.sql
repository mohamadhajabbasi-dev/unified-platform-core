\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_retire_pair_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_retire_pair_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_retire_pair_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_retire_pair_admin;
GRANT upc_runtime TO upc_retire_pair_a,upc_retire_pair_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('d1390000-0000-4000-8000-000000000001','retire-pair-a','Synthetic A'),('d1390000-0000-4000-8000-000000000002','retire-pair-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('d1390000-0000-4000-8000-000000000011','test','retire-pair-a'),('d1390000-0000-4000-8000-000000000012','test','retire-pair-b'),('d1390000-0000-4000-8000-000000000013','test','retire-pair-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_retire_pair_admin','d1390000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('d1390000-0000-4000-8000-000000000001','d1390000-0000-4000-8000-000000000011'),('d1390000-0000-4000-8000-000000000002','d1390000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_retire_pair_a','d1390000-0000-4000-8000-000000000001','d1390000-0000-4000-8000-000000000011'),('upc_retire_pair_b','d1390000-0000-4000-8000-000000000002','d1390000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('d1390000-0000-4000-8000-000000000001','retire-pair-writer'),('d1390000-0000-4000-8000-000000000002','retire-pair-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.warehouse.write','content.read','content.write','platform.billing.read']) p WHERE role_key='retire-pair-writer' AND tenant_id IN ('d1390000-0000-4000-8000-000000000001','d1390000-0000-4000-8000-000000000002');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='retire-pair-writer' AND m.tenant_id IN ('d1390000-0000-4000-8000-000000000001','d1390000-0000-4000-8000-000000000002');
SET SESSION AUTHORIZATION upc_retire_pair_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['d1390000-0000-4000-8000-000000000001'::uuid,'d1390000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'retire-pair-initial',CASE WHEN t='d1390000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='d1390000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','retire-pair-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1390000-0000-4000-8000-000000000001','Historical product','physical'),('d1390000-0000-4000-8000-000000000002','Historical product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1390000-0000-4000-8000-000000000001','master-history','Historical warehouse'),('d1390000-0000-4000-8000-000000000002','master-history','Historical warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1390000-0000-4000-8000-000000000001','master-history','Historical article','Synthetic'),('d1390000-0000-4000-8000-000000000002','master-history','Historical article','Synthetic');

INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,CASE WHEN tenant_id='d1390000-0000-4000-8000-000000000001' THEN 'd1400000-0000-4000-8000-000000000001'::uuid ELSE 'd1400000-0000-4000-8000-000000000002'::uuid END,product_id,'label-test','Variant'
 FROM catalog.products WHERE tenant_id IN ('d1390000-0000-4000-8000-000000000001','d1390000-0000-4000-8000-000000000002');

SET SESSION AUTHORIZATION upc_retire_pair_b;
SELECT catalog.register_attribute_definition('old-color','Historical color') AS old_attribute \gset
SELECT catalog.set_variant_attribute_value('d1400000-0000-4000-8000-000000000002',:'old_attribute','Legacy free text');
SELECT catalog.register_variant_barcode('d1400000-0000-4000-8000-000000000002','000741');
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,'d1410000-0000-4000-8000-000000000002',product_id,'retirement-new','New variant'
 FROM catalog.variants WHERE tenant_id='d1390000-0000-4000-8000-000000000002' AND variant_id='d1400000-0000-4000-8000-000000000002';
SET SESSION AUTHORIZATION upc_retire_pair_b;
DO $$
DECLARE a uuid; v uuid:='d1400000-0000-4000-8000-000000000002'; v2 uuid:='d1410000-0000-4000-8000-000000000002'; x uuid; oldrow jsonb; oldlabel jsonb;
BEGIN
 a:=catalog.register_attribute_definition('retirement-color','Retirement color','option',ARRAY['Black','White']);
 x:=catalog.set_variant_attribute_value(v,a,'Black');
 SELECT to_jsonb(t) INTO STRICT oldrow FROM catalog.variant_attribute_values t WHERE assignment_id=x;
 SELECT to_jsonb(t) INTO STRICT oldlabel FROM catalog.variant_label_data(v) t;
 IF catalog.retire_attribute_option('retirement-color','Black') IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL retire'; END IF;
 IF catalog.retire_attribute_option('retirement-color','Black') IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL retirement replay'; END IF;
 IF catalog.set_variant_attribute_value(v,a,'Black') IS DISTINCT FROM x THEN RAISE EXCEPTION 'FAIL historical replay ID'; END IF;
 IF oldrow IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_attribute_values t WHERE assignment_id=x)
 OR oldlabel IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_label_data(v) t) THEN RAISE EXCEPTION 'FAIL historical assignment or label'; END IF;
 BEGIN PERFORM catalog.set_variant_attribute_value(v2,a,'Black'); RAISE EXCEPTION 'FAIL retired new assignment'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF catalog.set_variant_attribute_value(v,a,'White') IS DISTINCT FROM x THEN RAISE EXCEPTION 'FAIL active replacement'; END IF;
 BEGIN PERFORM catalog.set_variant_attribute_value(v,a,'Black'); RAISE EXCEPTION 'FAIL retired reassignment'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.retire_attribute_option('retirement-color','Missing'); RAISE EXCEPTION 'FAIL unknown retirement'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.retire_attribute_option('old-color','Black'); RAISE EXCEPTION 'FAIL text retirement'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN UPDATE catalog.attribute_definitions SET retired_options=ARRAY[]::text[] WHERE attribute_id=a; RAISE EXCEPTION 'FAIL direct edit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF catalog.extend_attribute_options('retirement-color',ARRAY['Black','White'],ARRAY['Black','White','Blue']) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL extension return ID'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.attribute_definitions WHERE attribute_id=a AND retired_options=ARRAY['Black'] AND allowed_options=ARRAY['Black','White','Blue']) THEN RAISE EXCEPTION 'FAIL extension compatibility'; END IF;
 PERFORM catalog.set_variant_attribute_value(v2,a,'Blue');
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_retire_pair_a;
DO $$ BEGIN
 BEGIN PERFORM catalog.retire_attribute_option('retirement-color','Black'); RAISE EXCEPTION 'FAIL expired retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events e JOIN catalog.attribute_definitions d ON d.tenant_id=e.tenant_id AND d.attribute_id=e.entity_id WHERE d.attribute_key='retirement-color' AND e.entity_type='catalog.attribute_definitions' AND e.event_type='update')<>2
 OR has_column_privilege('upc_runtime','catalog.attribute_definitions','retired_options','UPDATE')
 THEN RAISE EXCEPTION 'FAIL audit or ACL'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_retire_pair_b;
SELECT catalog.register_attribute_definition('selector-colors','Selector colors','option',ARRAY['Black','White','Blue']) AS b_attribute \gset
SELECT catalog.set_variant_attribute_value('d1400000-0000-4000-8000-000000000002',:'b_attribute','Black');
SELECT catalog.retire_attribute_option('selector-colors','Black');
DO $$ DECLARE a uuid; BEGIN
 SELECT attribute_id INTO STRICT a FROM catalog.attribute_definitions WHERE attribute_key='selector-colors';
 IF (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(a)) IS DISTINCT FROM ARRAY['White','Blue']
 OR (SELECT array_agg(option_order ORDER BY option_order) FROM catalog.active_attribute_options(a)) IS DISTINCT FROM ARRAY[2,3]::bigint[]
 THEN RAISE EXCEPTION 'FAIL selector active options/order'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variant_label_data('d1400000-0000-4000-8000-000000000002') l WHERE l.attributes @> '[{"key":"selector-colors","value":"Black"}]'::jsonb) THEN RAISE EXCEPTION 'FAIL historical label after selector filtering'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.active_attribute_options(NULL)) THEN RAISE EXCEPTION 'FAIL null option selector'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SELECT set_config('upc_test.retire_pair_b',:'b_attribute',true);
SET SESSION AUTHORIZATION upc_retire_pair_a;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL expired fixture'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.retire_pair_b')::uuid)) THEN RAISE EXCEPTION 'FAIL foreign selector'; END IF;
 BEGIN PERFORM catalog.retire_attribute_option('selector-colors','White'); RAISE EXCEPTION 'FAIL expired retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_retire_pair_admin;
DO $$ DECLARE t uuid:='d1390000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'retire-pair-renewal',d,d+30,'Synthetic selector renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_retire_pair_a;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL unpaid fixture'; END IF;
 BEGIN PERFORM catalog.retire_attribute_option('selector-colors','White'); RAISE EXCEPTION 'FAIL unpaid retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_retire_pair_admin;
DO $$ DECLARE t uuid:='d1390000-0000-4000-8000-000000000001'; s uuid; i uuid; BEGIN
 -- Resolve the exact renewal invoice through idempotent public creation APIs, not a second master.
 s:=platform.create_subscription(t,'retire-pair-renewal',(statement_timestamp() AT TIME ZONE 'UTC')::date,(statement_timestamp() AT TIME ZONE 'UTC')::date+30,'Synthetic selector renewal',1000,'IRR');
 i:=platform.issue_subscription_invoice(t,s,(statement_timestamp() AT TIME ZONE 'UTC')::date+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','retire-pair-renewal-paid-a',1000,'IRR',clock_timestamp());
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_retire_pair_a;
SELECT catalog.register_attribute_definition('selector-colors','Selector colors','option',ARRAY['Black','White','Blue']) AS a_attribute \gset
SELECT catalog.retire_attribute_option('selector-colors','White');
DO $$ DECLARE a uuid; BEGIN
 IF NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL paid renewal'; END IF;
 SELECT attribute_id INTO STRICT a FROM catalog.attribute_definitions WHERE attribute_key='selector-colors';
 IF a=current_setting('upc_test.retire_pair_b')::uuid
 OR (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(a)) IS DISTINCT FROM ARRAY['Black','Blue']
 OR EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.retire_pair_b')::uuid)) THEN RAISE EXCEPTION 'FAIL tenant independent options'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SELECT set_config('upc_test.retire_pair_a',:'a_attribute',true);
-- Read-only role retains selector access but cannot retire an option.
DELETE FROM iam.role_grants g USING iam.roles r
 WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='d1390000-0000-4000-8000-000000000001'
 AND r.role_key='retire-pair-writer' AND g.permission_key='catalog.write';
SET SESSION AUTHORIZATION upc_retire_pair_a;
DO $$ BEGIN
 IF (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(current_setting('upc_test.retire_pair_a')::uuid)) IS DISTINCT FROM ARRAY['Black','Blue'] THEN RAISE EXCEPTION 'FAIL reader selector'; END IF;
 BEGIN PERFORM catalog.retire_attribute_option('selector-colors','Blue'); RAISE EXCEPTION 'FAIL read-only retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants g USING iam.roles r
 WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='d1390000-0000-4000-8000-000000000001'
 AND r.role_key='retire-pair-writer' AND g.permission_key='catalog.read';
SET SESSION AUTHORIZATION upc_retire_pair_a;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.retire_pair_a')::uuid)) THEN RAISE EXCEPTION 'FAIL denied catalog read'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_retire_pair_b;
DO $$ BEGIN
 IF (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(current_setting('upc_test.retire_pair_b')::uuid)) IS DISTINCT FROM ARRAY['White','Blue']
 OR EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.retire_pair_a')::uuid)) THEN RAISE EXCEPTION 'FAIL B changed by A'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='catalog.active_attribute_options(uuid)'::regprocedure AND NOT p.prosecdef AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid='catalog.active_attribute_options(uuid)'::regprocedure AND a.grantee=0 AND a.privilege_type='EXECUTE')
 THEN RAISE EXCEPTION 'FAIL selector ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS retirement and active selector paired acceptance, tenant isolation, paid renewal and historical label preservation
