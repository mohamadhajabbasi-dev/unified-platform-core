\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_account_a116 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_b116 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_reader116 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_account_a116,upc_account_b116,upc_account_reader116;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1160000-0000-0000-0000-000000000001','bank-fixture-a','Synthetic A'),
 ('a1160000-0000-0000-0000-000000000002','bank-fixture-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1160000-0000-0000-0000-000000000001','test','bank-fixture-a'),
 ('b1160000-0000-0000-0000-000000000002','test','bank-fixture-b'),
 ('b1160000-0000-0000-0000-000000000003','test','bank-fixture-reader');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1160000-0000-0000-0000-000000000001','b1160000-0000-0000-0000-000000000001'),
 ('a1160000-0000-0000-0000-000000000002','b1160000-0000-0000-0000-000000000002'),
 ('a1160000-0000-0000-0000-000000000001','b1160000-0000-0000-0000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_account_a116','a1160000-0000-0000-0000-000000000001','b1160000-0000-0000-0000-000000000001'),
 ('upc_account_b116','a1160000-0000-0000-0000-000000000002','b1160000-0000-0000-0000-000000000002'),
 ('upc_account_reader116','a1160000-0000-0000-0000-000000000001','b1160000-0000-0000-0000-000000000003');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1160000-0000-0000-0000-000000000001','c1160000-0000-0000-0000-000000000001','bank-fixture-editor'),
 ('a1160000-0000-0000-0000-000000000002','c1160000-0000-0000-0000-000000000002','bank-fixture-editor'),
 ('a1160000-0000-0000-0000-000000000001','c1160000-0000-0000-0000-000000000003','bank-fixture-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='bank-fixture-editor' AND p.permission_key IN ('finance.read','finance.accounts.write','finance.post.manual','ops.audit.read');
INSERT INTO iam.role_grants VALUES ('a1160000-0000-0000-0000-000000000001','c1160000-0000-0000-0000-000000000003','finance.read');
INSERT INTO iam.membership_roles VALUES
 ('a1160000-0000-0000-0000-000000000001','b1160000-0000-0000-0000-000000000001','c1160000-0000-0000-0000-000000000001'),
 ('a1160000-0000-0000-0000-000000000002','b1160000-0000-0000-0000-000000000002','c1160000-0000-0000-0000-000000000002'),
 ('a1160000-0000-0000-0000-000000000001','b1160000-0000-0000-0000-000000000003','c1160000-0000-0000-0000-000000000003');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1160000-0000-0000-0000-000000000001','Synthetic finance'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('bank-fixture-a','bank-fixture-b') AND m.module_key='finance';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1160000-0000-0000-0000-000000000001','Synthetic tree period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1160000-0000-0000-0000-000000000001');
SET SESSION AUTHORIZATION upc_account_a116;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000001','a','Synthetic A','asset','IRR'),
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000002','b','Synthetic B','asset','IRR'),
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000003','c','Synthetic C','asset','IRR'),
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000004','payable','Synthetic liability','liability','IRR'),
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000005','usd','Synthetic USD','asset','USD');
SELECT finance.post_manual('bank-fixture-fixture','IRR','Synthetic preexisting journal',
 '[{"account_id":"d1160000-0000-0000-0000-000000000001","amount":30},{"account_id":"d1160000-0000-0000-0000-000000000004","amount":-30}]'::jsonb);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b116;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000001','a','Synthetic foreign A','asset','IRR'),
 (iam.current_tenant_id(),'d1160000-0000-0000-0000-000000000006','foreign','Synthetic foreign root','asset','IRR');
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.accounts.hierarchy.write' FROM iam.roles WHERE role_key='bank-fixture-editor';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1160000-0000-0000-0000-000000000002','Synthetic foreign period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1160000-0000-0000-0000-000000000002');
SET SESSION AUTHORIZATION upc_account_a116;
SELECT finance.post_manual('preview-2','IRR','Synthetic nested journal',
 '[{"account_id":"d1160000-0000-0000-0000-000000000002","amount":20},{"account_id":"d1160000-0000-0000-0000-000000000003","amount":5},{"account_id":"d1160000-0000-0000-0000-000000000004","amount":-25}]'::jsonb);
SELECT finance.post_manual('preview-3','IRR','Synthetic contra movement',
 '[{"account_id":"d1160000-0000-0000-0000-000000000001","amount":-10},{"account_id":"d1160000-0000-0000-0000-000000000002","amount":10}]'::jsonb);
SELECT finance.set_account_parent('d1160000-0000-0000-0000-000000000001','d1160000-0000-0000-0000-000000000002');
SELECT finance.set_account_parent('d1160000-0000-0000-0000-000000000002','d1160000-0000-0000-0000-000000000003');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b116;
SELECT finance.post_manual('foreign-preview','IRR','Synthetic independent journal',
 '[{"account_id":"d1160000-0000-0000-0000-000000000001","amount":99},{"account_id":"d1160000-0000-0000-0000-000000000006","amount":-99}]'::jsonb);
SELECT finance.set_account_parent('d1160000-0000-0000-0000-000000000001','d1160000-0000-0000-0000-000000000006');
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
-- 0116 TEST START
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='bank-fixture-editor' AND p.permission_key IN ('finance.bank_accounts.read','finance.bank_accounts.write');
SET SESSION AUTHORIZATION upc_account_a116;
DO $$
DECLARE k uuid:='e1160000-0000-0000-0000-000000000001'; k2 uuid:='e1160000-0000-0000-0000-000000000002';
 a uuid:='d1160000-0000-0000-0000-000000000001'; b uuid:='d1160000-0000-0000-0000-000000000002';
 je jsonb; jl jsonb; tb jsonb; graph jsonb; preview jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) INTO je FROM finance.journal_entries j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id,account_id) INTO jl FROM finance.journal_lines j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) INTO tb FROM finance.trial_balance j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) INTO graph FROM finance.accounts j;
 SELECT to_jsonb(p) INTO preview FROM finance.preview_account_subtree('d1160000-0000-0000-0000-000000000003') p;
 IF finance.register_synthetic_bank_account(k,a,'IRR') IS DISTINCT FROM k
 OR finance.register_synthetic_bank_account(k,a,'IRR') IS DISTINCT FROM k THEN RAISE EXCEPTION 'FAIL exact registration replay'; END IF;
 IF (SELECT count(*) FROM finance.bank_accounts)<>1 OR NOT EXISTS(SELECT 1 FROM finance.bank_accounts WHERE bank_account_id=k AND account_id=a AND currency='IRR' AND is_active)
 THEN RAISE EXCEPTION 'FAIL registration'; END IF;
 BEGIN PERFORM finance.register_synthetic_bank_account(k,b,'IRR'); RAISE EXCEPTION 'FAIL differing ledger replay'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_account(k2,'d1160000-0000-0000-0000-000000000006','IRR'); RAISE EXCEPTION 'FAIL foreign ledger'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_account(k2,'d1160000-0000-0000-0000-000000000005','IRR'); RAISE EXCEPTION 'FAIL mismatched currency'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_account(NULL,a,'IRR'); RAISE EXCEPTION 'FAIL null identity'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_account('00000000-0000-0000-0000-000000000000',a,'IRR'); RAISE EXCEPTION 'FAIL zero identity'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_account(k2,a,'irr'); RAISE EXCEPTION 'FAIL currency format'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN INSERT INTO finance.bank_accounts(tenant_id,bank_account_id,account_id,currency) VALUES(iam.current_tenant_id(),k2,a,'IRR'); RAISE EXCEPTION 'FAIL direct insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE finance.bank_accounts SET is_active=false WHERE bank_account_id=k; RAISE EXCEPTION 'FAIL direct update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM finance.bank_accounts WHERE bank_account_id=k; RAISE EXCEPTION 'FAIL direct delete'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF finance.set_synthetic_bank_account_active(k,false) IS DISTINCT FROM k THEN RAISE EXCEPTION 'FAIL deactivation'; END IF;
 PERFORM finance.set_synthetic_bank_account_active(k,false);
 PERFORM finance.register_synthetic_bank_account(k,a,'IRR');
 IF (SELECT is_active FROM finance.bank_accounts WHERE bank_account_id=k) IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL registration reactivated'; END IF;
 BEGIN PERFORM finance.set_synthetic_bank_account_active(k,true); RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 IF (SELECT is_active FROM finance.bank_accounts WHERE bank_account_id=k) IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL status rollback'; END IF;
 PERFORM finance.set_synthetic_bank_account_active(k,true);
 BEGIN PERFORM finance.register_synthetic_bank_account(k2,b,'IRR'); RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM finance.bank_accounts WHERE bank_account_id=k2) THEN RAISE EXCEPTION 'FAIL registration rollback'; END IF;
 BEGIN PERFORM finance.set_synthetic_bank_account_active(k2,false); RAISE EXCEPTION 'FAIL missing registration'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.set_synthetic_bank_account_active(k,NULL); RAISE EXCEPTION 'FAIL null status'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.bank_accounts')<>3
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.bank_accounts' AND event_type='bank_account_registered' AND entity_id=k)<>1
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.bank_accounts' AND event_type='bank_account_deactivated' AND entity_id=k)<>1
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.bank_accounts' AND event_type='bank_account_activated' AND entity_id=k)<>1
 OR (SELECT is_active FROM finance.bank_accounts WHERE bank_account_id=k) IS DISTINCT FROM true
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) FROM finance.journal_entries j) IS DISTINCT FROM je
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id,account_id) FROM finance.journal_lines j) IS DISTINCT FROM jl
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) FROM finance.trial_balance j) IS DISTINCT FROM tb
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) FROM finance.accounts j) IS DISTINCT FROM graph
 OR (SELECT to_jsonb(p) FROM finance.preview_account_subtree('d1160000-0000-0000-0000-000000000003') p) IS DISTINCT FROM preview
 THEN RAISE EXCEPTION 'FAIL audit or financial preservation'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_reader116;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.bank_accounts) THEN RAISE EXCEPTION 'FAIL general finance reader sees bank data'; END IF;
 BEGIN PERFORM finance.register_synthetic_bank_account('e1160000-0000-0000-0000-000000000003','d1160000-0000-0000-0000-000000000001','IRR'); RAISE EXCEPTION 'FAIL missing bank permission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants VALUES('a1160000-0000-0000-0000-000000000001','c1160000-0000-0000-0000-000000000003','finance.bank_accounts.read');
SET SESSION AUTHORIZATION upc_account_reader116;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.bank_accounts)<>1 THEN RAISE EXCEPTION 'FAIL bank reader scope'; END IF;
 BEGIN PERFORM finance.set_synthetic_bank_account_active('e1160000-0000-0000-0000-000000000001',false); RAISE EXCEPTION 'FAIL reader write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b116;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.bank_accounts) OR EXISTS(SELECT 1 FROM ops.audit_events WHERE entity_type='finance.bank_accounts') THEN RAISE EXCEPTION 'FAIL cross tenant visibility'; END IF;
 PERFORM finance.register_synthetic_bank_account('e1160000-0000-0000-0000-000000000001','d1160000-0000-0000-0000-000000000006','IRR');
 PERFORM finance.set_synthetic_bank_account_active('e1160000-0000-0000-0000-000000000001',false);
 IF (SELECT count(*) FROM finance.bank_accounts)<>1 THEN RAISE EXCEPTION 'FAIL independent identity'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a1160000-0000-0000-0000-000000000002',module_id,false,'b1160000-0000-0000-0000-000000000002','Synthetic disabled' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_account_b116;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.bank_accounts) THEN RAISE EXCEPTION 'FAIL disabled finance read'; END IF;
 BEGIN PERFORM finance.set_synthetic_bank_account_active('e1160000-0000-0000-0000-000000000001',true); RAISE EXCEPTION 'FAIL disabled finance write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF pg_has_role('upc_runtime','upc_bank_account_executor','MEMBER')
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_bank_account_executor' AND (rolcanlogin OR rolbypassrls OR rolsuper))
 OR has_table_privilege('upc_runtime','finance.bank_accounts','INSERT,UPDATE,DELETE')
 OR has_column_privilege('upc_bank_account_executor','finance.bank_accounts','account_id','UPDATE')
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='finance.bank_accounts'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR (SELECT count(*) FROM finance.bank_accounts)<>2
 OR (SELECT is_active FROM finance.bank_accounts WHERE tenant_id='a1160000-0000-0000-0000-000000000001') IS DISTINCT FROM true
 OR (SELECT is_active FROM finance.bank_accounts WHERE tenant_id='a1160000-0000-0000-0000-000000000002') IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'FAIL ACL or isolated status'; END IF;
END $$;
ROLLBACK;
\echo PASS synthetic bank account lifecycle: scoped registration, exact replay, ledger FK, independent status, permission and module gates, audit and rollback, unchanged journal and account graph
