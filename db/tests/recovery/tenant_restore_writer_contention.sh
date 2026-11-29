#!/usr/bin/env bash
# Fixed disposable fixture, not an operational restore/writer contract.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 75s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for migration in db/migrations/*.sql; do psql_ci < "$migration"; done
a='a1120000-0000-0000-0000-000000000001'
b='a1120000-0000-0000-0000-000000000002'
original='c1120000-0000-0000-0000-000000000001'
writer='c1120000-0000-0000-0000-000000000002'
psql_ci <<SQL
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('$a','restore-race-a','Synthetic A'),('$b','restore-race-b','Synthetic B');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES
 ('$a','$original','AA'),('$b','$original','BB');
SQL
export_original() {
 psql_ci -c "COPY (SELECT tenant_id,policy_id,source_network,source_country,recorded_at FROM iam.security_policies WHERE tenant_id='$a' AND policy_id='$original') TO STDOUT WITH (FORMAT csv)"
}
export_original > "$tmp/a.csv"
[[ "$(wc -l < "$tmp/a.csv")" == 1 ]]
(cd "$tmp"; sha256sum a.csv > a.sha256)
# No persistent tables/functions are added; the following barrier is shared only
# by the two cooperating synthetic paths. A direct writer can bypass it.
lock_sql() {
 printf "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('upc-synthetic-restore-race', '%s'::uuid)::text,0));\n" "$1"
}
snapshot_other_relations() {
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
SQL
}
snapshot_other_relations > "$tmp/before"
for outcome in COMMIT ROLLBACK; do
 psql_ci <<SQL
 BEGIN;
 DELETE FROM iam.security_policies WHERE policy_id='$writer' AND tenant_id IN ('$a','$b');
 UPDATE iam.security_policies SET source_country='CC' WHERE tenant_id='$a' AND policy_id='$original';
 COMMIT;
SQL
 export_original > "$tmp/diverged"
 if cmp -s "$tmp/a.csv" "$tmp/diverged"; then echo 'FAIL divergence'; exit 1; fi
 (cd "$tmp"; sha256sum -c a.sha256)
 {
 printf "SET application_name='upc_restore_race_first';\nBEGIN;\nSET LOCAL statement_timeout='45s';\n"
 lock_sql "$a"
 cat <<'SQL'
CREATE TEMP TABLE restore_stage (LIKE iam.security_policies INCLUDING ALL) ON COMMIT DROP;
\copy restore_stage(tenant_id,policy_id,source_network,source_country,recorded_at) FROM STDIN WITH (FORMAT csv)
SQL
 cat "$tmp/a.csv"
 printf '\\.\n'
 cat <<SQL
DO \$\$ BEGIN
 IF (SELECT count(*) FROM restore_stage)<>1 OR EXISTS(SELECT 1 FROM restore_stage WHERE tenant_id<>'$a' OR policy_id<>'$original') THEN RAISE EXCEPTION 'FAIL restore scope'; END IF;
END \$\$;
DELETE FROM iam.security_policies WHERE tenant_id='$a';
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network,source_country,recorded_at)
 SELECT tenant_id,policy_id,source_network,source_country,recorded_at FROM restore_stage;
SELECT pg_sleep(12);
$outcome;
SQL
 } | psql_ci > "$tmp/first-$outcome" 2>&1 &
 first=$!
 ready=0
 for i in {1..80}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_restore_race_first' AND wait_event='PgSleep' AND datname=current_database()")" == 1 ]]; then ready=1; break; fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]]
 export_original > "$tmp/visible"
 cmp "$tmp/diverged" "$tmp/visible"
 {
 printf "SET application_name='upc_restore_race_writer';\nBEGIN;\nSET LOCAL statement_timeout='40s';\n"
 lock_sql "$a"
 printf "INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES('%s','%s','DD');\nCOMMIT;\n" "$a" "$writer"
 } | psql_ci > "$tmp/writer-$outcome" 2>&1 &
 second=$!
 blocked=0
 for i in {1..80}; do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_restore_race_writer' AND s.wait_event_type='Lock' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_restore_race_first' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]; then blocked=1; break; fi
  sleep 0.1
 done
 [[ "$blocked" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.security_policies WHERE tenant_id='$a' AND policy_id='$writer'")" == 0 ]]
 # Different-tenant writer must finish while the target writer is still blocked.
 {
 printf "BEGIN;\nSET LOCAL statement_timeout='3s';\n"
 lock_sql "$b"
 printf "INSERT INTO iam.security_policies(tenant_id,policy_id,source_country) VALUES('%s','%s','EE');\nCOMMIT;\n" "$b" "$writer"
 } | psql_ci
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s WHERE s.application_name='upc_restore_race_writer' AND EXISTS(SELECT 1 FROM pg_stat_activity f WHERE f.application_name='upc_restore_race_first' AND f.pid=ANY(pg_blocking_pids(s.pid)))")" == 1 ]]
 [[ "$(psql_ci -c "SELECT count(*) FROM iam.security_policies WHERE tenant_id='$b' AND policy_id='$writer' AND source_country='EE'")" == 1 ]]
 wait "$first" || { cat "$tmp/first-$outcome"; exit 1; }
 wait "$second" || { cat "$tmp/writer-$outcome"; exit 1; }
 export_original > "$tmp/result"
 if [[ "$outcome" == COMMIT ]]; then cmp "$tmp/a.csv" "$tmp/result"; else cmp "$tmp/diverged" "$tmp/result"; fi
 [[ "$(psql_ci -c "SELECT count(*)=4 AND count(*) FILTER(WHERE tenant_id='$a' AND policy_id='$writer' AND source_country='DD')=1 AND count(*) FILTER(WHERE tenant_id='$b' AND policy_id='$original' AND source_country='BB')=1 AND count(*) FILTER(WHERE tenant_id='$b' AND policy_id='$writer' AND source_country='EE')=1 FROM iam.security_policies")" == t ]]
 snapshot_other_relations > "$tmp/after"
 cmp "$tmp/before" "$tmp/after"
 echo "PASS cooperative tenant restore $outcome: observed same-tenant blocker, independent tenant committed before release, post-barrier insert preserved, invisible uncommitted restore"
done
# Demonstrate the boundary, not a universal guarantee: uncooperative writes
# are not covered by the advisory lock. Use a different row, no destructive race.
psql_ci <<SQL > "$tmp/unguarded-holder" 2>&1 &
SET application_name='upc_restore_race_boundary';
BEGIN;
$(lock_sql "$a")
SELECT pg_sleep(8);
ROLLBACK;
SQL
holder=$!
ready=0
for i in {1..50}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_restore_race_boundary' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
 sleep 0.1
done
[[ "$ready" == 1 ]]
psql_ci -c "SET statement_timeout='2s'; UPDATE iam.security_policies SET source_country='FF' WHERE tenant_id='$a' AND policy_id='$writer'"
[[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_restore_race_boundary' AND wait_event='PgSleep'")" == 1 ]]
wait "$holder"
[[ "$(psql_ci -c "SELECT count(*) FROM iam.security_policies WHERE tenant_id='$a' AND policy_id='$writer' AND source_country='FF'")" == 1 ]]
snapshot_other_relations > "$tmp/after-boundary"
cmp "$tmp/before" "$tmp/after-boundary"
echo 'PASS explicit limitation: direct privileged writer bypasses advisory barrier; no universal writer protection or production readiness'
