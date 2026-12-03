-- 0124: recheck existing admission gates after demonstrated receipt and cancellation advisory waits.
-- Preserve both exact deployed bodies except for the additional checks.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF to_regprocedure('procurement.cancel_purchase(uuid)') IS NULL OR to_regprocedure('procurement.receive_purchase_allocated(uuid,text,text,jsonb)') IS NULL THEN RAISE EXCEPTION 'Existing procurement functions required'; END IF;
END $$;
CREATE OR REPLACE FUNCTION procurement.cancel_purchase(p_purchase uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=procurement.require_access('procurement.order.write'); o procurement.purchase_orders%ROWTYPE;
BEGIN
 PERFORM procurement.lock_order(t,p_purchase);
 -- Recheck existing procurement authorization after the order lock, before mutation or replay.
 IF t IS DISTINCT FROM procurement.require_access('procurement.order.write')
 THEN RAISE EXCEPTION 'Procurement tenant context changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO o FROM procurement.purchase_orders WHERE tenant_id=t AND purchase_id=p_purchase;
 IF NOT FOUND THEN RAISE EXCEPTION 'Purchase unavailable' USING ERRCODE='23503'; END IF;
 IF o.cancelled_at IS NOT NULL THEN RETURN p_purchase; END IF;
 IF EXISTS(SELECT 1 FROM procurement.goods_receipts WHERE tenant_id=t AND purchase_id=p_purchase)
 THEN RAISE EXCEPTION 'Received purchase cannot be cancelled' USING ERRCODE='23514'; END IF;
 UPDATE procurement.purchase_orders SET cancelled_at=clock_timestamp(),cancelled_by=iam.current_user_id() WHERE tenant_id=t AND purchase_id=p_purchase;
 RETURN p_purchase;
END $$;
CREATE OR REPLACE FUNCTION procurement.receive_purchase_allocated(p_purchase uuid,p_key text,p_delivery text,p_allocations jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=procurement.require_access('procurement.receive'); o procurement.purchase_orders%ROWTYPE;
 prior procurement.goods_receipts%ROWTYPE; rid uuid; mid uuid; norm jsonb; existing jsonb; x record; seq integer:=0;
BEGIN
 IF NOT platform.module_enabled('inventory') OR NOT iam.has_permission('inventory.receive') THEN RAISE EXCEPTION 'Inventory receipt permission required' USING ERRCODE='42501'; END IF;
 IF p_purchase IS NULL OR p_key IS NULL OR btrim(p_key)<>p_key OR length(p_key) NOT BETWEEN 1 AND 200
 OR p_delivery IS NULL OR btrim(p_delivery)<>p_delivery OR length(p_delivery) NOT BETWEEN 1 AND 200
 THEN RAISE EXCEPTION 'Invalid receipt' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('procurement-receipt-key',t,p_key)::text,0));
 PERFORM procurement.lock_order(t,p_purchase);
 -- Recheck the existing four gates after both locks, before new receipt or exact replay.
 IF t IS DISTINCT FROM procurement.require_access('procurement.receive')
 THEN RAISE EXCEPTION 'Procurement tenant context changed' USING ERRCODE='42501'; END IF;
 IF platform.module_enabled('inventory') IS DISTINCT FROM true OR iam.has_permission('inventory.receive') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Inventory receipt permission required' USING ERRCODE='42501'; END IF;
 IF p_allocations IS NULL THEN
 SELECT jsonb_agg(jsonb_build_object('variant_id',variant_id,'quantity',quantity)) INTO p_allocations
 FROM procurement.purchase_items WHERE tenant_id=t AND purchase_id=p_purchase;
 END IF;
 norm:=inventory.normalize_allocations(p_allocations);
 SELECT * INTO prior FROM procurement.goods_receipts WHERE tenant_id=t AND receipt_key=p_key;
 IF FOUND THEN
 SELECT inventory.normalize_allocations(jsonb_agg(jsonb_build_object('variant_id',i.variant_id,'lot_id',l.lot_id,'serial_id',l.serial_id,'quantity',i.quantity))) INTO existing
 FROM procurement.receipt_items i JOIN inventory.stock_ledger l USING(tenant_id,movement_id)
 WHERE i.tenant_id=t AND i.receipt_id=prior.receipt_id;
 IF prior.purchase_id<>p_purchase OR prior.delivery_ref<>p_delivery OR existing IS DISTINCT FROM norm THEN RAISE EXCEPTION 'Receipt idempotency conflict' USING ERRCODE='23505'; END IF;
 RETURN prior.receipt_id;
 END IF;
 SELECT * INTO o FROM procurement.purchase_orders WHERE tenant_id=t AND purchase_id=p_purchase;
 IF NOT FOUND THEN RAISE EXCEPTION 'Purchase unavailable' USING ERRCODE='23503'; END IF;
 IF o.cancelled_at IS NOT NULL OR EXISTS(SELECT 1 FROM procurement.goods_receipts WHERE tenant_id=t AND purchase_id=p_purchase)
 THEN RAISE EXCEPTION 'Purchase cancelled or already received' USING ERRCODE='23514'; END IF;
 IF EXISTS(
 SELECT 1 FROM (SELECT variant_id,quantity FROM procurement.purchase_items WHERE tenant_id=t AND purchase_id=p_purchase) i
 FULL JOIN (SELECT variant_id,sum(quantity) quantity FROM jsonb_to_recordset(norm) a(variant_id uuid,quantity bigint) GROUP BY variant_id) a USING(variant_id)
 WHERE i.quantity IS DISTINCT FROM a.quantity
 ) THEN RAISE EXCEPTION 'Receipt allocations must exactly match purchased quantities' USING ERRCODE='23514'; END IF;
 INSERT INTO procurement.goods_receipts(tenant_id,purchase_id,warehouse_id,receipt_key,delivery_ref,received_by)
 VALUES(t,p_purchase,o.warehouse_id,p_key,p_delivery,iam.current_user_id()) RETURNING receipt_id INTO rid;
 FOR x IN SELECT a.*,i.item_id FROM jsonb_to_recordset(norm) a(variant_id uuid,lot_id uuid,serial_id uuid,quantity bigint)
 JOIN procurement.purchase_items i ON i.tenant_id=t AND i.purchase_id=p_purchase AND i.variant_id=a.variant_id
 ORDER BY a.variant_id,a.lot_id NULLS FIRST,a.serial_id NULLS FIRST LOOP
 seq:=seq+1;
 mid:=inventory.post_allocated_receipt(o.warehouse_id,x.variant_id,x.lot_id,x.serial_id,x.quantity,'purchase-receipt:'||rid::text||':'||seq::text);
 INSERT INTO procurement.receipt_items(tenant_id,receipt_id,purchase_id,item_id,warehouse_id,variant_id,quantity,movement_id)
 VALUES(t,rid,p_purchase,x.item_id,o.warehouse_id,x.variant_id,x.quantity,mid);
 END LOOP;
 RETURN rid;
END $$;
COMMIT;
