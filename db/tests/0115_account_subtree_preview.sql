\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_account_a115 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_b115 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_reader115 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_account_a115,upc_account_b115,upc_account_reader115;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1150000-0000-0000-0000-000000000001','account-tree-a','Synthetic A'),
 ('a1150000-0000-0000-0000-000000000002','account-tree-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1150000-0000-0000-0000-000000000001','test','account-tree-a'),
 ('b1150000-0000-0000-0000-000000000002','test','account-tree-b'),
 ('b1150000-0000-0000-0000-000000000003','test','account-tree-reader');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1150000-0000-0000-0000-000000000001','b1150000-0000-0000-0000-000000000001'),
 ('a1150000-0000-0000-0000-000000000002','b1150000-0000-0000-0000-000000000002'),
 ('a1150000-0000-0000-0000-000000000001','b1150000-0000-0000-0000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_account_a115','a1150000-0000-0000-0000-000000000001','b1150000-0000-0000-0000-000000000001'),
 ('upc_account_b115','a1150000-0000-0000-0000-000000000002','b1150000-0000-0000-0000-000000000002'),
 ('upc_account_reader115','a1150000-0000-0000-0000-000000000001','b1150000-0000-0000-0000-000000000003');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1150000-0000-0000-0000-000000000001','c1150000-0000-0000-0000-000000000001','account-tree-editor'),
 ('a1150000-0000-0000-0000-000000000002','c1150000-0000-0000-0000-000000000002','account-tree-editor'),
 ('a1150000-0000-0000-0000-000000000001','c1150000-0000-0000-0000-000000000003','account-tree-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='account-tree-editor' AND p.permission_key IN ('finance.read','finance.accounts.write','finance.post.manual','ops.audit.read');
INSERT INTO iam.role_grants VALUES ('a1150000-0000-0000-0000-000000000001','c1150000-0000-0000-0000-000000000003','finance.read');
INSERT INTO iam.membership_roles VALUES
 ('a1150000-0000-0000-0000-000000000001','b1150000-0000-0000-0000-000000000001','c1150000-0000-0000-0000-000000000001'),
 ('a1150000-0000-0000-0000-000000000002','b1150000-0000-0000-0000-000000000002','c1150000-0000-0000-0000-000000000002'),
 ('a1150000-0000-0000-0000-000000000001','b1150000-0000-0000-0000-000000000003','c1150000-0000-0000-0000-000000000003');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1150000-0000-0000-0000-000000000001','Synthetic finance'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('account-tree-a','account-tree-b') AND m.module_key='finance';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1150000-0000-0000-0000-000000000001','Synthetic tree period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1150000-0000-0000-0000-000000000001');
SET SESSION AUTHORIZATION upc_account_a115;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000001','a','Synthetic A','asset','IRR'),
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000002','b','Synthetic B','asset','IRR'),
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000003','c','Synthetic C','asset','IRR'),
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000004','payable','Synthetic liability','liability','IRR'),
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000005','usd','Synthetic USD','asset','USD');
SELECT finance.post_manual('account-tree-fixture','IRR','Synthetic preexisting journal',
 '[{"account_id":"d1150000-0000-0000-0000-000000000001","amount":30},{"account_id":"d1150000-0000-0000-0000-000000000004","amount":-30}]'::jsonb);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b115;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000001','a','Synthetic foreign A','asset','IRR'),
 (iam.current_tenant_id(),'d1150000-0000-0000-0000-000000000006','foreign','Synthetic foreign root','asset','IRR');
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.accounts.hierarchy.write' FROM iam.roles WHERE role_key='account-tree-editor';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1150000-0000-0000-0000-000000000002','Synthetic foreign period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1150000-0000-0000-0000-000000000002');
SET SESSION AUTHORIZATION upc_account_a115;
SELECT finance.post_manual('preview-2','IRR','Synthetic nested journal',
 '[{"account_id":"d1150000-0000-0000-0000-000000000002","amount":20},{"account_id":"d1150000-0000-0000-0000-000000000003","amount":5},{"account_id":"d1150000-0000-0000-0000-000000000004","amount":-25}]'::jsonb);
SELECT finance.post_manual('preview-3','IRR','Synthetic contra movement',
 '[{"account_id":"d1150000-0000-0000-0000-000000000001","amount":-10},{"account_id":"d1150000-0000-0000-0000-000000000002","amount":10}]'::jsonb);
SELECT finance.set_account_parent('d1150000-0000-0000-0000-000000000001','d1150000-0000-0000-0000-000000000002');
SELECT finance.set_account_parent('d1150000-0000-0000-0000-000000000002','d1150000-0000-0000-0000-000000000003');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b115;
SELECT finance.post_manual('foreign-preview','IRR','Synthetic independent journal',
 '[{"account_id":"d1150000-0000-0000-0000-000000000001","amount":99},{"account_id":"d1150000-0000-0000-0000-000000000006","amount":-99}]'::jsonb);
SELECT finance.set_account_parent('d1150000-0000-0000-0000-000000000001','d1150000-0000-0000-0000-000000000006');
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
-- 0115 TEST START
SET SESSION AUTHORIZATION upc_account_reader115;
DO $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000003')
  WHERE account_count=3 AND currency='IRR' AND account_type='asset' AND direct_debit=5 AND direct_credit=0 AND direct_net_debit=5
  AND subtree_debit=65 AND subtree_credit=10 AND subtree_net_debit=55)
 THEN RAISE EXCEPTION 'FAIL root preview'; END IF;
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000002')
  WHERE account_count=2 AND direct_debit=30 AND direct_credit=0 AND direct_net_debit=30
  AND subtree_debit=60 AND subtree_credit=10 AND subtree_net_debit=50)
 THEN RAISE EXCEPTION 'FAIL intermediate preview'; END IF;
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000001')
  WHERE account_count=1 AND direct_debit=30 AND direct_credit=10 AND direct_net_debit=20
  AND subtree_debit=30 AND subtree_credit=10 AND subtree_net_debit=20)
 THEN RAISE EXCEPTION 'FAIL leaf preview'; END IF;
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000004')
  WHERE account_count=1 AND account_type='liability' AND subtree_debit=0 AND subtree_credit=55 AND subtree_net_debit=-55)
 OR NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000005')
  WHERE account_count=1 AND currency='USD' AND subtree_debit=0 AND subtree_credit=0 AND subtree_net_debit=0)
 THEN RAISE EXCEPTION 'FAIL separate type or currency'; END IF;
 IF EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000006'))
 OR EXISTS(SELECT 1 FROM finance.preview_account_subtree(gen_random_uuid()))
 OR EXISTS(SELECT 1 FROM finance.preview_account_subtree(NULL))
 THEN RAISE EXCEPTION 'FAIL unavailable root leaks'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b115;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000006')
  WHERE account_count=2 AND subtree_debit=99 AND subtree_credit=99 AND subtree_net_debit=0)
 OR NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000001')
  WHERE account_count=1 AND subtree_net_debit=99)
 OR EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000003'))
 THEN RAISE EXCEPTION 'FAIL independent tenant preview'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_a115;
DO $$
DECLARE before_entries jsonb; before_lines jsonb; before_balance jsonb; before_audit jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) INTO before_entries FROM finance.journal_entries j;
 SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id,account_id) INTO before_lines FROM finance.journal_lines j;
 SELECT jsonb_agg(to_jsonb(v) ORDER BY account_id) INTO before_balance FROM finance.trial_balance v;
 SELECT jsonb_agg(to_jsonb(e) ORDER BY event_id) INTO before_audit FROM ops.audit_events e;
 PERFORM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000003');
 IF (SELECT jsonb_agg(to_jsonb(e) ORDER BY event_id) FROM ops.audit_events e) IS DISTINCT FROM before_audit THEN RAISE EXCEPTION 'FAIL preview writes audit'; END IF;
 BEGIN
 PERFORM finance.set_account_parent('d1150000-0000-0000-0000-000000000001',NULL);
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000003')
  WHERE account_count=2 AND subtree_debit=35 AND subtree_credit=0 AND subtree_net_debit=35)
 THEN RAISE EXCEPTION 'FAIL current topology'; END IF;
 RAISE EXCEPTION 'rollback fixture' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF NOT EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000003')
  WHERE account_count=3 AND subtree_net_debit=55)
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id) FROM finance.journal_entries j) IS DISTINCT FROM before_entries
 OR (SELECT jsonb_agg(to_jsonb(j) ORDER BY entry_id,account_id) FROM finance.journal_lines j) IS DISTINCT FROM before_lines
 OR (SELECT jsonb_agg(to_jsonb(v) ORDER BY account_id) FROM finance.trial_balance v) IS DISTINCT FROM before_balance
 OR (SELECT jsonb_agg(to_jsonb(e) ORDER BY event_id) FROM ops.audit_events e) IS DISTINCT FROM before_audit
 THEN RAISE EXCEPTION 'FAIL rollback or prior financial facts'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a1150000-0000-0000-0000-000000000001'
 AND role_id='c1150000-0000-0000-0000-000000000003' AND permission_key='finance.read';
SET SESSION AUTHORIZATION upc_account_reader115;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000003')) THEN RAISE EXCEPTION 'FAIL revoked read'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a1150000-0000-0000-0000-000000000002',module_id,false,'b1150000-0000-0000-0000-000000000002','Synthetic disabled' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_account_b115;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.preview_account_subtree('d1150000-0000-0000-0000-000000000006')) THEN RAISE EXCEPTION 'FAIL disabled finance'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(p.proacl) a
  WHERE p.oid='finance.preview_account_subtree(uuid)'::regprocedure AND a.grantee=0 AND a.privilege_type='EXECUTE')
 OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='finance.preview_account_subtree(uuid)'::regprocedure AND NOT prosecdef AND provolatile='s')
 THEN RAISE EXCEPTION 'FAIL function ACL or execution mode'; END IF;
END $$;
ROLLBACK;
\echo PASS current account subtree preview: exact direct and nested debit/credit/net, parent postings, independent currency/type and tenant, reader authorization, missing root, module denial and no stored financial effects
