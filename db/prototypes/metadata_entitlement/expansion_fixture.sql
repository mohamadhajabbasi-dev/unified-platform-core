\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_paid')<>6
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
\echo EXPANSION_ACCEPTANCE_START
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
