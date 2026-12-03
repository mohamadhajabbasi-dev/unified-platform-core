\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_account_a126 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_b126 LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_account_reader126 LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_account_a126,upc_account_b126,upc_account_reader126;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1260000-0000-0000-0000-000000000001','statement-fixture-a','Synthetic A'),
 ('a1260000-0000-0000-0000-000000000002','statement-fixture-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1260000-0000-0000-0000-000000000001','test','statement-fixture-a'),
 ('b1260000-0000-0000-0000-000000000002','test','statement-fixture-b'),
 ('b1260000-0000-0000-0000-000000000003','test','statement-fixture-reader');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1260000-0000-0000-0000-000000000001','b1260000-0000-0000-0000-000000000001'),
 ('a1260000-0000-0000-0000-000000000002','b1260000-0000-0000-0000-000000000002'),
 ('a1260000-0000-0000-0000-000000000001','b1260000-0000-0000-0000-000000000003');
INSERT INTO iam.db_principals VALUES
 ('upc_account_a126','a1260000-0000-0000-0000-000000000001','b1260000-0000-0000-0000-000000000001'),
 ('upc_account_b126','a1260000-0000-0000-0000-000000000002','b1260000-0000-0000-0000-000000000002'),
 ('upc_account_reader126','a1260000-0000-0000-0000-000000000001','b1260000-0000-0000-0000-000000000003');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1260000-0000-0000-0000-000000000001','c1260000-0000-0000-0000-000000000001','statement-fixture-editor'),
 ('a1260000-0000-0000-0000-000000000002','c1260000-0000-0000-0000-000000000002','statement-fixture-editor'),
 ('a1260000-0000-0000-0000-000000000001','c1260000-0000-0000-0000-000000000003','statement-fixture-reader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.read','finance.accounts.write','finance.post.manual','ops.audit.read');
INSERT INTO iam.role_grants VALUES ('a1260000-0000-0000-0000-000000000001','c1260000-0000-0000-0000-000000000003','finance.read');
INSERT INTO iam.membership_roles VALUES
 ('a1260000-0000-0000-0000-000000000001','b1260000-0000-0000-0000-000000000001','c1260000-0000-0000-0000-000000000001'),
 ('a1260000-0000-0000-0000-000000000002','b1260000-0000-0000-0000-000000000002','c1260000-0000-0000-0000-000000000002'),
 ('a1260000-0000-0000-0000-000000000001','b1260000-0000-0000-0000-000000000003','c1260000-0000-0000-0000-000000000003');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b1260000-0000-0000-0000-000000000001','Synthetic finance'
 FROM core.tenants t CROSS JOIN platform.modules m WHERE t.tenant_key IN ('statement-fixture-a','statement-fixture-b') AND m.module_key='finance';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1260000-0000-0000-0000-000000000001','Synthetic tree period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1260000-0000-0000-0000-000000000001');
SET SESSION AUTHORIZATION upc_account_a126;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000001','a','Synthetic A','asset','IRR'),
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000002','b','Synthetic B','asset','IRR'),
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000003','c','Synthetic C','asset','IRR'),
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000004','payable','Synthetic liability','liability','IRR'),
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000005','usd','Synthetic USD','asset','USD');
SELECT finance.post_manual('statement-fixture-fixture','IRR','Synthetic preexisting journal',
 '[{"account_id":"d1260000-0000-0000-0000-000000000001","amount":30},{"account_id":"d1260000-0000-0000-0000-000000000004","amount":-30}]'::jsonb);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000001','a','Synthetic foreign A','asset','IRR'),
 (iam.current_tenant_id(),'d1260000-0000-0000-0000-000000000006','foreign','Synthetic foreign root','asset','IRR');
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.accounts.hierarchy.write' FROM iam.roles WHERE role_key='statement-fixture-editor';
INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES ('a1260000-0000-0000-0000-000000000002','Synthetic foreign period',
 daterange((clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+30,'[)'),
 'b1260000-0000-0000-0000-000000000002');
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.post_manual('preview-2','IRR','Synthetic nested journal',
 '[{"account_id":"d1260000-0000-0000-0000-000000000002","amount":20},{"account_id":"d1260000-0000-0000-0000-000000000003","amount":5},{"account_id":"d1260000-0000-0000-0000-000000000004","amount":-25}]'::jsonb);
SELECT finance.post_manual('preview-3','IRR','Synthetic contra movement',
 '[{"account_id":"d1260000-0000-0000-0000-000000000001","amount":-10},{"account_id":"d1260000-0000-0000-0000-000000000002","amount":10}]'::jsonb);
SELECT finance.set_account_parent('d1260000-0000-0000-0000-000000000001','d1260000-0000-0000-0000-000000000002');
SELECT finance.set_account_parent('d1260000-0000-0000-0000-000000000002','d1260000-0000-0000-0000-000000000003');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.post_manual('foreign-preview','IRR','Synthetic independent journal',
 '[{"account_id":"d1260000-0000-0000-0000-000000000001","amount":99},{"account_id":"d1260000-0000-0000-0000-000000000006","amount":-99}]'::jsonb);
SELECT finance.set_account_parent('d1260000-0000-0000-0000-000000000001','d1260000-0000-0000-0000-000000000006');
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.bank_accounts.read','finance.bank_accounts.write');
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_account('e1260000-0000-0000-0000-000000000001','d1260000-0000-0000-0000-000000000001','IRR');
SELECT finance.register_synthetic_bank_account('e1260000-0000-0000-0000-000000000002','d1260000-0000-0000-0000-000000000002','IRR');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_account('e1260000-0000-0000-0000-000000000001','d1260000-0000-0000-0000-000000000006','IRR');
SELECT finance.register_synthetic_bank_account('e1260000-0000-0000-0000-000000000003','d1260000-0000-0000-0000-000000000006','IRR');
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.checkbooks.read','finance.checkbooks.write');
-- The fifth fixture journal still inserts its header before its balanced lines.
SET CONSTRAINTS finance.journal_header_balanced, finance.journal_lines_balanced DEFERRED;
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_account('e1260000-0000-0000-0000-000000000004','d1260000-0000-0000-0000-000000000001','IRR');
SELECT finance.register_synthetic_checkbook('f1260000-0000-0000-0000-000000000101','e1260000-0000-0000-0000-000000000001',1,10);
SELECT finance.allocate_synthetic_checkbook_leaf('f1260000-0000-0000-0000-000000000102','f1260000-0000-0000-0000-000000000101',1);
SELECT finance.post_manual('statement-fixture-ambiguous','IRR','Synthetic same amount separate entry',
 '[{"account_id":"d1260000-0000-0000-0000-000000000001","amount":30},{"account_id":"d1260000-0000-0000-0000-000000000004","amount":-30}]'::jsonb);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_checkbook('f1260000-0000-0000-0000-000000000101','e1260000-0000-0000-0000-000000000001',1,10);
SELECT finance.allocate_synthetic_checkbook_leaf('f1260000-0000-0000-0000-000000000102','f1260000-0000-0000-0000-000000000101',1);
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.journal_entries WHERE tenant_id IN ('a1260000-0000-0000-0000-000000000001','a1260000-0000-0000-0000-000000000002'))<>5
 OR (SELECT count(*) FROM finance.journal_lines WHERE tenant_id IN ('a1260000-0000-0000-0000-000000000001','a1260000-0000-0000-0000-000000000002'))<>11
 OR EXISTS(SELECT 1 FROM finance.journal_entries j LEFT JOIN finance.journal_lines l ON l.tenant_id=j.tenant_id AND l.entry_id=j.entry_id
 WHERE j.tenant_id IN ('a1260000-0000-0000-0000-000000000001','a1260000-0000-0000-0000-000000000002')
 GROUP BY j.tenant_id,j.entry_id HAVING count(l.entry_id)<2 OR COALESCE(sum(l.amount),0)<>0)
 THEN RAISE EXCEPTION 'FAIL 0126 fixture journal counts or balance'; END IF;
END $$;

-- 0126 TEST START
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.role_grants WHERE permission_key IN ('finance.bank_statements.read','finance.bank_statements.write')) THEN RAISE EXCEPTION 'FAIL automatic statement role grants'; END IF;
 IF NOT (SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid='finance.bank_statement_lines'::regclass)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_bank_statement_executor' AND (rolcanlogin OR rolsuper OR rolbypassrls))
 OR pg_has_role('upc_account_a126','upc_bank_statement_executor','MEMBER')
 OR has_function_privilege('upc_runtime','finance.require_synthetic_statement_write()','EXECUTE')
 OR has_table_privilege('upc_runtime','finance.bank_statement_lines','INSERT,UPDATE,DELETE,TRUNCATE')
 OR has_table_privilege('upc_bank_statement_executor','finance.journal_entries','INSERT,UPDATE,DELETE')
 OR has_table_privilege('upc_bank_statement_executor','finance.bank_accounts','INSERT,UPDATE,DELETE')
 THEN RAISE EXCEPTION 'FAIL statement private ACL/RLS'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_account_a126;
DO $$ BEGIN
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL ungranted statement admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1); RAISE EXCEPTION 'FAIL ungranted candidate inspection'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM finance.bank_statement_lines) THEN RAISE EXCEPTION 'FAIL ungranted visibility'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.bank_statements.read','finance.bank_statements.write');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-reader' AND p.permission_key IN ('finance.bank_accounts.read','finance.bank_statements.read');
CREATE TEMP TABLE statement126_before AS
 SELECT (SELECT jsonb_agg(to_jsonb(j) ORDER BY tenant_id,entry_id) FROM finance.journal_entries j) AS je,
 (SELECT jsonb_agg(to_jsonb(j) ORDER BY tenant_id,entry_id,account_id) FROM finance.journal_lines j) AS jl,
 (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,account_id) FROM finance.trial_balance t) AS tb,
 (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,settlement_id) FROM finance.supplier_settlements s) AS settlements,
 (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM finance.supplier_invoices i) AS invoices;
SET SESSION AUTHORIZATION upc_account_a126;
DO $$
DECLARE k uuid; a uuid; b uuid; before_row jsonb;
BEGIN
 k:=finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex'));
 IF k IS DISTINCT FROM 'f1260000-0000-0000-0000-000000000001'::uuid THEN RAISE EXCEPTION 'FAIL line identity'; END IF;
 SELECT to_jsonb(s) INTO before_row FROM finance.bank_statement_lines s WHERE line_id=k;
 IF finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')) IS DISTINCT FROM k OR (SELECT to_jsonb(s) FROM finance.bank_statement_lines s WHERE line_id=k) IS DISTINCT FROM before_row THEN RAISE EXCEPTION 'FAIL exact replay immutable'; END IF;
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>2 THEN RAISE EXCEPTION 'FAIL ambiguous candidates'; END IF;
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-3,(clock_timestamp() AT TIME ZONE 'UTC')::date-2))<>0 THEN RAISE EXCEPTION 'FAIL candidate date exclusion'; END IF;
 a:=finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000002','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,-10,'IRR',decode(repeat('ab',32),'hex'));
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000002',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>1 OR NOT EXISTS(SELECT 1 FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000002',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1) WHERE account_id='d1260000-0000-0000-0000-000000000001' AND amount=-10 AND currency='IRR') THEN RAISE EXCEPTION 'FAIL single negative candidate'; END IF;
 b:=finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000003','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,123,'IRR',decode(repeat('ab',32),'hex'));
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000003',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>0 THEN RAISE EXCEPTION 'FAIL unmatched evidence'; END IF;
 PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000004','e1260000-0000-0000-0000-000000000002',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex'));
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000004',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>0 THEN RAISE EXCEPTION 'FAIL wrong ledger exclusion'; END IF;
 PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000005','e1260000-0000-0000-0000-000000000004',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex'));
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000005',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>2 THEN RAISE EXCEPTION 'FAIL shared ledger remains candidates only'; END IF;
 -- Equal payload with a different stable identity may represent another line; never heuristically merge.
 PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000006','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex'));
 IF (SELECT count(*) FROM finance.bank_statement_lines WHERE bank_account_id='e1260000-0000-0000-0000-000000000001' AND amount=30)<>2 THEN RAISE EXCEPTION 'FAIL distinct evidence identity'; END IF;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000002',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL conflicting bank'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,31,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL conflicting amount'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL conflicting booked date'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('cd',32),'hex')); RAISE EXCEPTION 'FAIL conflicting evidence digest'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000003',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL foreign bank'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'USD',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL currency mismatch'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,0,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL zero amount'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,'NaN'::numeric,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL NaN amount'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,1.00001,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL amount scale'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001','infinity'::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL infinite date'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode('ab','hex')); RAISE EXCEPTION 'FAIL bad digest'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000007',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1); RAISE EXCEPTION 'FAIL unavailable statement'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,(clock_timestamp() AT TIME ZONE 'UTC')::date); RAISE EXCEPTION 'FAIL empty date window'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,(clock_timestamp() AT TIME ZONE 'UTC')::date+367); RAISE EXCEPTION 'FAIL oversized date window'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN INSERT INTO finance.bank_statement_lines(tenant_id,line_id,bank_account_id,booked_on,amount,evidence_digest,recorded_by) VALUES(iam.current_tenant_id(),'f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,decode(repeat('ab',32),'hex'),iam.current_user_id()); RAISE EXCEPTION 'FAIL direct statement insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE finance.bank_statement_lines SET amount=99 WHERE line_id=k; RAISE EXCEPTION 'FAIL direct statement update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM finance.bank_statement_lines WHERE line_id=k; RAISE EXCEPTION 'FAIL direct statement delete'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'Synthetic rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE line_id='f1260000-0000-0000-0000-000000000007') THEN RAISE EXCEPTION 'FAIL rollback line'; END IF;
 IF EXISTS(SELECT 1 FROM ops.audit_events WHERE entity_type='finance.bank_statement_lines' AND entity_id='f1260000-0000-0000-0000-000000000007') THEN RAISE EXCEPTION 'FAIL rollback audit'; END IF;
 PERFORM finance.set_synthetic_bank_account_active('e1260000-0000-0000-0000-000000000001',false);
 IF finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')) IS DISTINCT FROM k OR (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>2 THEN RAISE EXCEPTION 'FAIL inactive historical replay/read'; END IF;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL inactive new evidence'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 PERFORM finance.set_synthetic_bank_account_active('e1260000-0000-0000-0000-000000000001',true);
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='finance.bank_statement_lines')<>6 THEN RAISE EXCEPTION 'FAIL exact audit count'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM finance.bank_statement_lines) THEN RAISE EXCEPTION 'FAIL cross tenant evidence visibility'; END IF;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1); RAISE EXCEPTION 'FAIL foreign candidate inspection'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,-99,'IRR',decode(repeat('ab',32),'hex'));
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>1 OR EXISTS(SELECT 1 FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1) WHERE account_id<>'d1260000-0000-0000-0000-000000000006'::uuid OR amount<>-99) THEN RAISE EXCEPTION 'FAIL independent tenant candidates'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_reader126;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>6 OR (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>2 THEN RAISE EXCEPTION 'FAIL scoped reader'; END IF;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL reader mutation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DELETE FROM iam.role_grants WHERE tenant_id='a1260000-0000-0000-0000-000000000001' AND role_id='c1260000-0000-0000-0000-000000000001' AND permission_key='finance.bank_statements.write';
SET SESSION AUTHORIZATION upc_account_a126;
DO $$ BEGIN
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL revoked write replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL revoked write admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT count(*) FROM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1))<>2 THEN RAISE EXCEPTION 'FAIL read independent of write'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants VALUES('a1260000-0000-0000-0000-000000000001','c1260000-0000-0000-0000-000000000001','finance.bank_statements.write');
DELETE FROM iam.role_grants WHERE tenant_id='a1260000-0000-0000-0000-000000000001' AND role_id='c1260000-0000-0000-0000-000000000001' AND permission_key='finance.bank_accounts.read';
SET SESSION AUTHORIZATION upc_account_a126;
DO $$ BEGIN
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL revoked bank read replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1); RAISE EXCEPTION 'FAIL revoked bank read inspection'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM finance.bank_statement_lines) THEN RAISE EXCEPTION 'FAIL revoked bank scope visibility'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants VALUES('a1260000-0000-0000-0000-000000000001','c1260000-0000-0000-0000-000000000001','finance.bank_accounts.read');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1260000-0000-0000-0000-000000000001',module_id,false,'b1260000-0000-0000-0000-000000000001','Synthetic statement module revoke' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_account_a126;
DO $$ BEGIN
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL disabled module replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000007','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex')); RAISE EXCEPTION 'FAIL disabled module admission'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.inspect_synthetic_statement_candidates('f1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+1); RAISE EXCEPTION 'FAIL disabled module inspection'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM finance.bank_statement_lines) THEN RAISE EXCEPTION 'FAIL disabled module visibility'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a1260000-0000-0000-0000-000000000001',module_id,true,'b1260000-0000-0000-0000-000000000001','Synthetic statement module restore' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_statement_line('f1260000-0000-0000-0000-000000000001','e1260000-0000-0000-0000-000000000001',(clock_timestamp() AT TIME ZONE 'UTC')::date,30,'IRR',decode(repeat('ab',32),'hex'));
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id IN ('a1260000-0000-0000-0000-000000000001','a1260000-0000-0000-0000-000000000002'))<>7
 OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id IN ('a1260000-0000-0000-0000-000000000001','a1260000-0000-0000-0000-000000000002') AND entity_type='finance.bank_statement_lines')<>7
 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines s WHERE s.tenant_id IN ('a1260000-0000-0000-0000-000000000001','a1260000-0000-0000-0000-000000000002') AND (SELECT count(*) FROM ops.audit_events e WHERE e.tenant_id=s.tenant_id AND e.entity_type='finance.bank_statement_lines' AND e.entity_id=s.line_id AND e.actor_user_id=s.recorded_by)<>1)
 THEN RAISE EXCEPTION 'FAIL evidence/audit counts'; END IF;
 IF (SELECT je FROM statement126_before) IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(j) ORDER BY tenant_id,entry_id) FROM finance.journal_entries j)
 OR (SELECT jl FROM statement126_before) IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(j) ORDER BY tenant_id,entry_id,account_id) FROM finance.journal_lines j)
 OR (SELECT tb FROM statement126_before) IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant_id,account_id) FROM finance.trial_balance t)
 OR (SELECT settlements FROM statement126_before) IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(s) ORDER BY tenant_id,settlement_id) FROM finance.supplier_settlements s)
 OR (SELECT invoices FROM statement126_before) IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(i) ORDER BY tenant_id,invoice_id) FROM finance.supplier_invoices i)
 THEN RAISE EXCEPTION 'FAIL canonical financial facts changed'; END IF;
END $$;
ROLLBACK;
\echo PASS 0126 synthetic statement evidence: stable identities, conflicting replay, zero/one/many read-only candidates, shared ledger ambiguity, ACL/RLS, independent tenant, rollback/audit, inactive bank and unchanged canonical journal/payables
