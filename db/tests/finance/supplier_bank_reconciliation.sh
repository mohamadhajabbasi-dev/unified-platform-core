#!/usr/bin/env bash
# Synthetic exact-reference reconciliation rehearsal, downstream of committed supplier-settlement fixture.
set -euo pipefail
: "${PG_CONTAINER:?CI service required}"
docker exec -i "$PG_CONTAINER" psql -X -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET SESSION AUTHORIZATION upc_sale_a;
DO $$
DECLARE rec record; cases_seen integer:=0;
BEGIN
 IF current_database()<>'upc_greenfield_test' OR iam.current_tenant_id() IS DISTINCT FROM 'a0000000-0000-0000-0000-000000000001'::uuid
 OR NOT iam.has_permission('finance.read') OR NOT platform.module_enabled('finance')
 THEN RAISE EXCEPTION 'FAIL reconciliation fixture authorization'; END IF;
 IF (SELECT count(*) FROM finance.supplier_settlements WHERE payment_channel='bank' AND account_ref='synthetic' AND payment_ref='PAY-A' AND amount=300 AND currency='IRR')<>1
 THEN RAISE EXCEPTION 'FAIL expected committed settlement'; END IF;
 -- Inputs are independent synthetic statement scenarios, not persisted bank facts.
 -- An exact match is only a candidate, not an operational reconciliation decision.
 FOR rec IN
 WITH cases(scenario,account_ref,payment_ref,expected) AS (
   VALUES ('exact','synthetic','PAY-A','candidate'),
          ('amount','synthetic','PAY-A','amount_mismatch'),
          ('currency','synthetic','PAY-A','currency_mismatch'),
          ('duplicate','synthetic','PAY-A','ambiguous_statement'),
          ('missing_statement','synthetic','PAY-A','internal_only'),
          ('unknown_reference','synthetic','UNMATCHED','external_only'),
          ('different_account','other-synthetic','PAY-A','external_only')
 ), statement_rows(scenario,amount,currency) AS (
   VALUES ('exact',300::numeric,'IRR'),('amount',301,'IRR'),
          ('currency',300,'USD'),('duplicate',300,'IRR'),('duplicate',300,'IRR'),
          ('unknown_reference',300,'IRR'),('different_account',300,'IRR')
 ), statement_groups AS (
   SELECT scenario,count(*) AS n,min(amount) AS amount,min(currency) AS currency
   FROM statement_rows GROUP BY scenario
 ), internal AS (
   SELECT s.account_ref,s.payment_ref,s.amount,s.currency,s.tenant_id,s.settlement_id,
     (SELECT count(*)=1 FROM finance.journal_entries e
       WHERE e.tenant_id=s.tenant_id AND e.supplier_settlement_id=s.settlement_id
         AND e.currency=s.currency AND e.source_key='supplier-settlement:'||s.settlement_id::text
         AND (SELECT count(*) FROM finance.journal_lines l
              WHERE l.tenant_id=e.tenant_id AND l.entry_id=e.entry_id)=2
         AND EXISTS(SELECT 1 FROM finance.journal_lines l
              JOIN finance.journal_entries inv ON inv.tenant_id=l.tenant_id AND inv.supplier_invoice_id=s.invoice_id
              JOIN finance.journal_lines il ON il.tenant_id=inv.tenant_id AND il.entry_id=inv.entry_id AND il.account_id=l.account_id
              JOIN finance.supplier_invoices i ON i.tenant_id=inv.tenant_id AND i.invoice_id=inv.supplier_invoice_id
              WHERE l.tenant_id=e.tenant_id AND l.entry_id=e.entry_id AND l.amount=s.amount AND il.amount=-i.amount
                AND l.currency=s.currency)
         AND EXISTS(SELECT 1 FROM finance.journal_lines l
              JOIN finance.accounts a ON a.tenant_id=l.tenant_id AND a.account_id=l.account_id AND a.currency=l.currency
              WHERE l.tenant_id=e.tenant_id AND l.entry_id=e.entry_id AND l.amount=-s.amount
                AND a.account_id='aa000000-0000-0000-0000-000000000003'::uuid AND a.account_type='asset'
                AND l.currency=s.currency)
     ) AS journal_ok
   FROM finance.supplier_settlements s WHERE s.tenant_id=iam.current_tenant_id() AND s.payment_channel='bank'
 )
 SELECT c.scenario,c.expected,
   CASE WHEN g.n>1 THEN 'ambiguous_statement'
        WHEN i.settlement_id IS NULL THEN 'external_only'
        WHEN g.n IS NULL THEN 'internal_only'
        WHEN g.currency<>i.currency THEN 'currency_mismatch'
        WHEN g.amount<>i.amount THEN 'amount_mismatch'
        WHEN NOT i.journal_ok THEN 'journal_mismatch'
        ELSE 'candidate' END AS actual
 FROM cases c LEFT JOIN statement_groups g USING(scenario)
 LEFT JOIN internal i ON i.account_ref=c.account_ref AND i.payment_ref=c.payment_ref
 LOOP
   cases_seen:=cases_seen+1;
   IF rec.actual IS DISTINCT FROM rec.expected THEN
     RAISE EXCEPTION 'FAIL reconciliation case % expected % got %',rec.scenario,rec.expected,rec.actual;
   END IF;
 END LOOP;
 IF cases_seen<>7 THEN RAISE EXCEPTION 'FAIL scenario count %',cases_seen; END IF;
 IF (SELECT outstanding FROM finance.supplier_payables WHERE invoice_id=(SELECT invoice_id FROM finance.supplier_settlements WHERE payment_channel='bank' AND account_ref='synthetic' AND payment_ref='PAY-A')) IS DISTINCT FROM 200::numeric
 THEN RAISE EXCEPTION 'FAIL existing payable'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
COMMIT;
\echo PASS synthetic bank statement candidates: exact reference and journal, amount/currency mismatch, duplicate, internal-only, external-only, different account; read-only snapshot
-- Authorize tenant B in a rollback-only fixture. The existing tenant A facts must remain invisible
-- even when B has finance.read and an active finance module, not merely when finance is disabled.
BEGIN;
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT 'a0000000-0000-0000-0000-000000000002',module_id,true,'a1000000-0000-0000-0000-000000000002','Synthetic reconciliation isolation'
 FROM platform.modules WHERE module_key='finance';
SET SESSION AUTHORIZATION upc_sale_b;
DO $$ BEGIN
 IF iam.current_tenant_id() IS DISTINCT FROM 'a0000000-0000-0000-0000-000000000002'::uuid
 OR NOT iam.has_permission('finance.read') OR NOT platform.module_enabled('finance')
 THEN RAISE EXCEPTION 'FAIL independently authorized tenant B fixture'; END IF;
 IF EXISTS(SELECT 1 FROM finance.supplier_settlements WHERE account_ref='synthetic' AND payment_ref='PAY-A')
 OR EXISTS(SELECT 1 FROM finance.journal_entries WHERE supplier_settlement_id IS NOT NULL AND tenant_id='a0000000-0000-0000-0000-000000000001'::uuid)
 OR EXISTS(SELECT 1 FROM finance.supplier_payables WHERE tenant_id='a0000000-0000-0000-0000-000000000001'::uuid)
 THEN RAISE EXCEPTION 'FAIL foreign reconciliation visibility'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
\echo PASS reconciliation isolation: independently finance-authorized tenant B cannot see A settlement/journal/payable; fixture authorization rolled back
SQL
