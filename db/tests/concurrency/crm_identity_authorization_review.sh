#!/usr/bin/env bash
# REVIEW-108: diagnostic only. No schema or business policy changes.
set -euo pipefail
export LC_ALL=C
: "$PG_CONTAINER"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 126 ]]
# Validate the actual deployed source and the expected owner/ACL, not just historical text.
for signature in 'crm.resolve_verified_customer(text,text,text,text)' 'crm.link_verified_identity(uuid,text,text,text)'; do
 psql_ci -c "SELECT pg_get_functiondef('$signature'::regprocedure)"
 [[ "$(psql_ci -c "SELECT p.prosecdef AND p.proowner='upc_crm_executor'::regrole AND p.proconfig=ARRAY['search_path=pg_catalog'] AND NOT r.rolcanlogin AND NOT r.rolsuper AND NOT r.rolbypassrls AND has_function_privilege('upc_identity_writer',p.oid,'EXECUTE') AND NOT has_function_privilege('upc_runtime',p.oid,'EXECUTE') AND NOT EXISTS(SELECT 1 FROM aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE') FROM pg_proc p JOIN pg_roles r ON r.oid=p.proowner WHERE p.oid='$signature'::regprocedure")" == t ]]
done
[[ "$(psql_ci -c "SELECT count(*)=2 AND bool_and(relrowsecurity AND relforcerowsecurity) FROM pg_class WHERE oid IN ('crm.customers'::regclass,'crm.customer_identifiers'::regclass)")" == t ]]
psql_ci <<'SQL'
CREATE ROLE upc_crm_review_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_crm_review_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime,upc_identity_writer TO upc_crm_review_a,upc_crm_review_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a1270000-0000-0000-0000-000000000001','crm-review-a','Synthetic A'),
 ('a1270000-0000-0000-0000-000000000002','crm-review-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b1270000-0000-0000-0000-000000000001','test','crm-review-a'),
 ('b1270000-0000-0000-0000-000000000002','test','crm-review-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a1270000-0000-0000-0000-000000000001','b1270000-0000-0000-0000-000000000001'),
 ('a1270000-0000-0000-0000-000000000002','b1270000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_crm_review_a','a1270000-0000-0000-0000-000000000001','b1270000-0000-0000-0000-000000000001'),
 ('upc_crm_review_b','a1270000-0000-0000-0000-000000000002','b1270000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_id,role_key) VALUES
 ('a1270000-0000-0000-0000-000000000001','c1270000-0000-0000-0000-000000000001','crm-review-writer'),
 ('a1270000-0000-0000-0000-000000000002','c1270000-0000-0000-0000-000000000002','crm-review-writer');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,permission_key FROM iam.roles CROSS JOIN iam.permissions
 WHERE role_key='crm-review-writer' AND permission_key IN ('crm.read','crm.write');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id)
 WHERE r.role_key='crm-review-writer';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic CRM review' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a1270000-0000-0000-0000-000000000001','a1270000-0000-0000-0000-000000000002') AND p.module_key='crm';
SQL
a=a1270000-0000-0000-0000-000000000001
b=a1270000-0000-0000-0000-000000000002
actor=b1270000-0000-0000-0000-000000000001
role_id=c1270000-0000-0000-0000-000000000001
runtime() {
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_crm_review_$1;
SET statement_timeout='55s';
$2
SQL
}
resolve() { printf "SELECT crm.resolve_verified_customer('channel','test','%s','Synthetic');" "$1"; }
link() { printf "SELECT crm.link_verified_identity('%s','channel','test','%s');" "$1" "$2"; }
ca=$(runtime a "$(resolve anchor)")
cb=$(runtime b "$(resolve anchor)")
[[ "$ca" =~ ^[0-9a-f-]{36}$ && "$cb" =~ ^[0-9a-f-]{36}$ && "$ca" != "$cb" ]]
[[ "$(runtime a "$(resolve anchor)")" == "$ca" ]]
[[ "$(runtime a "$(link "$ca" positive-link)")" == "$ca" ]]
[[ "$(runtime a "$(resolve positive-link)")" == "$ca" ]]
runtime a "BEGIN; $(resolve rolled-back) ROLLBACK;" >/dev/null
[[ "$(psql_ci -c "SELECT count(*)=0 FROM crm.customer_identifiers WHERE tenant_id='$a' AND normalized_value='rolled-back'")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=1 FROM crm.customers WHERE tenant_id='$a'")" == t ]]
echo 'PASS CRM positive controls: distinct tenants, exact identity reuse/link and rollback'
gate() {
 if [[ "$1" == module ]]; then
  psql_ci -c "SET statement_timeout='5s'; INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$2,'$actor','Synthetic CRM race' FROM platform.modules WHERE module_key='crm'"
 elif [[ "$2" == false ]]; then
  psql_ci -c "SET statement_timeout='5s'; DELETE FROM iam.role_grants WHERE tenant_id='$a' AND role_id='$role_id' AND permission_key='crm.write'"
 else
  psql_ci -c "SET statement_timeout='5s'; INSERT INTO iam.role_grants VALUES('$a','$role_id','crm.write')"
 fi
}
facts() {
 psql_ci <<SQL
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY customer_id),'[]'::jsonb) FROM crm.customers t WHERE tenant_id='$a';
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY identifier_id),'[]'::jsonb) FROM crm.customer_identifiers t WHERE tenant_id='$a';
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY event_id),'[]'::jsonb) FROM ops.audit_events t WHERE tenant_id='$a';
SQL
}
waiting() {
 psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_crm_$1-w' AND h.application_name='upc_crm_$1-h' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($2::bigint>>32)&4294967295)::oid AND l.objid=($2::bigint&4294967295)::oid AND l.objsubid=1"
}
completed=0
unauthorized=0
mutations=0
unexpected=0
race() {
 local kind="$1" mode="$2" g="$3" label="$1-$2-$3" key="race-$1-$2-$3" stmt other prior='' hash ready=0 blocked=0 h w result
 if [[ "$kind" == resolve ]]; then stmt=$(resolve "$key"); other=$(resolve "$key"); else stmt=$(link "$ca" "$key"); other=$(link "$cb" "$key"); fi
 if [[ "$mode" == replay ]]; then
  prior=$(runtime a "$stmt")
  [[ "$prior" =~ ^[0-9a-f-]{36}$ ]]
  [[ "$(runtime a "$stmt")" == "$prior" ]]
 fi
 hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('$a'::uuid,'channel','test','$key')::text,0)")
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_crm_$label-h';
BEGIN;
SET LOCAL statement_timeout='45s';
SELECT pg_advisory_xact_lock($hash);
SELECT pg_sleep(20);
COMMIT;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_crm_$label-h' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; echo "INVALID FIXTURE holder $label"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_crm_$label-w';
SET SESSION AUTHORIZATION upc_crm_review_a;
SET statement_timeout='55s';
$stmt
SQL
 w=$!
 for i in $(seq 1 100); do
  if [[ "$(waiting "$label" "$hash")" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; echo "INVALID FIXTURE waiter $label"; return 1; }
 gate "$g" false
 [[ "$(waiting "$label" "$hash")" == 1 ]] || { echo "INVALID FIXTURE revoke not committed during wait $label"; return 1; }
 if psql_ci >"$tmp/$label.fresh" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION upc_crm_review_a;
SET statement_timeout='4s';
$stmt
SQL
 then echo "INVALID FIXTURE fresh admission $label"; return 1; fi
 grep -Fq '42501:' "$tmp/$label.fresh" || { cat "$tmp/$label.fresh"; echo "INVALID FIXTURE fresh SQLSTATE $label"; return 1; }
 facts >"$tmp/$label.before"
 [[ "$(runtime b "$other")" =~ ^[0-9a-f-]{36}$ ]]
 [[ "$(waiting "$label" "$hash")" == 1 ]] || { echo "INVALID FIXTURE independent B $label"; return 1; }
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if wait "$w"; then
  unauthorized=$((unauthorized+1))
  echo "OBSERVED UNAUTHORIZED SUCCESS $label"
  cat "$tmp/$label.w"
 elif grep -Fq '42501:' "$tmp/$label.w"; then
  echo "OBSERVED AUTHORIZATION DENIAL $label"
 else
  unexpected=$((unexpected+1))
  echo "OBSERVED OTHER SQLSTATE $label (not proof of unauthorized mutation)"
  cat "$tmp/$label.w"
 fi
 facts >"$tmp/$label.after"
 if ! cmp -s "$tmp/$label.before" "$tmp/$label.after"; then
  mutations=$((mutations+1))
  echo "OBSERVED REJECTED-STATE MUTATION $label"
 fi
 gate "$g" true
 result=$(runtime a "$stmt")
 [[ "$result" =~ ^[0-9a-f-]{36}$ ]]
 if [[ "$kind" == link ]]; then [[ "$result" == "$ca" ]]; fi
 if [[ "$mode" == replay ]]; then [[ "$result" == "$prior" ]]; fi
 facts >"$tmp/$label.retry-before"
 [[ "$(runtime a "$stmt")" == "$result" ]]
 facts >"$tmp/$label.retry-after"
 cmp "$tmp/$label.retry-before" "$tmp/$label.retry-after"
 [[ "$(psql_ci -c "SELECT count(*)=1 FROM crm.customer_identifiers WHERE tenant_id='$a' AND normalized_value='$key' AND customer_id='$result'")" == t ]]
 completed=$((completed+1))
 echo "OBSERVED CRM identity race $label: actual exact blocker, committed revoke, fresh 42501, independent tenant, authorized retry"
}
for kind in resolve link; do
 for mode in new replay; do
  for g in permission module; do
   race "$kind" "$mode" "$g"
  done
 done
done
echo "CRM_IDENTITY_AUTH_DIAGNOSTIC completed=$completed unauthorized=$unauthorized mutations=$mutations unexpected=$unexpected"
[[ "$completed" == 8 && "$unauthorized" == 0 && "$mutations" == 0 && "$unexpected" == 0 ]]
echo 'PASS eight actual CRM identity authorization races'
