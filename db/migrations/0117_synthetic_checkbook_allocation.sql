-- 0117: synthetic book range and immutable leaf allocation, not cheque issuance.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
INSERT INTO iam.permissions VALUES
 ('finance.checkbooks.read','Read synthetic checkbooks and allocations'),
 ('finance.checkbooks.write','Register synthetic checkbooks and allocate synthetic leaves');
CREATE ROLE upc_checkbook_executor NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE TABLE finance.bank_checkbooks (
 tenant_id uuid NOT NULL,
 checkbook_id uuid NOT NULL CHECK(checkbook_id<>'00000000-0000-0000-0000-000000000000'::uuid),
 bank_account_id uuid NOT NULL,
 leaf_range int8range NOT NULL CHECK(NOT isempty(leaf_range) AND NOT lower_inf(leaf_range) AND NOT upper_inf(leaf_range)
 AND lower(leaf_range)>=1 AND upper(leaf_range)<=1000000001),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,checkbook_id),
 FOREIGN KEY(tenant_id,bank_account_id) REFERENCES finance.bank_accounts(tenant_id,bank_account_id),
 EXCLUDE USING gist(tenant_id WITH =,bank_account_id WITH =,leaf_range WITH &&)
);
CREATE INDEX checkbook_bank_idx ON finance.bank_checkbooks(tenant_id,bank_account_id);
CREATE TABLE finance.checkbook_leaf_allocations (
 tenant_id uuid NOT NULL,
 allocation_id uuid NOT NULL CHECK(allocation_id<>'00000000-0000-0000-0000-000000000000'::uuid),
 checkbook_id uuid NOT NULL,
 leaf_ordinal bigint NOT NULL CHECK(leaf_ordinal BETWEEN 1 AND 1000000000),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,allocation_id),
 UNIQUE(tenant_id,checkbook_id,leaf_ordinal),
 FOREIGN KEY(tenant_id,checkbook_id) REFERENCES finance.bank_checkbooks(tenant_id,checkbook_id)
);
COMMENT ON TABLE finance.bank_checkbooks IS 'Synthetic ordinal ranges only; not real cheque serials or bank evidence.';
COMMENT ON TABLE finance.checkbook_leaf_allocations IS 'Immutable synthetic allocation fact, not issuance, payment or journal.';
GRANT USAGE ON SCHEMA finance,iam,platform TO upc_checkbook_executor;
GRANT EXECUTE ON FUNCTION iam.current_tenant_id(),iam.has_permission(text),platform.module_enabled(text) TO upc_checkbook_executor;
GRANT SELECT(tenant_id,bank_account_id,is_active) ON finance.bank_accounts TO upc_checkbook_executor;
CREATE POLICY checkbook_bank_dependency ON finance.bank_accounts FOR SELECT TO upc_checkbook_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance') AND iam.has_permission('finance.checkbooks.write'));
ALTER TABLE finance.bank_checkbooks ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.bank_checkbooks FORCE ROW LEVEL SECURITY;
REVOKE ALL ON finance.bank_checkbooks FROM PUBLIC;
CREATE POLICY checkbook_runtime_read ON finance.bank_checkbooks FOR SELECT TO upc_runtime USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance'));
CREATE POLICY checkbook_executor_read ON finance.bank_checkbooks FOR SELECT TO upc_checkbook_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance') AND iam.has_permission('finance.checkbooks.write'));
CREATE POLICY checkbook_executor_insert ON finance.bank_checkbooks FOR INSERT TO upc_checkbook_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance') AND iam.has_permission('finance.checkbooks.write'));
GRANT SELECT ON finance.bank_checkbooks TO upc_runtime,upc_checkbook_executor;
ALTER TABLE finance.checkbook_leaf_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.checkbook_leaf_allocations FORCE ROW LEVEL SECURITY;
REVOKE ALL ON finance.checkbook_leaf_allocations FROM PUBLIC;
CREATE POLICY checkbook_runtime_read ON finance.checkbook_leaf_allocations FOR SELECT TO upc_runtime USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance'));
CREATE POLICY checkbook_executor_read ON finance.checkbook_leaf_allocations FOR SELECT TO upc_checkbook_executor USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance') AND iam.has_permission('finance.checkbooks.write'));
CREATE POLICY checkbook_executor_insert ON finance.checkbook_leaf_allocations FOR INSERT TO upc_checkbook_executor WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.checkbooks.read') AND platform.module_enabled('finance') AND iam.has_permission('finance.checkbooks.write'));
GRANT SELECT ON finance.checkbook_leaf_allocations TO upc_runtime,upc_checkbook_executor;
GRANT INSERT(tenant_id,checkbook_id,bank_account_id,leaf_range) ON finance.bank_checkbooks TO upc_checkbook_executor;
GRANT INSERT(tenant_id,allocation_id,checkbook_id,leaf_ordinal) ON finance.checkbook_leaf_allocations TO upc_checkbook_executor;

CREATE FUNCTION finance.guard_synthetic_leaf_range() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM finance.bank_checkbooks b WHERE b.tenant_id=NEW.tenant_id
  AND b.checkbook_id=NEW.checkbook_id AND b.leaf_range @> NEW.leaf_ordinal)
 THEN RAISE EXCEPTION 'Leaf outside synthetic book' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION finance.guard_synthetic_leaf_range() FROM PUBLIC;
CREATE TRIGGER checkbook_leaf_range BEFORE INSERT ON finance.checkbook_leaf_allocations
 FOR EACH ROW EXECUTE FUNCTION finance.guard_synthetic_leaf_range();
CREATE FUNCTION ops.record_synthetic_checkbook_event() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id(); id uuid; kind text;
BEGIN
 IF TG_OP<>'INSERT' OR TG_TABLE_SCHEMA<>'finance' OR t IS NULL OR actor IS NULL OR NEW.tenant_id IS DISTINCT FROM t
 THEN RAISE EXCEPTION 'Checkbook audit scope mismatch' USING ERRCODE='42501'; END IF;
 IF TG_TABLE_NAME='bank_checkbooks' THEN id:=NEW.checkbook_id; kind:='synthetic_checkbook_registered';
 ELSIF TG_TABLE_NAME='checkbook_leaf_allocations' THEN id:=NEW.allocation_id; kind:='synthetic_leaf_allocated';
 ELSE RAISE EXCEPTION 'Unexpected checkbook audit target' USING ERRCODE='42501'; END IF;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(t,actor,kind,'finance.'||TG_TABLE_NAME,id);
 RETURN NULL;
END $$;
ALTER FUNCTION ops.record_synthetic_checkbook_event() OWNER TO upc_audit_writer;
REVOKE ALL ON FUNCTION ops.record_synthetic_checkbook_event() FROM PUBLIC,upc_runtime;
CREATE TRIGGER checkbook_insert_audit AFTER INSERT ON finance.bank_checkbooks
 FOR EACH ROW EXECUTE FUNCTION ops.record_synthetic_checkbook_event();
CREATE TRIGGER checkbook_leaf_audit AFTER INSERT ON finance.checkbook_leaf_allocations
 FOR EACH ROW EXECUTE FUNCTION ops.record_synthetic_checkbook_event();

CREATE FUNCTION finance.require_synthetic_checkbook_write() RETURNS uuid
 LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF t IS NULL OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.checkbooks.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.checkbooks.write') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Checkbook access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 RETURN t;
END $$;
ALTER FUNCTION finance.require_synthetic_checkbook_write() OWNER TO upc_checkbook_executor;
REVOKE ALL ON FUNCTION finance.require_synthetic_checkbook_write() FROM PUBLIC;
CREATE FUNCTION finance.register_synthetic_checkbook(p_book uuid,p_bank uuid,p_first bigint,p_last bigint) RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=finance.require_synthetic_checkbook_write(); prior finance.bank_checkbooks%ROWTYPE; r int8range; active boolean;
BEGIN
 IF p_book IS NULL OR p_book='00000000-0000-0000-0000-000000000000'::uuid OR p_bank IS NULL
 OR p_first IS NULL OR p_last IS NULL OR p_first<1 OR p_last>1000000000 OR p_first>p_last
 THEN RAISE EXCEPTION 'Invalid synthetic book' USING ERRCODE='22023'; END IF;
 r:=int8range(p_first,p_last+1,'[)');
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-bank-account',t,p_bank)::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-checkbook-id',t,p_book)::text,0));
 IF t IS DISTINCT FROM finance.require_synthetic_checkbook_write() THEN RAISE EXCEPTION 'Checkbook scope changed' USING ERRCODE='42501'; END IF;
 SELECT is_active INTO active FROM finance.bank_accounts WHERE tenant_id=t AND bank_account_id=p_bank;
 IF NOT FOUND THEN RAISE EXCEPTION 'Bank registration unavailable' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM finance.bank_checkbooks WHERE tenant_id=t AND checkbook_id=p_book;
 IF FOUND THEN
  IF prior.bank_account_id IS DISTINCT FROM p_bank OR prior.leaf_range IS DISTINCT FROM r
  THEN RAISE EXCEPTION 'Synthetic book identity conflict' USING ERRCODE='23505'; END IF;
  RETURN p_book;
 END IF;
 IF active IS DISTINCT FROM true THEN RAISE EXCEPTION 'Inactive bank registration' USING ERRCODE='55000'; END IF;
 INSERT INTO finance.bank_checkbooks(tenant_id,checkbook_id,bank_account_id,leaf_range) VALUES(t,p_book,p_bank,r);
 RETURN p_book;
END $$;
ALTER FUNCTION finance.register_synthetic_checkbook(uuid,uuid,bigint,bigint) OWNER TO upc_checkbook_executor;
REVOKE ALL ON FUNCTION finance.register_synthetic_checkbook(uuid,uuid,bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.register_synthetic_checkbook(uuid,uuid,bigint,bigint) TO upc_runtime;

CREATE FUNCTION finance.allocate_synthetic_checkbook_leaf(p_allocation uuid,p_book uuid,p_ordinal bigint) RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=finance.require_synthetic_checkbook_write(); book finance.bank_checkbooks%ROWTYPE; prior finance.checkbook_leaf_allocations%ROWTYPE; active boolean;
BEGIN
 IF p_allocation IS NULL OR p_allocation='00000000-0000-0000-0000-000000000000'::uuid OR p_book IS NULL
 OR p_ordinal IS NULL OR p_ordinal NOT BETWEEN 1 AND 1000000000
 THEN RAISE EXCEPTION 'Invalid synthetic leaf' USING ERRCODE='22023'; END IF;
 SELECT * INTO book FROM finance.bank_checkbooks WHERE tenant_id=t AND checkbook_id=p_book;
 IF NOT FOUND THEN RAISE EXCEPTION 'Book unavailable' USING ERRCODE='23503'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-bank-account',t,book.bank_account_id)::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-checkbook-allocation',t,p_allocation)::text,0));
 IF t IS DISTINCT FROM finance.require_synthetic_checkbook_write() THEN RAISE EXCEPTION 'Checkbook scope changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO book FROM finance.bank_checkbooks WHERE tenant_id=t AND checkbook_id=p_book;
 IF NOT FOUND THEN RAISE EXCEPTION 'Book unavailable' USING ERRCODE='23503'; END IF;
 SELECT is_active INTO active FROM finance.bank_accounts WHERE tenant_id=t AND bank_account_id=book.bank_account_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Bank registration unavailable' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM finance.checkbook_leaf_allocations WHERE tenant_id=t AND allocation_id=p_allocation;
 IF FOUND THEN
  IF prior.checkbook_id IS DISTINCT FROM p_book OR prior.leaf_ordinal IS DISTINCT FROM p_ordinal
  THEN RAISE EXCEPTION 'Synthetic allocation identity conflict' USING ERRCODE='23505'; END IF;
  RETURN p_allocation;
 END IF;
 IF active IS DISTINCT FROM true THEN RAISE EXCEPTION 'Inactive bank registration' USING ERRCODE='55000'; END IF;
 IF NOT book.leaf_range @> p_ordinal THEN RAISE EXCEPTION 'Leaf outside synthetic book' USING ERRCODE='23514'; END IF;
 INSERT INTO finance.checkbook_leaf_allocations(tenant_id,allocation_id,checkbook_id,leaf_ordinal) VALUES(t,p_allocation,p_book,p_ordinal);
 RETURN p_allocation;
END $$;
ALTER FUNCTION finance.allocate_synthetic_checkbook_leaf(uuid,uuid,bigint) OWNER TO upc_checkbook_executor;
REVOKE ALL ON FUNCTION finance.allocate_synthetic_checkbook_leaf(uuid,uuid,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.allocate_synthetic_checkbook_leaf(uuid,uuid,bigint) TO upc_runtime;
CREATE VIEW finance.synthetic_checkbook_counts WITH (security_invoker=true) AS
 SELECT b.tenant_id,b.checkbook_id,upper(b.leaf_range)-lower(b.leaf_range) AS total_leaves,
 count(a.allocation_id) AS allocated_leaves,upper(b.leaf_range)-lower(b.leaf_range)-count(a.allocation_id) AS remaining_leaves
 FROM finance.bank_checkbooks b LEFT JOIN finance.checkbook_leaf_allocations a USING(tenant_id,checkbook_id)
 GROUP BY b.tenant_id,b.checkbook_id,b.leaf_range;
REVOKE ALL ON finance.synthetic_checkbook_counts FROM PUBLIC;
GRANT SELECT ON finance.synthetic_checkbook_counts TO upc_runtime;
COMMIT;
