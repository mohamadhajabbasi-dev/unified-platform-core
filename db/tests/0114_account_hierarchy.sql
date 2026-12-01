\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_account_a114 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_b114 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_reader114 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_account_a114,upc_account_b114,upc_account_reader114;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1140000-0000-0000-0000-000000000001','account-tree-a','Synthetic A'),
 ('a1140000-0000-0000-0000-000000000002','account-tree-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1140000-0000-0000-0000-000000000001','test','account-tree-a'),
 ('b1140000-0000-0000-0000-000000000002','test','account-tree-b'),
 ('b1140000-0000-0000-0000-000000000003','test','account-tree-reader');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1140000-0000-0000-0000-000000000001','b1140000-0000-0000-0000-000000000001'),
 ('a1140000-0000-0000-0000-000000000002','b1140000-0000-0000-0000-000000000002'),
 ('a1140000-0000-0000-0000-000000000001','b1140000-0000-0000-0000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_account_a114','a1140000-0000-0000-0000-000000000001','b1140000-0000-0000-0000-000000000001'),
 ('upc_account_b114','a1140000-0000-0000-0000-000000000002','b1140000-0000-0000-0000-000000000002'),
 ('upc_account_reader114','a1140000-0000-0000-0000-000000000001','b1140000-0000-0000-0000-000000000003');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1140000-0000-0000-0000-000000000001','c1140000-0000-0000-0000-000000000001','account-tree-editor'),
 ('a1140000-0000-0000-0000-000000000002','c1140000-0000-0000-0000-000000000002','account-tree-editor'),
 ('a1140000-0000-0000-0000-000000000001','c1140000-0000-0000-0000-000000000003','account-tree-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='account-tree-editor' AND p.permission_key IN ('finance.read','finance.accounts.write','finance.post.manual','ops.audit.read');
INSERT INTO iam.role_grants VALUES ('a1140000-0000-0000-0000-000000000001','c1140000-0000-0000-0000-000000000003','finance.read');
INSERT INTO iam.membership_roles VALUES
 ('a1140000-0000-0000-0000-000000000001','b1140000-0000-0000-0000-000000000001','c1140000-0000-0000-0000-000000000001'),
 ('a1140000-0000-0000-0000-000000000002','b1140000-0000-0000-0000-000000000002','c1140000-0000-0000-0000-000000000002'),
 ('a1140000-0000-0000-0000-000000000001','b1140000-0000-0000-0000-000000000003','c1140000-0000-0000-0000-000000000003');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1140000-0000-0000-0000-000000000001','Synthetic finance'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('account-tree-a','account-tree-b') AND m.module_key='finance';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1140000-0000-0000-0000-000000000001','Synthetic tree period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1140000-0000-0000-0000-000000000001');
SET SESSION AUTHORIZATION upc_account_a114;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000001','a','Synthetic A','asset','IRR'),
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000002','b','Synthetic B','asset','IRR'),
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000003','c','Synthetic C','asset','IRR'),
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000004','payable','Synthetic liability','liability','IRR'),
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000005','usd','Synthetic USD','asset','USD');
SELECT finance.post_manual('account-tree-fixture','IRR','Synthetic preexisting journal',
 '[{"account_id":"d1140000-0000-0000-0000-000000000001","amount":30},{"account_id":"d1140000-0000-0000-0000-000000000004","amount":-30}]'::jsonb);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b114;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000001','a','Synthetic foreign A','asset','IRR'),
 (iam.current_tenant_id(),'d1140000-0000-0000-0000-000000000006','foreign','Synthetic foreign root','asset','IRR');
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
-- 0114 TEST START
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.accounts.hierarchy.write' FROM iam.roles WHERE role_key='account-tree-editor';
SET SESSION AUTHORIZATION upc_account_a114;
DO $$
DECLARE a uuid:='d1140000-0000-0000-0000-000000000001'; b uuid:='d1140000-0000-0000-0000-000000000002'; c uuid:='d1140000-0000-0000-0000-000000000003'; before_journal jsonb; before_balance jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) INTO before_journal FROM finance.journal_entries j;
 SELECT jsonb_agg(to_jsonb(v) ORDER BY account_id) INTO before_balance FROM finance.trial_balance v;
 IF (SELECT count(*) FROM finance.accounts WHERE parent_account_id IS NULL)<>5 THEN RAISE EXCEPTION 'FAIL existing root visibility'; END IF;
 BEGIN INSERT INTO finance.accounts(tenant_id,account_code,name,account_type,currency,parent_account_id)
 VALUES(iam.current_tenant_id(),'bypass','Denied','asset','IRR',b); RAISE EXCEPTION 'FAIL direct nonnull parent insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE finance.accounts SET parent_account_id=b WHERE account_id=a; RAISE EXCEPTION 'FAIL direct parent update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF finance.set_account_parent(a,b) IS DISTINCT FROM a OR finance.set_account_parent(b,c) IS DISTINCT FROM b THEN RAISE EXCEPTION 'FAIL hierarchy API'; END IF;
 PERFORM finance.set_account_parent(a,b);
 BEGIN PERFORM finance.set_account_parent(c,a); RAISE EXCEPTION 'FAIL cycle'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM finance.set_account_parent(a,a); RAISE EXCEPTION 'FAIL self'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM finance.set_account_parent(a,'d1140000-0000-0000-0000-000000000006'); RAISE EXCEPTION 'FAIL foreign parent'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.set_account_parent(a,'d1140000-0000-0000-0000-000000000004'); RAISE EXCEPTION 'FAIL mixed type'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM finance.set_account_parent(a,'d1140000-0000-0000-0000-000000000005'); RAISE EXCEPTION 'FAIL mixed currency'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM finance.set_account_parent(a,NULL); RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 IF (SELECT parent_account_id FROM finance.accounts WHERE account_id=a) IS DISTINCT FROM b
 OR (SELECT parent_account_id FROM finance.accounts WHERE account_id=b) IS DISTINCT FROM c
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.accounts' AND event_type='account_parent_changed')<>2
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) FROM finance.journal_entries j) IS DISTINCT FROM before_journal
 OR (SELECT jsonb_agg(to_jsonb(v) ORDER BY account_id) FROM finance.trial_balance v) IS DISTINCT FROM before_balance
 THEN RAISE EXCEPTION 'FAIL graph/audit/financial preservation'; END IF;
 PERFORM finance.set_account_parent(a,NULL);
 IF (SELECT parent_account_id FROM finance.accounts WHERE account_id=a) IS NOT NULL
 OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.accounts' AND event_type='account_parent_changed')<>3
 THEN RAISE EXCEPTION 'FAIL detach audit'; END IF;
 INSERT INTO finance.accounts(tenant_id,account_code,name,account_type,currency) VALUES(iam.current_tenant_id(),'old-root','New root','asset','IRR');
 IF NOT EXISTS(SELECT 1 FROM finance.accounts WHERE account_code='old-root' AND parent_account_id IS NULL) THEN RAISE EXCEPTION 'FAIL old root insert'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_reader114;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.accounts)<>6 THEN RAISE EXCEPTION 'FAIL reader scope'; END IF;
 BEGIN PERFORM finance.set_account_parent('d1140000-0000-0000-0000-000000000001',NULL); RAISE EXCEPTION 'FAIL read-only hierarchy'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b114;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.accounts)<>2 OR EXISTS(SELECT 1 FROM ops.audit_events WHERE entity_type='finance.accounts') THEN RAISE EXCEPTION 'FAIL foreign visibility'; END IF;
 PERFORM finance.set_account_parent('d1140000-0000-0000-0000-000000000001','d1140000-0000-0000-0000-000000000006');
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a1140000-0000-0000-0000-000000000002',module_id,false,'b1140000-0000-0000-0000-000000000002','Synthetic disabled' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_account_b114;
DO $$ BEGIN
 BEGIN PERFORM finance.set_account_parent('d1140000-0000-0000-0000-000000000001',NULL); RAISE EXCEPTION 'FAIL disabled finance'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF pg_has_role('upc_runtime','upc_account_tree_executor','MEMBER')
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_account_tree_executor' AND (rolcanlogin OR rolbypassrls OR rolsuper))
 OR has_column_privilege('upc_runtime','finance.accounts','parent_account_id','UPDATE')
 THEN RAISE EXCEPTION 'FAIL private role or ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS account hierarchy: scoped roots, cycle/type/currency rejection, restricted direct writes, explicit permission and module, idempotency, detach, rollback audit and unchanged journal/trial balance
