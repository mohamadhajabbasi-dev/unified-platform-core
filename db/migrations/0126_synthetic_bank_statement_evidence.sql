-- 0126: synthetic bank statement evidence and read-only journal candidate inspection.
-- External business evidence only; not a balance, provider receipt, posting or reconciliation decision.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test DB required'; END IF; END $$;
INSERT INTO iam.permissions VALUES
 ('finance.bank_statements.read','Read synthetic bank statement evidence and inspect journal candidates'),
 ('finance.bank_statements.write','Register synthetic immutable bank statement evidence');
CREATE ROLE upc_bank_statement_executor NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE TABLE finance.bank_statement_lines (
 tenant_id uuid NOT NULL,
 line_id uuid NOT NULL CHECK(line_id<>'00000000-0000-0000-0000-000000000000'::uuid),
 bank_account_id uuid NOT NULL,
 booked_on date NOT NULL CHECK(isfinite(booked_on)),
 amount numeric(40,4) NOT NULL CHECK(amount<>0 AND amount<>'NaN'::numeric AND abs(amount)<1e36::numeric),
 evidence_digest bytea NOT NULL CHECK(octet_length(evidence_digest)=32),
 recorded_by uuid NOT NULL REFERENCES core.users(user_id),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,line_id),
 FOREIGN KEY(tenant_id,bank_account_id) REFERENCES finance.bank_accounts(tenant_id,bank_account_id)
);
CREATE INDEX bank_statement_bank_date_idx ON finance.bank_statement_lines(tenant_id,bank_account_id,booked_on);
COMMENT ON TABLE finance.bank_statement_lines IS 'Immutable synthetic external evidence; tenant-wide opaque line identity, currency derived from existing bank registration. Signed amount uses synthetic ledger convention only. Not a real provider receipt, verified bank transaction, bank balance, payment, posting or reconciliation decision.';
ALTER TABLE finance.bank_statement_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.bank_statement_lines FORCE ROW LEVEL SECURITY;
REVOKE ALL ON finance.bank_statement_lines FROM PUBLIC;
CREATE POLICY bank_statement_runtime_read ON finance.bank_statement_lines FOR SELECT TO upc_runtime
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_statements.read')
 AND platform.module_enabled('finance'));
CREATE POLICY bank_statement_executor_read ON finance.bank_statement_lines FOR SELECT TO upc_bank_statement_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_statements.read')
 AND iam.has_permission('finance.bank_statements.write') AND platform.module_enabled('finance'));
CREATE POLICY bank_statement_executor_insert ON finance.bank_statement_lines FOR INSERT TO upc_bank_statement_executor
 WITH CHECK(tenant_id=iam.current_tenant_id() AND recorded_by=iam.current_user_id()
 AND iam.has_permission('finance.read') AND iam.has_permission('finance.bank_accounts.read')
 AND iam.has_permission('finance.bank_statements.read') AND iam.has_permission('finance.bank_statements.write')
 AND platform.module_enabled('finance'));
CREATE POLICY bank_statement_bank_dependency ON finance.bank_accounts FOR SELECT TO upc_bank_statement_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_statements.read')
 AND iam.has_permission('finance.bank_statements.write') AND platform.module_enabled('finance'));
GRANT USAGE ON SCHEMA finance,iam,platform TO upc_bank_statement_executor;
GRANT EXECUTE ON FUNCTION iam.current_tenant_id(),iam.current_user_id(),iam.has_permission(text),platform.module_enabled(text) TO upc_bank_statement_executor;
GRANT SELECT(tenant_id,bank_account_id,currency,is_active) ON finance.bank_accounts TO upc_bank_statement_executor;
GRANT SELECT ON finance.bank_statement_lines TO upc_runtime,upc_bank_statement_executor;
GRANT INSERT(tenant_id,line_id,bank_account_id,booked_on,amount,evidence_digest,recorded_by) ON finance.bank_statement_lines TO upc_bank_statement_executor;

CREATE FUNCTION ops.record_synthetic_bank_statement_line() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id();
BEGIN
 IF TG_OP<>'INSERT' OR TG_TABLE_SCHEMA<>'finance' OR TG_TABLE_NAME<>'bank_statement_lines'
 OR t IS NULL OR actor IS NULL OR NEW.tenant_id IS DISTINCT FROM t OR NEW.recorded_by IS DISTINCT FROM actor
 THEN RAISE EXCEPTION 'Statement evidence audit scope mismatch' USING ERRCODE='42501'; END IF;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(t,actor,'synthetic_bank_statement_line_registered','finance.bank_statement_lines',NEW.line_id);
 RETURN NULL;
END $$;
ALTER FUNCTION ops.record_synthetic_bank_statement_line() OWNER TO upc_audit_writer;
REVOKE ALL ON FUNCTION ops.record_synthetic_bank_statement_line() FROM PUBLIC,upc_runtime;
CREATE TRIGGER bank_statement_line_audit AFTER INSERT ON finance.bank_statement_lines
 FOR EACH ROW EXECUTE FUNCTION ops.record_synthetic_bank_statement_line();

CREATE FUNCTION finance.require_synthetic_statement_write() RETURNS uuid
 LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id();
BEGIN
 IF t IS NULL OR iam.current_user_id() IS NULL OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_statements.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_statements.write') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Statement evidence admission denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 RETURN t;
END $$;
ALTER FUNCTION finance.require_synthetic_statement_write() OWNER TO upc_bank_statement_executor;
REVOKE ALL ON FUNCTION finance.require_synthetic_statement_write() FROM PUBLIC,upc_runtime;

CREATE FUNCTION finance.register_synthetic_bank_statement_line(p_line uuid,p_bank uuid,p_booked_on date,p_amount numeric,p_currency text,p_digest bytea)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=finance.require_synthetic_statement_write(); prior finance.bank_statement_lines%ROWTYPE; active boolean; bank_currency text;
BEGIN
 IF p_line IS NULL OR p_line='00000000-0000-0000-0000-000000000000'::uuid
 OR p_bank IS NULL OR p_bank='00000000-0000-0000-0000-000000000000'::uuid
 OR p_booked_on IS NULL OR NOT isfinite(p_booked_on) OR p_amount IS NULL OR p_amount=0 OR p_amount='NaN'::numeric
 OR abs(p_amount)>=1e36::numeric OR p_amount<>round(p_amount,4)
 OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR p_digest IS NULL OR octet_length(p_digest)<>32
 THEN RAISE EXCEPTION 'Invalid synthetic statement evidence' USING ERRCODE='22023'; END IF;
 -- Reuse the bank lifecycle lock; then serialize the tenant-wide evidence identity.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-bank-account',t,p_bank)::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-statement-line',t,p_line)::text,0));
 IF t IS DISTINCT FROM finance.require_synthetic_statement_write()
 THEN RAISE EXCEPTION 'Statement scope changed' USING ERRCODE='42501'; END IF;
 SELECT currency,is_active INTO bank_currency,active FROM finance.bank_accounts WHERE tenant_id=t AND bank_account_id=p_bank;
 IF NOT FOUND OR bank_currency IS DISTINCT FROM p_currency THEN RAISE EXCEPTION 'Bank registration unavailable or currency mismatch' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM finance.bank_statement_lines WHERE tenant_id=t AND line_id=p_line;
 IF FOUND THEN
  IF prior.bank_account_id IS DISTINCT FROM p_bank OR prior.booked_on IS DISTINCT FROM p_booked_on
  OR prior.amount IS DISTINCT FROM p_amount OR prior.evidence_digest IS DISTINCT FROM p_digest
  THEN RAISE EXCEPTION 'Statement evidence identity conflict' USING ERRCODE='23505'; END IF;
  RETURN p_line;
 END IF;
 IF active IS DISTINCT FROM true THEN RAISE EXCEPTION 'Inactive bank registration' USING ERRCODE='55000'; END IF;
 INSERT INTO finance.bank_statement_lines(tenant_id,line_id,bank_account_id,booked_on,amount,evidence_digest,recorded_by)
 VALUES(t,p_line,p_bank,p_booked_on,p_amount,p_digest,iam.current_user_id());
 RETURN p_line;
END $$;
ALTER FUNCTION finance.register_synthetic_bank_statement_line(uuid,uuid,date,numeric,text,bytea) OWNER TO upc_bank_statement_executor;
REVOKE ALL ON FUNCTION finance.register_synthetic_bank_statement_line(uuid,uuid,date,numeric,text,bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.register_synthetic_bank_statement_line(uuid,uuid,date,numeric,text,bytea) TO upc_runtime;

CREATE FUNCTION finance.inspect_synthetic_statement_candidates(p_line uuid,p_from date,p_until date)
 RETURNS TABLE(entry_id uuid,account_id uuid,posting_date date,currency text,amount numeric)
 LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); a uuid; c text; amt numeric;
BEGIN
 IF t IS NULL OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_statements.read') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Statement candidate access denied' USING ERRCODE='42501'; END IF;
 IF p_line IS NULL OR p_from IS NULL OR p_until IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_until)
 OR p_until<=p_from OR p_until-p_from>366
 THEN RAISE EXCEPTION 'Invalid synthetic candidate inspection window' USING ERRCODE='22023'; END IF;
 SELECT b.account_id,b.currency,s.amount INTO a,c,amt
 FROM finance.bank_statement_lines s JOIN finance.bank_accounts b USING(tenant_id,bank_account_id)
 WHERE s.tenant_id=t AND s.line_id=p_line;
 IF NOT FOUND THEN RAISE EXCEPTION 'Statement evidence unavailable' USING ERRCODE='23503'; END IF;
 RETURN QUERY
 SELECT l.entry_id,l.account_id,(e.posted_at AT TIME ZONE 'UTC')::date,l.currency,l.amount::numeric
 FROM finance.journal_lines l JOIN finance.journal_entries e USING(tenant_id,entry_id,currency)
 WHERE l.tenant_id=t AND l.account_id=a AND l.currency=c AND l.amount=amt
 AND (e.posted_at AT TIME ZONE 'UTC')::date>=p_from AND (e.posted_at AT TIME ZONE 'UTC')::date<p_until
 ORDER BY e.posted_at,l.entry_id;
END $$;
REVOKE ALL ON FUNCTION finance.inspect_synthetic_statement_candidates(uuid,date,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.inspect_synthetic_statement_candidates(uuid,date,date) TO upc_runtime;
COMMENT ON FUNCTION finance.inspect_synthetic_statement_candidates(uuid,date,date) IS 'Read-only synthetic candidates by linked ledger account/currency/signed amount and caller-selected UTC posting window [from,until), max 366 days. Zero/one/many candidates are not a match decision, especially if registrations share a ledger. No persisted link, provider trust, approval, posting or balance.';
COMMIT;
