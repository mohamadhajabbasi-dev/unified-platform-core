\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' OR (SELECT count(*) FROM pg_policies WHERE policyname='candidate_metadata_expanded_paid')<>5 THEN RAISE EXCEPTION 'Invalid shared baseline'; END IF;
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
\echo SHARED_ACCEPTANCE_START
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
