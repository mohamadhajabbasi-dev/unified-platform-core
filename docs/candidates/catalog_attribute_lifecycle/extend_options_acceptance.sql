\set ON_ERROR_STOP on
BEGIN;
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
DO $$
DECLARE a uuid; v uuid:='d1350000-0000-4000-8000-000000000002'; x uuid; before_row jsonb; before_label jsonb;
BEGIN
 a:=catalog.register_attribute_definition('extension-color','Extension color','option',ARRAY['Black','White']);
 x:=catalog.set_variant_attribute_value(v,a,'Black');
 SELECT to_jsonb(t) INTO STRICT before_row FROM catalog.variant_attribute_values t WHERE assignment_id=x;
 SELECT to_jsonb(t) INTO STRICT before_label FROM catalog.variant_label_data(v) t;
 IF catalog.extend_attribute_options('extension-color',ARRAY['Black','White'],ARRAY['Black','White','Blue']) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL append'; END IF;
 IF catalog.extend_attribute_options('extension-color',ARRAY['Black','White'],ARRAY['Black','White','Blue']) IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL replay'; END IF;
 IF before_row IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_attribute_values t WHERE assignment_id=x)
 OR before_label IS DISTINCT FROM (SELECT to_jsonb(t) FROM catalog.variant_label_data(v) t)
 THEN RAISE EXCEPTION 'FAIL historical value or label changed'; END IF;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White'],ARRAY['Black','White','Red']); RAISE EXCEPTION 'FAIL stale update'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['White','Blue']); RAISE EXCEPTION 'FAIL removal'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['White','Black','Blue','Red']); RAISE EXCEPTION 'FAIL reorder'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['Black','White','Blue','Blue']); RAISE EXCEPTION 'FAIL duplicate'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN UPDATE catalog.attribute_definitions SET allowed_options=ARRAY['Black','White','Blue','Red'] WHERE attribute_id=a; RAISE EXCEPTION 'FAIL direct edit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM catalog.extend_attribute_options('old-color',ARRAY['X'],ARRAY['X','Y']); RAISE EXCEPTION 'FAIL text conversion'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 IF catalog.set_variant_attribute_value(v,a,'Blue') IS DISTINCT FROM x THEN RAISE EXCEPTION 'FAIL new option assignment'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.variant_label_data(v) t WHERE t.attributes @> '[{"key":"extension-color","value":"Blue"}]'::jsonb) THEN RAISE EXCEPTION 'FAIL label'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_typed_upgrade_a;
DO $$ BEGIN
 BEGIN PERFORM catalog.extend_attribute_options('extension-color',ARRAY['Black','White','Blue'],ARRAY['Black','White','Blue','Red']); RAISE EXCEPTION 'FAIL expired tenant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id='d1340000-0000-4000-8000-000000000002' AND entity_type='catalog.attribute_definitions' AND event_type='update')<>1
 OR (SELECT allowed_options FROM catalog.attribute_definitions WHERE tenant_id='d1340000-0000-4000-8000-000000000002' AND attribute_key='extension-color') IS DISTINCT FROM ARRAY['Black','White','Blue']
 OR has_table_privilege('upc_runtime','catalog.attribute_definitions','UPDATE')
 THEN RAISE EXCEPTION 'FAIL audit, exact options or ACL'; END IF;
END $$;
ROLLBACK;
\echo PASS append-only options, replay, stale conflict, preserved history, new value, denied destructive and expired writes, audit
