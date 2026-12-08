-- Compare-and-set transition on the existing ticket queue; no new state master.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regprocedure('crm.set_ticket_queue(uuid,uuid)') IS NULL
 OR to_regprocedure('crm.set_ticket_queue(uuid,uuid,uuid)') IS NOT NULL
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_queue_executor' AND NOT rolcanlogin AND NOT rolsuper AND NOT rolbypassrls)
 OR pg_has_role('upc_runtime','upc_queue_executor','MEMBER')
 OR NOT has_function_privilege('upc_queue_executor','platform.has_paid_entitlement(text)','EXECUTE')
 THEN RAISE EXCEPTION 'Unexpected queue transfer predecessor'; END IF;
END $guard$;
-- Harden the sole canonical writer while preserving its existing API, OID, owner and ACL.
CREATE OR REPLACE FUNCTION crm.set_ticket_queue(p_ticket uuid,p_queue uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $queue_writer$
DECLARE t uuid:=iam.current_tenant_id(); prior uuid; ticket_found boolean;
BEGIN
 IF t IS NULL OR iam.has_permission('crm.engagement.read') IS DISTINCT FROM true OR iam.has_permission('crm.engagement.write') IS DISTINCT FROM true OR iam.has_permission('crm.queues.write') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_ticket IS NULL THEN RAISE EXCEPTION 'Ticket required' USING ERRCODE='22023'; END IF;
 SELECT queue_id INTO prior FROM crm.support_tickets WHERE tenant_id=t AND ticket_id=p_ticket FOR UPDATE;
 ticket_found:=FOUND;
 IF t IS DISTINCT FROM iam.current_tenant_id() OR t IS NULL OR iam.has_permission('crm.engagement.read') IS DISTINCT FROM true OR iam.has_permission('crm.engagement.write') IS DISTINCT FROM true OR iam.has_permission('crm.queues.write') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 IF NOT ticket_found THEN RAISE EXCEPTION 'Ticket or queue unavailable' USING ERRCODE='23503'; END IF;
 IF p_queue IS NOT NULL AND NOT EXISTS(SELECT 1 FROM crm.service_queues WHERE tenant_id=t AND queue_id=p_queue)
 THEN RAISE EXCEPTION 'Ticket or queue unavailable' USING ERRCODE='23503'; END IF;
 IF prior IS DISTINCT FROM p_queue THEN
  UPDATE crm.support_tickets SET queue_id=p_queue WHERE tenant_id=t AND ticket_id=p_ticket;
  IF NOT FOUND THEN RAISE EXCEPTION 'Queue assignment denied' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN p_ticket;
END $queue_writer$;
COMMENT ON FUNCTION crm.set_ticket_queue(uuid,uuid) IS 'Paid and permission-gated compatibility writer; unconditional intent, not stale-request protection.';
CREATE FUNCTION crm.set_ticket_queue(p_ticket uuid,p_expected_queue uuid,p_queue uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE t uuid:=iam.current_tenant_id(); prior uuid; ticket_found boolean;
BEGIN
 IF t IS NULL OR iam.has_permission('crm.engagement.read') IS DISTINCT FROM true OR iam.has_permission('crm.engagement.write') IS DISTINCT FROM true OR iam.has_permission('crm.queues.write') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Guarded queue transfer denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_ticket IS NULL THEN RAISE EXCEPTION 'Ticket required' USING ERRCODE='22023'; END IF;
 -- Lock the SAME canonical row used by the existing two-argument writer.
 SELECT queue_id INTO prior FROM crm.support_tickets WHERE tenant_id=t AND ticket_id=p_ticket FOR UPDATE;
 ticket_found:=FOUND;
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('crm.engagement.read') IS DISTINCT FROM true OR iam.has_permission('crm.engagement.write') IS DISTINCT FROM true OR iam.has_permission('crm.queues.write') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Guarded queue transfer denied after lock' USING ERRCODE='42501'; END IF;
 IF NOT ticket_found THEN RAISE EXCEPTION 'Ticket or queue unavailable' USING ERRCODE='23503'; END IF;
 IF prior IS DISTINCT FROM p_expected_queue THEN RAISE EXCEPTION 'Ticket queue changed; refresh before transfer' USING ERRCODE='40001'; END IF;
 RETURN crm.set_ticket_queue(p_ticket,p_queue);
END $fn$;
ALTER FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) OWNER TO upc_queue_executor;
REVOKE ALL ON FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) TO upc_runtime;
COMMENT ON FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) IS 'Explicit current queue compare-and-set; NULL denotes unassigned. Stale expected state is rejected; not version fencing or durable request replay. Two-argument compatibility writer shares paid gate but remains unconditional; ABA and stale legacy intents require an approved fencing contract.';
COMMIT;
