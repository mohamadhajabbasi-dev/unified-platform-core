\set ON_ERROR_STOP on
-- REVIEW-128: actual SECURITY DEFINER operation paths, independent of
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
 CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','crm.read','crm.tags.read','crm.tags.write','sales.read','sales.shipping.write','platform.billing.read']) p
 WHERE role_key='executor-expiry-fixture';
INSERT INTO iam.membership_roles VALUES
 ('b0000000-0000-0000-0000-000000000003','b1000000-0000-0000-0000-000000000099','b4000000-0000-0000-0000-000000000031');
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'executor-expired-c',d-30,d,'Synthetic expired C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
  PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
 END LOOP;
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','executor-expired-c-paid',1000,'IRR',clock_timestamp());
END $test$;
RESET SESSION AUTHORIZATION;
-- Historical metadata is seeded through the actual existing APIs; no direct
-- privileged writes to business tables or audit bypass. Baseline observation.
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $test$
DECLARE m text; a uuid; b uuid; c uuid;
BEGIN
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales'] LOOP
  IF platform.has_paid_entitlement(m) OR NOT platform.module_enabled(m)
  THEN RAISE EXCEPTION 'FAIL expired paid fixture %',m; END IF;
 END LOOP;
 a:=catalog.register_attribute_definition('historic-attr','Historical attribute');
 b:=crm.register_customer_tag('historic-tag','Historical tag');
 c:=sales.register_shipping_method('historic-method','Historical method');
 IF a IS NULL OR b IS NULL OR c IS NULL
 OR catalog.register_attribute_definition('historic-attr','Historical attribute') IS DISTINCT FROM a
 OR crm.register_customer_tag('historic-tag','Historical tag') IS DISTINCT FROM b
 OR sales.register_shipping_method('historic-method','Historical method') IS DISTINCT FROM c
 THEN RAISE EXCEPTION 'Unexpected baseline: reassess executor expiry'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
\echo OBSERVED expired approved catalog/CRM/sales allow three SECURITY DEFINER creates and exact replays
-- Demonstrate why a runtime-only RLS rule cannot protect these executors.
SAVEPOINT runtime_only;
CREATE POLICY synthetic_runtime_only_expiry ON catalog.attribute_definitions AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('catalog')) WITH CHECK(platform.has_paid_entitlement('catalog'));
CREATE POLICY synthetic_runtime_only_expiry ON crm.customer_tags AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('crm')) WITH CHECK(platform.has_paid_entitlement('crm'));
CREATE POLICY synthetic_runtime_only_expiry ON sales.shipping_methods AS RESTRICTIVE FOR ALL TO upc_runtime
 USING(platform.has_paid_entitlement('sales')) WITH CHECK(platform.has_paid_entitlement('sales'));
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $test$ BEGIN
 IF EXISTS(SELECT 1 FROM catalog.attribute_definitions) OR EXISTS(SELECT 1 FROM crm.customer_tags)
 OR EXISTS(SELECT 1 FROM sales.shipping_methods)
 THEN RAISE EXCEPTION 'FAIL runtime-only read gate'; END IF;
 IF catalog.register_attribute_definition('bypass-attr','Synthetic bypass') IS NULL
 OR crm.register_customer_tag('bypass-tag','Synthetic bypass') IS NULL
 OR sales.register_shipping_method('bypass-method','Synthetic bypass') IS NULL
 THEN RAISE EXCEPTION 'Unexpected runtime-only executor behavior'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT runtime_only;
\echo OBSERVED runtime-only RLS hides metadata but leaves three actual executor writes admitted
CREATE TEMP TABLE executor_prior AS
 SELECT 'attribute' AS rel,to_jsonb(a) AS row FROM catalog.attribute_definitions a UNION ALL
 SELECT 'tag',to_jsonb(t) FROM crm.customer_tags t UNION ALL
 SELECT 'method',to_jsonb(s) FROM sales.shipping_methods s;
CREATE TEMP TABLE executor_audit_prior AS SELECT to_jsonb(a) AS row FROM ops.audit_events a;
CREATE TEMP TABLE executor_acl_prior AS
 SELECT p.oid,p.proowner,p.proacl,p.proconfig,p.prosecdef FROM pg_proc p
 WHERE p.oid IN ('catalog.register_attribute_definition(text,text)'::regprocedure,
 'crm.register_customer_tag(text,text)'::regprocedure,'sales.register_shipping_method(text,text)'::regprocedure);
-- Narrow technical candidate. Reuse existing canonical paid predicate.
-- Modify only the three actual writers in a rollback transaction, at both
-- original pre/post-lock checks; preserve identity, ACL, owner, search_path.
DO $guard$
DECLARE f record; source text; needle text; replacement text;
BEGIN
 FOR f IN SELECT * FROM (VALUES
 ('catalog.register_attribute_definition(text,text)'::regprocedure,'catalog','upc_attribute_executor'),
 ('crm.register_customer_tag(text,text)'::regprocedure,'crm','upc_tag_executor'),
 ('sales.register_shipping_method(text,text)'::regprocedure,'sales','upc_shipping_executor')) v(proc,module_key,executor)
 LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f.proc AND p.prosecdef
    AND pg_get_userbyid(p.proowner)=f.executor AND p.proconfig=ARRAY['search_path=pg_catalog']::text[])
  THEN RAISE EXCEPTION 'Unexpected writer authority %',f.proc; END IF;
  source:=pg_get_functiondef(f.proc);
  needle:=format('NOT platform.module_enabled(%L)',f.module_key);
  replacement:=needle||format(' OR NOT platform.has_paid_entitlement(%L)',f.module_key);
  IF (length(source)-length(replace(source,needle,'')))/length(needle)<>2
   OR source LIKE '%has_paid_entitlement%'
  THEN RAISE EXCEPTION 'Unexpected writer guard structure %',f.proc; END IF;
  EXECUTE format('GRANT EXECUTE ON FUNCTION platform.has_paid_entitlement(text) TO %I',f.executor);
  EXECUTE replace(source,needle,replacement);
 END LOOP;
END $guard$;
-- Defense in depth for the corresponding executor, NOT a blanket policy.
-- Ordinary runtime read policy stays unchanged pending historic access decision.
CREATE POLICY synthetic_executor_paid ON catalog.attribute_definitions AS RESTRICTIVE FOR ALL TO upc_attribute_executor
 USING(platform.has_paid_entitlement('catalog')) WITH CHECK(platform.has_paid_entitlement('catalog'));
CREATE POLICY synthetic_executor_paid ON crm.customer_tags AS RESTRICTIVE FOR ALL TO upc_tag_executor
 USING(platform.has_paid_entitlement('crm')) WITH CHECK(platform.has_paid_entitlement('crm'));
CREATE POLICY synthetic_executor_paid ON sales.shipping_methods AS RESTRICTIVE FOR ALL TO upc_shipping_executor
 USING(platform.has_paid_entitlement('sales')) WITH CHECK(platform.has_paid_entitlement('sales'));
DO $$ BEGIN
 IF EXISTS(SELECT p.oid,p.proowner,p.proacl,p.proconfig,p.prosecdef FROM pg_proc p WHERE p.oid IN (SELECT oid FROM executor_acl_prior)
 EXCEPT SELECT * FROM executor_acl_prior)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('upc_attribute_executor','upc_tag_executor','upc_shipping_executor') AND (rolcanlogin OR rolbypassrls OR rolsuper))
 THEN RAISE EXCEPTION 'FAIL existing writer identity/ACL or executor flags'; END IF;
END $$;
-- Run the same assertions twice: expired paid term, then current unpaid renewal.
-- The session identity is the actual synthetic runtime principal, not the owner.
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $test$
DECLARE f record; k text; n text;
BEGIN
 FOR f IN SELECT * FROM (VALUES ('catalog.register_attribute_definition','historic-attr','Historical attribute'),
 ('crm.register_customer_tag','historic-tag','Historical tag'),
 ('sales.register_shipping_method','historic-method','Historical method')) v(fn,old_key,old_name)
 LOOP
  FOR k,n IN SELECT f.old_key,f.old_name UNION ALL SELECT 'denied-new','Synthetic denied' LOOP
   BEGIN
    EXECUTE format('SELECT %s($1,$2)',f.fn) USING k,n;
    RAISE EXCEPTION 'FAIL expired operation or replay admitted %',f.fn;
   EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
 END LOOP;
 IF (SELECT count(*) FROM catalog.attribute_definitions)<>1 OR (SELECT count(*) FROM crm.customer_tags)<>1
 OR (SELECT count(*) FROM sales.shipping_methods)<>1 OR (SELECT count(*) FROM platform.subscriptions)<>1
 OR NOT iam.has_permission('catalog.write') OR NOT iam.has_permission('crm.tags.write')
 THEN RAISE EXCEPTION 'FAIL historical metadata, IAM or billing visibility'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS((SELECT 'attribute',to_jsonb(a) FROM catalog.attribute_definitions a UNION ALL SELECT 'tag',to_jsonb(t) FROM crm.customer_tags t UNION ALL SELECT 'method',to_jsonb(s) FROM sales.shipping_methods s)
 EXCEPT ALL SELECT * FROM executor_prior)
 OR EXISTS(SELECT to_jsonb(a) FROM ops.audit_events a EXCEPT ALL SELECT row FROM executor_audit_prior)
 THEN RAISE EXCEPTION 'FAIL denied operations mutated metadata/audit'; END IF;
END $$;
\echo PASS paid gate denies expired new and replay on three actual writers; historic reads, IAM and billing retained
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $test$
DECLARE t uuid:='b0000000-0000-0000-0000-000000000003'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; m text;
BEGIN
 s:=platform.create_subscription(t,'executor-renew-c',d,d+30,'Synthetic renewed C',1000,'IRR');
 FOREACH m IN ARRAY ARRAY['catalog','crm','sales'] LOOP
  PERFORM platform.specify_purchased_module(t,s,m);
 END LOOP;
 PERFORM platform.issue_subscription_invoice(t,s,d+7);
END $test$;
RESET SESSION AUTHORIZATION;
SELECT i.invoice_id AS executor_renewal_invoice FROM platform.subscription_invoices i JOIN platform.subscriptions s USING(tenant_id,subscription_id) WHERE s.request_key='executor-renew-c' \gset
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $test$
DECLARE f text;
BEGIN
 FOREACH f IN ARRAY ARRAY['catalog.register_attribute_definition','crm.register_customer_tag','sales.register_shipping_method'] LOOP
  BEGIN
   EXECUTE format('SELECT %s($1,$2)',f) USING 'unpaid-new','Synthetic unpaid';
   RAISE EXCEPTION 'FAIL unpaid renewal admitted %',f;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
END $test$;
RESET SESSION AUTHORIZATION;
\echo PASS unpaid renewal denies three executor writes
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_billing_payment('b0000000-0000-0000-0000-000000000003',:'executor_renewal_invoice','synthetic','platform','executor-renew-c-paid',1000,'IRR',clock_timestamp());
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $test$
DECLARE a uuid; b uuid; c uuid;
BEGIN
 a:=catalog.register_attribute_definition('renewed-attr','Renewed attribute');
 b:=crm.register_customer_tag('renewed-tag','Renewed tag');
 c:=sales.register_shipping_method('renewed-method','Renewed method');
 IF a IS NULL OR b IS NULL OR c IS NULL
 OR catalog.register_attribute_definition('renewed-attr','Renewed attribute') IS DISTINCT FROM a
 OR crm.register_customer_tag('renewed-tag','Renewed tag') IS DISTINCT FROM b
 OR sales.register_shipping_method('renewed-method','Renewed method') IS DISTINCT FROM c
 THEN RAISE EXCEPTION 'FAIL paid renewal writer and exact replay'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SELECT platform.record_module_decision('b0000000-0000-0000-0000-000000000003','sales',false,NULL,'Synthetic independent approval disable');
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND permission_key='crm.tags.write';
SET SESSION AUTHORIZATION upc_expired_executor_fixture;
DO $test$ BEGIN
 IF NOT platform.has_paid_entitlement('sales') OR platform.module_enabled('sales')
 OR NOT platform.has_paid_entitlement('crm') OR NOT platform.module_enabled('crm')
 OR iam.has_permission('crm.tags.write')
 THEN RAISE EXCEPTION 'FAIL independent grant/permission setup'; END IF;
 BEGIN PERFORM sales.register_shipping_method('renewed-method','Renewed method');
 RAISE EXCEPTION 'FAIL disabled approval replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.register_customer_tag('renewed-tag','Renewed tag');
 RAISE EXCEPTION 'FAIL revoked permission replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF catalog.register_attribute_definition('renewed-attr','Renewed attribute') IS NULL
 THEN RAISE EXCEPTION 'FAIL independent paid catalog'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM catalog.attribute_definitions WHERE tenant_id='b0000000-0000-0000-0000-000000000003')<>2
 OR (SELECT count(*) FROM crm.customer_tags WHERE tenant_id='b0000000-0000-0000-0000-000000000003')<>2
 OR (SELECT count(*) FROM sales.shipping_methods WHERE tenant_id='b0000000-0000-0000-0000-000000000003')<>2
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id='b0000000-0000-0000-0000-000000000003' AND entity_type IN ('catalog.attribute_definitions','crm.customer_tags','sales.shipping_methods') AND event_type='insert')<>6
 OR EXISTS(SELECT row FROM executor_audit_prior EXCEPT ALL SELECT to_jsonb(a) FROM ops.audit_events a)
 THEN RAISE EXCEPTION 'FAIL exact metadata/audit cardinality'; END IF;
END $$;
\echo PASS paid renewal restores scoped writers and replay; independent approval and role revocation deny; exact six metadata audit rows
ROLLBACK;
\echo PASS executor expiry prototype rolls back all guards, policies, grants and synthetic data
