-- 0118: additive fix of observed counterparty post-lock authorization race.
-- Same identity, lock, owner, ACL, RLS and write path; no new schema or data.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test DB required'; END IF; END $$;
CREATE OR REPLACE FUNCTION procurement.register_counterparty(p_key text,p_customer uuid,p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=procurement.require_access('procurement.supplier.write'); prior procurement.counterparties%ROWTYPE; cid uuid;
BEGIN
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9_-]{0,99}$' OR (p_customer IS NULL)=(p_name IS NULL)
 THEN RAISE EXCEPTION 'Invalid counterparty' USING ERRCODE='22023'; END IF;
 IF p_customer IS NOT NULL THEN
 IF NOT iam.has_permission('crm.read') OR NOT platform.module_enabled('crm') THEN RAISE EXCEPTION 'CRM access denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM crm.customers WHERE tenant_id=t AND customer_id=p_customer) THEN RAISE EXCEPTION 'Customer unavailable' USING ERRCODE='23503'; END IF;
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('procurement-party',t,p_key)::text,0));
 -- READ COMMITTED: a fresh command snapshot after the advisory wait.
 -- Reject both new admission and exact replay if authorization was revoked.
 IF t IS DISTINCT FROM procurement.require_access('procurement.supplier.write')
 THEN RAISE EXCEPTION 'Procurement tenant context changed' USING ERRCODE='42501'; END IF;
 IF p_customer IS NOT NULL THEN
  IF iam.has_permission('crm.read') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true
  THEN RAISE EXCEPTION 'CRM access denied' USING ERRCODE='42501'; END IF;
  IF NOT EXISTS(SELECT 1 FROM crm.customers WHERE tenant_id=t AND customer_id=p_customer)
  THEN RAISE EXCEPTION 'Customer unavailable' USING ERRCODE='23503'; END IF;
 END IF;
 SELECT * INTO prior FROM procurement.counterparties WHERE tenant_id=t AND party_key=p_key;
 IF FOUND THEN
 IF prior.customer_id IS DISTINCT FROM p_customer OR prior.standalone_name IS DISTINCT FROM p_name THEN RAISE EXCEPTION 'Counterparty conflict' USING ERRCODE='23505'; END IF;
 RETURN prior.counterparty_id;
 END IF;
 INSERT INTO procurement.counterparties(tenant_id,party_key,customer_id,standalone_name,created_by)
 VALUES(t,p_key,p_customer,p_name,iam.current_user_id()) RETURNING counterparty_id INTO cid;
 RETURN cid;
END $$;
COMMIT;
