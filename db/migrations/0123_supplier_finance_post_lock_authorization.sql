-- 0123: recheck the existing supplier finance admission gates after demonstrated advisory waits.
-- Preserve both exact deployed bodies except for the additional checks.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF to_regprocedure('finance.record_supplier_invoice(uuid,text,date,date,numeric,text,bytea,uuid,uuid)') IS NULL OR to_regprocedure('finance.record_supplier_settlement(uuid,text,text,text,numeric,text,timestamptz,bytea,uuid)') IS NULL THEN RAISE EXCEPTION 'Existing supplier finance functions required'; END IF;
END $$;
CREATE OR REPLACE FUNCTION finance.record_supplier_invoice(p_purchase uuid,p_ref text,p_date date,p_due date,p_amount numeric,p_currency text,
 p_digest bytea,p_inventory uuid,p_payable uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=finance.require_access('finance.post.purchase'); o procurement.purchase_orders%ROWTYPE;
 prior finance.supplier_invoices%ROWTYPE; iid uuid; total numeric;
BEGIN
 IF NOT iam.has_permission('procurement.read') OR NOT platform.module_enabled('procurement')
 THEN RAISE EXCEPTION 'Procurement access denied' USING ERRCODE='42501'; END IF;
 IF p_purchase IS NULL OR p_ref IS NULL OR btrim(p_ref)<>p_ref OR length(p_ref) NOT BETWEEN 1 AND 200
 OR p_date IS NULL OR NOT isfinite(p_date) OR p_date>(clock_timestamp() AT TIME ZONE 'UTC')::date
 OR p_due IS NULL OR NOT isfinite(p_due) OR p_due<p_date
 OR p_amount IS NULL OR p_amount<=0 OR p_amount='NaN'::numeric OR p_amount>=1e36::numeric OR p_amount<>round(p_amount,4)
 OR p_currency IS NULL OR p_digest IS NULL OR octet_length(p_digest)<>32 THEN RAISE EXCEPTION 'Invalid invoice' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('procurement-order',t,p_purchase)::text,0));
 -- Recheck existing authorization after the order lock, before new admission or replay.
 IF t IS DISTINCT FROM finance.require_access('finance.post.purchase')
 THEN RAISE EXCEPTION 'Finance tenant context changed' USING ERRCODE='42501'; END IF;
 IF iam.has_permission('procurement.read') IS DISTINCT FROM true OR platform.module_enabled('procurement') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Procurement access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO o FROM procurement.purchase_orders WHERE tenant_id=t AND purchase_id=p_purchase;
 IF NOT FOUND THEN RAISE EXCEPTION 'Purchase unavailable' USING ERRCODE='23503'; END IF;
 IF o.cancelled_at IS NOT NULL OR NOT EXISTS(SELECT 1 FROM procurement.goods_receipts WHERE tenant_id=t AND purchase_id=p_purchase)
 THEN RAISE EXCEPTION 'Received purchase required' USING ERRCODE='23514'; END IF;
 SELECT sum(quantity*unit_cost) INTO total FROM procurement.purchase_items WHERE tenant_id=t AND purchase_id=p_purchase;
 IF total IS DISTINCT FROM p_amount OR o.currency<>p_currency THEN RAISE EXCEPTION 'Invoice must match received purchase cost and currency' USING ERRCODE='23514'; END IF;
 IF NOT EXISTS(SELECT 1 FROM finance.accounts WHERE tenant_id=t AND account_id=p_inventory AND currency=p_currency AND account_type='asset')
 OR NOT EXISTS(SELECT 1 FROM finance.accounts WHERE tenant_id=t AND account_id=p_payable AND currency=p_currency AND account_type='liability')
 THEN RAISE EXCEPTION 'Matching inventory asset and payable liability required' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM finance.supplier_invoices WHERE tenant_id=t AND purchase_id=p_purchase;
 IF FOUND THEN
 IF prior.invoice_ref<>p_ref OR prior.invoice_date<>p_date OR prior.due_date<>p_due OR prior.amount<>p_amount OR prior.currency<>p_currency OR prior.evidence_digest<>p_digest
 THEN RAISE EXCEPTION 'Invoice idempotency conflict' USING ERRCODE='23505'; END IF;
 iid:=prior.invoice_id;
 ELSE
 INSERT INTO finance.supplier_invoices(tenant_id,purchase_id,counterparty_id,currency,invoice_ref,invoice_date,due_date,amount,evidence_digest,recorded_by)
 VALUES(t,p_purchase,o.counterparty_id,p_currency,p_ref,p_date,p_due,p_amount,p_digest,iam.current_user_id()) RETURNING invoice_id INTO iid;
 END IF;
 PERFORM finance.write_entry(t,'supplier-invoice:'||iid::text,p_currency,'Verified supplier invoice',
 jsonb_build_array(jsonb_build_object('account_id',p_inventory,'amount',p_amount),jsonb_build_object('account_id',p_payable,'amount',-p_amount)),NULL,NULL);
 RETURN iid;
END $$;
CREATE OR REPLACE FUNCTION finance.record_supplier_settlement(p_invoice uuid,p_channel text,p_account_ref text,p_payment_ref text,
 p_amount numeric,p_currency text,p_paid_at timestamptz,p_digest bytea,p_cash uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=finance.require_access('finance.post.supplier_settlement'); inv finance.supplier_invoices%ROWTYPE;
 prior finance.supplier_settlements%ROWTYPE; sid uuid; payable uuid; posted uuid; paid numeric;
BEGIN
 IF p_invoice IS NULL OR p_channel IS NULL OR p_channel NOT IN ('bank','cash','other')
 OR p_account_ref IS NULL OR btrim(p_account_ref)<>p_account_ref OR length(p_account_ref) NOT BETWEEN 1 AND 200
 OR p_payment_ref IS NULL OR btrim(p_payment_ref)<>p_payment_ref OR length(p_payment_ref) NOT BETWEEN 1 AND 200
 OR p_amount IS NULL OR p_amount<=0 OR p_amount='NaN'::numeric OR p_amount>=1e36::numeric OR p_amount<>round(p_amount,4)
 OR p_currency IS NULL OR p_paid_at IS NULL OR NOT isfinite(p_paid_at) OR p_paid_at>clock_timestamp()
 OR p_digest IS NULL OR octet_length(p_digest)<>32 THEN RAISE EXCEPTION 'Invalid verified settlement' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('supplier-payment-ref',t,p_channel,p_account_ref,p_payment_ref)::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('supplier-invoice',t,p_invoice)::text,0));
 -- Recheck existing authorization after both serialization locks, before new admission or replay.
 IF t IS DISTINCT FROM finance.require_access('finance.post.supplier_settlement')
 THEN RAISE EXCEPTION 'Finance tenant context changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO inv FROM finance.supplier_invoices WHERE tenant_id=t AND invoice_id=p_invoice;
 IF NOT FOUND THEN RAISE EXCEPTION 'Supplier invoice unavailable' USING ERRCODE='23503'; END IF;
 IF p_currency<>inv.currency OR (p_paid_at AT TIME ZONE 'UTC')::date<inv.invoice_date THEN RAISE EXCEPTION 'Settlement currency or date mismatch' USING ERRCODE='23514'; END IF;
 SELECT entry_id INTO posted FROM finance.journal_entries WHERE tenant_id=t AND supplier_invoice_id=p_invoice;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recognized invoice required' USING ERRCODE='23514'; END IF;
 SELECT account_id INTO STRICT payable FROM finance.journal_lines WHERE tenant_id=t AND entry_id=posted AND amount=-inv.amount;
 IF EXISTS(SELECT 1 FROM finance.journal_lines WHERE tenant_id=t AND entry_id=posted AND account_id=p_cash AND amount>0)
 THEN RAISE EXCEPTION 'Inventory asset cannot serve as disbursement account' USING ERRCODE='23514'; END IF;
 IF NOT EXISTS(SELECT 1 FROM finance.accounts WHERE tenant_id=t AND account_id=p_cash AND currency=p_currency AND account_type='asset')
 THEN RAISE EXCEPTION 'Matching disbursement asset account required' USING ERRCODE='23503'; END IF;
 SELECT * INTO prior FROM finance.supplier_settlements WHERE tenant_id=t AND payment_channel=p_channel AND account_ref=p_account_ref AND payment_ref=p_payment_ref;
 IF FOUND THEN
 IF prior.invoice_id<>p_invoice OR prior.amount<>p_amount OR prior.currency<>p_currency OR prior.paid_at<>p_paid_at OR prior.evidence_digest<>p_digest
 THEN RAISE EXCEPTION 'Settlement idempotency conflict' USING ERRCODE='23505'; END IF;
 sid:=prior.settlement_id;
 ELSE
 SELECT COALESCE(sum(amount),0) INTO paid FROM finance.supplier_settlements WHERE tenant_id=t AND invoice_id=p_invoice;
 IF paid+p_amount>inv.amount THEN RAISE EXCEPTION 'Settlement exceeds payable' USING ERRCODE='23514'; END IF;
 INSERT INTO finance.supplier_settlements(tenant_id,invoice_id,currency,payment_channel,account_ref,payment_ref,amount,paid_at,evidence_digest,recorded_by)
 VALUES(t,p_invoice,p_currency,p_channel,p_account_ref,p_payment_ref,p_amount,p_paid_at,p_digest,iam.current_user_id()) RETURNING settlement_id INTO sid;
 END IF;
 PERFORM finance.write_entry(t,'supplier-settlement:'||sid::text,p_currency,'Verified supplier settlement',
 jsonb_build_array(jsonb_build_object('account_id',payable,'amount',p_amount),jsonb_build_object('account_id',p_cash,'amount',-p_amount)),NULL,NULL);
 RETURN sid;
END $$;
COMMIT;
