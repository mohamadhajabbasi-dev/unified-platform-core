-- 0122: recheck existing purchase admission gates after the demonstrated advisory wait.
-- Preserve the exact deployed 0022 purchase body except for this additional gate.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF to_regprocedure('procurement.issue_purchase(text,uuid,uuid,text,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Existing purchase function required'; END IF;
END $$;
CREATE OR REPLACE FUNCTION procurement.issue_purchase(p_key text,p_supplier uuid,p_warehouse uuid,p_currency text,p_lines jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=procurement.require_access('procurement.order.write'); prior procurement.purchase_orders%ROWTYPE;
 norm jsonb; existing jsonb; pid uuid; total numeric;
BEGIN
 IF NOT platform.module_enabled('catalog') OR NOT platform.module_enabled('inventory')
 OR NOT iam.has_permission('catalog.read') OR NOT iam.has_permission('inventory.read')
 THEN RAISE EXCEPTION 'Catalog and inventory access required' USING ERRCODE='42501'; END IF;
 IF p_key IS NULL OR btrim(p_key)<>p_key OR length(p_key) NOT BETWEEN 1 AND 200
 OR p_supplier IS NULL OR p_warehouse IS NULL OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$'
 OR p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' THEN RAISE EXCEPTION 'Invalid purchase order' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid purchase line count' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_to_recordset(p_lines) x(variant_id uuid,quantity bigint,unit_cost numeric)
 WHERE variant_id IS NULL OR quantity IS NULL OR quantity<=0 OR unit_cost IS NULL OR unit_cost<0
 OR unit_cost='NaN'::numeric OR unit_cost>=1e16::numeric OR unit_cost<>round(unit_cost,4))
 OR (SELECT count(DISTINCT variant_id) FROM jsonb_to_recordset(p_lines) x(variant_id uuid))<>jsonb_array_length(p_lines)
 THEN RAISE EXCEPTION 'Invalid or duplicate purchase line' USING ERRCODE='22023'; END IF;
 SELECT jsonb_agg(jsonb_build_array(variant_id,quantity,unit_cost) ORDER BY variant_id),sum(quantity*unit_cost)
 INTO norm,total FROM jsonb_to_recordset(p_lines) x(variant_id uuid,quantity bigint,unit_cost numeric);
 IF total<=0 THEN RAISE EXCEPTION 'Positive purchase total required' USING ERRCODE='23514'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('procurement-request',t,p_key)::text,0));
 -- READ COMMITTED: recheck the existing six authorization gates after the request-key wait.
 -- Reject both new admission and exact replay if a committed revocation was observed.
 IF t IS DISTINCT FROM procurement.require_access('procurement.order.write')
 THEN RAISE EXCEPTION 'Procurement tenant context changed' USING ERRCODE='42501'; END IF;
 IF platform.module_enabled('catalog') IS DISTINCT FROM true OR platform.module_enabled('inventory') IS DISTINCT FROM true
 OR iam.has_permission('catalog.read') IS DISTINCT FROM true OR iam.has_permission('inventory.read') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Catalog and inventory access required' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM procurement.purchase_orders WHERE tenant_id=t AND request_key=p_key;
 IF FOUND THEN
 SELECT jsonb_agg(jsonb_build_array(variant_id,quantity,unit_cost) ORDER BY variant_id) INTO existing
 FROM procurement.purchase_items WHERE tenant_id=t AND purchase_id=prior.purchase_id;
 IF prior.counterparty_id<>p_supplier OR prior.warehouse_id<>p_warehouse OR prior.currency<>p_currency OR norm IS DISTINCT FROM existing
 THEN RAISE EXCEPTION 'Purchase idempotency conflict' USING ERRCODE='23505'; END IF;
 RETURN prior.purchase_id;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM procurement.counterparties WHERE tenant_id=t AND counterparty_id=p_supplier)
 OR NOT EXISTS(SELECT 1 FROM inventory.warehouses WHERE tenant_id=t AND warehouse_id=p_warehouse)
 OR EXISTS(SELECT 1 FROM jsonb_to_recordset(p_lines) x(variant_id uuid) WHERE NOT EXISTS(
 SELECT 1 FROM catalog.variants v JOIN catalog.products p USING(tenant_id,product_id)
 WHERE v.tenant_id=t AND v.variant_id=x.variant_id AND v.is_active AND p.is_active AND p.kind='physical'))
 THEN RAISE EXCEPTION 'Supplier, warehouse or physical variant unavailable' USING ERRCODE='23503'; END IF;
 INSERT INTO procurement.purchase_orders(tenant_id,counterparty_id,warehouse_id,request_key,currency,issued_by)
 VALUES(t,p_supplier,p_warehouse,p_key,p_currency,iam.current_user_id()) RETURNING purchase_id INTO pid;
 INSERT INTO procurement.purchase_items(tenant_id,purchase_id,warehouse_id,variant_id,quantity,unit_cost)
 SELECT t,pid,p_warehouse,variant_id,quantity,unit_cost FROM jsonb_to_recordset(p_lines) x(variant_id uuid,quantity bigint,unit_cost numeric);
 RETURN pid;
END $$;
COMMIT;
