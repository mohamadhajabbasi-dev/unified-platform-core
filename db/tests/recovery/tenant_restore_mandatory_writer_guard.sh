#!/usr/bin/env bash
# Disposable proof of enforced row-DML fencing for one existing relation only.
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$PG_CONTAINER" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 75s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for m in db/migrations/*.sql; do psql_ci < "$m"; done
a='a1830000-0000-0000-0000-000000000001'
b='a1830000-0000-0000-0000-000000000002'
p='c1830000-0000-0000-0000-000000000001'
w='c1830000-0000-0000-0000-000000000002'
psql_ci <<SQL
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('$a','guard-fixture-a','Synthetic A'),('$b','guard-fixture-b','Synthetic B');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES
 ('$a','$p','AA'),('$b','$p','BB');
SQL
snapshot_other() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND (schemaname,tablename)<>('iam','security_policies') ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SELECT n.nspname,c.relname,t.tgname,pg_get_triggerdef(t.oid),t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE NOT t.tgisinternal ORDER BY n.nspname,c.relname,t.tgname;
SQL
}
snapshot_other > "$tmp/before"
export_a() {
 psql_ci -c "COPY (SELECT tenant_id,policy_id,source_network,source_country,recorded_at FROM iam.security_policies WHERE tenant_id='$a' ORDER BY policy_id) TO STDOUT WITH (FORMAT csv)"
}
export_a > "$tmp/original.csv"
(cd "$tmp"; sha256sum original.csv > original.sha256)
psql_ci <<'SQL'
CREATE ROLE upc_guard_fixture_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_guard_fixture_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA iam TO upc_guard_fixture_a,upc_guard_fixture_b;
GRANT SELECT,INSERT,UPDATE,DELETE ON iam.security_policies TO upc_guard_fixture_a,upc_guard_fixture_b;
CREATE POLICY guard_fixture_a ON iam.security_policies TO upc_guard_fixture_a
 USING (tenant_id='a1830000-0000-0000-0000-000000000001') WITH CHECK (tenant_id='a1830000-0000-0000-0000-000000000001');
CREATE POLICY guard_fixture_b ON iam.security_policies TO upc_guard_fixture_b
 USING (tenant_id='a1830000-0000-0000-0000-000000000002') WITH CHECK (tenant_id='a1830000-0000-0000-0000-000000000002');
CREATE FUNCTION iam.fixture_restore_guard() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE scope_id uuid;
BEGIN
 IF TG_OP='UPDATE' AND OLD.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
  RAISE EXCEPTION 'fixture tenant key immutable' USING ERRCODE='23514';
 END IF;
 IF TG_OP='DELETE' THEN scope_id:=OLD.tenant_id; ELSE scope_id:=NEW.tenant_id; END IF;
 -- Fail fast instead of waiting while holding a row lock needed by the restorer.
 IF NOT pg_try_advisory_xact_lock_shared(hashtextextended(jsonb_build_array('upc-fixture-required-guard',scope_id)::text,0)) THEN
  RAISE EXCEPTION 'fixture restore barrier active' USING ERRCODE='55P03';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END $$;
REVOKE ALL ON FUNCTION iam.fixture_restore_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iam.fixture_restore_guard() TO upc_guard_fixture_a,upc_guard_fixture_b;
CREATE TRIGGER fixture_restore_guard BEFORE INSERT OR UPDATE OR DELETE ON iam.security_policies
 FOR EACH ROW EXECUTE FUNCTION iam.fixture_restore_guard();
ALTER TABLE iam.security_policies ENABLE ALWAYS TRIGGER fixture_restore_guard;
SET SESSION AUTHORIZATION upc_guard_fixture_a;
DO $$ BEGIN
 IF (SELECT count(*) FROM iam.security_policies)<>1 THEN RAISE EXCEPTION 'FAIL scoped visibility'; END IF;
 BEGIN EXECUTE 'TRUNCATE iam.security_policies'; RAISE EXCEPTION 'FAIL truncate permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN EXECUTE 'ALTER TABLE iam.security_policies DISABLE TRIGGER fixture_restore_guard'; RAISE EXCEPTION 'FAIL trigger disable permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN EXECUTE 'SET session_replication_role=replica'; RAISE EXCEPTION 'FAIL replication bypass permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  INSERT INTO iam.security_policies(tenant_id,source_country) VALUES('a1830000-0000-0000-0000-000000000002','ZZ');
  RAISE EXCEPTION 'FAIL cross tenant insert';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE iam.security_policies SET tenant_id='a1830000-0000-0000-0000-000000000002';
  RAISE EXCEPTION 'FAIL tenant mutation';
 EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SQL
echo 'PASS fixture writer privileges: scoped RLS, immutable tenant key, no truncate, trigger disable or replication bypass'
lock_sql() {
 printf "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('upc-fixture-required-guard','%s'::uuid)::text,0));\n" "$1"
}
wait_sleep() {
 local name="$1"
 for i in {1..100}; do
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='$name' AND wait_event='PgSleep'")" == 1 ]] && return 0
  sleep 0.1
 done
 return 1
}
for outcome in COMMIT ROLLBACK; do
 psql_ci -c "UPDATE iam.security_policies SET source_country='CC' WHERE tenant_id='$a' AND policy_id='$p'; DELETE FROM iam.security_policies WHERE policy_id='$w' AND tenant_id IN ('$a','$b')"
 export_a > "$tmp/diverged.csv"
 (cd "$tmp"; sha256sum -c original.sha256)
 {
  printf "SET application_name='upc_guard_restore';\nBEGIN;\nSET LOCAL statement_timeout='50s';\n"
  lock_sql "$a"
  cat <<'SQL'
CREATE TEMP TABLE restore_stage (LIKE iam.security_policies INCLUDING ALL) ON COMMIT DROP;
\copy restore_stage(tenant_id,policy_id,source_network,source_country,recorded_at) FROM STDIN WITH (FORMAT csv)
SQL
  cat "$tmp/original.csv"
  printf '\\.\n'
  cat <<SQL
DO \$\$ BEGIN IF (SELECT count(*) FROM restore_stage)<>1 OR EXISTS(SELECT 1 FROM restore_stage WHERE tenant_id<>'$a' OR policy_id<>'$p') THEN RAISE EXCEPTION 'FAIL restore scope'; END IF; END \$\$;
SELECT pg_sleep(14);
DELETE FROM iam.security_policies WHERE tenant_id='$a';
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network,source_country,recorded_at) SELECT tenant_id,policy_id,source_network,source_country,recorded_at FROM restore_stage;
$outcome;
SQL
 } | psql_ci > "$tmp/restore-$outcome" 2>&1 &
 holder=$!
 wait_sleep upc_guard_restore
 # No explicit advisory lock in ordinary writers. The trigger itself rejects them.
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_guard_fixture_a;
SET statement_timeout='5s';
DO \$\$ BEGIN
 BEGIN INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES('$a','$w','DD'); RAISE EXCEPTION 'FAIL unguarded insert'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN UPDATE iam.security_policies SET source_country='DD' WHERE policy_id='$p'; RAISE EXCEPTION 'FAIL unguarded update'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN DELETE FROM iam.security_policies WHERE policy_id='$p'; RAISE EXCEPTION 'FAIL unguarded delete'; EXCEPTION WHEN lock_not_available THEN NULL; END;
END \$\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_guard_fixture_b;
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES('$b','$w','EE');
UPDATE iam.security_policies SET source_country='FF' WHERE policy_id='$w';
RESET SESSION AUTHORIZATION;
SQL
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_guard_restore' AND wait_event='PgSleep'")" == 1 ]]
 export_a > "$tmp/visible.csv"
 cmp "$tmp/diverged.csv" "$tmp/visible.csv"
 wait "$holder" || { cat "$tmp/restore-$outcome"; exit 1; }
 export_a > "$tmp/result.csv"
 if [[ "$outcome" == COMMIT ]]; then cmp "$tmp/original.csv" "$tmp/result.csv"; else cmp "$tmp/diverged.csv" "$tmp/result.csv"; fi
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.security_policies WHERE tenant_id='$b' AND policy_id='$w' AND source_country='FF'")" == 1 ]]
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_guard_fixture_a;
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES('$a','$w','DD');
UPDATE iam.security_policies SET source_country='GG' WHERE policy_id='$w';
DELETE FROM iam.security_policies WHERE policy_id='$w';
RESET SESSION AUTHORIZATION;
SQL
 echo "PASS restore-first $outcome: mandatory direct INSERT/UPDATE/DELETE rejection, independent tenant commits, exact target restore/rollback, ordinary DML resumes"
done
# Reverse direction: an ordinary writer's shared transaction lock blocks restore.
for outcome in COMMIT ROLLBACK; do
 psql_ci -c "DELETE FROM iam.security_policies WHERE tenant_id='$a' AND policy_id='$w'"
 psql_ci > "$tmp/writer-$outcome" 2>&1 <<SQL &
SET application_name='upc_guard_writer';
BEGIN;
SET LOCAL statement_timeout='50s';
SET SESSION AUTHORIZATION upc_guard_fixture_a;
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES('$a','$w','DD');
SELECT pg_sleep(12);
$outcome;
SQL
 writer=$!
 wait_sleep upc_guard_writer
 {
  printf "SET application_name='upc_guard_waiter';\nBEGIN;\nSET LOCAL statement_timeout='40s';\n"
  lock_sql "$a"
  printf "SELECT count(*) FROM iam.security_policies WHERE tenant_id='%s' AND policy_id='%s';\nCOMMIT;\n" "$a" "$w"
 } | psql_ci > "$tmp/waiter-$outcome" 2>&1 &
 waiter=$!
 blocked=0
 for i in {1..100}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_guard_waiter' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_guard_writer' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]; then blocked=1; break; fi
  sleep 0.1
 done
 [[ "$blocked" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.security_policies WHERE tenant_id='$a' AND policy_id='$w'")" == 0 ]]
 psql_ci -c "SET SESSION AUTHORIZATION upc_guard_fixture_b; SET statement_timeout='3s'; UPDATE iam.security_policies SET source_country='HH' WHERE policy_id='$w'"
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_guard_waiter' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_guard_writer' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]
 wait "$writer" || { cat "$tmp/writer-$outcome"; exit 1; }
 wait "$waiter" || { cat "$tmp/waiter-$outcome"; exit 1; }
 if [[ "$outcome" == COMMIT ]]; then grep -qx 1 "$tmp/waiter-$outcome"; else grep -qx 0 "$tmp/waiter-$outcome"; fi
 echo "PASS writer-first $outcome: observed exclusive restore wait, uncommitted row invisible, independent tenant write, correct released state"
done
# Explicit privileged limit: owner can disable even an ALWAYS trigger.
psql_ci <<'SQL'
BEGIN;
ALTER TABLE iam.security_policies DISABLE TRIGGER fixture_restore_guard;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='iam.security_policies'::regclass AND tgname='fixture_restore_guard' AND tgenabled='D') THEN RAISE EXCEPTION 'FAIL owner bypass boundary'; END IF; END $$;
ROLLBACK;
DROP TRIGGER fixture_restore_guard ON iam.security_policies;
DROP FUNCTION iam.fixture_restore_guard();
DROP POLICY guard_fixture_a ON iam.security_policies;
DROP POLICY guard_fixture_b ON iam.security_policies;
REVOKE SELECT,INSERT,UPDATE,DELETE ON iam.security_policies FROM upc_guard_fixture_a,upc_guard_fixture_b;
REVOKE USAGE ON SCHEMA iam FROM upc_guard_fixture_a,upc_guard_fixture_b;
DROP ROLE upc_guard_fixture_a,upc_guard_fixture_b;
SQL
snapshot_other > "$tmp/after"
cmp "$tmp/before" "$tmp/after"
echo 'PASS fixture cleanup: prior other rows, functions, triggers, ACL/RLS restored; privileged owner bypass remains explicit; no full tenant or production guarantee'
