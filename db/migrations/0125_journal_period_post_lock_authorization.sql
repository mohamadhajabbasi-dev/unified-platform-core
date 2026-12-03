-- 0125: manual journal and open-period post-lock authorization, proven synthetic waits only.
-- No new schema, permission, role, lock namespace, trigger or financial policy.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test DB required'; END IF; END $$;
CREATE OR REPLACE FUNCTION finance.write_entry(p_tenant uuid,p_key text,p_currency text,p_memo text,p_lines jsonb,p_payment uuid,p_refund uuid)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE prior finance.journal_entries%ROWTYPE; eid uuid; normalized jsonb; existing jsonb; n integer; balance numeric;
BEGIN
 IF p_tenant IS DISTINCT FROM iam.current_tenant_id() OR p_tenant IS NULL
 OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR p_memo IS NULL OR btrim(p_memo)=''
 OR p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' THEN RAISE EXCEPTION 'Invalid journal' USING ERRCODE='22023'; END IF;
 n:=jsonb_array_length(p_lines);
 IF n NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Invalid line count' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_to_recordset(p_lines) AS x(account_id uuid,amount numeric)
  WHERE x.account_id IS NULL OR x.amount IS NULL OR x.amount=0 OR x.amount='NaN'::numeric
  OR abs(x.amount)>=1e36::numeric OR x.amount<>round(x.amount,4))
 OR (SELECT count(DISTINCT x.account_id) FROM jsonb_to_recordset(p_lines) AS x(account_id uuid))<>n THEN
  RAISE EXCEPTION 'Invalid or duplicate journal line' USING ERRCODE='22023';
 END IF;
 SELECT sum(x.amount),jsonb_agg(jsonb_build_array(x.account_id,x.amount) ORDER BY x.account_id)
 INTO balance,normalized FROM jsonb_to_recordset(p_lines) AS x(account_id uuid,amount numeric);
 IF balance<>0 THEN RAISE EXCEPTION 'Unbalanced journal' USING ERRCODE='23514'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('finance-journal',p_tenant,p_key)::text,0));
 -- Only the existing manual path; other journal callers retain their own gates.
 IF p_key LIKE 'manual:%' THEN
  IF finance.require_access('finance.post.manual') IS DISTINCT FROM p_tenant
  THEN RAISE EXCEPTION 'Finance tenant context changed' USING ERRCODE='42501'; END IF;
 END IF;
 SELECT * INTO prior FROM finance.journal_entries WHERE tenant_id=p_tenant AND source_key=p_key;
 IF FOUND THEN
  SELECT jsonb_agg(jsonb_build_array(account_id,amount) ORDER BY account_id) INTO existing
   FROM finance.journal_lines WHERE tenant_id=p_tenant AND entry_id=prior.entry_id;
  IF prior.currency<>p_currency OR prior.memo<>p_memo OR prior.payment_id IS DISTINCT FROM p_payment
   OR prior.refund_id IS DISTINCT FROM p_refund OR existing IS DISTINCT FROM normalized THEN
   RAISE EXCEPTION 'Journal idempotency conflict' USING ERRCODE='23505';
  END IF;
  RETURN prior.entry_id;
 END IF;
 IF (SELECT count(*) FROM finance.accounts a JOIN jsonb_to_recordset(p_lines) AS x(account_id uuid)
  ON a.account_id=x.account_id WHERE a.tenant_id=p_tenant AND a.currency=p_currency)<>n
 THEN RAISE EXCEPTION 'Account unavailable in tenant or currency' USING ERRCODE='23503'; END IF;
 INSERT INTO finance.journal_entries(tenant_id,source_key,currency,memo,payment_id,refund_id,posted_by)
 VALUES(p_tenant,p_key,p_currency,p_memo,p_payment,p_refund,iam.current_user_id()) RETURNING entry_id INTO eid;
 -- The existing BEFORE INSERT period trigger may have waited. Check again before
 -- writing lines. A denial aborts the statement, including its uncommitted header.
 -- Do not reorder locks or change the shared period trigger or privileged fixtures.
 IF p_key LIKE 'manual:%' THEN
  IF finance.require_access('finance.post.manual') IS DISTINCT FROM p_tenant
  THEN RAISE EXCEPTION 'Finance tenant context changed' USING ERRCODE='42501'; END IF;
 END IF;
 INSERT INTO finance.journal_lines(tenant_id,entry_id,account_id,currency,amount)
 SELECT p_tenant,eid,x.account_id,p_currency,x.amount FROM jsonb_to_recordset(p_lines) AS x(account_id uuid,amount numeric);
 RETURN eid;
END $$;
CREATE OR REPLACE FUNCTION finance.open_period(p_name text,p_start date,p_end date) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t uuid:=finance.require_access('finance.period.manage'); p finance.fiscal_periods%ROWTYPE; pid uuid;
BEGIN
 IF p_name IS NULL OR btrim(p_name)='' OR p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start)
 OR NOT isfinite(p_end) OR p_end<=p_start THEN RAISE EXCEPTION 'Invalid fiscal period' USING ERRCODE='22023'; END IF;
 PERFORM finance.lock_periods(t);
 IF finance.require_access('finance.period.manage') IS DISTINCT FROM t
 THEN RAISE EXCEPTION 'Finance tenant context changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM finance.fiscal_periods WHERE tenant_id=t AND period_name=p_name;
 IF FOUND THEN
  IF p.dates<>daterange(p_start,p_end,'[)') THEN RAISE EXCEPTION 'Period key conflict' USING ERRCODE='23505'; END IF;
  RETURN p.period_id;
 END IF;
 INSERT INTO finance.fiscal_periods(tenant_id,period_name,dates,opened_by)
 VALUES(t,p_name,daterange(p_start,p_end,'[)'),iam.current_user_id()) RETURNING period_id INTO pid;
 RETURN pid;
END $$;
COMMIT;
