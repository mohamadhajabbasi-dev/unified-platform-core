-- 0114: optional chart-of-accounts hierarchy on the existing account master.
-- Synthetic prototype only: no rollups, posting restrictions or financial classification policy.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
INSERT INTO iam.permissions VALUES ('finance.accounts.hierarchy.write','Maintain provisional tenant account parent relationships');
ALTER TABLE finance.accounts ADD COLUMN parent_account_id uuid,
 ADD CONSTRAINT account_parent_fk FOREIGN KEY(tenant_id,parent_account_id,currency) REFERENCES finance.accounts(tenant_id,account_id,currency),
 ADD CONSTRAINT account_parent_not_self CHECK(parent_account_id IS DISTINCT FROM account_id);
CREATE INDEX account_parent_idx ON finance.accounts(tenant_id,parent_account_id) WHERE parent_account_id IS NOT NULL;
-- Existing table-level INSERT covers new columns; preserve legacy root creation and grants,
-- but prevent bypass of graph serialization/audit through nonnull direct INSERT.
CREATE POLICY account_parent_insert_root_only ON finance.accounts AS RESTRICTIVE FOR INSERT TO upc_runtime
 WITH CHECK(parent_account_id IS NULL);
CREATE ROLE upc_account_tree_executor NOLOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA finance,iam,platform TO upc_account_tree_executor;
GRANT EXECUTE ON FUNCTION iam.current_tenant_id(),iam.has_permission(text),platform.module_enabled(text) TO upc_account_tree_executor;
GRANT SELECT(tenant_id,account_id,parent_account_id,account_type,currency),UPDATE(parent_account_id)
 ON finance.accounts TO upc_account_tree_executor;
CREATE POLICY account_tree_read ON finance.accounts FOR SELECT TO upc_account_tree_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.accounts.hierarchy.write') AND platform.module_enabled('finance'));
CREATE POLICY account_tree_update ON finance.accounts FOR UPDATE TO upc_account_tree_executor
 USING(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.accounts.hierarchy.write') AND platform.module_enabled('finance'))
 WITH CHECK(tenant_id=iam.current_tenant_id() AND iam.has_permission('finance.read')
 AND iam.has_permission('finance.accounts.hierarchy.write') AND platform.module_enabled('finance'));
CREATE FUNCTION ops.record_account_parent_change() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); actor uuid:=iam.current_user_id();
BEGIN
 IF TG_OP<>'UPDATE' OR TG_TABLE_SCHEMA<>'finance' OR TG_TABLE_NAME<>'accounts'
 OR t IS NULL OR actor IS NULL OR NEW.tenant_id IS DISTINCT FROM t
 OR OLD.tenant_id IS DISTINCT FROM t THEN RAISE EXCEPTION 'Account hierarchy audit scope mismatch' USING ERRCODE='42501'; END IF;
 INSERT INTO ops.audit_events(tenant_id,actor_user_id,event_type,entity_type,entity_id)
 VALUES(t,actor,'account_parent_changed','finance.accounts',NEW.account_id);
 RETURN NULL;
END $$;
ALTER FUNCTION ops.record_account_parent_change() OWNER TO upc_audit_writer;
REVOKE ALL ON FUNCTION ops.record_account_parent_change() FROM PUBLIC,upc_runtime;
CREATE TRIGGER account_parent_audit AFTER UPDATE OF parent_account_id ON finance.accounts FOR EACH ROW
 WHEN (OLD.parent_account_id IS DISTINCT FROM NEW.parent_account_id)
 EXECUTE FUNCTION ops.record_account_parent_change();
CREATE FUNCTION finance.set_account_parent(p_child uuid,p_parent uuid) RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=iam.current_tenant_id(); prior uuid; typ text; cur text; contains_child boolean; reaches_root boolean;
BEGIN
 IF t IS NULL OR NOT iam.has_permission('finance.read') OR NOT iam.has_permission('finance.accounts.hierarchy.write')
 OR NOT platform.module_enabled('finance') THEN RAISE EXCEPTION 'Account hierarchy access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_child IS NULL THEN RAISE EXCEPTION 'Child required' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-account-tree',t)::text,0));
 -- Recheck after waiting. Existing 0052 account mutation barrier remains active.
 IF t IS DISTINCT FROM iam.current_tenant_id() OR NOT iam.has_permission('finance.read')
 OR NOT iam.has_permission('finance.accounts.hierarchy.write') OR NOT platform.module_enabled('finance')
 THEN RAISE EXCEPTION 'Account hierarchy access denied' USING ERRCODE='42501'; END IF;
 SELECT parent_account_id,account_type,currency INTO prior,typ,cur FROM finance.accounts WHERE tenant_id=t AND account_id=p_child;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account unavailable' USING ERRCODE='23503'; END IF;
 IF p_parent IS NOT NULL THEN
  IF NOT EXISTS(SELECT 1 FROM finance.accounts WHERE tenant_id=t AND account_id=p_parent)
   THEN RAISE EXCEPTION 'Account unavailable' USING ERRCODE='23503'; END IF;
  -- Narrow provisional scope only; mixed type/currency grouping and reporting policy remain open.
  IF NOT EXISTS(SELECT 1 FROM finance.accounts WHERE tenant_id=t AND account_id=p_parent AND account_type=typ AND currency=cur)
   THEN RAISE EXCEPTION 'Account type or currency mismatch' USING ERRCODE='23514'; END IF;
  WITH RECURSIVE ancestors(account_id,parent_account_id) AS (
   SELECT a.account_id,a.parent_account_id FROM finance.accounts a WHERE a.tenant_id=t AND a.account_id=p_parent
   UNION
   SELECT a.account_id,a.parent_account_id FROM finance.accounts a JOIN ancestors x ON a.account_id=x.parent_account_id WHERE a.tenant_id=t
  )
  SELECT COALESCE(bool_or(account_id=p_child),false),COALESCE(bool_or(parent_account_id IS NULL),false)
   INTO contains_child,reaches_root FROM ancestors;
  IF contains_child OR NOT reaches_root THEN RAISE EXCEPTION 'Account cycle or invalid ancestry' USING ERRCODE='23514'; END IF;
 END IF;
 IF prior IS DISTINCT FROM p_parent THEN
  UPDATE finance.accounts SET parent_account_id=p_parent WHERE tenant_id=t AND account_id=p_child;
  IF NOT FOUND THEN RAISE EXCEPTION 'Account hierarchy update denied' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN p_child;
END $$;
ALTER FUNCTION finance.set_account_parent(uuid,uuid) OWNER TO upc_account_tree_executor;
REVOKE ALL ON FUNCTION finance.set_account_parent(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.set_account_parent(uuid,uuid) TO upc_runtime;
COMMENT ON COLUMN finance.accounts.parent_account_id IS 'Optional same-tenant/currency provisional grouping; runtime mutation only through audited tree API with same-type check. No rollup or leaf-only posting policy; no backfill.';
COMMIT;
