\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_account_a117 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_b117 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_reader117 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_account_a117,upc_account_b117,upc_account_reader117;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1170000-0000-0000-0000-000000000001','book-fixture-a','Synthetic A'),
 ('a1170000-0000-0000-0000-000000000002','book-fixture-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1170000-0000-0000-0000-000000000001','test','book-fixture-a'),
 ('b1170000-0000-0000-0000-000000000002','test','book-fixture-b'),
 ('b1170000-0000-0000-0000-000000000003','test','book-fixture-reader');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1170000-0000-0000-0000-000000000001','b1170000-0000-0000-0000-000000000001'),
 ('a1170000-0000-0000-0000-000000000002','b1170000-0000-0000-0000-000000000002'),
 ('a1170000-0000-0000-0000-000000000001','b1170000-0000-0000-0000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_account_a117','a1170000-0000-0000-0000-000000000001','b1170000-0000-0000-0000-000000000001'),
 ('upc_account_b117','a1170000-0000-0000-0000-000000000002','b1170000-0000-0000-0000-000000000002'),
 ('upc_account_reader117','a1170000-0000-0000-0000-000000000001','b1170000-0000-0000-0000-000000000003');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1170000-0000-0000-0000-000000000001','c1170000-0000-0000-0000-000000000001','book-fixture-editor'),
 ('a1170000-0000-0000-0000-000000000002','c1170000-0000-0000-0000-000000000002','book-fixture-editor'),
 ('a1170000-0000-0000-0000-000000000001','c1170000-0000-0000-0000-000000000003','book-fixture-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='book-fixture-editor' AND p.permission_key IN ('finance.read','finance.accounts.write','finance.post.manual','ops.audit.read');
INSERT INTO iam.role_grants VALUES ('a1170000-0000-0000-0000-000000000001','c1170000-0000-0000-0000-000000000003','finance.read');
INSERT INTO iam.membership_roles VALUES
 ('a1170000-0000-0000-0000-000000000001','b1170000-0000-0000-0000-000000000001','c1170000-0000-0000-0000-000000000001'),
 ('a1170000-0000-0000-0000-000000000002','b1170000-0000-0000-0000-000000000002','c1170000-0000-0000-0000-000000000002'),
 ('a1170000-0000-0000-0000-000000000001','b1170000-0000-0000-0000-000000000003','c1170000-0000-0000-0000-000000000003');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1170000-0000-0000-0000-000000000001','Synthetic finance'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('book-fixture-a','book-fixture-b') AND m.module_key='finance';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1170000-0000-0000-0000-000000000001','Synthetic tree period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1170000-0000-0000-0000-000000000001');
SET SESSION AUTHORIZATION upc_account_a117;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000001','a','Synthetic A','asset','IRR'),
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000002','b','Synthetic B','asset','IRR'),
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000003','c','Synthetic C','asset','IRR'),
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000004','payable','Synthetic liability','liability','IRR'),
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000005','usd','Synthetic USD','asset','USD');
SELECT finance.post_manual('book-fixture-fixture','IRR','Synthetic preexisting journal',
 '[{"account_id":"d1170000-0000-0000-0000-000000000001","amount":30},{"account_id":"d1170000-0000-0000-0000-000000000004","amount":-30}]'::jsonb);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b117;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000001','a','Synthetic foreign A','asset','IRR'),
 (iam.current_tenant_id(),'d1170000-0000-0000-0000-000000000006','foreign','Synthetic foreign root','asset','IRR');
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.accounts.hierarchy.write' FROM iam.roles WHERE role_key='book-fixture-editor';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1170000-0000-0000-0000-000000000002','Synthetic foreign period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1170000-0000-0000-0000-000000000002');
SET SESSION AUTHORIZATION upc_account_a117;
SELECT finance.post_manual('preview-2','IRR','Synthetic nested journal',
 '[{"account_id":"d1170000-0000-0000-0000-000000000002","amount":20},{"account_id":"d1170000-0000-0000-0000-000000000003","amount":5},{"account_id":"d1170000-0000-0000-0000-000000000004","amount":-25}]'::jsonb);
SELECT finance.post_manual('preview-3','IRR','Synthetic contra movement',
 '[{"account_id":"d1170000-0000-0000-0000-000000000001","amount":-10},{"account_id":"d1170000-0000-0000-0000-000000000002","amount":10}]'::jsonb);
SELECT finance.set_account_parent('d1170000-0000-0000-0000-000000000001','d1170000-0000-0000-0000-000000000002');
SELECT finance.set_account_parent('d1170000-0000-0000-0000-000000000002','d1170000-0000-0000-0000-000000000003');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b117;
SELECT finance.post_manual('foreign-preview','IRR','Synthetic independent journal',
 '[{"account_id":"d1170000-0000-0000-0000-000000000001","amount":99},{"account_id":"d1170000-0000-0000-0000-000000000006","amount":-99}]'::jsonb);
SELECT finance.set_account_parent('d1170000-0000-0000-0000-000000000001','d1170000-0000-0000-0000-000000000006');
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='book-fixture-editor' AND p.permission_key IN ('finance.bank_accounts.read','finance.bank_accounts.write');
SET SESSION AUTHORIZATION upc_account_a117;
SELECT finance.register_synthetic_bank_account('e1170000-0000-0000-0000-000000000001','d1170000-0000-0000-0000-000000000001','IRR');
SELECT finance.register_synthetic_bank_account('e1170000-0000-0000-0000-000000000002','d1170000-0000-0000-0000-000000000002','IRR');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b117;
SELECT finance.register_synthetic_bank_account('e1170000-0000-0000-0000-000000000001','d1170000-0000-0000-0000-000000000006','IRR');
SELECT finance.register_synthetic_bank_account('e1170000-0000-0000-0000-000000000003','d1170000-0000-0000-0000-000000000006','IRR');
RESET SESSION AUTHORIZATION;
-- 0117 TEST START
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='book-fixture-editor' AND p.permission_key IN ('finance.checkbooks.read','finance.checkbooks.write');
SET SESSION AUTHORIZATION upc_account_a117;
DO $$
DECLARE bank uuid:='e1170000-0000-0000-0000-000000000001'; bank2 uuid:='e1170000-0000-0000-0000-000000000002';
 b uuid:='f1170000-0000-0000-0000-000000000001'; b2 uuid:='f1170000-0000-0000-0000-000000000002';
 b3 uuid:='f1170000-0000-0000-0000-000000000003'; b4 uuid:='f1170000-0000-0000-0000-000000000004';
 a uuid:='f1170000-0000-0000-0000-000000000011'; a2 uuid:='f1170000-0000-0000-0000-000000000012';
 a3 uuid:='f1170000-0000-0000-0000-000000000013'; je jsonb; jl jsonb; accounts jsonb; tb jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) INTO je FROM finance.journal_entries j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id,account_id) INTO jl FROM finance.journal_lines j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) INTO accounts FROM finance.accounts j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) INTO tb FROM finance.trial_balance j;
 IF finance.register_synthetic_checkbook(b,bank,1,5) IS DISTINCT FROM b OR finance.register_synthetic_checkbook(b,bank,1,5) IS DISTINCT FROM b THEN RAISE EXCEPTION 'FAIL exact book replay'; END IF;
 PERFORM finance.register_synthetic_checkbook(b2,bank,6,9);
 PERFORM finance.register_synthetic_checkbook(b3,bank2,1,5);
 BEGIN PERFORM finance.register_synthetic_checkbook(b4,bank,3,7); RAISE EXCEPTION 'FAIL overlapping range'; EXCEPTION WHEN exclusion_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_checkbook(b4,bank,2,2); RAISE EXCEPTION 'FAIL contained range'; EXCEPTION WHEN exclusion_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_checkbook(b,bank2,1,5); RAISE EXCEPTION 'FAIL conflicting identity'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_checkbook(b4,bank,8,7); RAISE EXCEPTION 'FAIL reversed range'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_checkbook(b4,bank,1,9223372036854775807); RAISE EXCEPTION 'FAIL overflow'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_checkbook(b4,'e1170000-0000-0000-0000-000000000003',1,5); RAISE EXCEPTION 'FAIL foreign bank'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 IF finance.allocate_synthetic_checkbook_leaf(a,b,1) IS DISTINCT FROM a OR finance.allocate_synthetic_checkbook_leaf(a,b,1) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL exact allocation replay'; END IF;
 PERFORM finance.allocate_synthetic_checkbook_leaf(a2,b,5);
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf(a3,b,1); RAISE EXCEPTION 'FAIL duplicate leaf'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf(a,b2,6); RAISE EXCEPTION 'FAIL allocation conflict'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf(a3,b,6); RAISE EXCEPTION 'FAIL range'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf(a3,b,2); RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 BEGIN INSERT INTO finance.checkbook_leaf_allocations(tenant_id,allocation_id,checkbook_id,leaf_ordinal) VALUES(iam.current_tenant_id(),a3,b,3); RAISE EXCEPTION 'FAIL direct insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE finance.bank_checkbooks SET leaf_range='[1,8)' WHERE checkbook_id=b; RAISE EXCEPTION 'FAIL direct update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM finance.checkbook_leaf_allocations WHERE allocation_id=a; RAISE EXCEPTION 'FAIL direct delete'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM finance.set_synthetic_bank_account_active(bank,false);
 IF finance.register_synthetic_checkbook(b,bank,1,5) IS DISTINCT FROM b OR finance.allocate_synthetic_checkbook_leaf(a,b,1) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL inactive replay'; END IF;
 BEGIN PERFORM finance.register_synthetic_checkbook(b4,bank,10,12); RAISE EXCEPTION 'FAIL inactive book'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf(a3,b,2); RAISE EXCEPTION 'FAIL inactive allocation'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 PERFORM finance.set_synthetic_bank_account_active(bank,true);
 IF (SELECT count(*) FROM finance.bank_checkbooks)<>3 OR (SELECT count(*) FROM finance.checkbook_leaf_allocations)<>2
 OR NOT EXISTS(SELECT 1 FROM finance.synthetic_checkbook_counts WHERE checkbook_id=b AND total_leaves=5 AND allocated_leaves=2 AND remaining_leaves=3)
 OR NOT EXISTS(SELECT 1 FROM finance.synthetic_checkbook_counts WHERE checkbook_id=b2 AND allocated_leaves=0 AND remaining_leaves=4)
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.bank_checkbooks')<>3
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.checkbook_leaf_allocations')<>2
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) FROM finance.journal_entries j) IS DISTINCT FROM je
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id,account_id) FROM finance.journal_lines j) IS DISTINCT FROM jl
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) FROM finance.accounts j) IS DISTINCT FROM accounts
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY account_id) FROM finance.trial_balance j) IS DISTINCT FROM tb
 THEN RAISE EXCEPTION 'FAIL facts, counts or audit'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_reader117;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM finance.synthetic_checkbook_counts) THEN RAISE EXCEPTION 'FAIL unauthorized count'; END IF;
 BEGIN PERFORM finance.register_synthetic_checkbook('f1170000-0000-0000-0000-000000000001','e1170000-0000-0000-0000-000000000001',1,5); RAISE EXCEPTION 'FAIL reader write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='book-fixture-reader' AND p.permission_key IN ('finance.bank_accounts.read','finance.checkbooks.read');
SET SESSION AUTHORIZATION upc_account_reader117;
DO $$ BEGIN IF (SELECT count(*) FROM finance.synthetic_checkbook_counts)<>3 THEN RAISE EXCEPTION 'FAIL permitted reader'; END IF;
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf('f1170000-0000-0000-0000-000000000013','f1170000-0000-0000-0000-000000000001',2); RAISE EXCEPTION 'FAIL reader allocation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b117;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.bank_checkbooks) OR EXISTS(SELECT 1 FROM finance.checkbook_leaf_allocations) THEN RAISE EXCEPTION 'FAIL tenant leak'; END IF;
 PERFORM finance.register_synthetic_checkbook('f1170000-0000-0000-0000-000000000001','e1170000-0000-0000-0000-000000000001',1,5);
 PERFORM finance.allocate_synthetic_checkbook_leaf('f1170000-0000-0000-0000-000000000011','f1170000-0000-0000-0000-000000000001',1);
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a1170000-0000-0000-0000-000000000002',module_id,false,'b1170000-0000-0000-0000-000000000002','Synthetic disabled' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_account_b117;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM finance.synthetic_checkbook_counts) THEN RAISE EXCEPTION 'FAIL disabled finance read'; END IF;
 BEGIN PERFORM finance.allocate_synthetic_checkbook_leaf('f1170000-0000-0000-0000-000000000012','f1170000-0000-0000-0000-000000000001',2); RAISE EXCEPTION 'FAIL disabled finance write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF pg_has_role('upc_runtime','upc_checkbook_executor','MEMBER')
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_checkbook_executor' AND (rolcanlogin OR rolbypassrls OR rolsuper))
 OR has_table_privilege('upc_runtime','finance.bank_checkbooks','INSERT,UPDATE,DELETE')
 OR has_table_privilege('upc_runtime','finance.checkbook_leaf_allocations','INSERT,UPDATE,DELETE')
 OR has_table_privilege('upc_checkbook_executor','finance.bank_accounts','INSERT,UPDATE,DELETE')
 OR (SELECT count(*) FROM pg_class WHERE oid IN ('finance.bank_checkbooks'::regclass,'finance.checkbook_leaf_allocations'::regclass) AND relrowsecurity AND relforcerowsecurity)<>2
 THEN RAISE EXCEPTION 'FAIL ACL or RLS'; END IF;
END $$;
ROLLBACK;
\echo PASS synthetic checkbook and leaf allocation: disjoint ranges, exact replay, conflict, inactive gate, derived counts, rollback, scoped audit and isolation, preserved journal
