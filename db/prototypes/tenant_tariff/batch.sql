
-- Separate candidate API: atomic multi-module tenant proposal, using the
-- existing single-line append contract. No duplicate storage or audit ledger.
-- Each line has its own immutable request UUID and expected stream revision.
CREATE FUNCTION platform.append_tenant_tariff_batch(p_tenant uuid,p_batch uuid,p_lines jsonb)
RETURNS TABLE(request_id uuid,version_id uuid,receipt_batch_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $batch$
DECLARE actor uuid:=platform.require_tariff_approver(); n integer; group_count integer; matched_count integer;
 item jsonb; line record; r uuid; m uuid; k text; days integer;
BEGIN
 IF p_tenant IS NULL OR p_batch IS NULL OR p_batch='00000000-0000-0000-0000-000000000000'::uuid
 OR p_lines IS NULL OR jsonb_typeof(p_lines)<>'array'
 THEN RAISE EXCEPTION 'Invalid tariff batch' USING ERRCODE='22023'; END IF;
 n:=jsonb_array_length(p_lines);
 IF n<1 OR n>40 THEN RAISE EXCEPTION 'Invalid tariff batch size' USING ERRCODE='22023'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(item)<>'object' THEN
   RAISE EXCEPTION 'Invalid tariff batch line' USING ERRCODE='22023'; END IF;
  IF NOT (item ?& ARRAY['moduleId','period','customDays','expectedRevision','requestId','priceState',
   'amount','currency','unit','fixedDiscount','percentDiscount','startsOn','endsBefore','reason'])
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(item) x(key)
     WHERE x.key NOT IN ('moduleId','period','customDays','expectedRevision','requestId','priceState',
      'amount','currency','unit','fixedDiscount','percentDiscount','startsOn','endsBefore','reason'))
   OR EXISTS(SELECT 1 FROM jsonb_each(item) x(key,value)
     WHERE CASE WHEN x.key IN ('customDays','expectedRevision') THEN jsonb_typeof(x.value)<>'number'
      WHEN x.key IN ('amount','fixedDiscount','percentDiscount') THEN jsonb_typeof(x.value) NOT IN ('number','null')
      ELSE jsonb_typeof(x.value)<>'string' END)
  THEN RAISE EXCEPTION 'Invalid tariff batch line shape' USING ERRCODE='22023'; END IF;
  IF (item->>'requestId')::uuid='00000000-0000-0000-0000-000000000000'::uuid
   OR (item->>'moduleId')::uuid='00000000-0000-0000-0000-000000000000'::uuid
   OR (item->>'customDays') !~ '^(0|[1-9][0-9]*)$'
   OR (item->>'expectedRevision') !~ '^(0|[1-9][0-9]*)$'
   OR (item->>'startsOn') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR (item->>'endsBefore') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  THEN RAISE EXCEPTION 'Invalid tariff batch identity or date' USING ERRCODE='22023'; END IF;
 END LOOP;
 -- Typed identities prevent aliases from defeating duplicate detection.
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) j(x)
   GROUP BY (x->>'requestId')::uuid HAVING count(*)>1)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) j(x)
   GROUP BY (x->>'moduleId')::uuid,x->>'period',(x->>'customDays')::integer HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Duplicate tariff batch scope or request' USING ERRCODE='22023'; END IF;
 -- Group identity is tenant-scoped and locked before request and stream locks.
 PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-batch',p_tenant,p_batch)::text,0));
 -- Lock every request first, then every stream in deterministic order.
 -- Reentrant transaction locks in append_tenant_tariff are intentional.
 FOR r IN SELECT DISTINCT (x->>'requestId')::uuid FROM jsonb_array_elements(p_lines) j(x) ORDER BY 1 LOOP
  PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-request',p_tenant,r)::text,0));
 END LOOP;
 FOR m,k,days IN SELECT (x->>'moduleId')::uuid,x->>'period',(x->>'customDays')::integer
  FROM jsonb_array_elements(p_lines) j(x) ORDER BY 1,2,3 LOOP
  PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('tenant-tariff-stream',p_tenant,m,k,days)::text,0));
 END LOOP;
 IF platform.require_tariff_approver() IS DISTINCT FROM actor THEN
  RAISE EXCEPTION 'Tariff authority changed after batch lock' USING ERRCODE='42501'; END IF;
 -- Exact original group membership; private writer also checks typed payload and actor.
 SELECT count(*) INTO group_count FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id=p_tenant AND v.batch_id=p_batch;
 SELECT count(*),count(*) FILTER(WHERE v.batch_id=p_batch) INTO n,matched_count
 FROM platform.tenant_tariff_versions v WHERE v.tenant_id=p_tenant AND v.request_id IN
  (SELECT (x->>'requestId')::uuid FROM jsonb_array_elements(p_lines) j(x));
 IF (group_count=0 AND n<>0)
 OR (group_count<>0 AND (group_count<>jsonb_array_length(p_lines)
  OR n<>group_count OR matched_count<>group_count))
 THEN RAISE EXCEPTION 'Tariff batch identity or membership conflict' USING ERRCODE='23505'; END IF;
 FOR line IN SELECT x FROM jsonb_array_elements(p_lines) j(x)
  ORDER BY (x->>'moduleId')::uuid,x->>'period',(x->>'customDays')::integer LOOP
  request_id:=(line.x->>'requestId')::uuid;
  version_id:=platform.append_tenant_tariff_internal(p_tenant,(line.x->>'moduleId')::uuid,line.x->>'period',
   (line.x->>'customDays')::integer,(line.x->>'expectedRevision')::bigint,request_id,
   line.x->>'priceState',(line.x->>'amount')::numeric,line.x->>'currency',line.x->>'unit',
   (line.x->>'fixedDiscount')::numeric,(line.x->>'percentDiscount')::numeric,
   (line.x->>'startsOn')::date,(line.x->>'endsBefore')::date,line.x->>'reason',p_batch);
  receipt_batch_id:=p_batch;
  RETURN NEXT;
 END LOOP;
END $batch$;
ALTER FUNCTION platform.append_tenant_tariff_batch(uuid,uuid,jsonb) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.append_tenant_tariff_batch(uuid,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.append_tenant_tariff_batch(uuid,uuid,jsonb) TO upc_tariff_approver;

-- Post-commit receipt recovery. Call in a fresh READ ONLY transaction on a
-- separate request/connection, not as evidence of commit in the writer.
-- Only the original authorized actor can recover this retry receipt.
-- History/admin-wide inspection is a separate, not yet approved contract.
CREATE FUNCTION platform.read_tenant_tariff_batch_receipt(p_tenant uuid,p_batch uuid)
RETURNS TABLE(request_id uuid,version_id uuid,receipt_batch_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $receipt$
DECLARE actor uuid:=platform.require_tariff_approver();
BEGIN
 IF current_setting('transaction_read_only')<>'on' THEN
  RAISE EXCEPTION 'Receipt recovery requires READ ONLY transaction' USING ERRCODE='25006'; END IF;
 IF p_tenant IS NULL OR p_batch IS NULL
 OR p_tenant='00000000-0000-0000-0000-000000000000'::uuid
 OR p_batch='00000000-0000-0000-0000-000000000000'::uuid
 THEN RAISE EXCEPTION 'Invalid receipt scope' USING ERRCODE='22023'; END IF;
 -- Return an entire group or none; never a partial actor-filtered group.
 RETURN QUERY SELECT v.request_id,v.version_id,v.batch_id
 FROM platform.tenant_tariff_versions v
 WHERE v.tenant_id=p_tenant AND v.batch_id=p_batch
 AND NOT EXISTS(SELECT 1 FROM platform.tenant_tariff_versions x
  WHERE x.tenant_id=p_tenant AND x.batch_id=p_batch AND x.recorded_by<>actor)
 ORDER BY v.request_id;
END $receipt$;
ALTER FUNCTION platform.read_tenant_tariff_batch_receipt(uuid,uuid) OWNER TO upc_tariff_executor;
REVOKE ALL ON FUNCTION platform.read_tenant_tariff_batch_receipt(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.read_tenant_tariff_batch_receipt(uuid,uuid) TO upc_tariff_approver;
