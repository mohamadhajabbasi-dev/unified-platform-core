#!/usr/bin/env bash
# AC-10 bounded synthetic reconstruction of populated barcode and identity mapping
# facts on current schema. Not an in-place restore, production loader or full graph.
set -euo pipefail
export LC_ALL=C
umask 077
[[ "$GITHUB_ACTIONS" == true && "$PG_CONTAINER" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
src=upc_greenfield_test
dst=upc_catalog_identity_restore_fixture
a=d1320000-0000-4000-8000-000000000002
b=d1320000-0000-4000-8000-000000000001
psql_db() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$db" -v ON_ERROR_STOP=1 "$@"; }
p() { psql_db "$src" "$@"; }
dump() { docker exec -i "$PG_CONTAINER" pg_dump -U postgres -d "$src" "$@"; }
tmp=$(mktemp -d)
created=0
cleanup() { if [[ "$created" == 1 ]]; then p -c "DROP DATABASE $dst WITH (FORCE)" >/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT
[[ "$(p -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL AND NOT EXISTS(SELECT 1 FROM pg_database WHERE datname='$dst')")" == t ]]
python3 db/check_migrations.py
for migration in db/migrations/*.sql; do p < "$migration"; done
# Commit a copy of the exact accepted 0139 fixture, never edit historical inputs.
python3 - "$tmp/fixture.sql" <<'PY'
from pathlib import Path
import sys
s=Path("db/tests/0139_variant_combination_identity.sql").read_text()
assert s.rstrip().endswith("ROLLBACK;")
i=s.rfind("ROLLBACK;")
Path(sys.argv[1]).write_text(s[:i]+"COMMIT;"+s[i+len("ROLLBACK;"):])
PY
p < "$tmp/fixture.sql"
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_b;
SELECT catalog.register_variant_barcode('d1330000-0000-4000-8000-000000000002','RESTORE-001');
SELECT catalog.register_variant_barcode(variant_id,'RESTORE-INACTIVE') FROM catalog.variants WHERE sku='new-combo';
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_admin;
DO $seed$ DECLARE t uuid:='d1320000-0000-4000-8000-000000000001'; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date; s uuid; i uuid; BEGIN
 s:=platform.create_subscription(t,'restore-catalog-renew',d,d+30,'Synthetic renewal',1000,'IRR');
 PERFORM platform.specify_purchased_module(t,s,'catalog');
 i:=platform.issue_subscription_invoice(t,s,d+7);
 PERFORM platform.record_billing_payment(t,i,'synthetic','platform','restore-catalog-renew-paid',1000,'IRR',clock_timestamp());
END $seed$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $seed$ DECLARE a uuid; p uuid; v uuid:='d1330000-0000-4000-8000-000000000001'; BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id=v;
 a:=catalog.register_attribute_definition('restore-color','Synthetic color','option',ARRAY['Blue','Green']);
 PERFORM catalog.set_variant_attribute_value(v,a,'Blue');
 PERFORM catalog.configure_product_identity(p,ARRAY[a]);
 PERFORM catalog.register_variant_barcode(v,'RESTORE-001');
END $seed$;
RESET SESSION AUTHORIZATION;
SQL
export_mapping() { psql_db "$1" -c "COPY (SELECT tenant_id,product_id,attribute_id FROM catalog.product_identity_attributes WHERE tenant_id='$2' ORDER BY product_id,attribute_id) TO STDOUT WITH (FORMAT csv)"; }
export_barcode() { psql_db "$1" -c "COPY (SELECT tenant_id,barcode_id,variant_id,barcode_code,created_at FROM catalog.variant_barcodes WHERE tenant_id='$2' ORDER BY barcode_id) TO STDOUT WITH (FORMAT csv)"; }
snapshot() {
 psql_db "$1" <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY schemaname,tablename
\gexec
SQL
}
security_snapshot() {
 psql_db "$1" <<'SQL'
SELECT c.relname,c.relrowsecurity,c.relforcerowsecurity,c.relowner FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='catalog' AND c.relname IN ('product_identity_attributes','variant_barcodes') ORDER BY c.relname;
SELECT c.relname,a.grantor,a.grantee,a.privilege_type,a.is_grantable FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl,acldefault('r',c.relowner))) a WHERE n.nspname='catalog' AND c.relname IN ('product_identity_attributes','variant_barcodes') ORDER BY 1,2,3,4,5;
SELECT c.relname,att.attname,a.grantor,a.grantee,a.privilege_type,a.is_grantable FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute att ON att.attrelid=c.oid CROSS JOIN LATERAL aclexplode(att.attacl) a WHERE n.nspname='catalog' AND c.relname IN ('product_identity_attributes','variant_barcodes') ORDER BY 1,2,3,4,5,6;
SELECT * FROM pg_policies WHERE schemaname='catalog' AND tablename IN ('product_identity_attributes','variant_barcodes') ORDER BY tablename,policyname;
SELECT conname,pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid IN ('catalog.product_identity_attributes'::regclass,'catalog.variant_barcodes'::regclass) ORDER BY conname;
SELECT pg_get_functiondef('catalog.active_variant_label_by_barcode(text)'::regprocedure);
SELECT a.grantor,a.grantee,a.privilege_type,a.is_grantable FROM pg_proc f CROSS JOIN LATERAL aclexplode(COALESCE(f.proacl,acldefault('f',f.proowner))) a WHERE f.oid='catalog.active_variant_label_by_barcode(text)'::regprocedure ORDER BY 1,2,3,4;
SQL
}
export_mapping "$src" "$a" > "$tmp/a-mapping.csv"
export_barcode "$src" "$a" > "$tmp/a-barcode.csv"
[[ "$(wc -l < "$tmp/a-mapping.csv")" == 4 && "$(wc -l < "$tmp/a-barcode.csv")" == 2 ]]
printf 'format=upc-catalog-identity-fixture-v1\ntenant_id=%s\nmapping=4\nbarcode=2\n' "$a" > "$tmp/manifest"
(cd "$tmp"; sha256sum manifest a-mapping.csv a-barcode.csv > checksums; sha256sum -c checksums)
cp "$tmp/a-barcode.csv" "$tmp/barcode-original"
printf 'corrupt\n' >> "$tmp/a-barcode.csv"
if (cd "$tmp"; sha256sum -c checksums >/dev/null 2>&1); then echo 'FAIL corrupt artifact admitted'; exit 1; fi
mv "$tmp/barcode-original" "$tmp/a-barcode.csv"
(cd "$tmp"; sha256sum -c checksums)
# B advances after A capture; retain the newer independent B facts.
p <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_a;
SELECT catalog.register_variant_barcode('d1330000-0000-4000-8000-000000000001','RESTORE-B-NEW');
RESET SESSION AUTHORIZATION;
SQL
export_mapping "$src" "$b" > "$tmp/b-mapping.csv"
export_barcode "$src" "$b" > "$tmp/b-barcode.csv"
[[ "$(wc -l < "$tmp/b-mapping.csv")" == 1 && "$(wc -l < "$tmp/b-barcode.csv")" == 2 ]]
snapshot "$src" > "$tmp/source-rows"
security_snapshot "$src" > "$tmp/source-security"
# Native sealed reconstruction: all current complement data, then selected A
# facts in typed staging. Constraints and triggers installed by native post-data.
dump --section=pre-data > "$tmp/pre.sql"
dump --section=data --exclude-table-data=catalog.product_identity_attributes --exclude-table-data=catalog.variant_barcodes > "$tmp/data.sql"
dump --section=post-data > "$tmp/post.sql"
p -c "CREATE DATABASE $dst TEMPLATE template0"
created=1
p -c "REVOKE CONNECT ON DATABASE $dst FROM PUBLIC"
psql_db "$dst" < "$tmp/pre.sql"
psql_db "$dst" < "$tmp/data.sql"
copy_input() { printf 'COPY %s(%s) FROM STDIN WITH (FORMAT csv);\n' "$1" "$2"; cat "$3"; printf '\\.\n'; }
mcols=tenant_id,product_id,attribute_id
bcols=tenant_id,barcode_id,variant_id,barcode_code,created_at
{
 printf 'BEGIN;\n'
 copy_input catalog.product_identity_attributes "$mcols" "$tmp/b-mapping.csv"
 copy_input catalog.variant_barcodes "$bcols" "$tmp/b-barcode.csv"
 printf 'COMMIT;\n'
} | psql_db "$dst"
snapshot "$dst" > "$tmp/complement"
apply_a() {
 {
  printf 'BEGIN;\nCREATE TEMP TABLE stage_mapping (LIKE catalog.product_identity_attributes INCLUDING ALL) ON COMMIT DROP;\nCREATE TEMP TABLE stage_barcode (LIKE catalog.variant_barcodes INCLUDING ALL) ON COMMIT DROP;\n'
  copy_input stage_mapping "$mcols" "$1"
  copy_input stage_barcode "$bcols" "$2"
  cat <<'SQL'
DO $validate$ BEGIN
 IF EXISTS(SELECT 1 FROM stage_mapping WHERE tenant_id<>'d1320000-0000-4000-8000-000000000002')
 OR EXISTS(SELECT 1 FROM stage_barcode WHERE tenant_id<>'d1320000-0000-4000-8000-000000000002')
 THEN RAISE EXCEPTION 'fixture scope mismatch'; END IF;
 IF (SELECT count(*) FROM stage_mapping)<>4 OR (SELECT count(DISTINCT (tenant_id,product_id,attribute_id)) FROM stage_mapping)<>4
 OR (SELECT count(*) FROM stage_barcode)<>2 OR (SELECT count(DISTINCT (tenant_id,barcode_id)) FROM stage_barcode)<>2
 OR (SELECT count(DISTINCT (tenant_id,barcode_code)) FROM stage_barcode)<>2
 THEN RAISE EXCEPTION 'fixture count or identity mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM stage_mapping x WHERE NOT EXISTS(SELECT 1 FROM catalog.products p WHERE (p.tenant_id,p.product_id)=(x.tenant_id,x.product_id))
 OR NOT EXISTS(SELECT 1 FROM catalog.attribute_definitions d WHERE (d.tenant_id,d.attribute_id)=(x.tenant_id,x.attribute_id)))
 OR EXISTS(SELECT 1 FROM stage_barcode x WHERE NOT EXISTS(SELECT 1 FROM catalog.variants v WHERE (v.tenant_id,v.variant_id)=(x.tenant_id,x.variant_id)))
 THEN RAISE EXCEPTION 'fixture dependency mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.product_identity_attributes WHERE tenant_id='d1320000-0000-4000-8000-000000000002')
 OR EXISTS(SELECT 1 FROM catalog.variant_barcodes WHERE tenant_id='d1320000-0000-4000-8000-000000000002')
 THEN RAISE EXCEPTION 'fixture target overlap'; END IF;
END $validate$;
INSERT INTO catalog.product_identity_attributes(tenant_id,product_id,attribute_id) SELECT tenant_id,product_id,attribute_id FROM stage_mapping;
INSERT INTO catalog.variant_barcodes(tenant_id,barcode_id,variant_id,barcode_code,created_at) SELECT tenant_id,barcode_id,variant_id,barcode_code,created_at FROM stage_barcode;
SQL
  printf '%s;\n' "$3"
 } | psql_db "$dst"
}
if apply_a "$tmp/b-mapping.csv" "$tmp/b-barcode.csv" COMMIT > "$tmp/reject" 2>&1; then echo 'FAIL wrong scope admitted'; exit 1; fi
grep -q 'fixture scope mismatch' "$tmp/reject"
snapshot "$dst" > "$tmp/rejected"
cmp "$tmp/complement" "$tmp/rejected"
apply_a "$tmp/a-mapping.csv" "$tmp/a-barcode.csv" ROLLBACK
snapshot "$dst" > "$tmp/rolledback"
cmp "$tmp/complement" "$tmp/rolledback"
apply_a "$tmp/a-mapping.csv" "$tmp/a-barcode.csv" COMMIT
psql_db "$dst" < "$tmp/post.sql"
export_mapping "$dst" "$a" > "$tmp/a-mapping-restored"
export_barcode "$dst" "$a" > "$tmp/a-barcode-restored"
export_mapping "$dst" "$b" > "$tmp/b-mapping-restored"
export_barcode "$dst" "$b" > "$tmp/b-barcode-restored"
cmp "$tmp/a-mapping.csv" "$tmp/a-mapping-restored"
cmp "$tmp/a-barcode.csv" "$tmp/a-barcode-restored"
cmp "$tmp/b-mapping.csv" "$tmp/b-mapping-restored"
cmp "$tmp/b-barcode.csv" "$tmp/b-barcode-restored"
snapshot "$dst" > "$tmp/target-rows"
cmp "$tmp/source-rows" "$tmp/target-rows"
security_snapshot "$dst" > "$tmp/target-security"
cmp "$tmp/source-security" "$tmp/target-security"
echo 'PASS AC-10 scoped catalog reconstruction: corruption/wrong tenant denied, rollback exact, A restored, newer B preserved, all domain rows and selected ACL/RLS/constraints identical'
# Verify restored runtime behavior with real fixture principals, not owner queries.
psql_db "$dst" <<'SQL'
SET SESSION AUTHORIZATION upc_master_write_b;
DO $verify$ DECLARE v uuid:='d1330000-0000-4000-8000-000000000002'; p uuid; c uuid; w uuid; BEGIN
 SELECT product_id INTO STRICT p FROM catalog.variants WHERE variant_id=v;
 SELECT attribute_id INTO STRICT c FROM catalog.attribute_definitions WHERE attribute_key='color';
 SELECT attribute_id INTO STRICT w FROM catalog.attribute_definitions WHERE attribute_key='weight';
 IF NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('RESTORE-001') WHERE variant_id=v)
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('RESTORE-INACTIVE'))
 OR NOT EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('RESTORE-INACTIVE') WHERE NOT variant_active)
 OR EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('RESTORE-B-NEW')) THEN RAISE EXCEPTION 'FAIL restored A alias boundary'; END IF;
 IF catalog.configure_product_identity(p,ARRAY[c,w])<>p THEN RAISE EXCEPTION 'FAIL restored identity replay'; END IF;
 BEGIN PERFORM catalog.create_identity_variant(p,'restored-duplicate','Synthetic duplicate',jsonb_build_object(c::text,'Black',w::text,'1.000')); RAISE EXCEPTION 'FAIL restored duplicate accepted'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN UPDATE catalog.variant_barcodes SET barcode_code='INVALID'; RAISE EXCEPTION 'FAIL restored direct mutation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $verify$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_master_write_a;
DO $verify$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('RESTORE-001') WHERE variant_id='d1330000-0000-4000-8000-000000000001')
 OR NOT EXISTS(SELECT 1 FROM catalog.active_variant_label_by_barcode('RESTORE-B-NEW'))
 OR EXISTS(SELECT 1 FROM catalog.variant_label_by_barcode('RESTORE-INACTIVE'))
 OR (SELECT count(*) FROM catalog.product_identity_attributes)<>1 THEN RAISE EXCEPTION 'FAIL restored independent B'; END IF;
END $verify$;
RESET SESSION AUTHORIZATION;
SQL
snapshot "$dst" > "$tmp/target-after-runtime"
snapshot "$src" > "$tmp/source-after"
cmp "$tmp/source-rows" "$tmp/target-after-runtime"
cmp "$tmp/source-rows" "$tmp/source-after"
echo 'PASS AC-10 restored active/historical barcode, identity replay and duplicate denial, independent tenants, no runtime extra facts or source mutation'
echo 'Scope: fixed two-table, checksum-only sealed synthetic reconstruction; no general graph, production restore, authenticated artifact, writer fence, PITR or RPO/RTO claim.'
