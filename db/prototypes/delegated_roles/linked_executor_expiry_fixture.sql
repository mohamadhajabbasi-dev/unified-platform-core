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
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.db_principals VALUES
 ('upc_expired_executor_fixture','b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000003','b4000000-0000-0000-0000-000000000031','executor-expiry-fixture');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles
 CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','crm.read','crm.tags.read','crm.tags.write','content.read','content.write','content.revisions.read','content.revisions.capture','platform.billing.read']) p
 WHERE role_key='executor-expiry-fixture';
INSERT INTO iam.membership_roles VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000031');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'executor-expired-c',d-30,d,'Synthetic expired C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','crm','content'] LOOP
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
 FOREACH m IN ARRAY ARRAY['catalog','crm','content'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m)
  THEN RAISE EXCEPTION 'FAIL expired fixture %',m; END IF;
 END LOOP;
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
\echo OBSERVED expired approved catalog/CRM/content permit actual link and attribute inserts/updates and article capture/replay
CREATE TEMP VIEW link_facts AS
 SELECT 'attribute' AS rel,to_jsonb(a) AS row FROM catalog.variant_attribute_values a
 UNION ALL SELECT 'tag',to_jsonb(t) FROM crm.customer_tag_links t
 UNION ALL SELECT 'revision',to_jsonb(v) FROM content.article_revisions v;
CREATE TEMP TABLE link_prior AS SELECT * FROM link_facts;
CREATE TEMP TABLE link_audit_prior AS SELECT to_jsonb(e) AS row FROM ops.audit_events e;
CREATE TEMP TABLE parent_prior AS SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM catalog.products t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM catalog.variants t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM catalog.attribute_definitions t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM crm.customers t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM crm.customer_tags t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM content.articles t)) AS facts;
CREATE TEMP TABLE link_acl_prior AS
 SELECT p.oid,p.proowner,p.proacl,p.proconfig,p.prosecdef FROM pg_proc p
 WHERE p.oid IN ('catalog.set_variant_attribute_value(uuid,uuid,text)'::regprocedure,
 'crm.set_customer_tag(uuid,uuid,boolean)'::regprocedure,'content.capture_article_revision(uuid)'::regprocedure);
-- Narrow guarded rewrites at both existing pre/post-lock checks; no changes
-- to shared module_enabled, role grants, runtime reads or numbered migrations.
DO $guard$
DECLARE f record; source text; needle text; replacement text;
BEGIN
 FOR f IN SELECT * FROM (VALUES
 ('catalog.set_variant_attribute_value(uuid,uuid,text)'::regprocedure,'catalog','upc_attribute_executor'),
 ('crm.set_customer_tag(uuid,uuid,boolean)'::regprocedure,'crm','upc_tag_executor'),
 ('content.capture_article_revision(uuid)'::regprocedure,'content','upc_revision_executor')) v(proc,module_key,executor)
 LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f.proc AND p.prosecdef
    AND pg_get_userbyid(p.proowner)=f.executor AND p.proconfig=ARRAY['search_path=pg_catalog']::text[])
  THEN RAISE EXCEPTION 'Unexpected writer authority %',f.proc; END IF;
  source:=pg_get_functiondef(f.proc);
  needle:=format('NOT platform.module_enabled(%L)',f.module_key);
  replacement:=needle||format(' OR NOT platform.has_paid_entitlement(%L)',f.module_key);
  IF (length(source)-length(replace(source,needle,'')))/length(needle)<>2
   OR source LIKE '%has_paid_entitlement%'
  THEN RAISE EXCEPTION 'Unexpected writer guard %',f.proc; END IF;
  EXECUTE format('GRANT EXECUTE ON FUNCTION platform.has_paid_entitlement(text) TO %I',f.executor);
  EXECUTE replace(source,needle,replacement);
 END LOOP;
END $guard$;
CREATE POLICY synthetic_link_paid ON catalog.variant_attribute_values AS RESTRICTIVE FOR ALL TO upc_attribute_executor
 USING(platform.has_paid_entitlement('catalog')) WITH CHECK(platform.has_paid_entitlement('catalog'));
CREATE POLICY synthetic_link_paid ON crm.customer_tag_links AS RESTRICTIVE FOR ALL TO upc_tag_executor
 USING(platform.has_paid_entitlement('crm')) WITH CHECK(platform.has_paid_entitlement('crm'));
CREATE POLICY synthetic_link_paid ON content.article_revisions AS RESTRICTIVE FOR ALL TO upc_revision_executor
 USING(platform.has_paid_entitlement('content')) WITH CHECK(platform.has_paid_entitlement('content'));
DO $$ BEGIN
 IF EXISTS(SELECT p.oid,p.proowner,p.proacl,p.proconfig,p.prosecdef FROM pg_proc p WHERE p.oid IN (SELECT oid FROM link_acl_prior)
 EXCEPT SELECT * FROM link_acl_prior)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('upc_attribute_executor','upc_tag_executor','upc_revision_executor') AND (rolcanlogin OR rolbypassrls OR rolsuper))
 THEN RAISE EXCEPTION 'FAIL unchanged writer identity/ACL'; END IF;
END $$;

SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $deny$
DECLARE attr uuid; tag uuid; n integer;
BEGIN
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='history-tag';
 FOR n IN 1..8 LOOP
  BEGIN
   CASE n
    WHEN 1 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Historical');
    WHEN 2 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Denied change');
    WHEN 3 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'Denied new');
    WHEN 4 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,false);
    WHEN 5 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,true);
    WHEN 6 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true);
    WHEN 7 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000006');
    WHEN 8 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
   END CASE;
   RAISE EXCEPTION 'FAIL unentitled operation % admitted',n;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT count(*) FROM catalog.variant_attribute_values)<>1 OR (SELECT count(*) FROM crm.customer_tag_links)<>1
 OR (SELECT count(*) FROM content.article_revisions)<>1 OR NOT iam.has_permission('content.revisions.capture')
 OR NOT EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL historical read, IAM or billing visibility'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM link_facts EXCEPT ALL SELECT * FROM link_prior)
 UNION ALL (SELECT * FROM link_prior EXCEPT ALL SELECT * FROM link_facts))
 OR EXISTS((SELECT to_jsonb(e) FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')
 EXCEPT ALL SELECT row FROM link_audit_prior WHERE row->>'entity_type' IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions'))
 UNION ALL (SELECT row FROM link_audit_prior WHERE row->>'entity_type' IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')
 EXCEPT ALL SELECT to_jsonb(e) FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')))
 THEN RAISE EXCEPTION 'FAIL denied effects or audit mutation'; END IF;
END $$;
\echo PASS expired term rejects eight actual link/update/revision/replay operations, historical reads retained
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'executor-renew-c',d,d+30,'Synthetic renewed C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','crm','content'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
 END LOOP;
 PERFORM platform.issue_subscription_invoice(t,s,d+7);
END $test$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS executor_renewal_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='executor-renew-c' \gset

SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $deny$
DECLARE attr uuid; tag uuid; n integer;
BEGIN
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='history-tag';
 FOR n IN 1..8 LOOP
  BEGIN
   CASE n
    WHEN 1 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Historical');
    WHEN 2 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Denied change');
    WHEN 3 THEN PERFORM catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'Denied new');
    WHEN 4 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,false);
    WHEN 5 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,true);
    WHEN 6 THEN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true);
    WHEN 7 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000006');
    WHEN 8 THEN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
   END CASE;
   RAISE EXCEPTION 'FAIL unentitled operation % admitted',n;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT count(*) FROM catalog.variant_attribute_values)<>1 OR (SELECT count(*) FROM crm.customer_tag_links)<>1
 OR (SELECT count(*) FROM content.article_revisions)<>1 OR NOT iam.has_permission('content.revisions.capture')
 OR NOT EXISTS(SELECT 1 FROM platform.subscriptions)
 THEN RAISE EXCEPTION 'FAIL historical read, IAM or billing visibility'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM link_facts EXCEPT ALL SELECT * FROM link_prior)
 UNION ALL (SELECT * FROM link_prior EXCEPT ALL SELECT * FROM link_facts))
 OR EXISTS((SELECT to_jsonb(e) FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')
 EXCEPT ALL SELECT row FROM link_audit_prior WHERE row->>'entity_type' IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions'))
 UNION ALL (SELECT row FROM link_audit_prior WHERE row->>'entity_type' IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')
 EXCEPT ALL SELECT to_jsonb(e) FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')))
 THEN RAISE EXCEPTION 'FAIL denied effects or audit mutation'; END IF;
END $$;
\echo PASS unpaid renewal rejects eight actual operations without effects

SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000003',:'executor_renewal_invoice','synthetic','platform','executor-renew-c-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $paid$
DECLARE attr uuid; tag uuid; a uuid; b uuid; c uuid; olda uuid; oldb uuid; oldc uuid;
BEGIN
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='history-tag';
 SELECT assignment_id INTO STRICT olda FROM catalog.variant_attribute_values;
 SELECT link_id INTO STRICT oldb FROM crm.customer_tag_links;
 SELECT revision_id INTO STRICT oldc FROM content.article_revisions;
 IF catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Renewed') IS DISTINCT FROM olda
 OR crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,true) IS DISTINCT FROM oldb
 OR content.capture_article_revision('d1290000-0000-4000-8000-000000000006') IS DISTINCT FROM oldc
 THEN RAISE EXCEPTION 'FAIL paid historical update/replay'; END IF;
 a:=catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'New');
 b:=crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true);
 c:=content.capture_article_revision('d1290000-0000-4000-8000-000000000007');
 IF a IS NULL OR b IS NULL OR c IS NULL OR a=olda OR b=oldb OR c=oldc
 THEN RAISE EXCEPTION 'FAIL paid new write'; END IF;
 IF catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000005',attr,'New') IS DISTINCT FROM a
 OR crm.set_customer_tag('d1290000-0000-4000-8000-000000000002',tag,true) IS DISTINCT FROM b
 OR content.capture_article_revision('d1290000-0000-4000-8000-000000000007') IS DISTINCT FROM c
 THEN RAISE EXCEPTION 'FAIL paid new replay'; END IF;
END $paid$;
RESET SESSION AUTHORIZATION;
CREATE TEMP TABLE paid_facts AS SELECT * FROM link_facts;
CREATE TEMP TABLE paid_audit AS SELECT to_jsonb(e) AS row FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000003','content',false,NULL,'Synthetic independent approval disable');
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND permission_key='crm.tags.write';
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $revoked$
DECLARE attr uuid; tag uuid;
BEGIN
 SELECT attribute_id INTO STRICT attr FROM catalog.attribute_definitions WHERE attribute_key='history-color';
 SELECT tag_id INTO STRICT tag FROM crm.customer_tags WHERE tag_key='history-tag';
 IF NOT platform.has_paid_entitlement('content') OR platform.module_enabled('content')
 OR NOT platform.has_paid_entitlement('crm') OR NOT platform.module_enabled('crm')
 OR iam.has_permission('crm.tags.write')
 THEN RAISE EXCEPTION 'FAIL independent authority fixture'; END IF;
 BEGIN PERFORM crm.set_customer_tag('d1290000-0000-4000-8000-000000000001',tag,false);
 RAISE EXCEPTION 'FAIL revoked CRM'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM content.capture_article_revision('d1290000-0000-4000-8000-000000000006');
 RAISE EXCEPTION 'FAIL disabled content'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF catalog.set_variant_attribute_value('d1290000-0000-4000-8000-000000000004',attr,'Renewed') IS NULL
 THEN RAISE EXCEPTION 'FAIL independent catalog'; END IF;
END $revoked$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT * FROM link_facts EXCEPT ALL SELECT * FROM paid_facts)
 UNION ALL (SELECT * FROM paid_facts EXCEPT ALL SELECT * FROM link_facts))
 OR EXISTS((SELECT to_jsonb(e) FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')
 EXCEPT ALL SELECT row FROM paid_audit)
 UNION ALL (SELECT row FROM paid_audit EXCEPT ALL SELECT to_jsonb(e) FROM ops.audit_events e WHERE entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions')))
 OR (SELECT count(*) FROM catalog.variant_attribute_values WHERE tenant_id='b0000000-0000-0000-0000-000000000003')<>2
 OR (SELECT count(*) FROM crm.customer_tag_links WHERE tenant_id='b0000000-0000-0000-0000-000000000003')<>2
 OR (SELECT count(*) FROM content.article_revisions WHERE tenant_id='b0000000-0000-0000-0000-000000000003')<>2
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id='b0000000-0000-0000-0000-000000000003'
 AND entity_type IN ('catalog.variant_attribute_values','crm.customer_tag_links','content.article_revisions'))<>10
 OR EXISTS(SELECT row FROM link_audit_prior EXCEPT ALL SELECT to_jsonb(e) FROM ops.audit_events e)
 OR (SELECT facts FROM parent_prior) IS DISTINCT FROM jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM catalog.products t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM catalog.variants t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM catalog.attribute_definitions t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM crm.customers t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM crm.customer_tags t),
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM content.articles t))
 THEN RAISE EXCEPTION 'FAIL paid/denied link facts, exact audit or parent invariance'; END IF;
END $$;
\echo PASS paid renewal restores linked mutations and exact replay, independent approval and role revocation deny, ten target audits and unchanged parents
ROLLBACK;
\echo PASS linked executor expiry hypothesis rolled back
