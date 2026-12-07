#!/usr/bin/env bash
# AC-10 bounded synthetic reconstruction of populated price rule and receipt
# facts on current schema. Not an in-place restore, production loader or full graph.
set -euo pipefail
export LC_ALL=C
umask 077
[[ "$GITHUB_ACTIONS" == true && "$PG_CONTAINER" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
src=upc_greenfield_test
dst=upc_price_basis_restore_fixture
a=e1390000-0000-4000-8000-000000000002
b=e1390000-0000-4000-8000-000000000001
psql_db() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$db" -v ON_ERROR_STOP=1 "$@"; }
p() { psql_db "$src" "$@"; }
dump() { docker exec -i "$PG_CONTAINER" pg_dump -U postgres -d "$src" "$@"; }
tmp=$(mktemp -d)
created=0
cleanup() { if [[ "$created" == 1 ]]; then p -c "DROP DATABASE $dst WITH (FORCE)" >/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL AND NOT EXISTS(SELECT 1 FROM pg_database WHERE datname='$dst')")" == t ]]
python3 db/check_migrations.py
bash db/ci/apply_migrations.sh 0135_catalog_option_retirement.sql
bash db/tests/upgrade/0136_temporal_bulk_pricing.sh
bash db/tests/upgrade/0137_direct_price_security.sh
bash db/tests/upgrade/0138_price_basis/populated.sh
p < db/migrations/0139_variant_combination_identity.sql
p < db/migrations/0140_active_barcode_selector.sql
rcols=tenant_id,variant_id,target_list_id,basis_list_id,adjustment_kind,delta,rounding_quantum,revision,is_active,tier_rules
qcols=tenant_id,request_id,request_payload,successor_ids
export_rules() { psql_db "$1" -c "COPY (SELECT $rcols FROM catalog.price_basis_rules WHERE tenant_id='$2' ORDER BY variant_id,target_list_id,revision) TO STDOUT WITH (FORMAT csv)"; }
export_receipts() { psql_db "$1" -c "COPY (SELECT $qcols FROM catalog.price_basis_batch_receipts WHERE tenant_id='$2' ORDER BY request_id) TO STDOUT WITH (FORMAT csv)"; }
snapshot() {
 psql_db "$1" <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY schemaname,tablename
\gexec
SQL
}
security_snapshot() {
 psql_db "$1" <<'SQL'
SELECT c.relname,c.relrowsecurity,c.relforcerowsecurity,c.relowner FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='catalog' AND c.relname IN ('price_basis_rules','price_basis_batch_receipts') ORDER BY c.relname;
SELECT c.relname,a.grantor,a.grantee,a.privilege_type,a.is_grantable FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl,acldefault('r',c.relowner))) a WHERE n.nspname='catalog' AND c.relname IN ('price_basis_rules','price_basis_batch_receipts') ORDER BY 1,2,3,4,5;
SELECT c.relname,att.attname,a.grantor,a.grantee,a.privilege_type,a.is_grantable FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute att ON att.attrelid=c.oid CROSS JOIN LATERAL aclexplode(att.attacl) a WHERE n.nspname='catalog' AND c.relname IN ('price_basis_rules','price_basis_batch_receipts') ORDER BY 1,2,3,4,5,6;
SELECT * FROM pg_policies WHERE schemaname='catalog' AND tablename IN ('price_basis_rules','price_basis_batch_receipts') ORDER BY tablename,policyname;
SELECT conname,pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid IN ('catalog.price_basis_rules'::regclass,'catalog.price_basis_batch_receipts'::regclass) ORDER BY conname;
SELECT pg_get_functiondef('catalog.adjust_configured_price_batch(uuid,uuid[],text,numeric,text,numeric,timestamptz,jsonb)'::regprocedure);
SELECT a.grantor,a.grantee,a.privilege_type,a.is_grantable FROM pg_proc f CROSS JOIN LATERAL aclexplode(COALESCE(f.proacl,acldefault('f',f.proowner))) a WHERE f.oid='catalog.adjust_configured_price_batch(uuid,uuid[],text,numeric,text,numeric,timestamptz,jsonb)'::regprocedure ORDER BY 1,2,3,4;
SQL
}
export_rules "$src" "$a" > "$tmp/a-rules.csv"
export_receipts "$src" "$a" > "$tmp/a-receipts.csv"
[[ "$(wc -l < "$tmp/a-rules.csv")" == 4 && "$(wc -l < "$tmp/a-receipts.csv")" == 1 ]]
printf 'format=upc-price-basis-fixture-v1\ntenant_id=%s\nrules=4\nreceipts=1\n' "$a" > "$tmp/manifest"
(cd "$tmp"; sha256sum manifest a-rules.csv a-receipts.csv > checksums; sha256sum -c checksums)
cp "$tmp/a-receipts.csv" "$tmp/original"
printf 'corrupt\n' >> "$tmp/a-receipts.csv"
if (cd "$tmp"; sha256sum -c checksums >/dev/null 2>&1); then echo 'FAIL corrupt artifact admitted'; exit 1; fi
mv "$tmp/original" "$tmp/a-receipts.csv"
(cd "$tmp"; sha256sum -c checksums)
# Other tenant advances after capture; populate an independent real receipt and rule.
p <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_admin;
DO $seed$ DECLARE t uuid:='e1390000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'restore-price-renew',d,d+30,'Synthetic renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','restore-price-renew-paid',1000,'IRR',clock_timestamp());
END $seed$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $seed$ DECLARE t uuid:=iam.current_tenant_id(); v uuid:='e1410000-0000-4000-8000-000000000001'; l uuid; result jsonb; BEGIN
 INSERT INTO catalog.price_lists(tenant_id,list_key,currency,name) VALUES(t,'discounted','IRR','Synthetic discount') RETURNING price_list_id INTO l;
 INSERT INTO catalog.price_entries(tenant_id,variant_id,price_list_id,amount,valid_during) VALUES(t,v,l,600000,tstzrange('2020-01-01',NULL,'[)'));
 PERFORM catalog.configure_price_basis_rule(v,'discounted','original','fixed',-100000,10000);
 result:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000041',ARRAY['e1420000-0000-4000-8000-000000000001'::uuid],'percent',10,'IRR',10000,transaction_timestamp());
 IF (SELECT count(*) FROM jsonb_object_keys(result))<>2 THEN RAISE EXCEPTION 'FAIL independent B receipt'; END IF;
END $seed$;
RESET SESSION AUTHORIZATION;
SQL
export_rules "$src" "$b" > "$tmp/b-rules.csv"
export_receipts "$src" "$b" > "$tmp/b-receipts.csv"
[[ "$(wc -l < "$tmp/b-rules.csv")" == 1 && "$(wc -l < "$tmp/b-receipts.csv")" == 1 ]]
snapshot "$src" > "$tmp/source-rows"
security_snapshot "$src" > "$tmp/source-security"
# A well-formed same-scope payload that references a price owned by B.
python3 - "$tmp/a-receipts.csv" "$tmp/foreign-receipt.csv" <<'PY'
import csv,json,sys
with open(sys.argv[1],newline="") as f: rows=list(csv.reader(f))
assert len(rows)==1
m=json.loads(rows[0][3])
m[next(iter(m))]="e1420000-0000-4000-8000-000000000001"
rows[0][3]=json.dumps(m)
with open(sys.argv[2],"w",newline="") as f: csv.writer(f,lineterminator="\n").writerows(rows)
# COPY FROM STDIN combines this CSV with PostgreSQL's LF-only stream.
assert b"\r" not in open(sys.argv[2],"rb").read()
PY
# Native reconstruction in a sealed fresh DB; never write into the source.
dump --section=pre-data > "$tmp/pre.sql"
dump --section=data --exclude-table-data=catalog.price_basis_rules --exclude-table-data=catalog.price_basis_batch_receipts > "$tmp/data.sql"
dump --section=post-data > "$tmp/post.sql"
p -c "CREATE DATABASE $dst TEMPLATE template0"
created=1
p -c "REVOKE CONNECT ON DATABASE $dst FROM PUBLIC"
psql_db "$dst" < "$tmp/pre.sql"
psql_db "$dst" < "$tmp/data.sql"
copy_input() { printf 'COPY %s(%s) FROM STDIN WITH (FORMAT csv);\n' "$1" "$2"; cat "$3"; printf '\\.\n'; }
{
 printf 'BEGIN;\n'
 copy_input catalog.price_basis_rules "$rcols" "$tmp/b-rules.csv"
 copy_input catalog.price_basis_batch_receipts "$qcols" "$tmp/b-receipts.csv"
 printf 'COMMIT;\n'
} | psql_db "$dst"
snapshot "$dst" > "$tmp/complement"
apply_a() {
 {
  printf 'BEGIN;\nCREATE TEMP TABLE stage_rules (LIKE catalog.price_basis_rules INCLUDING ALL) ON COMMIT DROP;\nCREATE TEMP TABLE stage_receipts (LIKE catalog.price_basis_batch_receipts INCLUDING ALL) ON COMMIT DROP;\n'
  copy_input stage_rules "$rcols" "$1"
  copy_input stage_receipts "$qcols" "$2"
  cat <<'SQL'
DO $validate$ DECLARE a constant uuid:='e1390000-0000-4000-8000-000000000002'; BEGIN
 IF EXISTS(SELECT 1 FROM stage_rules WHERE tenant_id<>a) OR EXISTS(SELECT 1 FROM stage_receipts WHERE tenant_id<>a) THEN RAISE EXCEPTION 'fixture scope mismatch'; END IF;
 IF (SELECT count(*) FROM stage_rules)<>4 OR (SELECT count(*) FROM stage_receipts)<>1 THEN RAISE EXCEPTION 'fixture count mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM stage_rules x WHERE NOT EXISTS(SELECT 1 FROM catalog.variants v WHERE (v.tenant_id,v.variant_id)=(x.tenant_id,x.variant_id))
 OR NOT EXISTS(SELECT 1 FROM catalog.price_lists l WHERE (l.tenant_id,l.price_list_id)=(x.tenant_id,x.target_list_id))
 OR NOT EXISTS(SELECT 1 FROM catalog.price_lists l WHERE (l.tenant_id,l.price_list_id)=(x.tenant_id,x.basis_list_id)))
 THEN RAISE EXCEPTION 'fixture rule dependency mismatch'; END IF;
 -- JSON receipt identifiers have no declared FK: validate same-tenant IDs,
 -- matching variant/list and adjacent predecessor/successor periods.
 IF EXISTS(SELECT 1 FROM stage_receipts x CROSS JOIN LATERAL jsonb_each_text(x.successor_ids) j
 LEFT JOIN catalog.price_entries old ON old.tenant_id=x.tenant_id AND old.price_id=j.key::uuid
 LEFT JOIN catalog.price_entries new ON new.tenant_id=x.tenant_id AND new.price_id=j.value::uuid
 WHERE old.price_id IS NULL OR new.price_id IS NULL OR (old.variant_id,old.price_list_id) IS DISTINCT FROM (new.variant_id,new.price_list_id)
 OR upper(old.valid_during) IS DISTINCT FROM lower(new.valid_during)
 OR extract(epoch FROM lower(new.valid_during)) IS DISTINCT FROM (x.request_payload->>'effective_epoch')::numeric)
 OR EXISTS(SELECT 1 FROM stage_receipts x CROSS JOIN LATERAL jsonb_array_elements_text(x.request_payload->'original_ids') j(id)
 WHERE NOT (x.successor_ids ? j.id) OR NOT EXISTS(SELECT 1 FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id=x.tenant_id AND e.price_id=j.id::uuid AND l.list_key='original'))
 OR EXISTS(SELECT 1 FROM stage_receipts WHERE (SELECT count(*) FROM jsonb_object_keys(successor_ids))<>4 OR jsonb_array_length(request_payload->'original_ids')<>1)
 THEN RAISE EXCEPTION 'fixture receipt dependency mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.price_basis_rules WHERE tenant_id=a) OR EXISTS(SELECT 1 FROM catalog.price_basis_batch_receipts WHERE tenant_id=a) THEN RAISE EXCEPTION 'fixture target overlap'; END IF;
END $validate$;
INSERT INTO catalog.price_basis_rules(tenant_id,variant_id,target_list_id,basis_list_id,adjustment_kind,delta,rounding_quantum,revision,is_active,tier_rules) SELECT tenant_id,variant_id,target_list_id,basis_list_id,adjustment_kind,delta,rounding_quantum,revision,is_active,tier_rules FROM stage_rules;
INSERT INTO catalog.price_basis_batch_receipts(tenant_id,request_id,request_payload,successor_ids) SELECT tenant_id,request_id,request_payload,successor_ids FROM stage_receipts;
SQL
  printf '%s;\n' "$3"
 } | psql_db "$dst"
}
if apply_a "$tmp/b-rules.csv" "$tmp/b-receipts.csv" COMMIT > "$tmp/reject" 2>&1; then echo 'FAIL foreign scope admitted'; exit 1; fi
grep -q 'fixture scope mismatch' "$tmp/reject"
if apply_a "$tmp/a-rules.csv" "$tmp/foreign-receipt.csv" COMMIT > "$tmp/reject" 2>&1; then echo 'FAIL foreign JSON price admitted'; exit 1; fi
grep -q 'fixture receipt dependency mismatch' "$tmp/reject"
snapshot "$dst" > "$tmp/rejected"
cmp "$tmp/complement" "$tmp/rejected"
apply_a "$tmp/a-rules.csv" "$tmp/a-receipts.csv" ROLLBACK
snapshot "$dst" > "$tmp/rolledback"
cmp "$tmp/complement" "$tmp/rolledback"
apply_a "$tmp/a-rules.csv" "$tmp/a-receipts.csv" COMMIT
psql_db "$dst" < "$tmp/post.sql"
snapshot "$dst" > "$tmp/target-rows"
cmp "$tmp/source-rows" "$tmp/target-rows"
security_snapshot "$dst" > "$tmp/target-security"
cmp "$tmp/source-security" "$tmp/target-security"
for pair in "a:$a" "b:$b"; do
 scope=${pair#*:}; label=${pair%%:*}
 export_rules "$dst" "$scope" > "$tmp/$label-rules-restored"
 export_receipts "$dst" "$scope" > "$tmp/$label-receipts-restored"
 cmp "$tmp/$label-rules.csv" "$tmp/$label-rules-restored"
 cmp "$tmp/$label-receipts.csv" "$tmp/$label-receipts-restored"
done
echo 'PASS AC-10 price basis reconstruction: corruption/foreign scope/foreign JSON successor denied, exact rollback, A restored/newer B preserved, all domain rows and selected ACL/RLS/constraints identical'
# Re-exercise canonical replay, conflict, private receipt ACL and historical checkout.
psql_db "$dst" <<'SQL'
SET SESSION AUTHORIZATION upc_bulk_pair_b;
DO $verify$ DECLARE v uuid:='e1410000-0000-4000-8000-000000000002'; c uuid:='e1430000-0000-4000-8000-000000000002'; w uuid:='e1440000-0000-4000-8000-000000000002'; t uuid:=iam.current_tenant_id(); base uuid; l uuid; at_time timestamptz; expected jsonb; actual jsonb; o sales.orders%ROWTYPE; BEGIN
 SELECT lower(e.valid_during) INTO STRICT at_time FROM catalog.price_entries e JOIN catalog.price_lists pl USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND pl.list_key='original' AND upper_inf(e.valid_during);
 SELECT e.price_id INTO STRICT base FROM catalog.price_entries e JOIN catalog.price_lists pl USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND pl.list_key='original' AND upper(e.valid_during)=at_time;
 SELECT jsonb_object_agg(old.price_id::text,n.price_id) INTO expected FROM catalog.price_entries old JOIN catalog.price_entries n ON n.tenant_id=old.tenant_id AND n.variant_id=old.variant_id AND n.price_list_id=old.price_list_id AND lower(n.valid_during)=at_time WHERE old.tenant_id=t AND old.variant_id=v AND upper(old.valid_during)=at_time;
 actual:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000040',ARRAY[base],'percent',10,'IRR',10000,at_time);
 IF actual IS DISTINCT FROM expected OR (SELECT count(*) FROM jsonb_object_keys(actual))<>4 THEN RAISE EXCEPTION 'FAIL restored durable replay'; END IF;
 BEGIN PERFORM catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000040',ARRAY[base],'percent',11,'IRR',10000,at_time); RAISE EXCEPTION 'FAIL conflict accepted'; EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Conflicting price batch request ID' THEN RAISE; END IF; END;
 BEGIN PERFORM count(*) FROM catalog.price_basis_batch_receipts; RAISE EXCEPTION 'FAIL private receipt readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT amount FROM catalog.quote_price(v,c,10,'in_person')) IS DISTINCT FROM 680000::numeric OR (SELECT count(*) FROM catalog.price_basis_rules)<>4 THEN RAISE EXCEPTION 'FAIL restored quote/rule scope'; END IF;
 SELECT price_list_id INTO STRICT l FROM catalog.price_lists WHERE list_key='original';
 FOR o IN SELECT * FROM sales.orders WHERE checkout_key IN ('bulk-historical-order','bulk-fresh-checkout','basis-fresh-checkout') LOOP
  IF sales.create_checkout(o.checkout_key,c,w,l,'in_person',o.reservation_deadline,jsonb_build_array(jsonb_build_object('variant_id',v,'quantity',10,'expected_unit_price',CASE o.checkout_key WHEN 'bulk-historical-order' THEN 750000 WHEN 'bulk-fresh-checkout' THEN 700000 ELSE 680000 END))) IS DISTINCT FROM o.order_id THEN RAISE EXCEPTION 'FAIL restored checkout replay'; END IF;
 END LOOP;
END $verify$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_bulk_pair_a;
DO $verify$ DECLARE t uuid:=iam.current_tenant_id(); v uuid:='e1410000-0000-4000-8000-000000000001'; at_time timestamptz; actual jsonb; BEGIN
 SELECT lower(e.valid_during) INTO STRICT at_time FROM catalog.price_entries e JOIN catalog.price_lists l USING(tenant_id,price_list_id) WHERE e.tenant_id=t AND e.variant_id=v AND l.list_key='original' AND upper_inf(e.valid_during);
 actual:=catalog.adjust_configured_price_batch('e1460000-0000-4000-8000-000000000041',ARRAY['e1420000-0000-4000-8000-000000000001'::uuid],'percent',10,'IRR',10000,at_time);
 IF (SELECT count(*) FROM jsonb_object_keys(actual))<>2 OR (SELECT count(*) FROM catalog.price_basis_rules)<>1 THEN RAISE EXCEPTION 'FAIL restored independent receipt'; END IF;
END $verify$;
RESET SESSION AUTHORIZATION;
SQL
snapshot "$dst" > "$tmp/target-after-runtime"
snapshot "$src" > "$tmp/source-after"
cmp "$tmp/source-rows" "$tmp/target-after-runtime"
cmp "$tmp/source-rows" "$tmp/source-after"
echo 'PASS AC-10 restored private receipt exact replay/conflict denial, historical checkout, price/tier and tenant isolation, no extra runtime facts or source mutation'
echo 'Scope: fixed two-table checksum-only sealed synthetic reconstruction; no complete graph, authenticated artifact, concurrent writer fence, in-place restore, PITR or RPO/RTO claim.'
