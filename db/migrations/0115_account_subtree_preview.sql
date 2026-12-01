-- 0115: read-only, current-topology account subtree diagnostic.
-- Not a historical trial balance or approved financial reporting policy.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE FUNCTION finance.preview_account_subtree(p_account uuid)
RETURNS TABLE(account_id uuid, currency text, account_type text, account_count bigint,
 direct_debit numeric, direct_credit numeric, direct_net_debit numeric,
 subtree_debit numeric, subtree_credit numeric, subtree_net_debit numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 WITH RECURSIVE root AS MATERIALIZED (
   SELECT a.tenant_id,a.account_id,a.currency,a.account_type
   FROM finance.accounts a
   WHERE a.tenant_id=iam.current_tenant_id() AND a.account_id=$1
     AND iam.has_permission('finance.read') AND platform.module_enabled('finance')
 ), members(tenant_id,account_id,currency,account_type) AS (
   SELECT r.tenant_id,r.account_id,r.currency,r.account_type FROM root r
   UNION
   SELECT a.tenant_id,a.account_id,a.currency,a.account_type
   FROM members m JOIN finance.accounts a
     ON a.tenant_id=m.tenant_id AND a.parent_account_id=m.account_id
     AND a.currency=m.currency AND a.account_type=m.account_type
 )
 SELECT r.account_id,r.currency,r.account_type,count(*),
   sum(t.debit) FILTER(WHERE m.account_id=r.account_id),
   sum(t.credit) FILTER(WHERE m.account_id=r.account_id),
   sum(t.net_debit) FILTER(WHERE m.account_id=r.account_id),
   sum(t.debit),sum(t.credit),sum(t.net_debit)
 FROM root r JOIN members m ON m.tenant_id=r.tenant_id
 JOIN finance.trial_balance t ON t.tenant_id=m.tenant_id AND t.account_id=m.account_id AND t.currency=m.currency
 GROUP BY r.account_id,r.currency,r.account_type
$$;
REVOKE ALL ON FUNCTION finance.preview_account_subtree(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance.preview_account_subtree(uuid) TO upc_runtime;
COMMENT ON FUNCTION finance.preview_account_subtree(uuid) IS 'Disposable prototype: one current subtree, current same-type/currency edges, all visible posted ledger lines via existing trial_balance. Parent postings included; do not sum overlapping subtrees. Not as-of reporting, official balance, FX conversion, or approved accounting statement. Missing/inaccessible root yields no row; no stored totals.';
COMMIT;
