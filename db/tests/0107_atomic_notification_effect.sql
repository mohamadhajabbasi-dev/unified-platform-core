\set ON_ERROR_STOP on
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1070000-0000-0000-0000-000000000001','effect-a','Synthetic A'),
 ('a1070000-0000-0000-0000-000000000002','effect-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1070000-0000-0000-0000-000000000001','test','effect-a'),
 ('b1070000-0000-0000-0000-000000000002','test','effect-b'),
 ('b1070000-0000-0000-0000-000000000003','test','effect-extra');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1070000-0000-0000-0000-000000000001','b1070000-0000-0000-0000-000000000001'),
 ('a1070000-0000-0000-0000-000000000001','b1070000-0000-0000-0000-000000000003'),
 ('a1070000-0000-0000-0000-000000000002','b1070000-0000-0000-0000-000000000002');
INSERT INTO ops.outbox_events(tenant_id,event_id,event_kind) VALUES
 ('a1070000-0000-0000-0000-000000000001','d1070000-0000-0000-0000-000000000001','catalog.brand.changed'),
 ('a1070000-0000-0000-0000-000000000001','d1070000-0000-0000-0000-000000000002','catalog.brand.changed'),
 ('a1070000-0000-0000-0000-000000000001','d1070000-0000-0000-0000-000000000003','catalog.brand.changed'),
 ('a1070000-0000-0000-0000-000000000002','d1070000-0000-0000-0000-000000000001','catalog.brand.changed');
INSERT INTO ops.outbox_consumers(tenant_id,consumer_id,consumer_key) VALUES
 ('a1070000-0000-0000-0000-000000000001','c1070000-0000-0000-0000-000000000001','synthetic-notification-intent'),
 ('a1070000-0000-0000-0000-000000000001','c1070000-0000-0000-0000-000000000002','other'),
 ('a1070000-0000-0000-0000-000000000002','c1070000-0000-0000-0000-000000000001','synthetic-notification-intent');
DO $$
DECLARE a uuid:='a1070000-0000-0000-0000-000000000001'; b uuid:='a1070000-0000-0000-0000-000000000002';
 c uuid:='c1070000-0000-0000-0000-000000000001'; c2 uuid:='c1070000-0000-0000-0000-000000000002';
 u uuid:='b1070000-0000-0000-0000-000000000001'; ub uuid:='b1070000-0000-0000-0000-000000000002'; ux uuid:='b1070000-0000-0000-0000-000000000003';
 e uuid:='d1070000-0000-0000-0000-000000000001'; e2 uuid:='d1070000-0000-0000-0000-000000000002'; e3 uuid:='d1070000-0000-0000-0000-000000000003';
 t uuid; tb uuid; t2 uuid; t3 uuid; prior jsonb; members jsonb; claimrow jsonb; old_intent jsonb;
BEGIN
 SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,event_id) INTO prior FROM ops.outbox_events x;
 SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,user_id) INTO members FROM iam.memberships x;
 t:=ops.claim_synthetic_outbox_event(a,c,e,120);
 tb:=ops.claim_synthetic_outbox_event(b,c,e,120);
 IF t IS NULL OR tb IS NULL THEN RAISE EXCEPTION 'FAIL fixture claims'; END IF;
 SELECT to_jsonb(l) INTO claimrow FROM ops.outbox_claims l WHERE tenant_id=a AND consumer_id=c AND event_id=e;
 IF ops.complete_synthetic_notification_claim(a,c,e,tb,u) OR ops.complete_synthetic_notification_claim(b,c,e,t,ub) THEN RAISE EXCEPTION 'FAIL foreign fence'; END IF;
 BEGIN PERFORM ops.complete_synthetic_notification_claim(a,c2,e,t,u); RAISE EXCEPTION 'FAIL consumer kind'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM ops.complete_synthetic_notification_claim(a,c,e,t,NULL); RAISE EXCEPTION 'FAIL null user'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM ops.complete_synthetic_notification_claim(a,c,e,t,ub); RAISE EXCEPTION 'FAIL foreign member'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 IF EXISTS(SELECT 1 FROM ops.outbox_consumer_receipts WHERE tenant_id=a AND consumer_id=c AND event_id=e)
 OR EXISTS(SELECT 1 FROM ops.notifications WHERE tenant_id=a AND event_id=e)
 OR claimrow IS DISTINCT FROM (SELECT to_jsonb(l) FROM ops.outbox_claims l WHERE tenant_id=a AND consumer_id=c AND event_id=e)
 THEN RAISE EXCEPTION 'FAIL invalid member rollback'; END IF;
 BEGIN
  IF NOT ops.complete_synthetic_notification_claim(a,c,e,t,u) THEN RAISE EXCEPTION 'FAIL effect fixture'; END IF;
  IF NOT EXISTS(SELECT 1 FROM ops.notifications WHERE tenant_id=a AND event_id=e AND user_id=u)
  OR NOT EXISTS(SELECT 1 FROM ops.outbox_consumer_receipts WHERE tenant_id=a AND consumer_id=c AND event_id=e)
  OR EXISTS(SELECT 1 FROM ops.outbox_claims WHERE tenant_id=a AND consumer_id=c AND event_id=e) THEN RAISE EXCEPTION 'FAIL effect atomic write'; END IF;
  RAISE EXCEPTION 'fixture rollback' USING ERRCODE='P0002';
 EXCEPTION WHEN no_data_found THEN NULL; END;
 IF EXISTS(SELECT 1 FROM ops.notifications WHERE tenant_id=a AND event_id=e)
 OR EXISTS(SELECT 1 FROM ops.outbox_consumer_receipts WHERE tenant_id=a AND consumer_id=c AND event_id=e)
 OR claimrow IS DISTINCT FROM (SELECT to_jsonb(l) FROM ops.outbox_claims l WHERE tenant_id=a AND consumer_id=c AND event_id=e)
 THEN RAISE EXCEPTION 'FAIL effect rollback'; END IF;
 IF NOT ops.complete_synthetic_notification_claim(a,c,e,t,u) OR NOT ops.complete_synthetic_notification_claim(b,c,e,tb,ub) THEN RAISE EXCEPTION 'FAIL scoped completion'; END IF;
 IF ops.complete_synthetic_notification_claim(a,c,e,t,u) OR ops.complete_synthetic_notification_claim(a,c,e,t,ux)
 OR ops.claim_synthetic_outbox_event(a,c,e,120) IS NOT NULL THEN RAISE EXCEPTION 'FAIL receipt replay'; END IF;
 INSERT INTO ops.notifications(tenant_id,event_id,user_id) VALUES(a,e2,u);
 SELECT to_jsonb(n) INTO old_intent FROM ops.notifications n WHERE tenant_id=a AND event_id=e2 AND user_id=u;
 t2:=ops.claim_synthetic_outbox_event(a,c,e2,120);
 IF t2 IS NULL OR NOT ops.complete_synthetic_notification_claim(a,c,e2,t2,u)
 OR old_intent IS DISTINCT FROM (SELECT to_jsonb(n) FROM ops.notifications n WHERE tenant_id=a AND event_id=e2 AND user_id=u) THEN RAISE EXCEPTION 'FAIL preexisting intent'; END IF;
 t3:=ops.claim_synthetic_outbox_event(a,c,e3,120);
 IF t3 IS NULL OR NOT ops.fail_synthetic_outbox_claim(a,c,e3,t3,120) THEN RAISE EXCEPTION 'FAIL cooling fixture'; END IF;
 IF ops.complete_synthetic_notification_claim(a,c,e3,t3,u) THEN RAISE EXCEPTION 'FAIL failed fence'; END IF;
 UPDATE ops.outbox_claims SET retry_not_before=expires_at WHERE tenant_id=a AND consumer_id=c AND event_id=e3;
 t3:=ops.claim_synthetic_outbox_event(a,c,e3,120);
 IF t3 IS NULL OR NOT ops.record_synthetic_outbox_receipt(a,c,e3) THEN RAISE EXCEPTION 'FAIL prior receipt fixture'; END IF;
 IF ops.complete_synthetic_notification_claim(a,c,e3,t3,u) OR EXISTS(SELECT 1 FROM ops.notifications WHERE tenant_id=a AND event_id=e3) THEN RAISE EXCEPTION 'FAIL prior receipt effect'; END IF;
 IF (SELECT count(*) FROM ops.notifications WHERE tenant_id IN(a,b))<>3
 OR (SELECT count(*) FROM ops.outbox_consumer_receipts WHERE tenant_id IN(a,b))<>4
 OR prior IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,event_id) FROM ops.outbox_events x)
 OR members IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant_id,user_id) FROM iam.memberships x)
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['upc_runtime','upc_platform_approver','upc_identity_writer','upc_outbox_capture']) AS roles(r)
 WHERE has_function_privilege(r,'ops.complete_synthetic_notification_claim(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_table_privilege(r,'ops.notifications','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
 OR EXISTS(SELECT 1 FROM pg_proc WHERE oid='ops.complete_synthetic_notification_claim(uuid,uuid,uuid,uuid,uuid)'::regprocedure AND prosecdef)
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='ops.notifications'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid='ops.notifications'::regclass)
 THEN RAISE EXCEPTION 'FAIL counts, facts or security'; END IF;
END $$;
CREATE ROLE upc_effect_probe LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_effect_probe;
GRANT USAGE ON SCHEMA ops TO upc_effect_probe;
SET SESSION AUTHORIZATION upc_effect_probe;
DO $$ BEGIN
 BEGIN PERFORM ops.complete_synthetic_notification_claim(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid()); RAISE EXCEPTION 'FAIL public execute'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS atomic synthetic notification intent and receipt: scoped member, failure rollback, exact replay, prior receipt exclusion, preexisting intent, deny-all ACL
