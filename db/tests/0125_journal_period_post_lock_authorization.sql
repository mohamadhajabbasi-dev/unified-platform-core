\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_jp_auth_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_jp_auth_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_jp_auth_a,upc_jp_auth_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a9600000-0000-0000-0000-000000000001','jp-auth-a','Synthetic A'),
 ('a9600000-0000-0000-0000-000000000002','jp-auth-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b9600000-0000-0000-0000-000000000001','test','jp-auth-a'),
 ('b9600000-0000-0000-0000-000000000002','test','jp-auth-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a9600000-0000-0000-0000-000000000001','b9600000-0000-0000-0000-000000000001'),
 ('a9600000-0000-0000-0000-000000000002','b9600000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_jp_auth_a','a9600000-0000-0000-0000-000000000001','b9600000-0000-0000-0000-000000000001'),
 ('upc_jp_auth_b','a9600000-0000-0000-0000-000000000002','b9600000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'jp-auth-editor' FROM core.tenants WHERE tenant_key IN ('jp-auth-a','jp-auth-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='jp-auth-editor' AND p.permission_key IN ('finance.read','finance.post.manual','finance.period.manage');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='jp-auth-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic journal/period authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002') AND p.module_key='finance';
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 ('a9600000-0000-0000-0000-000000000001','c9600000-0000-0000-0000-000000000001','asset','Synthetic A asset','asset','IRR'),
 ('a9600000-0000-0000-0000-000000000001','d9600000-0000-0000-0000-000000000001','liability','Synthetic A liability','liability','IRR'),
 ('a9600000-0000-0000-0000-000000000002','c9600000-0000-0000-0000-000000000002','asset','Synthetic B asset','asset','IRR'),
 ('a9600000-0000-0000-0000-000000000002','d9600000-0000-0000-0000-000000000002','liability','Synthetic B liability','liability','IRR');
DO $$
DECLARE r text; f text;
BEGIN
 FOR r IN SELECT unnest(ARRAY['upc_jp_auth_a','upc_jp_auth_b']) LOOP
  IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r AND (rolsuper OR rolbypassrls)) OR pg_has_role(r,'upc_finance_executor','MEMBER') THEN
   RAISE EXCEPTION 'INVALID FIXTURE: privileged actor %',r;
  END IF;
  IF NOT has_function_privilege(r,'finance.post_manual(text,text,text,jsonb)','EXECUTE') OR NOT has_function_privilege(r,'finance.open_period(text,date,date)','EXECUTE') THEN RAISE EXCEPTION 'INVALID FIXTURE: missing public operation ACL'; END IF;
  FOR f IN SELECT unnest(ARRAY['finance.require_access(text)','finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)','finance.lock_periods(uuid)','finance.assign_period()','finance.try_inventory_period_barrier(uuid,boolean)','finance.guard_inventory_period_mutation()']) LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'INVALID FIXTURE: private function exposed %',f; END IF;
  END LOOP;
  FOR f IN SELECT unnest(ARRAY['finance.journal_entries','finance.journal_lines','finance.fiscal_periods']) LOOP
   IF has_table_privilege(r,f,'INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'INVALID FIXTURE: direct write %',f; END IF;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid IN ('finance.post_manual(text,text,text,jsonb)'::regprocedure,'finance.open_period(text,date,date)'::regprocedure) AND (proowner<>'upc_finance_executor'::regrole OR NOT prosecdef OR provolatile<>'v' OR NOT COALESCE(proconfig @> ARRAY['search_path=pg_catalog'],false))) THEN RAISE EXCEPTION 'INVALID FIXTURE: unexpected target metadata'; END IF;
 IF (SELECT count(*) FROM pg_class WHERE oid IN ('finance.journal_entries'::regclass,'finance.journal_lines'::regclass,'finance.fiscal_periods'::regclass) AND relrowsecurity AND relforcerowsecurity)<>3 THEN RAISE EXCEPTION 'INVALID FIXTURE: RLS not forced'; END IF;
END $$;
SET SESSION AUTHORIZATION upc_jp_auth_a;
SELECT finance.open_period('current',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+3);
DO $$
DECLARE j uuid; p uuid;
BEGIN
 j:=finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100)));
 IF finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100))) IS DISTINCT FROM j THEN RAISE EXCEPTION 'FAIL exact manual replay'; END IF;
 p:=finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+10,(clock_timestamp() AT TIME ZONE 'UTC')::date+12);
 IF finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+10,(clock_timestamp() AT TIME ZONE 'UTC')::date+12) IS DISTINCT FROM p THEN RAISE EXCEPTION 'FAIL exact period replay'; END IF;
 BEGIN
  PERFORM finance.post_manual('paired','IRR','Conflicting memo',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100)));
  RAISE EXCEPTION 'FAIL manual conflict admitted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+14,(clock_timestamp() AT TIME ZONE 'UTC')::date+16);
  RAISE EXCEPTION 'FAIL period conflict admitted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM finance.post_manual('cross-tenant','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000002','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000002','amount',-100)));
  RAISE EXCEPTION 'FAIL foreign accounts admitted';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  PERFORM finance.post_manual('rollback','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100)));
  PERFORM finance.open_period('rollback-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+20,(clock_timestamp() AT TIME ZONE 'UTC')::date+22);
  RAISE EXCEPTION 'Synthetic rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM finance.journal_entries WHERE source_key='manual:rollback')
 OR EXISTS(SELECT 1 FROM finance.fiscal_periods WHERE period_name='rollback-period')
 THEN RAISE EXCEPTION 'FAIL rollback facts'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_jp_auth_b;
SELECT finance.open_period('current',(clock_timestamp() AT TIME ZONE 'UTC')::date-1,(clock_timestamp() AT TIME ZONE 'UTC')::date+3);
DO $$
DECLARE j uuid;
BEGIN
 IF EXISTS(SELECT 1 FROM finance.journal_entries WHERE tenant_id='a9600000-0000-0000-0000-000000000001')
 OR EXISTS(SELECT 1 FROM finance.fiscal_periods WHERE tenant_id='a9600000-0000-0000-0000-000000000001')
 THEN RAISE EXCEPTION 'FAIL cross-tenant read'; END IF;
 j:=finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000002','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000002','amount',-100)));
 IF finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000002','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000002','amount',-100))) IS DISTINCT FROM j THEN RAISE EXCEPTION 'FAIL tenant B exact replay'; END IF;
 PERFORM finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+10,(clock_timestamp() AT TIME ZONE 'UTC')::date+12);
END $$;
RESET SESSION AUTHORIZATION;

DELETE FROM iam.role_grants WHERE tenant_id='a9600000-0000-0000-0000-000000000001' AND permission_key='finance.post.manual' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a9600000-0000-0000-0000-000000000001' AND role_key='jp-auth-editor');
SET SESSION AUTHORIZATION upc_jp_auth_a;
DO $$ BEGIN
 BEGIN PERFORM finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100))); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.post_manual('denied','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100))); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.post.manual' FROM iam.roles WHERE tenant_id='a9600000-0000-0000-0000-000000000001' AND role_key='jp-auth-editor';

DELETE FROM iam.role_grants WHERE tenant_id='a9600000-0000-0000-0000-000000000001' AND permission_key='finance.period.manage' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='a9600000-0000-0000-0000-000000000001' AND role_key='jp-auth-editor');
SET SESSION AUTHORIZATION upc_jp_auth_a;
DO $$ BEGIN
 BEGIN PERFORM finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+10,(clock_timestamp() AT TIME ZONE 'UTC')::date+12); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.open_period('denied-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+25,(clock_timestamp() AT TIME ZONE 'UTC')::date+27); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO iam.role_grants SELECT tenant_id,role_id,'finance.period.manage' FROM iam.roles WHERE tenant_id='a9600000-0000-0000-0000-000000000001' AND role_key='jp-auth-editor';

INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a9600000-0000-0000-0000-000000000001',module_id,false,'b9600000-0000-0000-0000-000000000001','Synthetic paired 0125 deny' FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_jp_auth_a;
DO $$ BEGIN
 BEGIN PERFORM finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100))); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.post_manual('denied','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100))); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+10,(clock_timestamp() AT TIME ZONE 'UTC')::date+12); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM finance.open_period('denied-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+25,(clock_timestamp() AT TIME ZONE 'UTC')::date+27); RAISE EXCEPTION 'FAIL revoked new/replay admitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT 'a9600000-0000-0000-0000-000000000001',module_id,true,'b9600000-0000-0000-0000-000000000001','Synthetic paired 0125 restore' FROM platform.modules WHERE module_key='finance';

-- Verify committed-effect invariants and all deferred double-entry constraints.
SET SESSION AUTHORIZATION upc_jp_auth_a;
DO $$ BEGIN
 IF finance.post_manual('paired','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-000000000001','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-000000000001','amount',-100))) IS DISTINCT FROM (SELECT entry_id FROM finance.journal_entries WHERE source_key='manual:paired')
 OR finance.open_period('paired-period',(clock_timestamp() AT TIME ZONE 'UTC')::date+10,(clock_timestamp() AT TIME ZONE 'UTC')::date+12) IS DISTINCT FROM (SELECT period_id FROM finance.fiscal_periods WHERE period_name='paired-period')
 THEN RAISE EXCEPTION 'FAIL restored exact retry'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN
 IF (SELECT count(*) FROM finance.journal_entries WHERE tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002'))<>2
 OR (SELECT count(*) FROM finance.journal_lines WHERE tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002'))<>4
 OR (SELECT count(*) FROM finance.fiscal_periods WHERE tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002'))<>4
 OR EXISTS(SELECT 1 FROM finance.journal_lines WHERE tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002') GROUP BY tenant_id,entry_id HAVING count(*)<>2 OR sum(amount)<>0)
 OR EXISTS(SELECT 1 FROM finance.journal_entries j JOIN finance.fiscal_periods p USING(tenant_id,period_id) WHERE j.tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002') AND (p.period_name<>'current' OR NOT p.dates @> (j.posted_at AT TIME ZONE 'UTC')::date))
 THEN RAISE EXCEPTION 'FAIL journal/period invariants'; END IF;
END $$;
ROLLBACK;
\echo PASS 0125 manual and open-period authorization: ordinary roles, balanced journals, existing gate new/replay denial, isolation, conflict, rollback and restored retries
