#!/usr/bin/env bash
# AC-10 scoped writer-fence rehearsal using existing real synthetic runtime paths.
# Test-only guard; no persistent migration, operational recovery, or audit rewrite.
set -euo pipefail
export LC_ALL=C
[[ "$GITHUB_ACTIONS" == true && "$PG_CONTAINER" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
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

bank2=e1260000-0000-0000-0000-000000000002
bank3=e1260000-0000-0000-0000-000000000003
line3=f1260000-0000-0000-0000-000000000003
line4=f1260000-0000-0000-0000-000000000004
line5=f1260000-0000-0000-0000-000000000005
[[ "$(psql_ci -c "SELECT count(*)=2 AND bool_and(is_active) FROM finance.bank_accounts WHERE (tenant_id,bank_account_id) IN (('$a','$bank2'),('$b','$bank3'))")" == t ]]
snapshot_schema() { docker exec -i "$PG_CONTAINER" pg_dump -U postgres -d upc_greenfield_test --schema-only | sed '/^\\restrict /d;/^\\unrestrict /d'; }
snapshot_other_rows() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND (schemaname,tablename) NOT IN (('finance','bank_accounts'),('finance','bank_statement_lines'),('ops','audit_events'))
 ORDER BY schemaname,tablename
\gexec
SQL
}
scope_sql() {
 printf "SELECT 'CAPTURE:' || jsonb_build_array((SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY bank_account_id),'[]'::jsonb) FROM finance.bank_accounts t WHERE tenant_id='%s'),(SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY line_id),'[]'::jsonb) FROM finance.bank_statement_lines t WHERE tenant_id='%s'),(SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY event_id),'[]'::jsonb) FROM ops.audit_events t WHERE tenant_id='%s' AND entity_type IN ('finance.bank_accounts','finance.bank_statement_lines')))::text;\n" "$1" "$1" "$1"
}
snapshot_scope() { scope_sql "$1" | psql_ci; }
snapshot_schema > "$tmp/schema-before"
snapshot_other_rows > "$tmp/other-before"
snapshot_scope "$a" > "$tmp/a-before"
snapshot_scope "$b" > "$tmp/b-before"
# Preserve all existing immutable statement and audit records, not just counts.
psql_ci -c "SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY tenant_id,line_id),'[]') FROM finance.bank_statement_lines t WHERE line_id IN ('$line1','$line2')" > "$tmp/old-lines"
psql_ci -c "SELECT event_id FROM ops.audit_events ORDER BY event_id" > "$tmp/old-audit-ids"
psql_ci -c "SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY event_id),'[]') FROM ops.audit_events t" > "$tmp/old-audit"
# Same established fail-fast shared xact-lock pattern as dormant IAM guard;
# mandatory for actual bank and statement row writes, no cooperative call needed.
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
blocked() {
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_bank_capture_waiter' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_bank_writer' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]
}
{
 printf "SET application_name='upc_bank_capture';\nBEGIN;\nSET LOCAL statement_timeout='45s';\n"
 lock_sql "$a"
 scope_sql "$a"
 printf 'SELECT pg_sleep(18);\n'
 scope_sql "$a"
 printf 'COMMIT;\n'
} | psql_ci > "$tmp/capture-first" 2>&1 &
holder=$!
wait_sleep upc_bank_capture
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_a126;
SET statement_timeout='5s';
DO \$guard\$ BEGIN
 BEGIN
  PERFORM finance.register_synthetic_bank_statement_line('$line3','$bank','$d',42,'IRR',decode(repeat('33',32),'hex'));
  RAISE EXCEPTION 'FAIL ordinary new statement bypass';
 EXCEPTION WHEN lock_not_available THEN
  IF SQLERRM<>'fixture bank evidence barrier active' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM finance.set_synthetic_bank_account_active('$bank2',false);
  RAISE EXCEPTION 'FAIL ordinary bank status bypass';
 EXCEPTION WHEN lock_not_available THEN
  IF SQLERRM<>'fixture bank evidence barrier active' THEN RAISE; END IF;
 END;
 -- An exact no-op replay is not a write, and must not create another audit.
 IF finance.register_synthetic_bank_statement_line('$line1','$bank','$d',30,'IRR',decode(repeat('ab',32),'hex')) IS DISTINCT FROM '$line1'::uuid
 THEN RAISE EXCEPTION 'FAIL exact replay'; END IF;
 BEGIN EXECUTE 'TRUNCATE finance.bank_statement_lines'; RAISE EXCEPTION 'FAIL truncate'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN EXECUTE 'ALTER TABLE finance.bank_accounts DISABLE TRIGGER fixture_bank_evidence_guard'; RAISE EXCEPTION 'FAIL trigger disable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN EXECUTE 'SET session_replication_role=replica'; RAISE EXCEPTION 'FAIL replication bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$guard\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_account_b126;
SELECT finance.register_synthetic_bank_statement_line('$line3','$bank','$d',43,'IRR',decode(repeat('34',32),'hex'));
SELECT finance.set_synthetic_bank_account_active('$bank3',false);
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_bank_capture' AND wait_event='PgSleep'")" == 1 ]]
snapshot_scope "$a" > "$tmp/a-during"
cmp "$tmp/a-before" "$tmp/a-during"
wait "$holder" || { cat "$tmp/capture-first"; exit 1; }
grep '^CAPTURE:' "$tmp/capture-first" > "$tmp/captured"
cat "$tmp/a-before" "$tmp/a-before" > "$tmp/expected-capture"
cmp "$tmp/expected-capture" "$tmp/captured"
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id='$b' AND line_id='$line3')=1 AND (SELECT is_active FROM finance.bank_accounts WHERE tenant_id='$b' AND bank_account_id='$bank3')=false AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$b' AND entity_type='finance.bank_statement_lines' AND entity_id='$line3')=1 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$b' AND entity_type='finance.bank_accounts' AND entity_id='$bank3' AND event_type='bank_account_deactivated')=1")" == t ]]
echo 'PASS capture-first: actual ordinary A writes denied, exact replay no-op, B evidence and parent update committed during capture, A bank/evidence/audit snapshots stable'
# Reverse: real ordinary writer holds shared fence through its statement and
# original AFTER audit plus parent status write until commit/rollback.
for outcome in COMMIT ROLLBACK; do
 if [[ "$outcome" == COMMIT ]]; then line="$line4"; active=false; else line="$line5"; active=true; fi
 snapshot_scope "$a" > "$tmp/a-pre-$outcome"
 psql_ci > "$tmp/writer-$outcome" 2>&1 <<SQL &
SET application_name='upc_bank_writer';
BEGIN;
SET LOCAL statement_timeout='45s';
SET SESSION AUTHORIZATION upc_account_a126;
SELECT finance.register_synthetic_bank_statement_line('$line','$bank','$d',44,'IRR',decode(repeat('44',32),'hex'));
SELECT finance.set_synthetic_bank_account_active('$bank2',$active);
SELECT pg_sleep(16);
$outcome;
SQL
 writer=$!
 wait_sleep upc_bank_writer
 {
  printf "SET application_name='upc_bank_capture_waiter';\nBEGIN;\nSET LOCAL statement_timeout='40s';\n"
  lock_sql "$a"
  scope_sql "$a"
  printf 'COMMIT;\n'
 } | psql_ci > "$tmp/waiter-$outcome" 2>&1 &
 waiter=$!
 seen=0
 for i in {1..100}; do
  if blocked; then seen=1; break; fi
  sleep 0.1
 done
 [[ "$seen" == 1 ]]
 snapshot_scope "$a" > "$tmp/a-inflight"
 cmp "$tmp/a-pre-$outcome" "$tmp/a-inflight"
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_b126;
SET statement_timeout='5s';
SELECT finance.register_synthetic_bank_statement_line('$line','$bank','$d',45,'IRR',decode(repeat('45',32),'hex'));
RESET SESSION AUTHORIZATION;
SQL
 blocked
 wait "$writer" || { cat "$tmp/writer-$outcome"; exit 1; }
 wait "$waiter" || { cat "$tmp/waiter-$outcome"; exit 1; }
 snapshot_scope "$a" > "$tmp/a-post-$outcome"
 grep '^CAPTURE:' "$tmp/waiter-$outcome" > "$tmp/capture-$outcome"
 cmp "$tmp/a-post-$outcome" "$tmp/capture-$outcome"
 if [[ "$outcome" == ROLLBACK ]]; then cmp "$tmp/a-pre-$outcome" "$tmp/a-post-$outcome"; fi
 if [[ "$outcome" == COMMIT ]]; then expected=1; else expected=0; fi
 [[ "$(psql_ci -c "SELECT (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id='$a' AND line_id='$line')=$expected AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$a' AND entity_type='finance.bank_statement_lines' AND entity_id='$line')=$expected AND (SELECT count(*) FROM finance.bank_statement_lines WHERE tenant_id='$b' AND line_id='$line')=1 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$b' AND entity_type='finance.bank_statement_lines' AND entity_id='$line')=1 AND (SELECT is_active FROM finance.bank_accounts WHERE tenant_id='$a' AND bank_account_id='$bank2')=false")" == t ]]
 echo "PASS writer-first $outcome: observed capture wait, uncommitted facts invisible, B commits, exact post-release bank/evidence/audit snapshot"
done
# No privileged restoration of immutable evidence or shared audit; only test DDL
# is removed. Existing triggers and permissions are left intact.
psql_ci <<SQL
DROP TRIGGER fixture_bank_evidence_guard ON finance.bank_statement_lines;
DROP TRIGGER fixture_bank_evidence_guard ON finance.bank_accounts;
DROP FUNCTION finance.fixture_bank_evidence_guard();
SQL
snapshot_schema > "$tmp/schema-after"
cmp "$tmp/schema-before" "$tmp/schema-after"
snapshot_other_rows > "$tmp/other-after"
cmp "$tmp/other-before" "$tmp/other-after"
psql_ci -c "SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY tenant_id,line_id),'[]') FROM finance.bank_statement_lines t WHERE line_id IN ('$line1','$line2')" > "$tmp/old-lines-after"
cmp "$tmp/old-lines" "$tmp/old-lines-after"
{
 printf 'CREATE TEMP TABLE original_ids(event_id uuid PRIMARY KEY);\nCOPY original_ids FROM STDIN;\n'
 cat "$tmp/old-audit-ids"
 printf '\\.\n'
 printf "SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY event_id),'[]') FROM ops.audit_events t JOIN original_ids i USING(event_id);\n"
} | psql_ci > "$tmp/old-audit-after"
cmp "$tmp/old-audit" "$tmp/old-audit-after"
[[ "$(psql_ci -c "SELECT (SELECT count(*) FROM finance.bank_statement_lines)=7 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$a' AND entity_type='finance.bank_accounts' AND entity_id='$bank2' AND event_type='bank_account_deactivated')=1 AND (SELECT count(*) FROM ops.audit_events WHERE tenant_id='$a' AND entity_type='finance.bank_accounts' AND entity_id='$bank2' AND event_type='bank_account_activated')=0")" == t ]]
echo 'PASS cleanup exact schema and other domain rows, original statement and audit facts retained, expected committed evidence only'
echo 'Scope: synthetic capture fencing of two relations and their atomic audit side effects; no production guard, privileged bypass protection, full tenant graph, historical in-place restore, or AC-10 completion.'
