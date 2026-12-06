\set ON_ERROR_STOP on
BEGIN;
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.register_attribute_definition('selector-colors','Selector colors','option',ARRAY['Black','White','Blue']) AS b_attribute \gset
SELECT catalog.set_variant_attribute_value('d1350000-0000-4000-8000-000000000002',:'b_attribute','Black');
SELECT catalog.retire_attribute_option('selector-colors','Black');
DO $$ DECLARE a uuid; BEGIN
 SELECT attribute_id INTO STRICT a FROM catalog.attribute_definitions WHERE attribute_key='selector-colors';
 IF (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(a)) IS DISTINCT FROM ARRAY['White','Blue']
 OR (SELECT array_agg(option_order ORDER BY option_order) FROM catalog.active_attribute_options(a)) IS DISTINCT FROM ARRAY[2,3]::bigint[]
 THEN RAISE EXCEPTION 'FAIL selector active options/order'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variant_label_data('d1350000-0000-4000-8000-000000000002') l WHERE l.attributes @> '[{"key":"selector-colors","value":"Black"}]'::jsonb) THEN RAISE EXCEPTION 'FAIL historical label after selector filtering'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.active_attribute_options(NULL)) THEN RAISE EXCEPTION 'FAIL null option selector'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SELECT set_config('upc_test.selector_b',:'b_attribute',true);
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL expired fixture'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.selector_b')::uuid)) THEN RAISE EXCEPTION 'FAIL foreign selector'; END IF;
 BEGIN PERFORM catalog.retire_attribute_option('selector-colors','White'); RAISE EXCEPTION 'FAIL expired retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_admin;
DO $$ DECLARE t uuid:='d1340000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'selector-renewal',d,d+30,'Synthetic selector renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL unpaid fixture'; END IF;
 BEGIN PERFORM catalog.retire_attribute_option('selector-colors','White'); RAISE EXCEPTION 'FAIL unpaid retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_admin;
DO $$ DECLARE t uuid:='d1340000-0000-4000-8000-000000000001'; s uuid; i uuid; BEGIN
 -- Resolve the exact renewal invoice through idempotent public creation APIs, not a second master.
 s:=platform.create_subscription(t,'selector-renewal',(statement_timestamp() AT TIME ZONE 'UTC')::date,(statement_timestamp() AT TIME ZONE 'UTC')::date+30,'Synthetic selector renewal',1000,'IRR');
 i:=platform.issue_subscription_invoice(t,s,(statement_timestamp() AT TIME ZONE 'UTC')::date+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','selector-renewal-paid-a',1000,'IRR',clock_timestamp());
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
SELECT catalog.register_attribute_definition('selector-colors','Selector colors','option',ARRAY['Black','White','Blue']) AS a_attribute \gset
SELECT catalog.retire_attribute_option('selector-colors','White');
DO $$ DECLARE a uuid; BEGIN
 IF NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'FAIL paid renewal'; END IF;
 SELECT attribute_id INTO STRICT a FROM catalog.attribute_definitions WHERE attribute_key='selector-colors';
 IF a=current_setting('upc_test.selector_b')::uuid
 OR (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(a)) IS DISTINCT FROM ARRAY['Black','Blue']
 OR EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.selector_b')::uuid)) THEN RAISE EXCEPTION 'FAIL tenant independent options'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SELECT set_config('upc_test.selector_a',:'a_attribute',true);
-- Read-only role retains selector access but cannot retire an option.
DELETE FROM iam.role_grants g USING iam.roles r
 WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='d1340000-0000-4000-8000-000000000001'
 AND r.role_key='typed-upgrader' AND g.permission_key='catalog.write';
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
DO $$ BEGIN
 IF (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(current_setting('upc_test.selector_a')::uuid)) IS DISTINCT FROM ARRAY['Black','Blue'] THEN RAISE EXCEPTION 'FAIL reader selector'; END IF;
 BEGIN PERFORM catalog.retire_attribute_option('selector-colors','Blue'); RAISE EXCEPTION 'FAIL read-only retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants g USING iam.roles r
 WHERE g.tenant_id=r.tenant_id AND g.role_id=r.role_id AND r.tenant_id='d1340000-0000-4000-8000-000000000001'
 AND r.role_key='typed-upgrader' AND g.permission_key='catalog.read';
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.selector_a')::uuid)) THEN RAISE EXCEPTION 'FAIL denied catalog read'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
DO $$ BEGIN
 IF (SELECT array_agg(option_value ORDER BY option_order) FROM catalog.active_attribute_options(current_setting('upc_test.selector_b')::uuid)) IS DISTINCT FROM ARRAY['White','Blue']
 OR EXISTS(SELECT 1 FROM catalog.active_attribute_options(current_setting('upc_test.selector_a')::uuid)) THEN RAISE EXCEPTION 'FAIL B changed by A'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='catalog.active_attribute_options(uuid)'::regprocedure AND NOT p.prosecdef AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=pg_catalog'])
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid='catalog.active_attribute_options(uuid)'::regprocedure AND a.grantee=0 AND a.privilege_type='EXECUTE')
 THEN RAISE EXCEPTION 'FAIL selector ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS active option selector, historical labels, expired/unpaid/renewed tenant, independent options, read-only and denied read
