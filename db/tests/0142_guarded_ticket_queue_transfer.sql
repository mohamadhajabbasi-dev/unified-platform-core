\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_queue_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_queue_b LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_queue_reader LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_queue_nocrm LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_queue_unmapped LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_queue_none LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_queue_a,upc_queue_b,upc_queue_reader,upc_queue_nocrm,upc_queue_unmapped,upc_queue_none;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a0640000-0000-0000-0000-000000000001','queue-a','Synthetic A'),('a0640000-0000-0000-0000-000000000002','queue-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject)
 SELECT ('b0640000-0000-0000-0000-00000000000'||i)::uuid,'test','queue-'||i FROM generate_series(1,5) i;
INSERT INTO iam.memberships(tenant_id,user_id)
 SELECT CASE WHEN i=2 THEN 'a0640000-0000-0000-0000-000000000002'::uuid ELSE 'a0640000-0000-0000-0000-000000000001'::uuid END,
 ('b0640000-0000-0000-0000-00000000000'||i)::uuid FROM generate_series(1,5) i;
INSERT INTO iam.db_principals(login_role,tenant_id,user_id)
 SELECT (ARRAY['upc_queue_a','upc_queue_b','upc_queue_reader','upc_queue_nocrm','upc_queue_none'])[i]::name,
 CASE WHEN i=2 THEN 'a0640000-0000-0000-0000-000000000002'::uuid ELSE 'a0640000-0000-0000-0000-000000000001'::uuid END,
 ('b0640000-0000-0000-0000-00000000000'||i)::uuid FROM generate_series(1,5) i;
INSERT INTO iam.roles(tenant_id,role_id,role_key)
 SELECT tenant_id,('c0640000-0000-0000-0000-00000000000'||right(user_id::text,1))::uuid,'queue-'||right(user_id::text,1)
 FROM iam.memberships WHERE tenant_id IN ('a0640000-0000-0000-0000-000000000001','a0640000-0000-0000-0000-000000000002');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r
 ON r.tenant_id=m.tenant_id AND r.role_key='queue-'||right(m.user_id::text,1)
 WHERE m.tenant_id IN ('a0640000-0000-0000-0000-000000000001','a0640000-0000-0000-0000-000000000002');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.tenant_id IN ('a0640000-0000-0000-0000-000000000001','a0640000-0000-0000-0000-000000000002') AND (
 (r.role_key IN ('queue-1','queue-2') AND p.permission_key IN ('crm.engagement.read','crm.engagement.write','crm.queues.write','ops.audit.read'))
 OR (r.role_key='queue-3' AND p.permission_key IN ('crm.engagement.read'))
 OR (r.role_key='queue-4' AND p.permission_key IN ('crm.engagement.read','crm.engagement.write')));
INSERT INTO crm.customers(tenant_id,customer_id,display_name) VALUES
 ('a0640000-0000-0000-0000-000000000001','d0640000-0000-0000-0000-000000000001','Synthetic A'),
 ('a0640000-0000-0000-0000-000000000001','d0640000-0000-0000-0000-000000000003','Synthetic A2'),
 ('a0640000-0000-0000-0000-000000000002','d0640000-0000-0000-0000-000000000002','Synthetic B');
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT t.tenant_id,m.module_id,true,'b0640000-0000-0000-0000-000000000001','Synthetic fixture' FROM core.tenants t CROSS JOIN platform.modules m
 WHERE t.tenant_key IN ('queue-a','queue-b') AND m.module_key='crm';

INSERT INTO crm.support_tickets(tenant_id,ticket_id,ticket_key,customer_id,subject) VALUES
 ('a0640000-0000-0000-0000-000000000001','e0640000-0000-0000-0000-000000000001','A1','d0640000-0000-0000-0000-000000000001','Synthetic A'),
 ('a0640000-0000-0000-0000-000000000002','e0640000-0000-0000-0000-000000000002','B1','d0640000-0000-0000-0000-000000000002','Synthetic B');

CREATE ROLE upc_queue_admin LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_queue_admin;
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('b1420000-0000-4000-8000-000000000001','test','queue-paid-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_queue_admin','b1420000-0000-4000-8000-000000000001',true);
SET SESSION AUTHORIZATION upc_queue_admin;
DO $seed$
DECLARE t uuid; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['a0640000-0000-0000-0000-000000000001'::uuid,'a0640000-0000-0000-0000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'queue-paid-0142',d,d+30,'Synthetic subscription',1000,'IRR');
  PERFORM platform.specify_purchased_module(t,s,'crm');
  PERFORM platform.record_module_decision(t,'crm',true,NULL,'Synthetic approval');
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','queue-paid-0142-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_queue_b;
SELECT crm.register_service_queue('main','Synthetic B queue');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_queue_a;
SELECT crm.register_service_queue('main','Synthetic A queue');
SELECT crm.register_service_queue('second','Synthetic second');
SELECT crm.register_service_queue('third','Synthetic third');
RESET SESSION AUTHORIZATION;
-- END COMMITTED SEED
SELECT set_config('upc.test_foreign_queue',(SELECT queue_id::text FROM crm.service_queues WHERE tenant_id='a0640000-0000-0000-0000-000000000002'),true);
SET SESSION AUTHORIZATION upc_queue_a;
DO $test$
DECLARE q uuid; q2 uuid; q3 uuid; ticket uuid:='e0640000-0000-0000-0000-000000000001'; prior jsonb; facts jsonb; result uuid; noop_before jsonb;
BEGIN
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='main';
 SELECT queue_id INTO STRICT q2 FROM crm.service_queues WHERE queue_key='second';
 SELECT queue_id INTO STRICT q3 FROM crm.service_queues WHERE queue_key='third';
 SELECT to_jsonb(x)-'queue_id'-'queue_revision'-'queue_fenced' INTO STRICT prior FROM crm.support_tickets x WHERE ticket_id=ticket;
 result:=crm.set_ticket_queue(ticket,NULL,q);
 IF result IS DISTINCT FROM ticket OR NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_id=q) THEN RAISE EXCEPTION 'FAIL initial guarded assignment'; END IF;
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO noop_before;
 IF crm.set_ticket_queue(ticket,q,q) IS DISTINCT FROM ticket THEN RAISE EXCEPTION 'FAIL same-state'; END IF;
 IF noop_before IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) THEN RAISE EXCEPTION 'FAIL no-op facts'; END IF;
 result:=crm.set_ticket_queue(ticket,q,q2);
 IF result IS DISTINCT FROM ticket OR NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_id=q2) THEN RAISE EXCEPTION 'FAIL guarded transfer'; END IF;
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO facts;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,q3); RAISE EXCEPTION 'FAIL stale transfer'; EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Ticket queue changed; refresh before transfer' THEN RAISE; END IF; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,NULL,NULL); RAISE EXCEPTION 'FAIL stale unassign'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q2,current_setting('upc.test_foreign_queue')::uuid); RAISE EXCEPTION 'FAIL foreign target'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue('e0640000-0000-0000-0000-000000000002',NULL,q); RAISE EXCEPTION 'FAIL foreign ticket'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q2,q3); RAISE EXCEPTION 'rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 IF facts IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) THEN RAISE EXCEPTION 'FAIL rejected/no-op/rollback facts'; END IF;
 result:=crm.set_ticket_queue(ticket,q2,NULL);
 IF result IS DISTINCT FROM ticket OR prior IS DISTINCT FROM (SELECT to_jsonb(x)-'queue_id'-'queue_revision'-'queue_fenced' FROM crm.support_tickets x WHERE ticket_id=ticket) OR NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_id IS NULL) THEN RAISE EXCEPTION 'FAIL guarded unassign or historical fields'; END IF;
 IF NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_revision=3 AND NOT queue_fenced) THEN RAISE EXCEPTION 'FAIL compatibility revision'; END IF;
 IF (SELECT count(*) FROM ops.audit_events WHERE entity_type='crm.support_tickets' AND entity_id=ticket AND event_type='update')<>3 THEN RAISE EXCEPTION 'FAIL exact audit'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_queue_reader;
DO $test$ BEGIN
 BEGIN PERFORM crm.set_ticket_queue('e0640000-0000-0000-0000-000000000001',NULL,NULL); RAISE EXCEPTION 'FAIL reader transfer'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='crm.set_ticket_queue(uuid,uuid,uuid)'::regprocedure AND prosecdef AND proconfig=ARRAY['search_path=pg_catalog']::text[] AND pg_get_userbyid(proowner)='upc_queue_executor') OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e WHERE p.oid='crm.set_ticket_queue(uuid,uuid,uuid)'::regprocedure AND e.grantee=0) THEN RAISE EXCEPTION 'FAIL function boundary'; END IF;
END $test$;
\echo PASS guarded queue assign/transfer/unassign, stale state and foreign scope denial, rollback, exact audit and reader denial

SET SESSION AUTHORIZATION upc_queue_a;
DO $fence$
DECLARE q uuid; q2 uuid; q3 uuid; ticket uuid:='e0640000-0000-0000-0000-000000000001'; result uuid; facts jsonb; rev bigint;
BEGIN
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='main';
 SELECT queue_id INTO STRICT q2 FROM crm.service_queues WHERE queue_key='second';
 SELECT queue_id INTO STRICT q3 FROM crm.service_queues WHERE queue_key='third';
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO facts;
 result:=crm.set_ticket_queue(ticket,NULL,3::bigint,NULL);
 IF result IS DISTINCT FROM ticket OR facts IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) THEN RAISE EXCEPTION 'FAIL versioned unadopted no-op'; END IF;
 result:=crm.set_ticket_queue(ticket,NULL,3::bigint,q);
 IF result IS DISTINCT FROM ticket OR NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_id=q AND queue_revision=4 AND queue_fenced) THEN RAISE EXCEPTION 'FAIL explicit versioned adoption'; END IF;
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO facts;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q2); RAISE EXCEPTION 'FAIL legacy overwrites adopted ticket'; EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Ticket requires versioned transfer' THEN RAISE; END IF; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,q2); RAISE EXCEPTION 'FAIL CAS overwrites adopted ticket'; EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Ticket requires versioned transfer' THEN RAISE; END IF; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,3::bigint,q2); RAISE EXCEPTION 'FAIL stale revision'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,NULL::bigint,q2); RAISE EXCEPTION 'FAIL missing revision'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,-1::bigint,q2); RAISE EXCEPTION 'FAIL negative revision'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,4::bigint,current_setting('upc.test_foreign_queue')::uuid); RAISE EXCEPTION 'FAIL foreign versioned queue'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue('e0640000-0000-0000-0000-000000000002',NULL,0::bigint,q); RAISE EXCEPTION 'FAIL foreign versioned ticket'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,4::bigint,q2); RAISE EXCEPTION 'rollback' USING ERRCODE='P0002'; EXCEPTION WHEN no_data_found THEN NULL; END;
 result:=crm.set_ticket_queue(ticket,q,4::bigint,q);
 IF result IS DISTINCT FROM ticket OR facts IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) THEN RAISE EXCEPTION 'FAIL versioned rejection/rollback/no-op facts'; END IF;
 result:=crm.set_ticket_queue(ticket,q,4::bigint,q2);
 IF result IS DISTINCT FROM ticket THEN RAISE EXCEPTION 'FAIL first ABA transition'; END IF;
 result:=crm.set_ticket_queue(ticket,q2,5::bigint,q);
 IF result IS DISTINCT FROM ticket OR NOT EXISTS(SELECT 1 FROM crm.support_tickets WHERE ticket_id=ticket AND queue_id=q AND queue_revision=6 AND queue_fenced) THEN RAISE EXCEPTION 'FAIL ABA fixture'; END IF;
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO facts;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,4::bigint,q3); RAISE EXCEPTION 'FAIL ABA stale version admitted'; EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Ticket queue revision changed; refresh before transfer' THEN RAISE; END IF; END;
 IF facts IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) OR (SELECT count(*) FROM ops.audit_events WHERE entity_type='crm.support_tickets' AND entity_id=ticket AND event_type='update')<>6 THEN RAISE EXCEPTION 'FAIL versioned audit or stale facts'; END IF;
END $fence$;
RESET SESSION AUTHORIZATION;
\echo PASS explicit versioned adoption, compatibility denial, ABA revision rejection, cross-tenant scope, no-op/rollback and exact audit
SET SESSION AUTHORIZATION upc_queue_reader;
DO $reader$ BEGIN
 BEGIN PERFORM crm.set_ticket_queue('e0640000-0000-0000-0000-000000000001',NULL); RAISE EXCEPTION 'FAIL reader legacy'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue('e0640000-0000-0000-0000-000000000001',NULL,6::bigint,NULL); RAISE EXCEPTION 'FAIL reader versioned'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $reader$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_queue_admin;
SELECT platform.record_module_decision('a0640000-0000-0000-0000-000000000001','crm',false,NULL,'Synthetic approval disabled');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_queue_a;
DO $module$ DECLARE ticket uuid:='e0640000-0000-0000-0000-000000000001'; BEGIN
 IF platform.module_enabled('crm') IS DISTINCT FROM false OR platform.has_paid_entitlement('crm') IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL independent module approval fixture'; END IF;
 BEGIN PERFORM crm.set_ticket_queue(ticket,NULL); RAISE EXCEPTION 'FAIL legacy module bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,NULL,NULL); RAISE EXCEPTION 'FAIL CAS module bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,NULL,6::bigint,NULL); RAISE EXCEPTION 'FAIL versioned module bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $module$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_queue_admin;
SELECT platform.record_module_decision('a0640000-0000-0000-0000-000000000001','crm',true,NULL,'Synthetic approval restored');
RESET SESSION AUTHORIZATION;
\echo PASS independent module approval denial on all three entry points
-- Privileged test-only changes to synthetic fixture; outer transaction rolls back.
UPDATE platform.subscriptions SET service_dates=daterange((statement_timestamp() AT TIME ZONE 'UTC')::date-30,(statement_timestamp() AT TIME ZONE 'UTC')::date,'[)') WHERE tenant_id='a0640000-0000-0000-0000-000000000001' AND request_key='queue-paid-0142';
SET SESSION AUTHORIZATION upc_queue_a;
DO $deny$
DECLARE q uuid; ticket uuid:='e0640000-0000-0000-0000-000000000001'; facts jsonb;
BEGIN
 IF platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL invalid expired/unpaid fixture'; END IF;
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='main';
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO facts;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q); RAISE EXCEPTION 'FAIL legacy entitlement bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,NULL,q); RAISE EXCEPTION 'FAIL guarded entitlement bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,6::bigint,NULL); RAISE EXCEPTION 'FAIL versioned entitlement bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF facts IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) THEN RAISE EXCEPTION 'FAIL denied facts'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
\echo PASS expired paid term denies both APIs without changing facts
UPDATE platform.subscriptions SET service_dates=daterange((statement_timestamp() AT TIME ZONE 'UTC')::date,(statement_timestamp() AT TIME ZONE 'UTC')::date+30,'[)') WHERE tenant_id='a0640000-0000-0000-0000-000000000001' AND request_key='queue-paid-0142';
DELETE FROM platform.billing_payments WHERE tenant_id='a0640000-0000-0000-0000-000000000001';
SET SESSION AUTHORIZATION upc_queue_a;
DO $deny$
DECLARE q uuid; ticket uuid:='e0640000-0000-0000-0000-000000000001'; facts jsonb;
BEGIN
 IF platform.module_enabled('crm') IS DISTINCT FROM true OR platform.has_paid_entitlement('crm') IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL invalid expired/unpaid fixture'; END IF;
 SELECT queue_id INTO STRICT q FROM crm.service_queues WHERE queue_key='main';
 SELECT jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) INTO facts;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q); RAISE EXCEPTION 'FAIL legacy entitlement bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,NULL,q); RAISE EXCEPTION 'FAIL guarded entitlement bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM crm.set_ticket_queue(ticket,q,6::bigint,NULL); RAISE EXCEPTION 'FAIL versioned entitlement bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF facts IS DISTINCT FROM jsonb_build_object('tickets',(SELECT jsonb_agg(to_jsonb(x) ORDER BY ticket_id) FROM crm.support_tickets x),'audit',(SELECT jsonb_agg(to_jsonb(x) ORDER BY event_id) FROM ops.audit_events x)) THEN RAISE EXCEPTION 'FAIL denied facts'; END IF;
END $deny$;
RESET SESSION AUTHORIZATION;
\echo PASS current invoiced but unpaid term denies both APIs without changing facts
DO $acl$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e WHERE p.oid IN ('crm.set_ticket_queue(uuid,uuid)'::regprocedure,'crm.set_ticket_queue(uuid,uuid,uuid)'::regprocedure) AND e.grantee=0)
 OR (SELECT count(*) FROM pg_proc WHERE oid IN ('crm.set_ticket_queue(uuid,uuid)'::regprocedure,'crm.set_ticket_queue(uuid,uuid,uuid)'::regprocedure) AND prosecdef AND proconfig=ARRAY['search_path=pg_catalog']::text[] AND pg_get_userbyid(proowner)='upc_queue_executor')<>2
 OR NOT has_function_privilege('upc_runtime','crm.set_ticket_queue(uuid,uuid)','EXECUTE')
 OR NOT has_function_privilege('upc_runtime','crm.set_ticket_queue(uuid,uuid,uuid)','EXECUTE')
 OR pg_has_role('upc_runtime','upc_queue_executor','MEMBER')
 OR has_column_privilege('upc_runtime','crm.support_tickets','queue_id','UPDATE')
 OR has_column_privilege('upc_runtime','crm.support_tickets','queue_id','INSERT')
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='crm.support_tickets'::regclass AND relrowsecurity AND relforcerowsecurity)
 THEN RAISE EXCEPTION 'FAIL shared writer ACL/RLS boundary'; END IF;
END $acl$;
\echo PASS both compatibility overloads retain private definer and runtime cannot write queue_id directly
DO $fence_acl$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='crm.set_ticket_queue(uuid,uuid,bigint,uuid)'::regprocedure AND prosecdef AND proconfig=ARRAY['search_path=pg_catalog']::text[] AND pg_get_userbyid(proowner)='upc_queue_executor')
 OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint)'::regprocedure AND NOT prosecdef AND proconfig=ARRAY['search_path=pg_catalog']::text[] AND pg_get_userbyid(proowner)='upc_queue_executor')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) e WHERE p.oid IN ('crm.set_ticket_queue(uuid,uuid,bigint,uuid)'::regprocedure,'crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint)'::regprocedure) AND e.grantee=0)
 OR NOT has_function_privilege('upc_runtime','crm.set_ticket_queue(uuid,uuid,bigint,uuid)','EXECUTE')
 OR has_function_privilege('upc_runtime','crm.apply_ticket_queue_transition(uuid,uuid,text,uuid,bigint)','EXECUTE')
 OR EXISTS(SELECT 1 FROM unnest(ARRAY['queue_revision','queue_fenced']) c(col) WHERE has_column_privilege('upc_runtime','crm.support_tickets',c.col,'UPDATE') OR has_column_privilege('upc_runtime','crm.support_tickets',c.col,'INSERT'))
 THEN RAISE EXCEPTION 'FAIL revision writer boundary'; END IF;
END $fence_acl$;
\echo PASS private sole writer, versioned definer, no public/runtime direct fence writes
ROLLBACK;
