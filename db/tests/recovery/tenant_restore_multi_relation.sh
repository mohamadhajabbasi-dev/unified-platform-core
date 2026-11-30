#!/usr/bin/env bash
# Fixed synthetic three-relation recovery rehearsal. Never a real IAM restore.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
psql_ci() { timeout 90s docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C
export TZ=UTC
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
python3 db/check_migrations.py
for m in db/migrations/*.sql; do psql_ci < "$m"; done
a='a1840000-0000-0000-0000-000000000001'
b='a1840000-0000-0000-0000-000000000002'
u='b1840000-0000-0000-0000-000000000001'
app='c1840000-0000-0000-0000-000000000001'
d='d1840000-0000-0000-0000-000000000001'
o='e1840000-0000-0000-0000-000000000001'
s='f1840000-0000-0000-0000-000000000001'
psql_ci <<SQL
DO \$\$ DECLARE actual text[]; expected text[]; BEGIN
 SELECT array_agg(conrelid::regclass::text||'->'||confrelid::regclass::text||':'||confdeltype::text ORDER BY conrelid::regclass::text||'->'||confrelid::regclass::text||':'||confdeltype::text)
 INTO actual FROM pg_constraint WHERE contype='f' AND (conrelid IN ('iam.member_device_registrations'::regclass,'iam.oauth_clients'::regclass,'iam.user_auth_sessions'::regclass)
 OR confrelid IN ('iam.member_device_registrations'::regclass,'iam.oauth_clients'::regclass,'iam.user_auth_sessions'::regclass));
 SELECT array_agg(v ORDER BY v) INTO expected FROM unnest(ARRAY['iam.member_device_registrations->iam.memberships:c','iam.oauth_clients->platform.applications:a','iam.user_auth_sessions->iam.member_device_registrations:a','iam.user_auth_sessions->iam.memberships:c','iam.user_auth_sessions->iam.oauth_clients:a']) v;
 IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Unexpected recovery dependency graph: %',actual; END IF;
END \$\$;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES ('$a','multi-restore-a','Synthetic A'),('$b','multi-restore-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('$u','test','multi-restore-member');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('$a','$u'),('$b','$u');
INSERT INTO platform.applications(tenant_id,application_id,app_platform,package_key,display_name) VALUES
 ('$a','$app','android','test.restore.a','Synthetic A'),('$b','$app','android','test.restore.b','Synthetic B');
INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id) VALUES('$a','$u','$d'),('$b','$u','$d');
INSERT INTO iam.oauth_clients(tenant_id,client_registration_id,application_id) VALUES('$a','$o','$app'),('$b','$o','$app');
INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id,device_registration_id,oauth_client_registration_id,revocation_recorded_at)
 VALUES('$a','$u','$s','$d','$o','2026-01-01T00:00:00Z'),('$b','$u','$s','$d','$o','2026-01-01T00:00:00Z');
SQL
echo 'PASS exact five-edge foreign-key dependency graph; pre-existing membership/application anchors'
snapshot_other() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND schemaname NOT LIKE 'pg_%'
 AND (schemaname,tablename) NOT IN (('iam','member_device_registrations'),('iam','oauth_clients'),('iam','user_auth_sessions')) ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid),p.proowner,p.proacl
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND p.prokind='f' ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.relacl,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind='r' ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SELECT n.nspname,c.relname,t.tgname,pg_get_triggerdef(t.oid),t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE NOT t.tgisinternal ORDER BY n.nspname,c.relname,t.tgname;
SELECT conrelid::regclass,conname,pg_get_constraintdef(oid) FROM pg_constraint WHERE connamespace NOT IN ('pg_catalog'::regnamespace,'information_schema'::regnamespace) ORDER BY conrelid::regclass::text,conname;
SQL
}
snapshot_other > "$tmp/before"
# PostgreSQL materializes a NULL table ACL on the first GRANT. Pin the
# original NULL and derive its exact built-in default from the original owner.
[[ "$(psql_ci -c "SELECT relacl IS NULL AND relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid='iam.memberships'::regclass")" == t ]]
psql_ci -c "SELECT 'iam','memberships',acldefault('r',relowner),relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid='iam.memberships'::regclass" > "$tmp/membership-default-acl"
# Build the one allowed raw representation delta BEFORE fixture grants.
python3 - "$tmp" <<'PY'
import pathlib, sys
p=pathlib.Path(sys.argv[1])
before=(p/'before').read_bytes()
old=b'iam|memberships||t|t\n'
new=(p/'membership-default-acl').read_bytes()
assert before.count(old)==1
assert new.startswith(b'iam|memberships|{') and new.endswith(b'}|t|t\n') and new.count(b'\n')==1
(p/'expected-after').write_bytes(before.replace(old,new,1))
PY
export_bundle() {
 local scope="$1"
 psql_ci <<SQL
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL TIME ZONE 'UTC';
SELECT jsonb_build_object('format','upc-multi-restore-fixture-v1','tenant_id','$scope',
 'devices',(SELECT coalesce(jsonb_agg(jsonb_build_object('tenant_id',tenant_id,'user_id',user_id,'registration_id',registration_id,'recorded_at',recorded_at) ORDER BY user_id,registration_id),'[]') FROM iam.member_device_registrations WHERE tenant_id='$scope'),
 'clients',(SELECT coalesce(jsonb_agg(jsonb_build_object('tenant_id',tenant_id,'client_registration_id',client_registration_id,'application_id',application_id,'recorded_at',recorded_at) ORDER BY client_registration_id),'[]') FROM iam.oauth_clients WHERE tenant_id='$scope'),
 'sessions',(SELECT coalesce(jsonb_agg(jsonb_build_object('tenant_id',tenant_id,'user_id',user_id,'session_id',session_id,'recorded_at',recorded_at,'revocation_recorded_at',revocation_recorded_at,'device_registration_id',device_registration_id,'oauth_client_registration_id',oauth_client_registration_id) ORDER BY session_id),'[]') FROM iam.user_auth_sessions WHERE tenant_id='$scope'));
COMMIT;
SQL
}
export_bundle "$a" > "$tmp/original.json"
export_bundle "$b" > "$tmp/b-original.json"
(cd "$tmp"; sha256sum original.json > original.sha256)
cp "$tmp/original.json" "$tmp/tampered.json"
printf 'tamper\n' >> "$tmp/tampered.json"
if (cd "$tmp"; printf '%s  tampered.json\n' "$(cut -d' ' -f1 original.sha256)" | sha256sum -c -); then echo 'FAIL checksum'; exit 1; fi
# Intentionally validly encoded but invalid scope, manifest and references.
python3 - "$tmp" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1])
for kind in ('wrong','missing','fk'):
    x=json.loads((p/'original.json').read_text())
    if kind=='wrong': x['devices'][0]['tenant_id']='a1840000-0000-0000-0000-000000000002'
    elif kind=='missing': del x['clients']
    else: x['sessions'][0]['device_registration_id']='d1840000-0000-0000-0000-000000000099'
    (p/(kind+'.json')).write_text(json.dumps(x)+'\n')
PY
echo 'PASS consistent snapshot of explicit relation payloads; tampered bytes rejected'
psql_ci <<SQL
CREATE ROLE upc_multi_fixture_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_multi_fixture_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA iam,platform TO upc_multi_fixture_a,upc_multi_fixture_b;
-- The pre-existing PUBLIC membership RLS policy calls this function even
-- for unmapped fixture principals; grant EXECUTE only for this test.
GRANT EXECUTE ON FUNCTION iam.current_tenant_id() TO upc_multi_fixture_a,upc_multi_fixture_b;
DO \$\$ DECLARE rel regclass; BEGIN
 FOREACH rel IN ARRAY ARRAY['iam.member_device_registrations'::regclass,'iam.oauth_clients'::regclass,'iam.user_auth_sessions'::regclass,'iam.memberships'::regclass,'platform.applications'::regclass] LOOP
 EXECUTE format('GRANT SELECT,INSERT,UPDATE,DELETE ON %s TO upc_multi_fixture_a,upc_multi_fixture_b',rel);
 EXECUTE format('CREATE POLICY multi_fixture_a ON %s TO upc_multi_fixture_a USING (tenant_id=%L) WITH CHECK (tenant_id=%L)',rel,'$a','$a');
 EXECUTE format('CREATE POLICY multi_fixture_b ON %s TO upc_multi_fixture_b USING (tenant_id=%L) WITH CHECK (tenant_id=%L)',rel,'$b','$b');
 END LOOP;
END \$\$;
CREATE FUNCTION iam.multi_fixture_guard() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS \$\$
DECLARE scope_id uuid;
BEGIN
 IF TG_OP='UPDATE' AND OLD.tenant_id IS DISTINCT FROM NEW.tenant_id THEN RAISE EXCEPTION 'fixture tenant immutable' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN scope_id:=OLD.tenant_id; ELSE scope_id:=NEW.tenant_id; END IF;
 IF NOT pg_try_advisory_xact_lock_shared(hashtextextended(jsonb_build_array('upc-multi-restore-fixture',scope_id)::text,0)) THEN RAISE EXCEPTION 'fixture restore active' USING ERRCODE='55P03'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END \$\$;
REVOKE ALL ON FUNCTION iam.multi_fixture_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iam.multi_fixture_guard() TO upc_multi_fixture_a,upc_multi_fixture_b;
DO \$\$ DECLARE rel regclass; BEGIN
 FOREACH rel IN ARRAY ARRAY['iam.member_device_registrations'::regclass,'iam.oauth_clients'::regclass,'iam.user_auth_sessions'::regclass,'iam.memberships'::regclass,'platform.applications'::regclass] LOOP
 EXECUTE format('CREATE TRIGGER multi_fixture_guard BEFORE INSERT OR UPDATE OR DELETE ON %s FOR EACH ROW EXECUTE FUNCTION iam.multi_fixture_guard()',rel);
 EXECUTE format('ALTER TABLE %s ENABLE ALWAYS TRIGGER multi_fixture_guard',rel);
 END LOOP;
END \$\$;
SET SESSION AUTHORIZATION upc_multi_fixture_a;
DO \$\$ BEGIN
 IF iam.current_tenant_id() IS NOT NULL THEN RAISE EXCEPTION 'FAIL fixture mapped to runtime tenant'; END IF;
 IF (SELECT count(*) FROM iam.user_auth_sessions)<>1 OR (SELECT count(*) FROM iam.member_device_registrations)<>1 OR (SELECT count(*) FROM iam.oauth_clients)<>1
 OR (SELECT count(*) FROM iam.memberships)<>1 OR (SELECT count(*) FROM platform.applications)<>1 THEN RAISE EXCEPTION 'FAIL fixture visibility'; END IF;
END \$\$;
RESET SESSION AUTHORIZATION;
SQL
# Diverge committed target data, including an extra dependent row. Markers in
# original and restored session are non-null, and are only synthetic metadata.
psql_ci <<SQL
BEGIN;
UPDATE iam.member_device_registrations SET recorded_at='2026-02-01Z' WHERE tenant_id='$a';
UPDATE iam.oauth_clients SET recorded_at='2026-02-02Z' WHERE tenant_id='$a';
UPDATE iam.user_auth_sessions SET recorded_at='2026-02-03Z' WHERE tenant_id='$a';
INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id,device_registration_id,oauth_client_registration_id,revocation_recorded_at)
 VALUES('$a','$u','f1840000-0000-0000-0000-000000000099','$d','$o','2026-01-01Z');
COMMIT;
SQL
export_bundle "$a" > "$tmp/diverged.json"
if cmp -s "$tmp/original.json" "$tmp/diverged.json"; then echo 'FAIL divergence'; exit 1; fi
restore_sql() {
 local payload="$1" mode="$2"
 printf "SET application_name='upc_multi_restore';\nBEGIN;\nSET LOCAL statement_timeout='55s';\nSET LOCAL TIME ZONE 'UTC';\n"
 printf "SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('upc-multi-restore-fixture','%s'::uuid)::text,0));\n" "$a"
 cat <<'SQL'
CREATE TEMP TABLE restore_payload (payload jsonb NOT NULL) ON COMMIT DROP;
\copy restore_payload(payload) FROM STDIN WITH (FORMAT csv)
SQL
 python3 - "$payload" <<'PY'
import csv,sys
csv.writer(sys.stdout,lineterminator='\n').writerow([open(sys.argv[1]).read().strip()])
PY
 printf '\\.\n'
 cat <<SQL
CREATE TEMP TABLE restore_devices (LIKE iam.member_device_registrations INCLUDING ALL) ON COMMIT DROP;
CREATE TEMP TABLE restore_clients (LIKE iam.oauth_clients INCLUDING ALL) ON COMMIT DROP;
CREATE TEMP TABLE restore_sessions (LIKE iam.user_auth_sessions INCLUDING ALL) ON COMMIT DROP;
DO \$\$ DECLARE j jsonb; BEGIN
 SELECT payload INTO STRICT j FROM restore_payload;
 IF j->>'format' IS DISTINCT FROM 'upc-multi-restore-fixture-v1' OR j->>'tenant_id' IS DISTINCT FROM '$a'
 OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(j) k) IS DISTINCT FROM ARRAY['clients','devices','format','sessions','tenant_id']
 OR jsonb_typeof(j->'devices') IS DISTINCT FROM 'array' OR jsonb_typeof(j->'clients') IS DISTINCT FROM 'array' OR jsonb_typeof(j->'sessions') IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'fixture manifest invalid' USING ERRCODE='22023'; END IF;
 INSERT INTO restore_devices(tenant_id,user_id,registration_id,recorded_at)
 SELECT tenant_id,user_id,registration_id,recorded_at FROM jsonb_to_recordset(j->'devices') AS x(tenant_id uuid,user_id uuid,registration_id uuid,recorded_at timestamptz);
 INSERT INTO restore_clients(tenant_id,client_registration_id,application_id,recorded_at)
 SELECT tenant_id,client_registration_id,application_id,recorded_at FROM jsonb_to_recordset(j->'clients') AS x(tenant_id uuid,client_registration_id uuid,application_id uuid,recorded_at timestamptz);
 INSERT INTO restore_sessions(tenant_id,user_id,session_id,recorded_at,revocation_recorded_at,device_registration_id,oauth_client_registration_id)
 SELECT tenant_id,user_id,session_id,recorded_at,revocation_recorded_at,device_registration_id,oauth_client_registration_id FROM jsonb_to_recordset(j->'sessions') AS x(tenant_id uuid,user_id uuid,session_id uuid,recorded_at timestamptz,revocation_recorded_at timestamptz,device_registration_id uuid,oauth_client_registration_id uuid);
 IF (SELECT count(*) FROM restore_devices)<>1 OR (SELECT count(*) FROM restore_clients)<>1 OR (SELECT count(*) FROM restore_sessions)<>1
 OR EXISTS(SELECT 1 FROM restore_devices WHERE tenant_id<>'$a')
 OR EXISTS(SELECT 1 FROM restore_clients WHERE tenant_id<>'$a')
 OR EXISTS(SELECT 1 FROM restore_sessions WHERE tenant_id<>'$a' OR revocation_recorded_at IS NULL)
 OR EXISTS(SELECT 1 FROM restore_devices x WHERE NOT EXISTS(SELECT 1 FROM iam.memberships m WHERE (m.tenant_id,m.user_id)=(x.tenant_id,x.user_id)))
 OR EXISTS(SELECT 1 FROM restore_clients x WHERE NOT EXISTS(SELECT 1 FROM platform.applications p WHERE (p.tenant_id,p.application_id)=(x.tenant_id,x.application_id)))
 OR EXISTS(SELECT 1 FROM restore_sessions x WHERE NOT EXISTS(SELECT 1 FROM iam.memberships m WHERE (m.tenant_id,m.user_id)=(x.tenant_id,x.user_id))
 OR NOT EXISTS(SELECT 1 FROM restore_devices d WHERE (d.tenant_id,d.user_id,d.registration_id)=(x.tenant_id,x.user_id,x.device_registration_id))
 OR NOT EXISTS(SELECT 1 FROM restore_clients c WHERE (c.tenant_id,c.client_registration_id)=(x.tenant_id,x.oauth_client_registration_id)))
 THEN RAISE EXCEPTION 'fixture scope or reference invalid' USING ERRCODE='22023'; END IF;
END \$\$;
\echo VALIDATED_FIXTURE_BEFORE_MUTATION
SQL
 if [[ "$mode" == concurrent ]]; then printf 'SELECT pg_sleep(15);\n'; fi
 printf "DELETE FROM iam.user_auth_sessions WHERE tenant_id='%s';\n" "$a"
 if [[ "$mode" == fail ]]; then
 cat <<'SQL'
DO $fixture_injection$ BEGIN
 IF EXISTS(SELECT 1 FROM iam.user_auth_sessions WHERE tenant_id='a1840000-0000-0000-0000-000000000001') THEN RAISE EXCEPTION 'FAIL child delete'; END IF;
 RAISE EXCEPTION 'injected_after_child_delete' USING ERRCODE='P0001';
END $fixture_injection$;
SQL
 fi
 cat <<SQL
DELETE FROM iam.member_device_registrations WHERE tenant_id='$a';
DELETE FROM iam.oauth_clients WHERE tenant_id='$a';
INSERT INTO iam.member_device_registrations(tenant_id,user_id,registration_id,recorded_at) SELECT tenant_id,user_id,registration_id,recorded_at FROM restore_devices;
INSERT INTO iam.oauth_clients(tenant_id,client_registration_id,application_id,recorded_at) SELECT tenant_id,client_registration_id,application_id,recorded_at FROM restore_clients;
INSERT INTO iam.user_auth_sessions(tenant_id,user_id,session_id,recorded_at,revocation_recorded_at,device_registration_id,oauth_client_registration_id) SELECT tenant_id,user_id,session_id,recorded_at,revocation_recorded_at,device_registration_id,oauth_client_registration_id FROM restore_sessions;
COMMIT;
SQL
}
for bad in wrong missing fk; do
 if restore_sql "$tmp/$bad.json" invalid | psql_ci -v VERBOSITY=verbose > "$tmp/$bad.log" 2>&1; then echo 'FAIL invalid restore accepted'; exit 1; fi
 grep -q '22023:' "$tmp/$bad.log"
 if grep -q VALIDATED_FIXTURE_BEFORE_MUTATION "$tmp/$bad.log"; then echo 'FAIL invalid artifact reached mutation'; exit 1; fi
 export_bundle "$a" > "$tmp/current.json"
 cmp "$tmp/diverged.json" "$tmp/current.json"
done
echo 'PASS wrong tenant, missing relation and invalid staged FK rejected before mutation'
(cd "$tmp"; sha256sum -c original.sha256)
if restore_sql "$tmp/original.json" fail | psql_ci -v VERBOSITY=verbose > "$tmp/fail.log" 2>&1; then echo 'FAIL injection did not fail'; exit 1; fi
grep -q VALIDATED_FIXTURE_BEFORE_MUTATION "$tmp/fail.log" || { cat "$tmp/fail.log"; exit 1; }
grep -q 'P0001:.*injected_after_child_delete' "$tmp/fail.log" || { cat "$tmp/fail.log"; exit 1; }
export_bundle "$a" > "$tmp/current.json"
cmp "$tmp/diverged.json" "$tmp/current.json"
export_bundle "$b" > "$tmp/b-current.json"
cmp "$tmp/b-original.json" "$tmp/b-current.json"
echo 'PASS injected post-delete failure rolls back the complete dependency graph'
restore_sql "$tmp/original.json" concurrent | psql_ci > "$tmp/success.log" 2>&1 &
holder=$!
ready=0
for i in {1..100}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_multi_restore' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
 sleep 0.1
done
[[ "$ready" == 1 ]]
# Each ordinary writer uses direct DML without requesting a lock.
psql_ci <<SQL
SET SESSION AUTHORIZATION upc_multi_fixture_a;
SET statement_timeout='5s';
DO \$\$ BEGIN
 BEGIN UPDATE iam.member_device_registrations SET recorded_at=clock_timestamp(); RAISE EXCEPTION 'FAIL device write'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN UPDATE iam.oauth_clients SET recorded_at=clock_timestamp(); RAISE EXCEPTION 'FAIL OAuth write'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN UPDATE iam.user_auth_sessions SET recorded_at=clock_timestamp(); RAISE EXCEPTION 'FAIL session write'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN DELETE FROM iam.memberships WHERE user_id='$u'; RAISE EXCEPTION 'FAIL membership cascade'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN DELETE FROM platform.applications WHERE application_id='$app'; RAISE EXCEPTION 'FAIL parent delete'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN UPDATE platform.applications SET display_name='Blocked'; RAISE EXCEPTION 'FAIL parent update'; EXCEPTION WHEN lock_not_available THEN NULL; END;
 BEGIN EXECUTE 'TRUNCATE iam.user_auth_sessions'; RAISE EXCEPTION 'FAIL truncate'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$\$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION upc_multi_fixture_b;
BEGIN;
UPDATE iam.member_device_registrations SET recorded_at='2026-03-01Z';
UPDATE iam.oauth_clients SET recorded_at='2026-03-02Z';
UPDATE iam.user_auth_sessions SET recorded_at='2026-03-03Z';
COMMIT;
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_multi_restore' AND wait_event='PgSleep'")" == 1 ]]
export_bundle "$a" > "$tmp/visible.json"
cmp "$tmp/diverged.json" "$tmp/visible.json"
export_bundle "$b" > "$tmp/b-new.json"
if cmp -s "$tmp/b-original.json" "$tmp/b-new.json"; then echo 'FAIL other tenant did not change'; exit 1; fi
wait "$holder" || { cat "$tmp/success.log"; exit 1; }
export_bundle "$a" > "$tmp/result.json"
cmp "$tmp/original.json" "$tmp/result.json"
export_bundle "$b" > "$tmp/b-result.json"
cmp "$tmp/b-new.json" "$tmp/b-result.json"
echo 'PASS atomic three-relation restore; parent cascade and direct writes fenced, independent tenant commits and persists'
# Reverse: a parent writer takes the same shared fence; exclusive restore cannot
# begin until parent rolls back. No lasting change to anchors.
psql_ci > "$tmp/parent.log" 2>&1 <<SQL &
SET application_name='upc_multi_parent';
BEGIN;
SET LOCAL statement_timeout='40s';
SET SESSION AUTHORIZATION upc_multi_fixture_a;
UPDATE platform.applications SET display_name='Temporary fixture parent';
SELECT pg_sleep(12);
ROLLBACK;
SQL
parent=$!
ready=0
for i in {1..100}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='upc_multi_parent' AND wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
 sleep 0.1
done
[[ "$ready" == 1 ]]
psql_ci > "$tmp/wait.log" 2>&1 <<SQL &
SET application_name='upc_multi_wait';
BEGIN;
SET LOCAL statement_timeout='35s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('upc-multi-restore-fixture','$a'::uuid)::text,0));
COMMIT;
SQL
waiter=$!
blocked=0
for i in {1..100}; do
 if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w WHERE w.application_name='upc_multi_wait' AND EXISTS(SELECT 1 FROM pg_stat_activity p WHERE p.application_name='upc_multi_parent' AND p.pid=ANY(pg_blocking_pids(w.pid)))")" == 1 ]]; then blocked=1; break; fi
 sleep 0.1
done
[[ "$blocked" == 1 ]]
wait "$parent" || { cat "$tmp/parent.log"; exit 1; }
wait "$waiter" || { cat "$tmp/wait.log"; exit 1; }
echo 'PASS parent-first writer actually blocks exclusive restore; rollback preserves anchor'
psql_ci <<'SQL'
DO $$ DECLARE rel regclass; BEGIN
 FOREACH rel IN ARRAY ARRAY['iam.member_device_registrations'::regclass,'iam.oauth_clients'::regclass,'iam.user_auth_sessions'::regclass,'iam.memberships'::regclass,'platform.applications'::regclass] LOOP
 EXECUTE format('DROP TRIGGER multi_fixture_guard ON %s',rel);
 EXECUTE format('DROP POLICY multi_fixture_a ON %s',rel);
 EXECUTE format('DROP POLICY multi_fixture_b ON %s',rel);
 EXECUTE format('REVOKE SELECT,INSERT,UPDATE,DELETE ON %s FROM upc_multi_fixture_a,upc_multi_fixture_b',rel);
 END LOOP;
END $$;
DROP FUNCTION iam.multi_fixture_guard();
REVOKE EXECUTE ON FUNCTION iam.current_tenant_id() FROM upc_multi_fixture_a,upc_multi_fixture_b;
REVOKE USAGE ON SCHEMA iam,platform FROM upc_multi_fixture_a,upc_multi_fixture_b;
DROP ROLE upc_multi_fixture_a,upc_multi_fixture_b;
SQL
snapshot_other > "$tmp/after"
# No direct catalog updates: verify that the materialized ACL is EXACTLY
# the built-in default, not any extra privilege, and RLS still enforced.
[[ "$(psql_ci -c "SELECT relacl IS NOT NULL AND relacl=acldefault('r',relowner) AND relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid='iam.memberships'::regclass")" == t ]]
[[ "$(psql_ci -c "SELECT count(*) FROM pg_roles WHERE rolname IN ('upc_multi_fixture_a','upc_multi_fixture_b')")" == 0 ]]
echo 'Observed raw ACL representation delta (expected NULL to explicit default on iam.memberships only):'
diff -u "$tmp/before" "$tmp/after" || [[ "$?" == 1 ]]
# All bytes must match the precomputed expectation; no blanket ACL
# normalization, exclusions, or tolerance of other differences.
if ! cmp "$tmp/expected-after" "$tmp/after"; then
 diff -u "$tmp/expected-after" "$tmp/after" || true
 exit 1
fi
echo 'PASS cleanup preserves all outside rows, constraints, functions, triggers and effective ACL/RLS; sole raw difference is exact owner default ACL on iam.memberships; fixture roles removed'
echo 'Scope limit: synthetic dormant metadata only, privileged bypass and real security-state restore remain open'
