-- 0107: synthetic single-member internal intent + receipt in one transaction.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE FUNCTION ops.complete_synthetic_notification_claim(p_tenant uuid,p_consumer uuid,p_event uuid,p_token uuid,p_user uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE current_token uuid; expiry timestamptz; retry_at timestamptz;
BEGIN
 IF p_tenant IS NULL OR p_consumer IS NULL OR p_event IS NULL OR p_token IS NULL OR p_user IS NULL THEN
  RAISE EXCEPTION 'Invalid synthetic notification arguments' USING ERRCODE='22023';
 END IF;
 -- A reserved fixture consumer, not an approved operational identity or audience policy.
 IF NOT EXISTS(SELECT 1 FROM ops.outbox_consumers c WHERE c.tenant_id=p_tenant AND c.consumer_id=p_consumer AND c.consumer_key='synthetic-notification-intent') THEN
  RAISE EXCEPTION 'Unknown synthetic notification consumer in scope' USING ERRCODE='22023';
 END IF;
 SELECT l.lease_token,l.expires_at,l.retry_not_before INTO current_token,expiry,retry_at FROM ops.outbox_claims l
 WHERE l.tenant_id=p_tenant AND l.consumer_id=p_consumer AND l.event_id=p_event FOR UPDATE;
 IF NOT FOUND OR current_token IS DISTINCT FROM p_token OR expiry<=clock_timestamp() OR retry_at IS NOT NULL THEN RETURN false; END IF;
 -- Reserve the existing canonical receipt before writing an intent. On conflict do not perform an effect.
 INSERT INTO ops.outbox_consumer_receipts(tenant_id,consumer_id,event_id) VALUES(p_tenant,p_consumer,p_event)
 ON CONFLICT(tenant_id,consumer_id,event_id) DO NOTHING;
 IF NOT FOUND THEN RETURN false; END IF;
 IF expiry<=clock_timestamp() THEN RAISE EXCEPTION 'Lease expired during receipt reservation' USING ERRCODE='40001'; END IF;
 -- The canonical scoped membership FK rejects missing/foreign members, rolling receipt back too.
 INSERT INTO ops.notifications(tenant_id,event_id,user_id) VALUES(p_tenant,p_event,p_user)
 ON CONFLICT(tenant_id,event_id,user_id) DO NOTHING;
 IF expiry<=clock_timestamp() THEN RAISE EXCEPTION 'Lease expired during intent insertion' USING ERRCODE='40001'; END IF;
 DELETE FROM ops.outbox_claims l WHERE l.tenant_id=p_tenant AND l.consumer_id=p_consumer AND l.event_id=p_event;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION ops.complete_synthetic_notification_claim(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
COMMENT ON FUNCTION ops.complete_synthetic_notification_claim(uuid,uuid,uuid,uuid,uuid) IS 'Privileged test-only single explicit member intent and receipt atomic transaction; existing intent not duplicated, prior receipt never creates another intent. No audience, delivery, operational role or commit-time guarantee. Older synthetic receipt/completion paths outside this effect contract; membership cascade can remove intent later.';
COMMIT;
