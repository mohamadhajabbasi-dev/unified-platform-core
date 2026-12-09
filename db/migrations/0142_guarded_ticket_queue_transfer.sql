-- Compare-and-set transition on the existing ticket queue; no new state master.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $guard$ BEGIN
 IF current_database()<>'upc_greenfield_test'
 OR to_regprocedure('crm.set_ticket_queue(uuid,uuid)') IS NULL
 OR to_regprocedure('crm.set_ticket_queue(uuid,uuid,uuid)') IS NOT NULL
 OR to_regprocedure('crm.set_ticket_queue(uuid,uuid,bigint,uuid)') IS NOT NULL
 OR to_regprocedure('crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint)') IS NOT NULL
 OR EXISTS(SELECT 1 FROM pg_attribute WHERE attrelid='crm.support_tickets'::regclass AND attname IN ('queue_revision','queue_fenced') AND NOT attisdropped)
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_queue_executor' AND NOT rolcanlogin AND NOT rolsuper AND NOT rolbypassrls)
 OR pg_has_role('upc_runtime','upc_queue_executor','MEMBER')
 OR NOT has_function_privilege('upc_queue_executor','platform.has_paid_entitlement(text)','EXECUTE')
 THEN RAISE EXCEPTION 'Unexpected queue transfer predecessor'; END IF;
END $guard$;
-- Provisional technical contract: revision follows every queue change; first actual versioned
-- transfer explicitly adopts a ticket. Legacy callers remain compatible on unadopted tickets.
-- No global adoption, no new queue table, no receipt or durable replay contract.
ALTER TABLE crm.support_tickets
 ADD COLUMN queue_revision bigint NOT NULL DEFAULT 0 CHECK(queue_revision>=0),
 ADD COLUMN queue_fenced boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT support_ticket_queue_fence_revision CHECK(NOT queue_fenced OR queue_revision>0);
GRANT SELECT(queue_revision,queue_fenced),UPDATE(queue_revision,queue_fenced)
 ON crm.support_tickets TO upc_queue_executor;
COMMENT ON COLUMN crm.support_tickets.queue_revision IS 'Monotonic revision of actual queue changes since 0142; existing facts start at zero.';
COMMENT ON COLUMN crm.support_tickets.queue_fenced IS 'Explicitly adopted by first state-changing versioned transfer; unversioned writers then reject. Prototype only.';
-- Sole mutation implementation. Private invoker runs within one of the existing/new
-- SECURITY DEFINER wrappers; runtime cannot execute it directly or assume its owner.
CREATE FUNCTION crm.apply_ticket_queue_transition(p_ticket uuid,p_queue uuid,p_mode text,p_expected_queue uuid,p_expected_revision bigint)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $queue_transition$
DECLARE t uuid:=iam.current_tenant_id(); prior uuid; revision bigint; fenced boolean; ticket_found boolean;
BEGIN
 IF t IS NULL OR iam.has_permission('crm.engagement.read') IS DISTINCT FROM true OR iam.has_permission('crm.engagement.write') IS DISTINCT FROM true OR iam.has_permission('crm.queues.write') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501'; END IF;
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'READ COMMITTED required' USING ERRCODE='25000'; END IF;
 IF p_ticket IS NULL OR p_mode IS NULL OR p_mode NOT IN ('legacy','cas','versioned')
 OR (p_mode='versioned' AND (p_expected_revision IS NULL OR p_expected_revision<0))
 OR (p_mode<>'versioned' AND p_expected_revision IS NOT NULL) THEN RAISE EXCEPTION 'Invalid queue transition' USING ERRCODE='22023'; END IF;
 SELECT queue_id,queue_revision,queue_fenced INTO prior,revision,fenced
 FROM crm.support_tickets WHERE tenant_id=t AND ticket_id=p_ticket FOR UPDATE;
 ticket_found:=FOUND;
 IF t IS DISTINCT FROM iam.current_tenant_id() OR iam.has_permission('crm.engagement.read') IS DISTINCT FROM true OR iam.has_permission('crm.engagement.write') IS DISTINCT FROM true OR iam.has_permission('crm.queues.write') IS DISTINCT FROM true OR platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN
  IF p_mode='legacy' THEN RAISE EXCEPTION 'Queue access denied' USING ERRCODE='42501';
  ELSE RAISE EXCEPTION 'Guarded queue transfer denied after lock' USING ERRCODE='42501'; END IF;
 END IF;
 IF NOT ticket_found THEN RAISE EXCEPTION 'Ticket or queue unavailable' USING ERRCODE='23503'; END IF;
 IF fenced AND p_mode<>'versioned' THEN RAISE EXCEPTION 'Ticket requires versioned transfer' USING ERRCODE='40001'; END IF;
 IF p_mode<>'legacy' AND prior IS DISTINCT FROM p_expected_queue THEN RAISE EXCEPTION 'Ticket queue changed; refresh before transfer' USING ERRCODE='40001'; END IF;
 IF p_mode='versioned' AND revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Ticket queue revision changed; refresh before transfer' USING ERRCODE='40001'; END IF;
 IF p_queue IS NOT NULL AND NOT EXISTS(SELECT 1 FROM crm.service_queues WHERE tenant_id=t AND queue_id=p_queue)
 THEN RAISE EXCEPTION 'Ticket or queue unavailable' USING ERRCODE='23503'; END IF;
 -- No-op does not increment revision, adopt a fence or emit another audit event.
 IF prior IS DISTINCT FROM p_queue THEN
  UPDATE crm.support_tickets SET queue_id=p_queue,queue_revision=revision+1,queue_fenced=(fenced OR p_mode='versioned')
   WHERE tenant_id=t AND ticket_id=p_ticket;
  IF NOT FOUND THEN RAISE EXCEPTION 'Queue assignment denied' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN p_ticket;
END $queue_transition$;
ALTER FUNCTION crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint) OWNER TO upc_queue_executor;
REVOKE ALL ON FUNCTION crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint) FROM PUBLIC;
CREATE OR REPLACE FUNCTION crm.set_ticket_queue(p_ticket uuid,p_queue uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $legacy$
BEGIN
 RETURN crm.apply_ticket_queue_transition(p_ticket,p_queue,'legacy',NULL,NULL);
END $legacy$;
COMMENT ON FUNCTION crm.set_ticket_queue(uuid,uuid) IS 'Paid compatibility writer for unadopted tickets only. Cannot express stale intent; delegates to sole transition.';
CREATE FUNCTION crm.set_ticket_queue(p_ticket uuid,p_expected_queue uuid,p_queue uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $cas$
BEGIN
 RETURN crm.apply_ticket_queue_transition(p_ticket,p_queue,'cas',p_expected_queue,NULL);
END $cas$;
ALTER FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) OWNER TO upc_queue_executor;
REVOKE ALL ON FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) TO upc_runtime;
COMMENT ON FUNCTION crm.set_ticket_queue(uuid,uuid,uuid) IS 'Queue equality CAS for unadopted tickets only; not ABA protection or durable replay.';
CREATE FUNCTION crm.set_ticket_queue(p_ticket uuid,p_expected_queue uuid,p_expected_revision bigint,p_queue uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $versioned$
BEGIN
 RETURN crm.apply_ticket_queue_transition(p_ticket,p_queue,'versioned',p_expected_queue,p_expected_revision);
END $versioned$;
ALTER FUNCTION crm.set_ticket_queue(uuid,uuid,bigint,uuid) OWNER TO upc_queue_executor;
REVOKE ALL ON FUNCTION crm.set_ticket_queue(uuid,uuid,bigint,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION crm.set_ticket_queue(uuid,uuid,bigint,uuid) TO upc_runtime;
COMMENT ON FUNCTION crm.set_ticket_queue(uuid,uuid,bigint,uuid) IS 'Explicit expected queue and monotonic revision; first actual transition adopts strict version fencing for that ticket. No global migration or durable request replay.';
COMMIT;
