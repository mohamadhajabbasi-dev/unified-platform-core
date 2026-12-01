-- 0116: synthetic tenant-owned bank account registration and status only.
-- No actual bank identity, account number, posting, reconciliation or approved ownership policy.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
INSERT INTO iam.permissions VALUES
 ('finance.bank_accounts.read','Read synthetic tenant bank account registrations'),
 ('finance.bank_accounts.write','Register and change status of synthetic tenant bank accounts');
CREATE ROLE upc_bank_account_executor NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE TABLE finance.bank_accounts (
 tenant_id uuid NOT NULL REFERENCES core.tenants(tenant_id),
 bank_account_id uuid NOT NULL CHECK(bank_account_id<>'00000000-0000-0000-0000-000000000000'::uuid),
 account_id uuid NOT NULL,
 currency text NOT NULL CHECK(currency ~ '^[A-Z]{3}$'),
 is_active boolean NOT NULL DEFAULT true,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,bank_account_id),
 FOREIGN KEY(tenant_id,account_id,currency) REFERENCES finance.accounts(tenant_id,account_id,currency)
);
CREATE INDEX bank_account_ledger_idx ON finance.bank_accounts(tenant_id,account_id,currency);
COMMENT ON TABLE finance.bank_accounts IS 'Synthetic tenant-owned registration only; opaque test UUID, not a verified bank account identifier. No bank numbers, balances, posting or operational authorization.';
ALTER TABLE finance.bank_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.bank_accounts FORCE ROW LEVEL SECURITY;
REVOKE ALL ON finance.bank_accounts FROM PUBLIC;
CREATE POLICY bank_account_runtime_read ON finance.bank_accounts FOR SELECT TO upc_runtime
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND platform.module_enabled('finance'));
CREATE POLICY bank_account_executor_read ON finance.bank_accounts FOR SELECT TO upc_bank_account_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_accounts.write') AND platform.module_enabled('finance'));
CREATE POLICY bank_account_executor_insert ON finance.bank_accounts FOR INSERT TO upc_bank_account_executor
 WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_accounts.write') AND platform.module_enabled('finance'));
CREATE POLICY bank_account_executor_update ON finance.bank_accounts FOR UPDATE TO upc_bank_account_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_accounts.write') AND platform.module_enabled('finance'))
 WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.bank_accounts.read') AND iam.has_permission('finance.bank_accounts.write') AND platform.module_enabled('finance'));
GRANT USAGE ON SCHEMA finance,iam,platform TO upc_bank_account_executor;
GRANT EXECUTE ON FUNCTION iam.current_tenant_id(),iam.has_permission(text),platform.module_enabled(text) TO upc_bank_account_executor;
GRANT SELECT ON finance.bank_accounts TO upc_runtime,upc_bank_account_executor;
GRANT INSERT(tenant_id,bank_account_id,account_id,currency),UPDATE(is_active) ON finance.bank_accounts TO upc_bank_account_executor;

CREATE FUNCTION ops.record_bank_account_change() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id(); kind text;
BEGIN
 IF TG_TABLE_SCHEMA<>'finance' OR TG_TABLE_NAME<>'bank_accounts' OR t IS NULL OR actor IS NULL
 OR NEW.tenant_id IS DISTINCT FROM t THEN RAISE EXCEPTION 'Bank account audit scope mismatch' USING ERRCODE='42501'; END IF;
 IF TG_OP='INSERT' THEN kind:='bank_account_registered';
 ELSIF TG_OP='UPDATE' THEN
  IF OLD.tenant_id IS DISTINCT FROM t THEN RAISE EXCEPTION 'Bank account audit scope mismatch' USING ERRCODE='42501'; END IF;
  kind:=CASE WHEN NEW.is_active THEN 'bank_account_activated' ELSE 'bank_account_deactivated' END;
 ELSE RAISE EXCEPTION 'Unexpected bank account audit event' USING ERRCODE='42501';
 END IF;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(t,actor,kind,'finance.bank_accounts',NEW.bank_account_id);
 RETURN NULL;
END $$;
ALTER FUNCTION ops.record_bank_account_change() OWNER TO upc_audit_writer;
REVOKE ALL ON FUNCTION ops.record_bank_account_change() FROM PUBLIC,upc_runtime;
CREATE TRIGGER bank_account_insert_audit AFTER INSERT ON finance.bank_accounts FOR EACH ROW
 EXECUTE FUNCTION ops.record_bank_account_change();
CREATE TRIGGER bank_account_status_audit AFTER UPDATE OF is_active ON finance.bank_accounts FOR EACH ROW
 WHEN (OLD.is_active IS DISTINCT FROM NEW.is_active) EXECUTE FUNCTION ops.record_bank_account_change();

CREATE FUNCTION finance.register_synthetic_bank_account(p_bank_account_id uuid,p_account_id uuid,p_currency text) RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); prior finance.bank_accounts%ROWTYPE;
BEGIN
 IF t IS NULL OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.write') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Bank account registration denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_bank_account_id IS NULL OR p_bank_account_id='00000000-0000-0000-0000-000000000000'::uuid
 OR p_account_id IS NULL OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$'
 THEN RAISE EXCEPTION 'Invalid synthetic bank account identity' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-bank-account',t,p_bank_account_id)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.write') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Bank account registration denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM finance.bank_accounts WHERE tenant_id=t AND bank_account_id=p_bank_account_id;
 IF FOUND THEN
  IF prior.account_id IS DISTINCT FROM p_account_id OR prior.currency IS DISTINCT FROM p_currency
  THEN RAISE EXCEPTION 'Synthetic bank identity conflict' USING ERRCODE='23505'; END IF;
  RETURN p_bank_account_id;
 END IF;
 INSERT INTO finance.bank_accounts(tenant_id,bank_account_id,account_id,currency)
 VALUES(t,p_bank_account_id,p_account_id,p_currency);
 RETURN p_bank_account_id;
END $$;
ALTER FUNCTION finance.register_synthetic_bank_account(uuid,uuid,text) OWNER TO upc_bank_account_executor;
REVOKE ALL ON FUNCTION finance.register_synthetic_bank_account(uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.register_synthetic_bank_account(uuid,uuid,text) TO upc_runtime;

CREATE FUNCTION finance.set_synthetic_bank_account_active(p_bank_account_id uuid,p_active boolean) RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); prior boolean;
BEGIN
 IF t IS NULL OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.write') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Bank account status change denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_bank_account_id IS NULL OR p_bank_account_id='00000000-0000-0000-0000-000000000000'::uuid OR p_active IS NULL
 THEN RAISE EXCEPTION 'Invalid synthetic bank account status' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-bank-account',t,p_bank_account_id)::text,0));
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('finance.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.read') IS DISTINCT FROM true
 OR iam.has_permission('finance.bank_accounts.write') IS DISTINCT FROM true
 OR platform.module_enabled('finance') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Bank account status change denied' USING ERRCODE='42501'; END IF;
 SELECT is_active INTO prior FROM finance.bank_accounts WHERE tenant_id=t AND bank_account_id=p_bank_account_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic bank account unavailable' USING ERRCODE='23503'; END IF;
 IF prior IS DISTINCT FROM p_active THEN
  UPDATE finance.bank_accounts SET is_active=p_active WHERE tenant_id=t AND bank_account_id=p_bank_account_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bank account status change denied' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN p_bank_account_id;
END $$;
ALTER FUNCTION finance.set_synthetic_bank_account_active(uuid,boolean) OWNER TO upc_bank_account_executor;
REVOKE ALL ON FUNCTION finance.set_synthetic_bank_account_active(uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.set_synthetic_bank_account_active(uuid,boolean) TO upc_runtime;
COMMIT;
