#!/usr/bin/env bash
# AC-10: historical artifact capture and append-only reconstruction in a sealed synthetic database.
# No production loader, no trigger disabling, no in-place tenant recovery.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
src=upc_greenfield_test
dst=upc_historical_bank_fixture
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
export_lines() { psql_db "$1" -c "COPY (SELECT $lines_cols FROM finance.bank_statement_lines WHERE $2 ORDER BY tenant_id,line_id) TO STDOUT WITH (FORMAT csv)"; }
export_audit() { psql_db "$1" -c "COPY (SELECT $audit_cols FROM ops.audit_events WHERE $2 ORDER BY tenant_id,event_id) TO STDOUT WITH (FORMAT csv)"; }
snapshot_rows() {
  psql_db "$1" <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SQL
}
schema_snapshot() { dump "$1" --schema-only | sed '/^\\restrict /d;/^\\unrestrict /d'; }

line3=f1260000-0000-0000-0000-000000000003
old_scope="tenant_id='$a' AND line_id IN ('$line1','$line2')"
old_audit_scope="tenant_id='$a' AND $audit_filter AND entity_id IN ('$line1','$line2')"
schema_snapshot "$src" > "$tmp/schema-original"
export_lines "$src" "$old_scope" > "$tmp/expected-lines"
export_audit "$src" "$old_audit_scope" > "$tmp/expected-audit"
psql_ci <<'SQL'
CREATE FUNCTION finance.fixture_bank_evidence_guard() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE scope_id uuid;
BEGIN
 IF TG_OP='DELETE' THEN scope_id:=OLD.tenant_id;
 ELSE scope_id:=NEW.tenant_id; END IF;
 IF TG_OP='UPDATE' AND NEW.tenant_id IS DISTINCT FROM OLD.tenant_id THEN
  RAISE EXCEPTION 'fixture bank tenant immutable' USING ERRCODE='23514';
 END IF;
 IF NOT pg_try_advisory_xact_lock_shared(hashtextextended(jsonb_build_array('upc-fixture-required-guard',scope_id)::text,0)) THEN
  RAISE EXCEPTION 'fixture bank evidence barrier active' USING ERRCODE='55P03';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION finance.fixture_bank_evidence_guard() FROM PUBLIC;
CREATE TRIGGER fixture_bank_evidence_guard BEFORE INSERT OR UPDATE OR DELETE ON finance.bank_accounts
 FOR EACH ROW EXECUTE FUNCTION finance.fixture_bank_evidence_guard();
CREATE TRIGGER fixture_bank_evidence_guard BEFORE INSERT OR UPDATE OR DELETE ON finance.bank_statement_lines
 FOR EACH ROW EXECUTE FUNCTION finance.fixture_bank_evidence_guard();
ALTER TABLE finance.bank_accounts ENABLE ALWAYS TRIGGER fixture_bank_evidence_guard;
ALTER TABLE finance.bank_statement_lines ENABLE ALWAYS TRIGGER fixture_bank_evidence_guard;
SQL
lock_sql() { printf "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('upc-fixture-required-guard','%s'::uuid)::text,0));\n" "$1"; }
wait_sleep() {
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='$1' AND wait_event='PgSleep'")" == 1 ]] && return 0
  sleep 0.1
 done
 return 1
}

# Two separate COPY statements in the same READ COMMITTED transaction,
# protected by the established same-tenant exclusive capture fence.
# Other tenant commits between these statements; its rows must not leak.
{
 printf "SET application_name='upc_bank_history_capture';\nBEGIN;\nSET LOCAL statement_timeout='45s';\n"
 lock_sql "$a"
 printf '\\echo BEGIN_LINES\n'
 printf "COPY (SELECT %s FROM finance.bank_statement_lines WHERE %s ORDER BY tenant_id,line_id) TO STDOUT WITH (FORMAT csv);\n" "$lines_cols" "$old_scope"
 printf '\\echo END_LINES\nSELECT pg_sleep(18);\n\\echo BEGIN_AUDIT\n'
 printf "COPY (SELECT %s FROM ops.audit_events WHERE %s ORDER BY tenant_id,event_id) TO STDOUT WITH (FORMAT csv);\n" "$audit_cols" "$old_audit_scope"
 printf '\\echo END_AUDIT\nCOMMIT;\n'
} | psql_ci > "$tmp/capture.raw" 2> "$tmp/capture.err" &
holder=$!
wait_sleep upc_bank_history_capture
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_a126;
SET statement_timeout='5s';
DO \$guard\$ BEGIN
 BEGIN
  PERFORM finance.register_synthetic_bank_statement_line('$line3','$bank','$d',50,'IRR',decode(repeat('50',32),'hex'));
  RAISE EXCEPTION 'FAIL capture ordinary writer bypass';
 EXCEPTION WHEN lock_not_available THEN
  IF SQLERRM<>'fixture bank evidence barrier active' THEN RAISE; END IF;
 END;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_statement_line('$line2','$bank','$d',101,'IRR',decode(repeat('12',32),'hex'));
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_bank_history_capture' AND wait_event='PgSleep'")" == 1 ]]
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id='$b' AND line_id='$line2')=1 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$b' AND $audit_filter AND entity_id='$line2')=1 AND NOT EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id='$a' AND line_id='$line3')")" == t ]]
wait "$holder" || { cat "$tmp/capture.err"; exit 1; }
for marker in BEGIN_LINES END_LINES BEGIN_AUDIT END_AUDIT; do [[ "$(grep -cx "$marker" "$tmp/capture.raw")" == 1 ]]; done
awk '/^BEGIN_LINES$/{inside=1;next}/^END_LINES$/{inside=0}inside' "$tmp/capture.raw" > "$tmp/a-lines.csv"
awk '/^BEGIN_AUDIT$/{inside=1;next}/^END_AUDIT$/{inside=0}inside' "$tmp/capture.raw" > "$tmp/a-audit.csv"
cmp "$tmp/expected-lines" "$tmp/a-lines.csv"
cmp "$tmp/expected-audit" "$tmp/a-audit.csv"
[[ "$(wc -l < "$tmp/a-lines.csv")" == 2 && "$(wc -l < "$tmp/a-audit.csv")" == 2 ]]
printf 'format=upc-historical-bank-fixture-v1\ntenant_id=%s\nfinance.bank_statement_lines=2\nops.audit_events:statement=2\n' "$a" > "$tmp/manifest"
(cd "$tmp"; sha256sum manifest a-lines.csv a-audit.csv > artifact.sha256; sha256sum -c artifact.sha256)
echo 'PASS actual fenced two-part artifact: A rejected and B committed between COPY statements, exact original evidence and audit captured'
# Later A evidence is admitted through the original runtime path, and must
# remain intact in reconstruction. Historical evidence is not a deletion plan.
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_statement_line('$line3','$bank','$d',50,'IRR',decode(repeat('50',32),'hex'));
RESET SESSION AUTHORIZATION;
DROP TRIGGER fixture_bank_evidence_guard ON finance.bank_statement_lines;
DROP TRIGGER fixture_bank_evidence_guard ON finance.bank_accounts;
DROP FUNCTION finance.fixture_bank_evidence_guard();
SQL
schema_snapshot "$src" > "$tmp/schema-clean"
cmp "$tmp/schema-original" "$tmp/schema-clean"
export_lines "$src" "NOT ($old_scope)" > "$tmp/current-lines.csv"
export_audit "$src" "NOT ($old_audit_scope)" > "$tmp/current-audit.csv"
[[ "$(wc -l < "$tmp/current-lines.csv")" == 3 ]]
export_lines "$src" "tenant_id='$a' AND line_id='$line3'" > "$tmp/a-newer.csv"
export_audit "$src" "tenant_id='$a' AND $audit_filter AND entity_id='$line3'" > "$tmp/a-newer-audit.csv"
export_lines "$src" "tenant_id='$b'" > "$tmp/b-current.csv"
export_audit "$src" "tenant_id='$b'" > "$tmp/b-current-audit.csv"
snapshot_rows "$src" > "$tmp/source-rows"
# Native reconstruction only, reuse pre/data/post separation from verified
# statement rehearsal. Load current complement first into a sealed empty DB.
dump "$src" --section=pre-data > "$tmp/pre.sql"
dump "$src" --section=data --exclude-table-data=finance.bank_statement_lines --exclude-table-data=ops.audit_events > "$tmp/data.sql"
dump "$src" --section=post-data > "$tmp/post.sql"
psql_ci -c "CREATE DATABASE $dst TEMPLATE template0"
created=1
psql_ci -c "REVOKE CONNECT ON DATABASE $dst FROM PUBLIC"
psql_db "$dst" < "$tmp/pre.sql"
psql_db "$dst" < "$tmp/data.sql"
copy_input() { printf 'COPY %s(%s) FROM STDIN WITH (FORMAT csv);\n' "$1" "$2"; cat "$3"; printf '\\.\n'; }
{
 printf 'BEGIN;\n'
 copy_input finance.bank_statement_lines "$lines_cols" "$tmp/current-lines.csv"
 copy_input ops.audit_events "$audit_cols" "$tmp/current-audit.csv"
 printf 'COMMIT;\n'
} | psql_db "$dst"
snapshot_rows "$dst" > "$tmp/current-before"
# Validate in typed staging BEFORE any canonical inserts, including immutable
# identity overlap against the current complement. No upsert or overwrite.
apply_artifact() {
 {
  printf 'BEGIN;\nCREATE TEMP TABLE stage_lines (LIKE finance.bank_statement_lines INCLUDING ALL) ON COMMIT DROP;\nCREATE TEMP TABLE stage_audit (LIKE ops.audit_events INCLUDING ALL) ON COMMIT DROP;\n'
  copy_input stage_lines "$lines_cols" "$1"
  copy_input stage_audit "$audit_cols" "$2"
  cat <<SQL
DO \$validate\$ BEGIN
 IF (SELECT count(*) FROM stage_lines)<>2 OR (SELECT count(*) FROM stage_audit)<>2
 OR (SELECT count(DISTINCT (tenant_id,line_id)) FROM stage_lines)<>2
 OR (SELECT count(DISTINCT (tenant_id,event_id)) FROM stage_audit)<>2
 OR EXISTS(SELECT 1 FROM stage_lines WHERE tenant_id<>'$a')
 OR EXISTS(SELECT 1 FROM stage_audit WHERE tenant_id<>'$a' OR NOT ($audit_filter))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE NOT EXISTS(SELECT 1 FROM finance.bank_accounts b WHERE (s.tenant_id,s.bank_account_id)=(b.tenant_id,b.bank_account_id)))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE NOT EXISTS(SELECT 1 FROM core.users u WHERE u.user_id=s.recorded_by))
 OR EXISTS(SELECT 1 FROM stage_lines s WHERE (SELECT count(*) FROM stage_audit e WHERE (e.tenant_id,e.entity_id,e.actor_user_id)=(s.tenant_id,s.line_id,s.recorded_by))<>1)
 OR EXISTS(SELECT 1 FROM stage_audit e WHERE NOT EXISTS(SELECT 1 FROM stage_lines s WHERE (e.tenant_id,e.entity_id,e.actor_user_id)=(s.tenant_id,s.line_id,s.recorded_by)))
 THEN RAISE EXCEPTION 'historical fixture scope/dependency invalid' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM stage_lines s JOIN finance.bank_statement_lines c USING(tenant_id,line_id))
 OR EXISTS(SELECT 1 FROM stage_audit s JOIN ops.audit_events c USING(tenant_id,event_id))
 OR EXISTS(SELECT 1 FROM stage_audit s JOIN ops.audit_events c ON (s.tenant_id,s.entity_type,s.event_type,s.entity_id)=(c.tenant_id,c.entity_type,c.event_type,c.entity_id))
 THEN RAISE EXCEPTION 'historical fixture immutable overlap' USING ERRCODE='23505'; END IF;
 IF EXISTS(SELECT 1 FROM stage_lines WHERE line_id NOT IN ('$line1','$line2'))
 THEN RAISE EXCEPTION 'historical fixture unexpected identity' USING ERRCODE='22023'; END IF;
END \$validate\$;
INSERT INTO finance.bank_statement_lines($lines_cols) SELECT $lines_cols FROM stage_lines;
INSERT INTO ops.audit_events($audit_cols) SELECT $audit_cols FROM stage_audit;
$3;
SQL
 } | psql_db "$dst" -v VERBOSITY=verbose
}
# A well-formed but conflicting historical identity has matching audit actor
# and entity; collision must be rejected even if a checksum is recomputed.
python3 - "$tmp" "$line1" "$line3" <<'PY'
import csv, sys
from pathlib import Path
p, old, newer = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
for source, target, idx in [('a-lines.csv','conflict-lines.csv',1),('a-audit.csv','conflict-audit.csv',5)]:
    with (p/source).open(newline='') as f:
        rows=list(csv.reader(f))
    assert sum(row[idx]==old for row in rows)==1
    for row in rows:
        if row[idx]==old:
            row[idx]=newer
    with (p/target).open('w',newline='') as f:
        csv.writer(f,lineterminator='\n').writerows(rows)
PY
(cd "$tmp"; sha256sum conflict-lines.csv conflict-audit.csv > conflict.sha256; sha256sum -c conflict.sha256)
if apply_artifact "$tmp/conflict-lines.csv" "$tmp/conflict-audit.csv" COMMIT > "$tmp/conflict.log" 2>&1; then echo 'FAIL newer immutable overlap accepted'; exit 1; fi
grep -q '23505: historical fixture immutable overlap' "$tmp/conflict.log" || { cat "$tmp/conflict.log"; exit 1; }
if apply_artifact "$tmp/b-current.csv" "$tmp/a-audit.csv" COMMIT > "$tmp/wrong.log" 2>&1; then echo 'FAIL wrong tenant accepted'; exit 1; fi
grep -q '22023: historical fixture scope/dependency invalid' "$tmp/wrong.log" || { cat "$tmp/wrong.log"; exit 1; }
snapshot_rows "$dst" > "$tmp/current-rejected"
cmp "$tmp/current-before" "$tmp/current-rejected"
echo 'PASS semantically conflicting rechecksummed artifact and wrong tenant denied before insert; current complement unchanged'
(cd "$tmp"; sha256sum -c artifact.sha256)
apply_artifact "$tmp/a-lines.csv" "$tmp/a-audit.csv" ROLLBACK
snapshot_rows "$dst" > "$tmp/current-rollback"
cmp "$tmp/current-before" "$tmp/current-rollback"
apply_artifact "$tmp/a-lines.csv" "$tmp/a-audit.csv" COMMIT
psql_db "$dst" < "$tmp/post.sql"
snapshot_rows "$dst" > "$tmp/reconstructed"
cmp "$tmp/source-rows" "$tmp/reconstructed"
export_lines "$dst" "$old_scope" > "$tmp/old-restored"
export_audit "$dst" "$old_audit_scope" > "$tmp/old-audit-restored"
cmp "$tmp/a-lines.csv" "$tmp/old-restored"
cmp "$tmp/a-audit.csv" "$tmp/old-audit-restored"
export_lines "$dst" "tenant_id='$a' AND line_id='$line3'" > "$tmp/a-newer-restored"
export_audit "$dst" "tenant_id='$a' AND $audit_filter AND entity_id='$line3'" > "$tmp/a-newer-audit-restored"
export_lines "$dst" "tenant_id='$b'" > "$tmp/b-restored"
export_audit "$dst" "tenant_id='$b'" > "$tmp/b-audit-restored"
cmp "$tmp/a-newer.csv" "$tmp/a-newer-restored"
cmp "$tmp/a-newer-audit.csv" "$tmp/a-newer-audit-restored"
cmp "$tmp/b-current.csv" "$tmp/b-restored"
cmp "$tmp/b-current-audit.csv" "$tmp/b-audit-restored"
echo 'PASS historical artifact rollback and committed sealed reconstruction: exact original and newer A/B evidence, audit and all domain rows'
psql_db "$dst" <<SQL
DO \$guard\$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='finance.bank_statement_lines'::regclass AND relrowsecurity AND relforcerowsecurity)
 OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='finance.bank_statement_lines'::regclass AND tgname='bank_statement_line_audit' AND tgenabled='O')
 OR has_table_privilege('upc_runtime','finance.bank_statement_lines','INSERT,UPDATE,DELETE,TRUNCATE')
 THEN RAISE EXCEPTION 'FAIL restored protections'; END IF;
END \$guard\$;
SET SESSION AUTHORIZATION upc_account_a126;
DO \$guard\$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>3 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id<>'$a')
 OR finance.register_synthetic_bank_statement_line('$line3','$bank','$d',50,'IRR',decode(repeat('50',32),'hex')) IS DISTINCT FROM '$line3'::uuid
 THEN RAISE EXCEPTION 'FAIL newer evidence replay'; END IF;
 BEGIN
  PERFORM finance.register_synthetic_bank_statement_line('$line3','$bank','$d',51,'IRR',decode(repeat('50',32),'hex'));
  RAISE EXCEPTION 'FAIL immutable conflict replay';
 EXCEPTION WHEN unique_violation THEN NULL; END;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
DO \$guard\$ BEGIN
 IF (SELECT count(*) FROM finance.bank_statement_lines)<>2 OR EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id<>'$b')
 OR finance.register_synthetic_bank_statement_line('$line2','$bank','$d',101,'IRR',decode(repeat('12',32),'hex')) IS DISTINCT FROM '$line2'::uuid
 THEN RAISE EXCEPTION 'FAIL independent B replay'; END IF;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SQL
snapshot_rows "$dst" > "$tmp/target-after-replay"
snapshot_rows "$src" > "$tmp/source-after"
cmp "$tmp/source-rows" "$tmp/target-after-replay"
cmp "$tmp/source-rows" "$tmp/source-after"
echo 'PASS restored RLS and no direct writes, exact newer replay/conflict denial and zero extra audit, source unchanged by reconstruction'
echo 'Scope: fixed synthetic fenced historical evidence subset and append-only sealed reconstruction; not in-place restore, trusted manifest, encryption, privileged guard, full graph, RPO/RTO, or complete AC-10.'
