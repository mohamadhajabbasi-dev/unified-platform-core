#!/usr/bin/env bash
# Disposable CI-only data export/restore rehearsal; deliberately fixed fixture scope.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 60s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
n=0
for migration in db/migrations/*.sql; do
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 110 ]]
# Seed exactly two synthetic tenants and existing request/snapshot/restore identities.
psql_ci <<'SQL'
BEGIN;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1110000-0000-0000-0000-000000000001','restore-drill-a','Synthetic A'),
 ('a1110000-0000-0000-0000-000000000002','restore-drill-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1110000-0000-0000-0000-000000000001','test','restore-drill-a'),
 ('b1110000-0000-0000-0000-000000000002','test','restore-drill-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1110000-0000-0000-0000-000000000001','b1110000-0000-0000-0000-000000000001'),
 ('a1110000-0000-0000-0000-000000000002','b1110000-0000-0000-0000-000000000002');
INSERT INTO ops.tenant_backup_jobs(tenant_id,job_id,request_key,requested_by) VALUES
 ('a1110000-0000-0000-0000-000000000001','d1110000-0000-0000-0000-000000000001','d1110000-0000-0000-0000-000000000011','b1110000-0000-0000-0000-000000000001'),
 ('a1110000-0000-0000-0000-000000000002','d1110000-0000-0000-0000-000000000002','d1110000-0000-0000-0000-000000000012','b1110000-0000-0000-0000-000000000002');
INSERT INTO ops.backup_snapshots(tenant_id,snapshot_id,job_id) VALUES
 ('a1110000-0000-0000-0000-000000000001','e1110000-0000-0000-0000-000000000001','d1110000-0000-0000-0000-000000000001'),
 ('a1110000-0000-0000-0000-000000000002','e1110000-0000-0000-0000-000000000002','d1110000-0000-0000-0000-000000000002');
INSERT INTO ops.restore_requests(tenant_id,restore_request_id,request_key,snapshot_id) VALUES
 ('a1110000-0000-0000-0000-000000000001','f1110000-0000-0000-0000-000000000001','f1110000-0000-0000-0000-000000000011','e1110000-0000-0000-0000-000000000001');
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network,source_country) VALUES
 ('a1110000-0000-0000-0000-000000000001','c1110000-0000-0000-0000-000000000001','192.0.2.0/24',NULL),
 ('a1110000-0000-0000-0000-000000000001','c1110000-0000-0000-0000-000000000002',NULL,'AA'),
 ('a1110000-0000-0000-0000-000000000002','c1110000-0000-0000-0000-000000000001','198.51.100.0/24',NULL),
 ('a1110000-0000-0000-0000-000000000002','c1110000-0000-0000-0000-000000000002',NULL,'BB');
COMMIT;
SQL
a='a1110000-0000-0000-0000-000000000001'
b='a1110000-0000-0000-0000-000000000002'
export_scope() {
 psql_ci -c "COPY (SELECT tenant_id,policy_id,source_network,source_country,recorded_at FROM iam.security_policies WHERE tenant_id='$1' ORDER BY policy_id) TO STDOUT WITH (FORMAT csv)"
}
export_scope "$a" > "$tmp/a.csv"
export_scope "$b" > "$tmp/b.csv"
[[ "$(wc -l < "$tmp/a.csv")" == 2 ]]
[[ "$(wc -l < "$tmp/b.csv")" == 2 ]]
# Hash validates accidental corruption of this exact temporary fixture, not authenticity.
(cd "$tmp"; sha256sum a.csv > a.sha256; sha256sum -c a.sha256)
cp "$tmp/a.csv" "$tmp/tampered.csv"
printf 'tampered\n' >> "$tmp/tampered.csv"
expected_hash=$(cut -d ' ' -f1 "$tmp/a.sha256")
if printf '%s  %s\n' "$expected_hash" "$tmp/tampered.csv" | sha256sum -c - > /dev/null 2>&1; then
 echo 'FAIL tampered artifact accepted'; exit 1
fi
echo 'PASS scoped data-only export: two target rows, checksum verified, tampered bytes rejected'
# Simulate committed post-snapshot divergence for both tenants.
psql_ci <<'SQL'
BEGIN;
DELETE FROM iam.security_policies WHERE tenant_id='a1110000-0000-0000-0000-000000000001' AND policy_id='c1110000-0000-0000-0000-000000000001';
UPDATE iam.security_policies SET source_country='CC' WHERE tenant_id='a1110000-0000-0000-0000-000000000001' AND policy_id='c1110000-0000-0000-0000-000000000002';
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network) VALUES('a1110000-0000-0000-0000-000000000001','c1110000-0000-0000-0000-000000000003','203.0.113.0/24');
UPDATE iam.security_policies SET source_country='DD' WHERE tenant_id='a1110000-0000-0000-0000-000000000002' AND policy_id='c1110000-0000-0000-0000-000000000002';
COMMIT;
SQL
export_scope "$a" > "$tmp/a-diverged.csv"
export_scope "$b" > "$tmp/b-diverged.csv"
if cmp -s "$tmp/a.csv" "$tmp/a-diverged.csv" || cmp -s "$tmp/b.csv" "$tmp/b-diverged.csv"; then
 echo 'FAIL fixture did not diverge'; exit 1
fi
snapshot_except_target() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t%s;',schemaname||'.'||tablename,schemaname,tablename,
 CASE WHEN (schemaname,tablename)=('iam','security_policies') THEN ' WHERE tenant_id<>''a1110000-0000-0000-0000-000000000001''' ELSE '' END)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%' ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SQL
}
snapshot_except_target > "$tmp/other-before"
# This loader is local to this fixture only. It cannot accept an arbitrary target,
# arbitrary table, network endpoint or production backup. The stage is temporary.
restore_fixture() {
 local file="$1" outcome="$2"
 [[ "$file" == "$tmp/a.csv" || "$file" == "$tmp/b.csv" ]] || return 2
 [[ "$outcome" == COMMIT || "$outcome" == ROLLBACK ]] || return 2
 {
 cat <<'SQL'
\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE restore_stage (LIKE iam.security_policies INCLUDING ALL) ON COMMIT DROP;
\copy restore_stage(tenant_id,policy_id,source_network,source_country,recorded_at) FROM STDIN WITH (FORMAT csv)
SQL
 cat "$file"
 printf '\\.\n'
 cat <<'SQL'
DO $$ BEGIN
 IF (SELECT count(*) FROM restore_stage)<>2 OR EXISTS(SELECT 1 FROM restore_stage WHERE tenant_id<>'a1110000-0000-0000-0000-000000000001') THEN
  RAISE EXCEPTION 'Synthetic restore scope mismatch' USING ERRCODE='22023';
 END IF;
END $$;
DELETE FROM iam.security_policies WHERE tenant_id='a1110000-0000-0000-0000-000000000001';
INSERT INTO iam.security_policies(tenant_id,policy_id,source_network,source_country,recorded_at)
 SELECT tenant_id,policy_id,source_network,source_country,recorded_at FROM restore_stage;
SQL
 printf '%s;\n' "$outcome"
 } | psql_ci
}
if restore_fixture "$tmp/b.csv" COMMIT > "$tmp/reject" 2>&1; then echo 'FAIL other tenant artifact accepted'; exit 1; fi
grep -q 'Synthetic restore scope mismatch' "$tmp/reject"
export_scope "$a" > "$tmp/a-after-reject"
cmp "$tmp/a-diverged.csv" "$tmp/a-after-reject"
snapshot_except_target > "$tmp/other-reject"
cmp "$tmp/other-before" "$tmp/other-reject"
echo 'PASS wrong-tenant artifact rejected before target mutation; all other facts unchanged'
(cd "$tmp"; sha256sum -c a.sha256)
restore_fixture "$tmp/a.csv" ROLLBACK
export_scope "$a" > "$tmp/a-after-rollback"
cmp "$tmp/a-diverged.csv" "$tmp/a-after-rollback"
snapshot_except_target > "$tmp/other-rollback"
cmp "$tmp/other-before" "$tmp/other-rollback"
echo 'PASS scoped replacement rollback: committed post-snapshot state retained'
(cd "$tmp"; sha256sum -c a.sha256)
restore_fixture "$tmp/a.csv" COMMIT
export_scope "$a" > "$tmp/a-restored.csv"
export_scope "$b" > "$tmp/b-after"
cmp "$tmp/a.csv" "$tmp/a-restored.csv"
cmp "$tmp/b-diverged.csv" "$tmp/b-after"
snapshot_except_target > "$tmp/other-after"
cmp "$tmp/other-before" "$tmp/other-after"
# Existing default-deny RLS still blocks an accidental normal-role grant.
psql_ci <<'SQL'
BEGIN;
CREATE ROLE upc_restore_drill_probe LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA iam TO upc_restore_drill_probe;
GRANT SELECT,UPDATE,DELETE ON iam.security_policies TO upc_restore_drill_probe;
SET SESSION AUTHORIZATION upc_restore_drill_probe;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.security_policies) THEN RAISE EXCEPTION 'FAIL RLS read'; END IF;
 DELETE FROM iam.security_policies; IF FOUND THEN RAISE EXCEPTION 'FAIL RLS delete'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
SQL
echo 'PASS scoped data-only restore: exact target bytes recovered, other tenant post-snapshot changes and all other rows/functions/ACL/RLS preserved'
echo 'PASS disposable restore rehearsal only: one dormant relation, no full tenant recovery or production authorization'
