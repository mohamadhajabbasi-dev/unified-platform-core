\set ON_ERROR_STOP on
-- Combined interaction acceptance on committed candidate; all test effects rolled back.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')<>6
 OR to_regclass('platform.tenant_module_price_quotes') IS NOT NULL
 THEN RAISE EXCEPTION 'Expected committed independent grouped candidate'; END IF;
END $$;
CREATE TEMP VIEW metadata_facts AS
 SELECT 'catalog.attribute_definitions' AS rel,t.tenant_id,to_jsonb(t) AS row FROM catalog.attribute_definitions t
 UNION ALL
 SELECT 'catalog.variant_attribute_values' AS rel,t.tenant_id,to_jsonb(t) AS row FROM catalog.variant_attribute_values t
 UNION ALL
 SELECT 'crm.customer_tags' AS rel,t.tenant_id,to_jsonb(t) AS row FROM crm.customer_tags t
 UNION ALL
 SELECT 'crm.customer_tag_links' AS rel,t.tenant_id,to_jsonb(t) AS row FROM crm.customer_tag_links t
 UNION ALL
 SELECT 'sales.shipping_methods' AS rel,t.tenant_id,to_jsonb(t) AS row FROM sales.shipping_methods t
 UNION ALL
 SELECT 'content.article_revisions' AS rel,t.tenant_id,to_jsonb(t) AS row FROM content.article_revisions t;
CREATE TEMP TABLE metadata_c_prior AS SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003';
CREATE TEMP TABLE metadata_c_audit_prior AS SELECT to_jsonb(e) AS row FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions');
DO $$ BEGIN
 IF (SELECT count(*) FROM metadata_c_prior)<>6 OR (SELECT count(*) FROM metadata_c_audit_prior)<>8
 THEN RAISE EXCEPTION 'FAIL six prior facts and eight audit rows'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $deny$
DECLARE attr uuid; tag uuid; n integer; m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales','content'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m)
  THEN RAISE EXCEPTION 'FAIL EXPIRED fixture %',m; END IF;
 END LOOP;
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='history-tag';
 FOR n IN 1..14 LOOP
  BEGIN
   CASE n
    WHEN 1 THEN PERFORM catalog.register_attribute_definition('history-color','Historical color');
    WHEN 2 THEN PERFORM catalog.register_attribute_definition('denied-color','Denied color');
    WHEN 3 THEN PERFORM crm.register_customer_tag('history-tag','Historical tag');
    WHEN 4 THEN PERFORM crm.register_customer_tag('denied-tag','Denied tag');
    WHEN 5 THEN PERFORM sales.register_shipping_method('history-method','Historical method');
    WHEN 6 THEN PERFORM sales.register_shipping_method('denied-method','Denied method');
    WHEN 7 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Historical');
    WHEN 8 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Denied change');
    WHEN 9 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'Denied new');
    WHEN 10 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,false);
    WHEN 11 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,true);
    WHEN 12 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true);
    WHEN 13 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000006');
    WHEN 14 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
   END CASE;
   RAISE EXCEPTION 'FAIL EXPIRED operation % admitted',n;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT count(*) FROM catalog.attribute_definitions)<>1 OR (SELECT count(*) FROM catalog.variant_attribute_values)<>1
 OR (SELECT count(*) FROM crm.customer_tags)<>1 OR (SELECT count(*) FROM crm.customer_tag_links)<>1
 OR (SELECT count(*) FROM sales.shipping_methods)<>1 OR (SELECT count(*) FROM content.article_revisions)<>1
 OR NOT iam.has_permission('catalog.write') OR NOT iam.has_permission('crm.tags.write')
 OR NOT EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL EXPIRED authorized history or IAM/billing'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003' EXCEPT ALL SELECT * FROM metadata_c_prior)
 UNION ALL (SELECT * FROM metadata_c_prior EXCEPT ALL SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003'))
 OR EXISTS((SELECT to_jsonb(e) FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions')
 EXCEPT ALL SELECT row FROM metadata_c_audit_prior)
 UNION ALL (SELECT row FROM metadata_c_audit_prior EXCEPT ALL
 SELECT to_jsonb(e) FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions')))
 THEN RAISE EXCEPTION 'FAIL EXPIRED denied mutation/audit'; END IF;
END $$;
\echo PASS EXPIRED: all 14 grouped operations denied with historical facts, IAM and billing retained

-- Tenant A activates its existing unpaid catalog term independently; tenant C remains expired.
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write']) p
 WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND role_key='billing-reader';
SELECT i.invoice_id AS a_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id)
 WHERE s.tenant_id='b0000000-0000-0000-0000-000000000001' AND s.request_key='menu-a' \gset
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000001',:'a_invoice','synthetic','platform','grouped-a-paid',1000,'IRR',clock_timestamp());
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000001','catalog',true,NULL,'Grouped independent paid A');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $a$
DECLARE own_attr uuid;
BEGIN
 IF NOT platform.has_paid_entitlement('catalog') OR NOT platform.module_enabled('catalog') THEN RAISE EXCEPTION 'FAIL paid A'; END IF;
 own_attr:=catalog.register_attribute_definition('history-color','Independent A');
 IF own_attr IS NULL OR (SELECT count(*) FROM catalog.attribute_definitions)<>1
 OR EXISTS(SELECT 1 FROM catalog.variant_attribute_values) THEN RAISE EXCEPTION 'FAIL A visibility'; END IF;
 BEGIN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',own_attr,'Foreign');
 RAISE EXCEPTION 'FAIL foreign variant accepted'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $a$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $$ BEGIN
 IF platform.has_paid_entitlement('catalog') OR (SELECT display_name FROM catalog.attribute_definitions WHERE attribute_key='history-color')<>'Historical color'
 THEN RAISE EXCEPTION 'FAIL paid A affected C'; END IF;
 BEGIN PERFORM catalog.register_attribute_definition('still-denied','Denied C');
 RAISE EXCEPTION 'FAIL paid A granted C'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
\echo PASS independent paid A and expired C; same key isolated and foreign variant rejected
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $renew$
DECLARE d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text;
BEGIN
 s:=platform.create_subscription('b0000000-0000-0000-0000-000000000003','grouped-renew-c',d,d+30,'Grouped synthetic renewal',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales','content'] LOOP
  PERFORM platform.specify_purchased_module('b0000000-0000-0000-0000-000000000003',s,m);
 END LOOP;
 PERFORM platform.issue_subscription_invoice('b0000000-0000-0000-0000-000000000003',s,d+7);
END $renew$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS c_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id)
 WHERE s.tenant_id='b0000000-0000-0000-0000-000000000003' AND s.request_key='grouped-renew-c' \gset
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $deny$
DECLARE attr uuid; tag uuid; n integer; m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales','content'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m)
  THEN RAISE EXCEPTION 'FAIL UNPAID fixture %',m; END IF;
 END LOOP;
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='history-tag';
 FOR n IN 1..14 LOOP
  BEGIN
   CASE n
    WHEN 1 THEN PERFORM catalog.register_attribute_definition('history-color','Historical color');
    WHEN 2 THEN PERFORM catalog.register_attribute_definition('denied-color','Denied color');
    WHEN 3 THEN PERFORM crm.register_customer_tag('history-tag','Historical tag');
    WHEN 4 THEN PERFORM crm.register_customer_tag('denied-tag','Denied tag');
    WHEN 5 THEN PERFORM sales.register_shipping_method('history-method','Historical method');
    WHEN 6 THEN PERFORM sales.register_shipping_method('denied-method','Denied method');
    WHEN 7 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Historical');
    WHEN 8 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Denied change');
    WHEN 9 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'Denied new');
    WHEN 10 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,false);
    WHEN 11 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,true);
    WHEN 12 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true);
    WHEN 13 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000006');
    WHEN 14 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
   END CASE;
   RAISE EXCEPTION 'FAIL UNPAID operation % admitted',n;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT count(*) FROM catalog.attribute_definitions)<>1 OR (SELECT count(*) FROM catalog.variant_attribute_values)<>1
 OR (SELECT count(*) FROM crm.customer_tags)<>1 OR (SELECT count(*) FROM crm.customer_tag_links)<>1
 OR (SELECT count(*) FROM sales.shipping_methods)<>1 OR (SELECT count(*) FROM content.article_revisions)<>1
 OR NOT iam.has_permission('catalog.write') OR NOT iam.has_permission('crm.tags.write')
 OR NOT EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL UNPAID authorized history or IAM/billing'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003' EXCEPT ALL SELECT * FROM metadata_c_prior)
 UNION ALL (SELECT * FROM metadata_c_prior EXCEPT ALL SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003'))
 OR EXISTS((SELECT to_jsonb(e) FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions')
 EXCEPT ALL SELECT row FROM metadata_c_audit_prior)
 UNION ALL (SELECT row FROM metadata_c_audit_prior EXCEPT ALL
 SELECT to_jsonb(e) FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions')))
 THEN RAISE EXCEPTION 'FAIL UNPAID denied mutation/audit'; END IF;
END $$;
\echo PASS UNPAID: all 14 grouped operations denied with historical facts, IAM and billing retained

SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000003',:'c_invoice','synthetic','platform','grouped-c-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $paid$
DECLARE old_attr uuid; old_tag uuid; attr uuid; tag uuid; method uuid; v uuid; l uuid; r uuid; m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales','content'] LOOP
  IF NOT platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m) THEN RAISE EXCEPTION 'FAIL paid C %',m; END IF;
 END LOOP;
 SELECT attribute_id INTO STRICT old_attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT old_tag FROM crm.customer_tags WHERE tag_key='history-tag';
 attr:=catalog.register_attribute_definition('renew-color','Renewed color');
 tag:=crm.register_customer_tag('renew-tag','Renewed tag');
 method:=sales.register_shipping_method('renew-method','Renewed method');
 IF attr IS NULL OR tag IS NULL OR method IS NULL OR attr=old_attr OR tag=old_tag
 OR catalog.register_attribute_definition('renew-color','Renewed color') IS DISTINCT FROM attr
 OR crm.register_customer_tag('renew-tag','Renewed tag') IS DISTINCT FROM tag
 OR sales.register_shipping_method('renew-method','Renewed method') IS DISTINCT FROM method
 THEN RAISE EXCEPTION 'FAIL paid metadata create/replay'; END IF;
 -- Newly gated parent creators and linked writers must interoperate in one transaction.
 IF catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',old_attr,'Renewed') IS NULL
 OR crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',old_tag,true) IS NULL
 OR content.capture_article_revision('d1290000-0000-4000-8000-000000000006') IS NULL
 THEN RAISE EXCEPTION 'FAIL paid historical update/replay'; END IF;
 v:=catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'New');
 l:=crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true);
 r:=content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
 IF v IS NULL OR l IS NULL OR r IS NULL
 OR catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'New') IS DISTINCT FROM v
 OR crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true) IS DISTINCT FROM l
 OR content.capture_article_revision('d1290000-0000-4000-8000-000000000007') IS DISTINCT FROM r
 THEN RAISE EXCEPTION 'FAIL paid linked create/replay'; END IF;
END $paid$;
RESET SESSION AUTHORIZATION;
CREATE TEMP TABLE metadata_paid_c AS SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003';
CREATE TEMP TABLE metadata_paid_audit AS SELECT to_jsonb(e) AS row FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000003','sales',false,NULL,'Grouped independent approval disable sales');
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000003','content',false,NULL,'Grouped independent approval disable content');
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND permission_key='crm.tags.write';
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $revoked$
DECLARE attr uuid; tag uuid;
BEGIN
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='renew-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='renew-tag';
 IF NOT platform.has_paid_entitlement('sales') OR platform.module_enabled('sales')
 OR NOT platform.has_paid_entitlement('content') OR platform.module_enabled('content')
 OR NOT platform.has_paid_entitlement('crm') OR NOT platform.module_enabled('crm') OR iam.has_permission('crm.tags.write')
 THEN RAISE EXCEPTION 'FAIL independent controls fixture'; END IF;
 BEGIN PERFORM crm.register_customer_tag('renew-tag','Renewed tag');
 RAISE EXCEPTION 'FAIL CRM revoked create/replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,false);
 RAISE EXCEPTION 'FAIL CRM revoked linked update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM sales.register_shipping_method('renew-method','Renewed method');
 RAISE EXCEPTION 'FAIL disabled sales'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
 RAISE EXCEPTION 'FAIL disabled content'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF catalog.register_attribute_definition('renew-color','Renewed color') IS DISTINCT FROM attr
 OR catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'New') IS NULL
 THEN RAISE EXCEPTION 'FAIL unrelated paid catalog'; END IF;
END $revoked$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003' EXCEPT ALL SELECT * FROM metadata_paid_c)
 UNION ALL (SELECT * FROM metadata_paid_c EXCEPT ALL SELECT * FROM metadata_facts WHERE tenant_id='b0000000-0000-0000-0000-000000000003'))
 OR EXISTS((SELECT to_jsonb(e) FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions')
 EXCEPT ALL SELECT row FROM metadata_paid_audit)
 UNION ALL (SELECT row FROM metadata_paid_audit EXCEPT ALL
 SELECT to_jsonb(e) FROM ops.audit_events e WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','catalog.variant_attribute_values','crm.customer_tags','crm.customer_tag_links','sales.shipping_methods','content.article_revisions')))
 OR (SELECT count(*) FROM metadata_paid_c)<>12
 OR EXISTS(SELECT rel FROM metadata_paid_c GROUP BY rel HAVING count(*)<>2)
 OR (SELECT count(*) FROM metadata_paid_audit)<>16
 OR EXISTS(SELECT row FROM metadata_c_audit_prior EXCEPT ALL SELECT row FROM metadata_paid_audit)
 THEN RAISE EXCEPTION 'FAIL grouped exact facts, audit or independent controls'; END IF;
END $$;
\echo PASS grouped paid parent/link composition and replay, independent approval/role denial, 12 facts and 16 audit rows
ROLLBACK;
\echo PASS combined test effects rolled back; committed candidate retained only in disposable CI

BEGIN;
CREATE TEMP VIEW expansion_facts AS
 SELECT 'catalog.categories'::text AS rel,to_jsonb(t) AS row FROM catalog.categories t WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL
 SELECT 'catalog.variant_barcodes'::text AS rel,to_jsonb(t) AS row FROM catalog.variant_barcodes t WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL
 SELECT 'inventory.reorder_policies'::text AS rel,to_jsonb(t) AS row FROM inventory.reorder_policies t WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL
 SELECT 'crm.sla_policies'::text AS rel,to_jsonb(t) AS row FROM crm.sla_policies t WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL
 SELECT 'sales.shipping_zones'::text AS rel,to_jsonb(t) AS row FROM sales.shipping_zones t WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL SELECT 'audit',to_jsonb(t) FROM ops.audit_events t WHERE tenant_id='b0000000-0000-0000-0000-000000000004' AND entity_type IN ('catalog.categories','catalog.variant_barcodes','inventory.reorder_policies','crm.sla_policies','sales.shipping_zones')
 UNION ALL SELECT 'outbox',to_jsonb(t) FROM ops.outbox_events t WHERE tenant_id='b0000000-0000-0000-0000-000000000004' AND event_kind='catalog.category.changed';
CREATE TEMP TABLE expansion_prior AS SELECT * FROM expansion_facts;
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $deny$
DECLARE m text; n integer;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m) THEN RAISE EXCEPTION 'Invalid EXPIRED fixture'; END IF;
 END LOOP;
 FOR n IN 1..11 LOOP
  BEGIN
   CASE n
    WHEN 1 THEN PERFORM catalog.set_category_parent('d1300000-0000-4000-8000-000000000002','d1300000-0000-4000-8000-000000000001');
    WHEN 2 THEN PERFORM catalog.set_category_parent('d1300000-0000-4000-8000-000000000002',NULL);
    WHEN 3 THEN PERFORM catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000004','EXP-HISTORY');
    WHEN 4 THEN PERFORM catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000005','EXP-NEW');
    WHEN 5 THEN PERFORM inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000004',2,7);
    WHEN 6 THEN PERFORM inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000004',3,8);
    WHEN 7 THEN PERFORM inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000005',3,8);
    WHEN 8 THEN PERFORM crm.register_sla_policy('history-sla',5,10);
    WHEN 9 THEN PERFORM crm.register_sla_policy('new-sla',6,12);
    WHEN 10 THEN PERFORM sales.register_shipping_zone('history-zone','Historical zone');
    WHEN 11 THEN PERFORM sales.register_shipping_zone('new-zone','New zone');
   END CASE;
   RAISE EXCEPTION 'FAIL EXPIRED operation % admitted',n;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT count(*) FROM catalog.categories)<>2 OR (SELECT count(*) FROM catalog.variant_barcodes)<>1
 OR (SELECT count(*) FROM inventory.reorder_policies)<>1 OR (SELECT count(*) FROM crm.sla_policies)<>1
 OR (SELECT count(*) FROM sales.shipping_zones)<>1 OR NOT iam.has_permission('catalog.write')
 OR NOT EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL EXPIRED history/IAM/billing'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM expansion_facts EXCEPT ALL SELECT * FROM expansion_prior) UNION ALL (SELECT * FROM expansion_prior EXCEPT ALL SELECT * FROM expansion_facts))
 THEN RAISE EXCEPTION 'FAIL EXPIRED target rows/audit/outbox changed'; END IF;
END $$;
\echo PASS EXPIRED: 11 expanded operations denied, history/IAM/billing and facts/audit/outbox retained

SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $renew$
DECLARE d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text;
BEGIN
 s:=platform.create_subscription('b0000000-0000-0000-0000-000000000004','expansion-renew-d',d,d+30,'Synthetic renewed D',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  PERFORM platform.specify_purchased_module('b0000000-0000-0000-0000-000000000004',s,m);
 END LOOP;
 PERFORM platform.issue_subscription_invoice('b0000000-0000-0000-0000-000000000004',s,d+7);
END $renew$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS renewal_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id)
 WHERE s.tenant_id='b0000000-0000-0000-0000-000000000004' AND s.request_key='expansion-renew-d' \gset
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $deny$
DECLARE m text; n integer;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m) THEN RAISE EXCEPTION 'Invalid UNPAID fixture'; END IF;
 END LOOP;
 FOR n IN 1..11 LOOP
  BEGIN
   CASE n
    WHEN 1 THEN PERFORM catalog.set_category_parent('d1300000-0000-4000-8000-000000000002','d1300000-0000-4000-8000-000000000001');
    WHEN 2 THEN PERFORM catalog.set_category_parent('d1300000-0000-4000-8000-000000000002',NULL);
    WHEN 3 THEN PERFORM catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000004','EXP-HISTORY');
    WHEN 4 THEN PERFORM catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000005','EXP-NEW');
    WHEN 5 THEN PERFORM inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000004',2,7);
    WHEN 6 THEN PERFORM inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000004',3,8);
    WHEN 7 THEN PERFORM inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000005',3,8);
    WHEN 8 THEN PERFORM crm.register_sla_policy('history-sla',5,10);
    WHEN 9 THEN PERFORM crm.register_sla_policy('new-sla',6,12);
    WHEN 10 THEN PERFORM sales.register_shipping_zone('history-zone','Historical zone');
    WHEN 11 THEN PERFORM sales.register_shipping_zone('new-zone','New zone');
   END CASE;
   RAISE EXCEPTION 'FAIL UNPAID operation % admitted',n;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT count(*) FROM catalog.categories)<>2 OR (SELECT count(*) FROM catalog.variant_barcodes)<>1
 OR (SELECT count(*) FROM inventory.reorder_policies)<>1 OR (SELECT count(*) FROM crm.sla_policies)<>1
 OR (SELECT count(*) FROM sales.shipping_zones)<>1 OR NOT iam.has_permission('catalog.write')
 OR NOT EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL UNPAID history/IAM/billing'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM expansion_facts EXCEPT ALL SELECT * FROM expansion_prior) UNION ALL (SELECT * FROM expansion_prior EXCEPT ALL SELECT * FROM expansion_facts))
 THEN RAISE EXCEPTION 'FAIL UNPAID target rows/audit/outbox changed'; END IF;
END $$;
\echo PASS UNPAID: 11 expanded operations denied, history/IAM/billing and facts/audit/outbox retained

SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000004',:'renewal_invoice','synthetic','platform','expansion-renew-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $paid$
DECLARE b uuid; r uuid; s uuid; z uuid; m text;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  IF NOT platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m) THEN RAISE EXCEPTION 'FAIL paid D'; END IF;
 END LOOP;
 IF catalog.set_category_parent('d1300000-0000-4000-8000-000000000002',NULL) IS DISTINCT FROM 'd1300000-0000-4000-8000-000000000002'::uuid
 OR catalog.set_category_parent('d1300000-0000-4000-8000-000000000002',NULL) IS DISTINCT FROM 'd1300000-0000-4000-8000-000000000002'::uuid
 OR inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000004',3,8) IS NULL
 THEN RAISE EXCEPTION 'FAIL paid update/replay'; END IF;
 b:=catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000005','EXP-NEW');
 r:=inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000005',3,8);
 s:=crm.register_sla_policy('new-sla',6,12);
 z:=sales.register_shipping_zone('new-zone','New zone');
 IF b IS NULL OR r IS NULL OR s IS NULL OR z IS NULL
 OR catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000005','EXP-NEW') IS DISTINCT FROM b
 OR inventory.set_reorder_policy('d1300000-0000-4000-8000-000000000006','d1300000-0000-4000-8000-000000000005',3,8) IS DISTINCT FROM r
 OR crm.register_sla_policy('new-sla',6,12) IS DISTINCT FROM s
 OR sales.register_shipping_zone('new-zone','New zone') IS DISTINCT FROM z
 THEN RAISE EXCEPTION 'FAIL paid new/replay'; END IF;
 BEGIN PERFORM catalog.register_variant_barcode('d1290000-0000-4000-8000-000000000004','EXP-FOREIGN');
 RAISE EXCEPTION 'FAIL foreign variant accepted'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $paid$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM expansion_facts WHERE rel='catalog.categories')<>2
 OR (SELECT count(*) FROM expansion_facts WHERE rel IN ('catalog.variant_barcodes','inventory.reorder_policies','crm.sla_policies','sales.shipping_zones'))<>8
 OR (SELECT count(*) FROM expansion_facts WHERE rel='audit')<>(SELECT count(*)+6 FROM expansion_prior WHERE rel='audit')
 OR (SELECT count(*) FROM expansion_facts WHERE rel='outbox')<>(SELECT count(*)+1 FROM expansion_prior WHERE rel='outbox')
 OR EXISTS(SELECT * FROM expansion_prior WHERE rel IN ('audit','outbox') EXCEPT ALL SELECT * FROM expansion_facts)
 THEN RAISE EXCEPTION 'FAIL expanded paid effects, exact audit or category outbox'; END IF;
END $$;
CREATE TEMP TABLE expansion_paid AS SELECT * FROM expansion_facts;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000004','sales',false,NULL,'Synthetic independent approval disable');
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000004' AND permission_key='crm.sla.write';
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $$ BEGIN
 BEGIN PERFORM sales.register_shipping_zone('new-zone','New zone'); RAISE EXCEPTION 'FAIL disabled sales'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.register_sla_policy('new-sla',6,12); RAISE EXCEPTION 'FAIL revoked CRM'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF catalog.register_variant_barcode('d1300000-0000-4000-8000-000000000005','EXP-NEW') IS NULL THEN RAISE EXCEPTION 'FAIL independent catalog'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM expansion_facts EXCEPT ALL SELECT * FROM expansion_paid) UNION ALL (SELECT * FROM expansion_paid EXCEPT ALL SELECT * FROM expansion_facts))
 THEN RAISE EXCEPTION 'FAIL revoked/replay effects'; END IF;
END $$;
\echo PASS expanded paid updates/new/replays, six audit events, one category outbox, foreign variant denial and independent approval/role denial
ROLLBACK;
\echo PASS expansion acceptance rolled back

BEGIN;
CREATE TEMP VIEW shared_facts AS
 SELECT 'queue'::text AS rel,to_jsonb(q) AS row FROM crm.service_queues q WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL SELECT 'price',to_jsonb(p) FROM catalog.price_lists p WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL SELECT 'entry',to_jsonb(p) FROM catalog.price_entries p WHERE tenant_id='b0000000-0000-0000-0000-000000000004'
 UNION ALL SELECT 'audit',to_jsonb(a) FROM ops.audit_events a WHERE tenant_id='b0000000-0000-0000-0000-000000000004' AND entity_type='crm.service_queues'
 UNION ALL SELECT 'outbox',to_jsonb(o) FROM ops.outbox_events o WHERE tenant_id='b0000000-0000-0000-0000-000000000004' AND event_kind='catalog.price_list.changed';
CREATE TEMP TABLE shared_prior AS SELECT * FROM shared_facts;
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $deny$
DECLARE q uuid;
BEGIN
 IF platform.has_paid_entitlement('crm') OR platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Invalid EXPIRED'; END IF;
 BEGIN PERFORM crm.register_service_queue('shared-history','Historical queue'); RAISE EXCEPTION 'FAIL expired replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.register_service_queue('shared-new','New queue'); RAISE EXCEPTION 'FAIL new queue'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM catalog.initialize_standard_prices('IRR'); RAISE EXCEPTION 'FAIL initialization'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='shared-history';
 IF crm.set_ticket_queue('d1310000-0000-4000-8000-000000000001',q) IS DISTINCT FROM 'd1310000-0000-4000-8000-000000000001'::uuid OR crm.set_ticket_queue('d1310000-0000-4000-8000-000000000001',NULL) IS DISTINCT FROM 'd1310000-0000-4000-8000-000000000001'::uuid
 THEN RAISE EXCEPTION 'FAIL existing ticket compatibility'; END IF;
 IF (SELECT amount FROM catalog.quote_price('d1300000-0000-4000-8000-000000000004',NULL,1,'in_person')) IS DISTINCT FROM 1000::numeric THEN RAISE EXCEPTION 'FAIL existing quote compatibility'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS((SELECT * FROM shared_facts EXCEPT ALL SELECT * FROM shared_prior) UNION ALL (SELECT * FROM shared_prior EXCEPT ALL SELECT * FROM shared_facts)) THEN RAISE EXCEPTION 'FAIL EXPIRED creation effects'; END IF; END $$;
\echo PASS EXPIRED: three creation/replay denials, existing ticket assignment and price quote unaffected

SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $renew$
DECLARE d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text;
BEGIN
 s:=platform.create_subscription('b0000000-0000-0000-0000-000000000004','shared-renew-d',d,d+30,'Synthetic shared renewal',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','inventory','crm','sales'] LOOP
  PERFORM platform.specify_purchased_module('b0000000-0000-0000-0000-000000000004',s,m);
 END LOOP;
 PERFORM platform.issue_subscription_invoice('b0000000-0000-0000-0000-000000000004',s,d+7);
END $renew$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS shared_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.tenant_id='b0000000-0000-0000-0000-000000000004' AND s.request_key='shared-renew-d' \gset
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $deny$
DECLARE q uuid;
BEGIN
 IF platform.has_paid_entitlement('crm') OR platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Invalid UNPAID'; END IF;
 BEGIN PERFORM crm.register_service_queue('shared-history','Historical queue'); RAISE EXCEPTION 'FAIL expired replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.register_service_queue('shared-new','New queue'); RAISE EXCEPTION 'FAIL new queue'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM catalog.initialize_standard_prices('IRR'); RAISE EXCEPTION 'FAIL initialization'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='shared-history';
 IF crm.set_ticket_queue('d1310000-0000-4000-8000-000000000001',q) IS DISTINCT FROM 'd1310000-0000-4000-8000-000000000001'::uuid OR crm.set_ticket_queue('d1310000-0000-4000-8000-000000000001',NULL) IS DISTINCT FROM 'd1310000-0000-4000-8000-000000000001'::uuid
 THEN RAISE EXCEPTION 'FAIL existing ticket compatibility'; END IF;
 IF (SELECT amount FROM catalog.quote_price('d1300000-0000-4000-8000-000000000004',NULL,1,'in_person')) IS DISTINCT FROM 1000::numeric THEN RAISE EXCEPTION 'FAIL existing quote compatibility'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS((SELECT * FROM shared_facts EXCEPT ALL SELECT * FROM shared_prior) UNION ALL (SELECT * FROM shared_prior EXCEPT ALL SELECT * FROM shared_facts)) THEN RAISE EXCEPTION 'FAIL UNPAID creation effects'; END IF; END $$;
\echo PASS UNPAID: three creation/replay denials, existing ticket assignment and price quote unaffected

SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000004',:'shared_invoice','synthetic','platform','shared-renew-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $paid$
DECLARE q uuid;
BEGIN
 IF NOT platform.has_paid_entitlement('crm') OR NOT platform.has_paid_entitlement('catalog') THEN RAISE EXCEPTION 'Invalid paid fixture'; END IF;
 q:=crm.register_service_queue('shared-new','New queue');
 IF q IS NULL OR crm.register_service_queue('shared-new','New queue') IS DISTINCT FROM q THEN RAISE EXCEPTION 'FAIL queue new/replay'; END IF;
 PERFORM catalog.initialize_standard_prices('IRR');
 PERFORM catalog.initialize_standard_prices('IRR');
 IF (SELECT count(*) FROM catalog.price_lists WHERE list_key IN ('original','discounted','colleague','wholesale'))<>4
 OR (SELECT amount FROM catalog.quote_price('d1300000-0000-4000-8000-000000000004',NULL,1,'in_person')) IS DISTINCT FROM 1000::numeric
 THEN RAISE EXCEPTION 'FAIL price initialization/replay/quote'; END IF;
END $paid$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM shared_facts WHERE rel='queue')<>(SELECT count(*)+1 FROM shared_prior WHERE rel='queue')
 OR (SELECT count(*) FROM shared_facts WHERE rel='price')<>(SELECT count(*)+3 FROM shared_prior WHERE rel='price')
 OR (SELECT count(*) FROM shared_facts WHERE rel='audit')<>(SELECT count(*)+1 FROM shared_prior WHERE rel='audit')
 OR (SELECT count(*) FROM shared_facts WHERE rel='outbox')<>(SELECT count(*)+3 FROM shared_prior WHERE rel='outbox')
 OR EXISTS(SELECT * FROM shared_prior EXCEPT ALL SELECT * FROM shared_facts)
 THEN RAISE EXCEPTION 'FAIL exact paid facts/audit/outbox'; END IF;
END $$;
\echo PASS paid renewal queue and standard price list initialization, exact replay and audit/outbox counts
CREATE TEMP TABLE shared_paid AS SELECT * FROM shared_facts;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000004' AND permission_key='catalog.price.write';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000004','crm',false,NULL,'Synthetic approval revocation');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_metadata_expansion_d;
DO $$ BEGIN
 BEGIN PERFORM catalog.initialize_standard_prices('IRR'); RAISE EXCEPTION 'FAIL revoked price permission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.register_service_queue('shared-new','New queue'); RAISE EXCEPTION 'FAIL revoked CRM approval'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS((SELECT * FROM shared_facts EXCEPT ALL SELECT * FROM shared_paid) UNION ALL (SELECT * FROM shared_paid EXCEPT ALL SELECT * FROM shared_facts)) THEN RAISE EXCEPTION 'FAIL revoked effects'; END IF; END $$;
\echo PASS independent approval and role denial
ROLLBACK;
\echo PASS shared candidate acceptance rolled back
