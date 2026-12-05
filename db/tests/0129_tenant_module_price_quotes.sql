\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_paid_menu_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_paid_menu_staff LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_paid_menu_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_paid_menu_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_paid_menu_admin,upc_paid_menu_staff;
GRANT upc_runtime TO upc_paid_menu_a,upc_paid_menu_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('b0000000-0000-0000-0000-000000000001','bill-a','Synthetic A'),('b0000000-0000-0000-0000-000000000002','bill-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1000000-0000-0000-0000-000000000001','test','bill-admin'),('b1000000-0000-0000-0000-000000000002','test','bill-staff'),
 ('b1000000-0000-0000-0000-000000000003','test','bill-a'),('b1000000-0000-0000-0000-000000000004','test','bill-b');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES
 ('upc_paid_menu_admin','b1000000-0000-0000-0000-000000000001',true),('upc_paid_menu_staff','b1000000-0000-0000-0000-000000000002',false);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000003'),
 ('b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.db_principals VALUES
 ('upc_paid_menu_a','b0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000003'),
 ('upc_paid_menu_b','b0000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000004');
INSERT INTO iam.roles(tenant_id,role_key) VALUES
 ('b0000000-0000-0000-0000-000000000001','billing-reader'),('b0000000-0000-0000-0000-000000000002','billing-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'platform.billing.read' FROM iam.roles WHERE role_key='billing-reader';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='billing-reader';
CREATE ROLE upc_paid_menu_unmapped LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_paid_menu_unmapped;
DELETE FROM iam.role_grants WHERE tenant_id='b0000000-0000-0000-0000-000000000001' AND permission_key='platform.billing.read';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $$
DECLARE ta uuid:='b0000000-0000-0000-0000-000000000001'; tb uuid:='b0000000-0000-0000-0000-000000000002';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date; sa uuid; sb uuid; expired_b uuid; ia uuid; ib uuid; ie uuid;
BEGIN
 sa:=platform.create_subscription(ta,'menu-a',d,d+30,'Synthetic menu A',1000,'IRR');
 sb:=platform.create_subscription(tb,'menu-b',d,d+30,'Synthetic menu B',2000,'IRR');
 expired_b:=platform.create_subscription(tb,'menu-b-expired',d-60,d-30,'Expired synthetic B',500,'IRR');
 PERFORM platform.specify_purchased_module(ta,sa,'commerce');
 PERFORM platform.specify_purchased_module(ta,sa,'catalog');
 PERFORM platform.specify_purchased_module(tb,sb,'app.analytics');
 PERFORM platform.specify_purchased_module(tb,expired_b,'catalog');
 ia:=platform.issue_subscription_invoice(ta,sa,d+7);
 ib:=platform.issue_subscription_invoice(tb,sb,d+7);
 ie:=platform.issue_subscription_invoice(tb,expired_b,d+7);
 PERFORM platform.record_billing_payment(tb,ib,'synthetic','platform','menu-b-paid',2000,'IRR',clock_timestamp());
 PERFORM platform.record_billing_payment(tb,ie,'synthetic','platform','menu-expired-paid',500,'IRR',clock_timestamp());
 PERFORM platform.record_module_decision(ta,'commerce',true,NULL,'Synthetic approval');
 PERFORM platform.record_module_decision(ta,'inventory',true,NULL,'Approved but not purchased');
 PERFORM platform.record_module_decision(tb,'catalog',true,NULL,'Approved but expired purchase');
END $$;
RESET SESSION AUTHORIZATION;
-- 0129 TEST START
DO $$ BEGIN
 IF NOT (SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid='platform.tenant_module_price_quotes'::regclass)
 OR has_table_privilege('upc_runtime','platform.tenant_module_price_quotes','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 OR has_table_privilege('upc_platform_approver','platform.tenant_module_price_quotes','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 OR has_table_privilege('upc_billing_executor','platform.tenant_module_price_quotes','UPDATE,DELETE,TRUNCATE')
 OR has_function_privilege('upc_runtime','platform.record_module_price_quote(uuid,text,text,date,date,numeric,text)','EXECUTE')
 OR has_function_privilege('upc_runtime','platform.list_module_price_quotes(uuid,date,date)','EXECUTE')
 THEN RAISE EXCEPTION 'FAIL quote ACL/RLS'; END IF;
END $$;
CREATE TEMP TABLE quote_prior AS
 SELECT 'subscriptions' AS rel,to_jsonb(t) AS row FROM platform.subscriptions t UNION ALL
 SELECT 'invoices',to_jsonb(t) FROM platform.subscription_invoices t UNION ALL
 SELECT 'payments',to_jsonb(t) FROM platform.billing_payments t UNION ALL
 SELECT 'modules',to_jsonb(t) FROM platform.subscription_modules t UNION ALL
 SELECT 'grants',to_jsonb(t) FROM platform.tenant_module_grants t;
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $$
DECLARE ta uuid:='b0000000-0000-0000-0000-000000000001'; tb uuid:='b0000000-0000-0000-0000-000000000002';
 d date:=(clock_timestamp() AT TIME ZONE 'UTC')::date; first_id bigint; new_id bigint;
BEGIN
 first_id:=platform.record_module_price_quote(ta,'price-1','commerce',d,d+30,600,'IRR');
 IF platform.record_module_price_quote(ta,'price-1','commerce',d,d+30,600,'IRR')<>first_id THEN RAISE EXCEPTION 'FAIL quote replay'; END IF;
 BEGIN PERFORM platform.record_module_price_quote(ta,'price-1','commerce',d,d+30,601,'IRR'); RAISE EXCEPTION 'FAIL quote conflict';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 PERFORM platform.record_module_price_quote(ta,'price-catalog','catalog',d,d+30,300,'IRR');
 PERFORM platform.record_module_price_quote(tb,'price-1','commerce',d,d+30,900,'IRR');
 PERFORM platform.record_module_price_quote(ta,'price-next','commerce',d+30,d+60,700,'IRR');
 new_id:=platform.record_module_price_quote(ta,'price-revision','commerce',d,d+30,650,'IRR');
 IF new_id=first_id OR platform.record_module_price_quote(ta,'price-1','commerce',d,d+30,600,'IRR')<>first_id
 OR (SELECT array_agg(module_key||':'||amount::text ORDER BY module_key) FROM platform.list_module_price_quotes(ta,d,d+30))
 IS DISTINCT FROM ARRAY['catalog:300.0000','commerce:650.0000']::text[]
 OR (SELECT quote_id FROM platform.list_module_price_quotes(ta,d,d+30) WHERE module_key='commerce')<>new_id
 OR (SELECT amount FROM platform.list_module_price_quotes(tb,d,d+30)) IS DISTINCT FROM 900::numeric
 OR (SELECT amount FROM platform.list_module_price_quotes(ta,d+30,d+60)) IS DISTINCT FROM 700::numeric
 OR EXISTS(SELECT 1 FROM platform.list_module_price_quotes(ta,d,d+29))
 THEN RAISE EXCEPTION 'FAIL exact term/revision/tenant pricing'; END IF;
 BEGIN PERFORM platform.record_module_price_quote(ta,'bad','commerce',d,d+30,-1,'IRR'); RAISE EXCEPTION 'FAIL negative quote'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote(ta,'bad','commerce',d,d+30,'NaN','IRR'); RAISE EXCEPTION 'FAIL NaN'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote(ta,'bad','commerce',d,d+30,1.00001,'IRR'); RAISE EXCEPTION 'FAIL precision'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote(ta,'bad','commerce',d,d+30,1,'irr'); RAISE EXCEPTION 'FAIL currency'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote(ta,'bad','commerce',d,d,1,'IRR'); RAISE EXCEPTION 'FAIL empty term'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote(ta,'bad','unknown-module',d,d+30,1,'IRR'); RAISE EXCEPTION 'FAIL unknown module'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote('00000000-0000-0000-0000-000000000001','bad','commerce',d,d+30,1,'IRR'); RAISE EXCEPTION 'FAIL unknown tenant'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_a;
DO $$ BEGIN
 BEGIN PERFORM platform.list_module_price_quotes(iam.current_tenant_id(),current_date,current_date+30); RAISE EXCEPTION 'FAIL runtime list'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote(iam.current_tenant_id(),'denied','commerce',current_date,current_date+30,1,'IRR'); RAISE EXCEPTION 'FAIL runtime record'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM platform.current_paid_module_status()) THEN RAISE EXCEPTION 'FAIL price created paid entitlement'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_b;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM platform.tenant_module_price_quotes; RAISE EXCEPTION 'FAIL billing reader raw quote'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT array_agg(module_key ORDER BY module_key) FROM platform.current_paid_module_status()) IS DISTINCT FROM ARRAY['app.analytics']::text[]
 THEN RAISE EXCEPTION 'FAIL independent B entitlement'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_paid_menu_staff;
DO $$ BEGIN
 BEGIN PERFORM platform.list_module_price_quotes('b0000000-0000-0000-0000-000000000001',current_date,current_date+30); RAISE EXCEPTION 'FAIL staff list'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote('b0000000-0000-0000-0000-000000000001','denied','commerce',current_date,current_date+30,1,'IRR'); RAISE EXCEPTION 'FAIL staff record'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_paid_menu_admin';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
DO $$ BEGIN
 BEGIN PERFORM platform.list_module_price_quotes('b0000000-0000-0000-0000-000000000001',current_date,current_date+30); RAISE EXCEPTION 'FAIL revoked list'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM platform.record_module_price_quote('b0000000-0000-0000-0000-000000000001','price-1','commerce',current_date,current_date+30,600,'IRR'); RAISE EXCEPTION 'FAIL revoked replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM platform.tenant_module_price_quotes)<>5
 OR NOT EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes WHERE request_key='price-1' AND amount=600)
 OR EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes WHERE quoted_by<>'b1000000-0000-0000-0000-000000000001')
 THEN RAISE EXCEPTION 'FAIL immutable quote history or actor'; END IF;
 IF EXISTS(
 WITH after_rows AS (
 SELECT 'subscriptions' AS rel,to_jsonb(t) AS row FROM platform.subscriptions t UNION ALL
 SELECT 'invoices',to_jsonb(t) FROM platform.subscription_invoices t UNION ALL
 SELECT 'payments',to_jsonb(t) FROM platform.billing_payments t UNION ALL
 SELECT 'modules',to_jsonb(t) FROM platform.subscription_modules t UNION ALL
 SELECT 'grants',to_jsonb(t) FROM platform.tenant_module_grants t)
 (SELECT * FROM after_rows EXCEPT ALL SELECT * FROM quote_prior) UNION ALL
 (SELECT * FROM quote_prior EXCEPT ALL SELECT * FROM after_rows))
 OR EXISTS(SELECT 1 FROM finance.journal_entries) OR EXISTS(SELECT 1 FROM sales.payments)
 THEN RAISE EXCEPTION 'FAIL historical billing/entitlement or tenant finance mutated'; END IF;
END $$;
ROLLBACK;
\echo PASS synthetic module price quotes: exact tenant/module/term prices, revisions and retry, authority and isolation, immutable billing and entitlements
