\set ON_ERROR_STOP on
BEGIN;
INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,'d1380000-0000-4000-8000-000000000002',product_id,'retirement-new','New variant'
 FROM catalog.variants WHERE tenant_id='d1340000-0000-4000-8000-000000000002' AND variant_id='d1350000-0000-4000-8000-000000000002';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
DO $$
DECLARE a uuid; v uuid:='d1350000-0000-4000-8000-000000000002'; v2 uuid:='d1380000-0000-4000-8000-000000000002'; x uuid; oldrow jsonb; oldlabel jsonb;
BEGIN
 a:=catalog.register_attribute_definition('retirement-color','Retirement color','option',ARRAY['Black','White']);
 x:=catalog.set_variant_attribute_value(v,a,'Black');
 SELECT to_jsonb(t) INTO STRICT oldrow FROM catalog.variant_attribute_values t WHERE assignment_id=x;
 SELECT to_jsonb(t) INTO STRICT oldlabel FROM catalog.variant_label_data(v) t;
 IF catalog.retire_attribute_option('retirement-color','Black') IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL retire'; END IF;
 IF catalog.retire_attribute_option('retirement-color','Black') IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL retirement replay'; END IF;
 IF catalog.set_variant_attribute_value(v,a,'Black') IS DISTINCT FROM x THEN RAISE EXCEPTION 'FAIL historical replay ID'; END IF;
 IF oldrow IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_attribute_values t WHERE assignment_id=x)
 OR oldlabel IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_label_data(v) t) THEN RAISE EXCEPTION 'FAIL historical assignment or label'; END IF;
 BEGIN PERFORM catalog.set_variant_attribute_value(v2,a,'Black'); RAISE EXCEPTION 'FAIL retired new assignment'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF catalog.set_variant_attribute_value(v,a,'White') IS DISTINCT FROM x THEN RAISE EXCEPTION 'FAIL active replacement'; END IF;
 BEGIN PERFORM catalog.set_variant_attribute_value(v,a,'Black'); RAISE EXCEPTION 'FAIL retired reassignment'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.retire_attribute_option('retirement-color','Missing'); RAISE EXCEPTION 'FAIL unknown retirement'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.retire_attribute_option('old-color','Black'); RAISE EXCEPTION 'FAIL text retirement'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN UPDATE catalog.attribute_definitions SET retired_options=ARRAY[]::text[] WHERE attribute_id=a; RAISE EXCEPTION 'FAIL direct edit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF catalog.extend_attribute_options('retirement-color',ARRAY['Black','White'],ARRAY['Black','White','Blue']) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL extension return ID'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.attribute_definitions WHERE attribute_id=a AND retired_options=ARRAY['Black'] AND allowed_options=ARRAY['Black','White','Blue']) THEN RAISE EXCEPTION 'FAIL extension compatibility'; END IF;
 PERFORM catalog.set_variant_attribute_value(v2,a,'Blue');
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
DO $$ BEGIN
 BEGIN PERFORM catalog.retire_attribute_option('retirement-color','Black'); RAISE EXCEPTION 'FAIL expired retirement'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events e JOIN catalog.attribute_definitions d ON d.tenant_id=e.tenant_id AND d.attribute_id=e.entity_id WHERE d.attribute_key='retirement-color' AND e.entity_type='catalog.attribute_definitions' AND e.event_type='update')<>2
 OR has_column_privilege('upc_runtime','catalog.attribute_definitions','retired_options','UPDATE')
 THEN RAISE EXCEPTION 'FAIL audit or ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS non-destructive option retirement, exact replay, old label, blocked new use, active replacement, extension compatibility and audit
