#!/usr/bin/env bash
# AC-10: bounded synthetic reconstruction in an empty, isolated PostgreSQL database.
# No production loader, no trigger disabling, no in-place tenant recovery.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
src=upc_greenfield_test
dst=upc_statement_restore_fixture
psql_db() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$db" -v ON_ERROR_STOP=1 "$@"; }
psql_ci() { psql_db "$src" "$@"; }
dump() { local db="$1"; shift; docker exec -i "$PG_CONTAINER" pg_dump -U postgres -d "$db" "$@"; }
tmp=$(mktemp -d)
created=0
cleanup() {
  if [[ "$created" == 1 ]]; then psql_ci -c "DROP DATABASE $dst WITH (FORCE)" >/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL AND NOT EXISTS(SELECT 1 FROM pg_database WHERE datname='$dst')")" == t ]]
python3 db/check_migrations.py
for migration in db/migrations/*.sql; do psql_ci < "$migration"; done
# Reuse the already verified 0126 fixture, without changing historical tests.
awk '/^-- 0126 TEST START$/{exit} {print}' db/tests/0126_synthetic_bank_statement_evidence.sql > "$tmp/fixture.sql"
printf '\nCOMMIT;\n' >> "$tmp/fixture.sql"
psql_ci < "$tmp/fixture.sql"
a=a1260000-0000-0000-0000-000000000001
b=a1260000-0000-0000-0000-000000000002
bank=e1260000-0000-0000-0000-000000000001
line1=f1260000-0000-0000-0000-000000000001
line2=f1260000-0000-0000-0000-000000000002
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date")
lines_cols=tenant_id,line_id,bank_account_id,booked_on,amount,evidence_digest,recorded_by,recorded_at
audit_cols=tenant_id,event_id,actor_user_id,event_type,entity_type,entity_id,occurred_at
audit_filter="entity_type='finance.bank_statement_lines' AND event_type='synthetic_bank_statement_line_registered'"
psql_ci <<SQL
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.bank_statements.read','finance.bank_statements.write');
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_statement_line('$line1','$bank','$d',30,'IRR',decode(repeat('ab',32),'hex'));
SELECT finance.register_synthetic_bank_statement_line('$line2','$bank','$d',-10,'IRR',decode(repeat('cd',32),'hex'));
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_statement_line('$line1','$bank','$d',99,'IRR',decode(repeat('ef',32),'hex'));
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*)=5 FROM finance.journal_entries")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=11 FROM finance.journal_lines")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=3 FROM finance.bank_statement_lines")" == t ]]
# Fixed local CSV artifacts: no live writers during capture, no generic consistency claim.
export_lines() { psql_db "$1" -c "COPY (SELECT $lines_cols FROM finance.bank_statement_lines WHERE $2 ORDER BY tenant_id,line_id) TO STDOUT WITH (FORMAT csv)"; }
export_audit() { psql_db "$1" -c "COPY (SELECT $audit_cols FROM ops.audit_events WHERE $2 ORDER BY tenant_id,event_id) TO STDOUT WITH (FORMAT csv)"; }
export_lines "$src" "tenant_id='$a'" > "$tmp/a-lines.csv"
export_audit "$src" "tenant_id='$a' AND $audit_filter" > "$tmp/a-audit.csv"
printf 'format=upc-statement-restore-fixture-v1\ntenant_id=%s\nfinance.bank_statement_lines=2\nops.audit_events:statement=2\n' "$a" > "$tmp/manifest"
(cd "$tmp"; sha256sum manifest a-lines.csv a-audit.csv > artifact.sha256; sha256sum -c artifact.sha256)
cp "$tmp/a-lines.csv" "$tmp/tampered.csv"
printf 'corrupt\n' >> "$tmp/tampered.csv"
if (cd "$tmp"; printf '%s  tampered.csv\n' "$(sha256sum a-lines.csv | cut -d' ' -f1)" | sha256sum -c -); then echo 'FAIL checksum accepted corruption'; exit 1; fi
echo 'PASS fixed tenant artifact and SHA-256 corruption detection (not authenticity)'
# Independent tenant advances after the A artifact was taken.
export_lines "$src" "tenant_id='$b'" > "$tmp/b-before.csv"
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_statement_line('$line2','$bank','$d',101,'IRR',decode(repeat('12',32),'hex'));
RESET SESSION AUTHORIZATION;
SQL
export_lines "$src" "tenant_id='$b'" > "$tmp/b-after.csv"
[[ "$(wc -l < "$tmp/b-before.csv")" == 1 && "$(wc -l < "$tmp/b-after.csv")" == 2 ]]
export_lines "$src" "tenant_id<>'$a'" > "$tmp/other-lines.csv"
export_audit "$src" "NOT (tenant_id='$a' AND $audit_filter)" > "$tmp/other-audit.csv"
# Typed staging validation; do not write to canonical source relations.
copy_input() { printf 'COPY %s(%s) FROM STDIN WITH (FORMAT csv);\n' "$1" "$2"; cat "$3"; printf '\\.\n'; }
validate_payload() {
  {
    printf 'BEGIN;\nCREATE TEMP TABLE stage_lines (LIKE finance.bank_statement_lines INCLUDING ALL) ON COMMIT DROP;\nCREATE TEMP TABLE stage_audit (LIKE ops.audit_events INCLUDING ALL) ON COMMIT DROP;\n'
    copy_input stage_lines "$lines_cols" "$1"
    copy_input stage_audit "$audit_cols" "$2"
    cat <<SQL
DO \$validate\$
BEGIN
 IF (SELECT count(*) FROM stage_lines)<>2 OR (SELECT count(*) FROM stage_audit)<>2
 OR EXISTS(SELECT 1 FROM stage_lines WHERE tenant_id<>'$a')
 OR EXISTS(SELECT 1 FROM stage_audit WHERE tenant_id<>'$a' OR NOT ($audit_filter))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE NOT EXISTS(SELECT 1 FROM finance.bank_accounts b WHERE (s.tenant_id,s.bank_account_id)=(b.tenant_id,b.bank_account_id)))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE NOT EXISTS(SELECT 1 FROM core.users u WHERE u.user_id=s.recorded_by))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE (SELECT count(*) FROM stage_audit e WHERE (e.tenant_id,e.entity_id,e.actor_user_id)=(s.tenant_id,s.line_id,s.recorded_by))<>1)
 OR EXISTS(SELECT 1 FROM stage_audit e WHERE NOT EXISTS(SELECT 1 FROM stage_lines s WHERE (e.tenant_id,e.entity_id,e.actor_user_id)=(s.tenant_id,s.line_id,s.recorded_by)))
 THEN RAISE EXCEPTION 'fixture artifact scope/dependency invalid' USING ERRCODE='22023'; END IF;
END \$validate\$;
ROLLBACK;
SQL
  } | psql_ci -v VERBOSITY=verbose
}
head -n 1 "$tmp/a-lines.csv" > "$tmp/missing-lines.csv"
head -n 1 "$tmp/a-audit.csv" > "$tmp/missing-audit.csv"
reject() {
  if validate_payload "$1" "$2" > "$tmp/rejected.log" 2>&1; then echo 'FAIL invalid payload accepted'; exit 1; fi
  grep -q '22023: fixture artifact scope/dependency invalid' "$tmp/rejected.log" || { cat "$tmp/rejected.log"; exit 1; }
}
reject "$tmp/b-after.csv" "$tmp/a-audit.csv"
reject "$tmp/missing-lines.csv" "$tmp/a-audit.csv"
reject "$tmp/a-lines.csv" "$tmp/missing-audit.csv"
(cd "$tmp"; sha256sum -c artifact.sha256)
validate_payload "$tmp/a-lines.csv" "$tmp/a-audit.csv"
echo 'PASS wrong tenant and incomplete evidence/audit rejected before canonical restoration'
snapshot_rows() {
  psql_db "$1" <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
schema_snapshot() { dump "$1" --schema-only | sed '/^\\restrict /d;/^\\unrestrict /d'; }
snapshot_rows "$src" > "$tmp/source-rows"
schema_snapshot "$src" > "$tmp/source-schema"
# PostgreSQL native pre/data/post reconstruction into a fresh sealed scratch DB.
# Source remains untouched. Restore input never enters the shared source DB.
# The scratch DB is inaccessible to ordinary new connections during construction.
# Post-data installs the original FKs, triggers, policies and grants; none are disabled.
dump "$src" --section=pre-data > "$tmp/pre.sql"
dump "$src" --section=data --exclude-table-data=finance.bank_statement_lines --exclude-table-data=ops.audit_events > "$tmp/data.sql"
dump "$src" --section=post-data > "$tmp/post.sql"
psql_ci -c "CREATE DATABASE $dst TEMPLATE template0"
created=1
psql_ci -c "REVOKE CONNECT ON DATABASE $dst FROM PUBLIC"
psql_db "$dst" < "$tmp/pre.sql"
psql_db "$dst" < "$tmp/data.sql"
{
  printf 'BEGIN;\n'
  copy_input finance.bank_statement_lines "$lines_cols" "$tmp/other-lines.csv"
  copy_input ops.audit_events "$audit_cols" "$tmp/other-audit.csv"
  printf 'COMMIT;\n'
} | psql_db "$dst"
[[ "$(psql_db "$dst" -c "SELECT count(*)=0 FROM finance.bank_statement_lines WHERE tenant_id='$a'")" == t ]]
[[ "$(psql_db "$dst" -c "SELECT count(*)=2 FROM finance.bank_statement_lines WHERE tenant_id='$b'")" == t ]]
export_lines "$dst" "tenant_id='$b'" > "$tmp/b-target-before.csv"
cmp "$tmp/b-after.csv" "$tmp/b-target-before.csv"
restore_a() {
  {
    printf 'BEGIN;\n'
    copy_input finance.bank_statement_lines "$lines_cols" "$tmp/a-lines.csv"
    copy_input ops.audit_events "$audit_cols" "$tmp/a-audit.csv"
    printf '%s;\n' "$1"
  } | psql_db "$dst"
}
restore_a ROLLBACK
[[ "$(psql_db "$dst" -c "SELECT (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id='$a')=0 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$a' AND $audit_filter)=0")" == t ]]
export_lines "$dst" "tenant_id='$b'" > "$tmp/b-target-rollback.csv"
cmp "$tmp/b-after.csv" "$tmp/b-target-rollback.csv"
echo 'PASS scoped restore rollback in isolated reconstruction; B keeps its newer records'
(cd "$tmp"; sha256sum -c artifact.sha256)
restore_a COMMIT
psql_db "$dst" < "$tmp/post.sql"
export_lines "$dst" "tenant_id='$a'" > "$tmp/a-restored.csv"
export_audit "$dst" "tenant_id='$a' AND $audit_filter" > "$tmp/a-audit-restored.csv"
export_lines "$dst" "tenant_id='$b'" > "$tmp/b-restored.csv"
cmp "$tmp/a-lines.csv" "$tmp/a-restored.csv"
cmp "$tmp/a-audit.csv" "$tmp/a-audit-restored.csv"
cmp "$tmp/b-after.csv" "$tmp/b-restored.csv"
snapshot_rows "$dst" > "$tmp/target-rows"
cmp "$tmp/source-rows" "$tmp/target-rows"
schema_snapshot "$dst" > "$tmp/target-schema"
# PostgreSQL 16 dump/reparse flattens nested AND for these nine exact historical CHECK
# expressions. Preserve raw dumps/diff; require every exact source line once and
# permit only the observed parenthesis-only rewrite, not arbitrary normalization.
if ! cmp "$tmp/source-schema" "$tmp/target-schema"; then
  diff -u "$tmp/source-schema" "$tmp/target-schema" || true
fi
python3 - "$tmp/source-schema" "$tmp/target-schema" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines(keepends=True)
target = Path(sys.argv[2]).read_text(encoding="utf-8").splitlines(keepends=True)
pairs = [
  [
    "    CONSTRAINT attribute_definitions_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 120)) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text)))",
    "    CONSTRAINT attribute_definitions_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 120) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text)))"
  ],
  [
    "    CONSTRAINT variant_attribute_values_value_text_check CHECK ((((length(value_text) >= 1) AND (length(value_text) <= 512)) AND (value_text ~ '[^[:space:]]'::text) AND (value_text !~ '[[:cntrl:]]'::text)))",
    "    CONSTRAINT variant_attribute_values_value_text_check CHECK (((length(value_text) >= 1) AND (length(value_text) <= 512) AND (value_text ~ '[^[:space:]]'::text) AND (value_text !~ '[[:cntrl:]]'::text)))"
  ],
  [
    "    CONSTRAINT business_locations_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT business_locations_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT sites_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT sites_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT tenant_stakeholders_roles_check CHECK ((((cardinality(roles) >= 1) AND (cardinality(roles) <= 6)) AND (array_position(roles, NULL::text) IS NULL) AND (roles <@ ARRAY['partner'::text, 'shareholder'::text, 'beneficial_owner'::text, 'representative'::text, 'signatory'::text, 'manager'::text]))),",
    "    CONSTRAINT tenant_stakeholders_roles_check CHECK (((cardinality(roles) >= 1) AND (cardinality(roles) <= 6) AND (array_position(roles, NULL::text) IS NULL) AND (roles <@ ARRAY['partner'::text, 'shareholder'::text, 'beneficial_owner'::text, 'representative'::text, 'signatory'::text, 'manager'::text]))),"
  ],
  [
    "    CONSTRAINT customer_tags_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 120)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT customer_tags_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 120) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT service_queues_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 120)) AND (display_name ~ '[^[:space:]]'::text))),",
    "    CONSTRAINT service_queues_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 120) AND (display_name ~ '[^[:space:]]'::text))),"
  ],
  [
    "    CONSTRAINT shipping_methods_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),",
    "    CONSTRAINT shipping_methods_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),"
  ],
  [
    "    CONSTRAINT shipping_zones_display_name_check CHECK ((((length(display_name) >= 1) AND (length(display_name) <= 200)) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),",
    "    CONSTRAINT shipping_zones_display_name_check CHECK (((length(display_name) >= 1) AND (length(display_name) <= 200) AND (display_name ~ '[^[:space:]]'::text) AND (display_name !~ '[[:cntrl:]]'::text))),"
  ]
]
for before, after in pairs:
    before += "\n"
    after += "\n"
    if source.count(before) != 1 or target.count(after) != 1:
        raise SystemExit("FAIL exact historical CHECK expression occurrence: " + before)
    # Associativity only: the inner AND pair becomes part of the outer AND.
    source[source.index(before)] = after
if source != target:
    raise SystemExit("FAIL schema delta outside nine observed exact CHECK rewrites")
print("PASS exact schema comparison after nine specifically evidenced associative AND regroupings; no other delta")
PY
echo 'PASS isolated native reconstruction: original identity/actor/timestamp/digest and audit, other tenant, financial facts and schema preserved'
# Exercise the restored real runtime path: exact replay remains a no-op, conflicting
# replay and cross-tenant reads remain denied, no new grants or audit side effects.
psql_db "$dst" <<SQL
DO \$guard\$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='finance.bank_statement_lines'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='finance.bank_statement_lines'::regclass AND tgname='bank_statement_line_audit' AND tgenabled='O')
 OR has_table_privilege('upc_runtime','finance.bank_statement_lines','INSERT,UPDATE,DELETE,TRUNCATE')
 THEN RAISE EXCEPTION 'FAIL reconstructed protections'; END IF;
END \$guard\$;
SET SESSION AUTHORIZATION upc_account_a126;
DO \$guard\$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>2 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id<>'$a')
 OR finance.register_synthetic_bank_statement_line('$line1','$bank','$d',30,'IRR',decode(repeat('ab',32),'hex')) IS DISTINCT FROM '$line1'::uuid
 THEN RAISE EXCEPTION 'FAIL recovered A scope or replay'; END IF;
 BEGIN
  PERFORM finance.register_synthetic_bank_statement_line('$line1','$bank','$d',31,'IRR',decode(repeat('ab',32),'hex'));
  RAISE EXCEPTION 'FAIL recovered conflicting replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
DO \$guard\$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>2 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id<>'$b')
 OR finance.register_synthetic_bank_statement_line('$line2','$bank','$d',101,'IRR',decode(repeat('12',32),'hex')) IS DISTINCT FROM '$line2'::uuid
 THEN RAISE EXCEPTION 'FAIL recovered B scope or replay'; END IF;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SQL
snapshot_rows "$dst" > "$tmp/target-after-replay"
snapshot_rows "$src" > "$tmp/source-after"
cmp "$tmp/source-rows" "$tmp/target-after-replay"
cmp "$tmp/source-rows" "$tmp/source-after"
echo 'PASS exact replay, conflict rejection, independent tenant RLS, no duplicate audit/posting or source mutation'
echo 'Scope: fresh sealed synthetic reconstruction only; not in-place tenant restore, concurrent writer barrier, artifact authentication, encryption, PITR, RPO/RTO, or full AC-10.'
