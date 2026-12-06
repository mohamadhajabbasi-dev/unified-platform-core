\set ON_ERROR_STOP on
-- REVIEW-129: actual link/update/revision SECURITY DEFINER paths, independent of
-- read-only historical access. Transaction-local hypothesis, not adoption.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regprocedure('iam.current_member_permissions()') IS NULL
 OR EXISTS(SELECT 1 FROM core.tenants WHERE tenant_id='b0000000-0000-0000-0000-000000000003')
 THEN RAISE EXCEPTION 'Disposable executor expiry baseline required'; END IF;
END $$;
CREATE ROLE upc_expired_executor_fixture LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_expired_executor_fixture;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('b0000000-0000-0000-0000-000000000003','executor-expiry-c','Synthetic C');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('b1000000-0000-0000-0000-000000000099','test','combined-metadata-peer');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.db_principals VALUES
 ('upc_expired_executor_fixture','b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000031','executor-expiry-fixture');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles
 CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','crm.read','crm.tags.read','crm.tags.write','content.read','content.write','content.revisions.read','content.revisions.capture','sales.read','sales.shipping.write','platform.billing.read']) p
 WHERE role_key='executor-expiry-fixture';
INSERT INTO iam.membership_roles VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000031');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'executor-expired-c',d-30,d,'Synthetic expired C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','crm','content','sales'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
  PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
 END LOOP;
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','executor-expired-c-paid',1000,'IRR',clock_timestamp());
END $test$;
RESET SESSION AUTHORIZATION;

-- Synthetic parents only; establish historical facts through real runtime APIs.
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000001','Synthetic C1'),
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000002','Synthetic C2');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000003','Synthetic product','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000004','d1290000-0000-4000-8000-000000000003','syn-129-1','Synthetic V1'),
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000005','d1290000-0000-4000-8000-000000000003','syn-129-2','Synthetic V2');
INSERT INTO content.articles(tenant_id,article_id,slug,title,body) VALUES
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000006','synthetic-129-a','Synthetic A','Initial body'),
 ('b0000000-0000-0000-0000-000000000003','d1290000-0000-4000-8000-000000000007','synthetic-129-b','Synthetic B','Second body');
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $baseline$
DECLARE attr uuid; tag uuid; a uuid; b uuid; c uuid; m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','crm','content','sales'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m)
  THEN RAISE EXCEPTION 'FAIL expired fixture %',m; END IF;
 END LOOP;
 IF sales.register_shipping_method('history-method','Historical method') IS NULL THEN RAISE EXCEPTION 'FAIL historical shipping seed'; END IF;
 attr:=catalog.register_attribute_definition('history-color','Historical color');
 tag:=crm.register_customer_tag('history-tag','Historical tag');
 a:=catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Initial');
 b:=crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,true);
 c:=content.capture_article_revision('d1290000-0000-4000-8000-000000000006');
 IF a IS NULL OR b IS NULL OR c IS NULL THEN RAISE EXCEPTION 'FAIL baseline creation'; END IF;
 IF catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Historical') IS DISTINCT FROM a
 OR crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,false) IS DISTINCT FROM b
 OR content.capture_article_revision('d1290000-0000-4000-8000-000000000006') IS DISTINCT FROM c
 THEN RAISE EXCEPTION 'FAIL baseline update/replay'; END IF;
 IF (SELECT value_text FROM catalog.variant_attribute_values WHERE assignment_id=a)<>'Historical'
 OR (SELECT is_active FROM crm.customer_tag_links WHERE link_id=b) IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'FAIL baseline persisted update'; END IF;
END $baseline$;
RESET SESSION AUTHORIZATION;

COMMIT;
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR to_regprocedure('iam.current_member_permissions()') IS NULL
 OR EXISTS(SELECT 1 FROM core.tenants WHERE tenant_id='b0000000-0000-0000-0000-000000000004') THEN RAISE EXCEPTION 'Independent expansion baseline required'; END IF;
END $$;
CREATE ROLE upc_metadata_expansion_d LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_metadata_expansion_d;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('b0000000-0000-0000-0000-000000000004','metadata-expansion-d','Synthetic D');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('b1000000-0000-0000-0000-000000000098','test','metadata-expansion-d');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('b0000000-0000-0000-0000-000000000004','b1000000-0000-0000-0000-000000000098');
INSERT INTO iam.db_principals VALUES('upc_metadata_expansion_d','b0000000-0000-0000-0000-000000000004','b1000000-0000-0000-0000-000000000098');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES('b0000000-0000-0000-0000-000000000004','b4000000-0000-0000-0000-000000000032','metadata-expansion-d');
INSERT INTO iam.role_grants SELECT 'b0000000-0000-0000-0000-000000000004'::uuid,'b4000000-0000-0000-0000-000000000032'::uuid,p FROM unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.reorder.write','crm.engagement.read','crm.engagement.write','crm.sla.read','crm.sla.write','sales.read','sales.shipping_zones.write','platform.billing.read']) p;
INSERT INTO iam.membership_roles VALUES('b0000000-0000-0000-0000-000000000004','b1000000-0000-0000-0000-000000000098','b4000000-0000-0000-0000-000000000032');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $seed$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000004'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'expansion-expired-d',d-30,d,'Synthetic expired D',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
  PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
 END LOOP;
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','expansion-expired-paid',1000,'IRR',clock_timestamp());
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.categories(tenant_id,category_id,name) VALUES('b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000001','Expansion parent'),('b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000002','Expansion child');
INSERT INTO catalog.products(tenant_id,product_id,name,kind) VALUES('b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000003','Expansion physical','physical');
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name) VALUES('b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000004','d1300000-0000-4000-8000-000000000003','expansion-1','Expansion V1'),('b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000005','d1300000-0000-4000-8000-000000000003','expansion-2','Expansion V2');
INSERT INTO inventory.warehouses(tenant_id,warehouse_id,warehouse_key,name) VALUES('b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000006','expansion-wh','Expansion warehouse');
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $seed$
DECLARE m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m) THEN RAISE EXCEPTION 'Invalid expired D baseline'; END IF;
 END LOOP;
 IF catalog.set_category_parent('d1300000-0000-4000-8000-000000000002','d1300000-0000-4000-8000-000000000001') IS NULL
 OR catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000004','EXP-HISTORY') IS NULL
 OR inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000004',2,7) IS NULL
 OR crm.register_sla_policy('history-sla',5,10) IS NULL
 OR sales.register_shipping_zone('history-zone','Historical zone') IS NULL
 THEN RAISE EXCEPTION 'Unexpected baseline: five expired operations'; END IF;
END $seed$;
RESET SESSION AUTHORIZATION;
COMMIT;
\echo OBSERVED expired approved D admits five existing writers before expansion

\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR NOT EXISTS(SELECT 1 FROM core.tenants WHERE tenant_id='b0000000-0000-0000-0000-000000000004') THEN RAISE EXCEPTION 'Invalid shared baseline'; END IF;
END $$;
INSERT INTO iam.role_grants VALUES('b0000000-0000-0000-0000-000000000004','b4000000-0000-0000-0000-000000000032','crm.queues.write'),('b0000000-0000-0000-0000-000000000004','b4000000-0000-0000-0000-000000000032','catalog.price.write');
INSERT INTO crm.support_tickets(tenant_id,ticket_id,ticket_key,subject) VALUES('b0000000-0000-0000-0000-000000000004','d1310000-0000-4000-8000-000000000001','shared-existing','Synthetic existing ticket');
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $$ BEGIN
 IF platform.has_paid_entitlement('crm') OR platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('crm') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'Invalid expired fixture'; END IF;
 IF crm.register_service_queue('shared-history','Historical queue') IS NULL THEN RAISE EXCEPTION 'Baseline queue denied'; END IF;
END $$;
SAVEPOINT observe_lists;
SELECT catalog.initialize_standard_prices('IRR');
DO $$ BEGIN IF (SELECT count(*) FROM catalog.price_lists WHERE list_key IN ('original','discounted','colleague','wholesale'))<>4 THEN RAISE EXCEPTION 'Baseline initialization denied'; END IF; END $$;
ROLLBACK TO SAVEPOINT observe_lists;
INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name) VALUES('b0000000-0000-0000-0000-000000000004','original','IRR','Historical original');
INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during)
 SELECT 'b0000000-0000-0000-0000-000000000004','d1300000-0000-4000-8000-000000000004',price_list_id,1000,tstzrange('2020-01-01 00:00+00',NULL,'[)') FROM catalog.price_lists WHERE list_key='original';
RESET SESSION AUTHORIZATION;
COMMIT;
\echo OBSERVED expired approved D admits both creation functions

