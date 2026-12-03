#!/usr/bin/env bash
# Synthetic statement evidence: populated upgrade, actual admission races, no posting.
set -euo pipefail
export LC_ALL=C
: "${PG_CONTAINER:?Disposable CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0126_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 125 ]]
awk '/^-- 0126 TEST START$/{exit} {print}' db/tests/0126_synthetic_bank_statement_evidence.sql >"$tmp/fixture.sql"
printf '\nCOMMIT;\n' >>"$tmp/fixture.sql"
psql_ci <"$tmp/fixture.sql"
a=a1260000-0000-0000-0000-000000000001
b=a1260000-0000-0000-0000-000000000002
actor=b1260000-0000-0000-0000-000000000001
bank=e1260000-0000-0000-0000-000000000001
bank2=e1260000-0000-0000-0000-000000000002
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date")
[[ "$(psql_ci -c "SELECT count(*)=5 FROM finance.journal_entries WHERE tenant_id IN ('$a','$b')")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=11 FROM finance.journal_lines WHERE tenant_id IN ('$a','$b')")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=5 FROM finance.bank_accounts WHERE tenant_id IN ('$a','$b')")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=2 FROM finance.bank_checkbooks WHERE tenant_id IN ('$a','$b')")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=2 FROM finance.checkbook_leaf_allocations WHERE tenant_id IN ('$a','$b')")" == t ]]
snapshot_upgrade() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND (schemaname,tablename) NOT IN (('iam','permissions'),('finance','bank_statement_lines'))
 ORDER BY schemaname,tablename
\gexec
SELECT permission_key,description FROM iam.permissions WHERE permission_key NOT IN ('finance.bank_statements.read','finance.bank_statements.write') ORDER BY permission_key;
-- Normalize only the four explicitly expected owner-issued dependency ACL items.
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,
 CASE WHEN new_executor.oid IS NOT NULL AND (n.nspname,p.proname,pg_get_function_identity_arguments(p.oid)) IN
 (('iam','current_tenant_id',''),('iam','current_user_id',''),('iam','has_permission','p_permission text'),('platform','module_enabled','p_module_key text'))
 THEN array_remove(p.proacl,makeaclitem(new_executor.oid,p.proowner,'EXECUTE',false))
 ELSE p.proacl END,
 p.prosecdef,p.provolatile,p.proconfig,pg_get_functiondef(p.oid)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 LEFT JOIN pg_roles new_executor ON new_executor.rolname='upc_bank_statement_executor'
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND p.prokind='f'
 AND (n.nspname,p.proname) NOT IN (('ops','record_synthetic_bank_statement_line'),('finance','require_synthetic_statement_write'),('finance','register_synthetic_bank_statement_line'),('finance','inspect_synthetic_statement_candidates'))
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relacl,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND c.relkind IN ('r','p','v','m')
 AND (n.nspname,c.relname)<>('finance','bank_statement_lines') ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies
 WHERE (schemaname,tablename)<>('finance','bank_statement_lines') AND (schemaname,tablename,policyname)<>('finance','bank_accounts','bank_statement_bank_dependency')
 ORDER BY schemaname,tablename,policyname;
SELECT n.nspname,c.relname,k.conname,pg_get_constraintdef(k.oid) FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND (n.nspname,c.relname)<>('finance','bank_statement_lines')
 ORDER BY n.nspname,c.relname,k.conname;
SELECT schemaname,tablename,indexname,indexdef FROM pg_indexes WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND (schemaname,tablename)<>('finance','bank_statement_lines') ORDER BY schemaname,tablename,indexname;
SELECT n.nspname,c.relname,t.tgname,pg_get_triggerdef(t.oid),t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE NOT t.tgisinternal AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND (n.nspname,c.relname)<>('finance','bank_statement_lines') ORDER BY n.nspname,c.relname,t.tgname;
SELECT r.rolname,a.attname,has_column_privilege(r.rolname,'finance.bank_accounts',a.attname,'SELECT'),has_column_privilege(r.rolname,'finance.bank_accounts',a.attname,'INSERT'),has_column_privilege(r.rolname,'finance.bank_accounts',a.attname,'UPDATE')
 FROM pg_roles r CROSS JOIN pg_attribute a WHERE r.rolname IN ('upc_runtime','upc_finance_executor','upc_bank_account_executor','upc_checkbook_executor','upc_account_a126','upc_account_b126','upc_account_reader126')
 AND a.attrelid='finance.bank_accounts'::regclass AND a.attnum>0 AND NOT a.attisdropped ORDER BY r.rolname,a.attname;
SQL
}
# The new role cannot have historical grants before this migration.
[[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='upc_bank_statement_executor')")" == t ]]
snapshot_upgrade >"$tmp/before"
psql_ci < db/migrations/0126_synthetic_bank_statement_evidence.sql
# Independently verify the precise ACL delta; normalization alone is not sufficient.
psql_ci <<'SQL'
DO $$ BEGIN
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 CROSS JOIN LATERAL aclexplode(p.proacl) a
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND (n.nspname,p.proname) NOT IN (('ops','record_synthetic_bank_statement_line'),('finance','require_synthetic_statement_write'),('finance','register_synthetic_bank_statement_line'),('finance','inspect_synthetic_statement_candidates'))
 AND a.grantee='upc_bank_statement_executor'::regrole)<>4
 OR (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 CROSS JOIN LATERAL aclexplode(p.proacl) a
 WHERE (n.nspname,p.proname,pg_get_function_identity_arguments(p.oid)) IN
 (('iam','current_tenant_id',''),('iam','current_user_id',''),('iam','has_permission','p_permission text'),('platform','module_enabled','p_module_key text'))
 AND a.grantee='upc_bank_statement_executor'::regrole AND a.grantor=p.proowner
 AND a.privilege_type='EXECUTE' AND NOT a.is_grantable)<>4
 THEN RAISE EXCEPTION 'FAIL unexpected historical function dependency ACL delta'; END IF;
END $$;
SQL
echo 'PASS exactly four expected owner-issued function EXECUTE dependency grants, no grant option or other historical function grant'
snapshot_upgrade >"$tmp/after"
if ! cmp "$tmp/before" "$tmp/after"; then
 echo 'FAIL 0126 upgrade snapshot mismatch; synthetic diagnostic delta follows'
 diff -U 1 "$tmp/before" "$tmp/after" | cut -c 1-3000 | head -n 100 || true
 exit 1
fi
[[ "$(psql_ci -c "SELECT count(*)=0 FROM finance.bank_statement_lines")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=2 FROM iam.permissions WHERE permission_key IN ('finance.bank_statements.read','finance.bank_statements.write')")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=0 FROM iam.role_grants WHERE permission_key IN ('finance.bank_statements.read','finance.bank_statements.write')")" == t ]]
echo 'PASS committed 0126 upgrade: five journals, eleven lines, five banks, two books/allocations, all prior synthetic rows, existing functions, constraints, ACL/RLS preserved; only scoped bank dependency, no backfill or auto grants'
psql_ci <<'SQL'
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p.permission_key FROM iam.roles CROSS JOIN iam.permissions p
 WHERE role_key='statement-fixture-editor' AND p.permission_key IN ('finance.bank_statements.read','finance.bank_statements.write');
SQL
canonical() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('finance','inventory','sales','procurement') AND (schemaname,tablename)<>('finance','bank_statement_lines') ORDER BY schemaname,tablename
\gexec
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),'[]'::jsonb) FROM finance.trial_balance t;
SQL
}
canonical >"$tmp/canonical.before"
line_id() { printf 'f1260000-0000-0000-0000-%012d' "$1"; }
runtime() {
 local side="$1" stmt="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_account_${side}126;
SET statement_timeout='55s';
$stmt
SQL
}
register_sql() {
 printf "SELECT finance.register_synthetic_bank_statement_line('%s','%s','%s',%s,'IRR',decode(repeat('ab',32),'hex'));" "$1" "$2" "$d" "$3"
}
hash_for() {
 local lock="$1" tenant="$2" id="$3"
 psql_ci -c "SELECT hashtextextended(jsonb_build_array('$lock','$tenant'::uuid,'$id'::uuid)::text,0)"
}
verify_line() {
 local tenant="$1" id="$2" bk="$3" amount="$4" who="$actor"
 [[ "$tenant" == "$a" ]] || who=b1260000-0000-0000-0000-000000000002
 [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.bank_statement_lines WHERE tenant_id='$tenant' AND line_id='$id' AND bank_account_id='$bk' AND booked_on='$d' AND amount=$amount AND evidence_digest=decode(repeat('ab',32),'hex') AND recorded_by='$who'")" == t ]]
 [[ "$(psql_ci -c "SELECT count(*)=1 FROM ops.audit_events WHERE tenant_id='$tenant' AND entity_type='finance.bank_statement_lines' AND event_type='synthetic_bank_statement_line_registered' AND entity_id='$id' AND actor_user_id='$who'")" == t ]]
}
no_line() {
 [[ "$(psql_ci -c "SELECT NOT EXISTS(SELECT 1 FROM finance.bank_statement_lines WHERE tenant_id='$1' AND line_id='$2') AND NOT EXISTS(SELECT 1 FROM ops.audit_events WHERE tenant_id='$1' AND entity_type='finance.bank_statement_lines' AND entity_id='$2')")" == t ]]
}
holder_ready() {
 psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_st_$1-holder' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($2::bigint>>32)&4294967295)::oid AND l.objid=($2::bigint&4294967295)::oid AND l.objsubid=1"
}
waiting() {
 psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_st_$1-waiter' AND h.application_name='upc_st_$1-holder' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($2::bigint>>32)&4294967295)::oid AND l.objid=($2::bigint&4294967295)::oid AND l.objsubid=1"
}
start_race() {
 local label="$1" hrole="$2" holder_sql="$3" finish="$4" waiter_sql="$5" hash="$6" ready=0 blocked=0
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_st_$label-holder';
$hrole
BEGIN;
SET LOCAL statement_timeout='45s';
$holder_sql
SELECT pg_sleep(20);
$finish;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(holder_ready "$label" "$hash")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; echo "INVALID FIXTURE: holder $label"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_st_$label-waiter';
SET SESSION AUTHORIZATION upc_account_a126;
SET statement_timeout='55s';
$waiter_sql
SQL
 w=$!
 for i in $(seq 1 100); do
  if [[ "$(waiting "$label" "$hash")" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; echo "INVALID FIXTURE: waiter $label"; return 1; }
}
finish_race() {
 local label="$1" expected="$2"
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if [[ "$expected" == success ]]; then
  wait "$w" || { cat "$tmp/$label.w"; return 1; }
 else
  if wait "$w"; then cat "$tmp/$label.w"; echo "FAIL unauthorized or conflicting result $label"; return 1; fi
  grep -F "$expected:" "$tmp/$label.w" || { cat "$tmp/$label.w"; echo "INVALID FIXTURE: unexpected SQLSTATE $label"; return 1; }
 fi
}
independent() {
 local label="$1" hash="$2" id="$3"
 [[ "$(runtime b "$(register_sql "$id" "$bank" 30)")" == "$id" ]]
 verify_line "$b" "$id" "$bank" 30
 [[ "$(waiting "$label" "$hash")" == 1 ]] || { echo "INVALID FIXTURE: independent tenant not completed during wait $label"; return 1; }
}
bankhash=$(hash_for finance-bank-account "$a" "$bank")
arole='SET SESSION AUTHORIZATION upc_account_a126;'
id=$(line_id 201)
start_race duplicate "$arole" "$(register_sql "$id" "$bank" 30)" COMMIT "$(register_sql "$id" "$bank" 30)" "$bankhash"
no_line "$a" "$id"
independent duplicate "$bankhash" "$id"
finish_race duplicate success
grep -Fx "$id" "$tmp/duplicate.w"
verify_line "$a" "$id" "$bank" 30

id=$(line_id 202)
start_race rollback "$arole" "$(register_sql "$id" "$bank" 30)" ROLLBACK "$(register_sql "$id" "$bank" 31)" "$bankhash"
no_line "$a" "$id"
independent rollback "$bankhash" "$id"
finish_race rollback success
grep -Fx "$id" "$tmp/rollback.w"
verify_line "$a" "$id" "$bank" 31

id=$(line_id 203)
linehash=$(hash_for finance-statement-line "$a" "$id")
start_race conflicting-parent "$arole" "$(register_sql "$id" "$bank" 30)" COMMIT "$(register_sql "$id" "$bank2" 30)" "$linehash"
no_line "$a" "$id"
independent conflicting-parent "$linehash" "$id"
finish_race conflicting-parent 23505
verify_line "$a" "$id" "$bank" 30

id=$(line_id 204)
start_race deactivate-first "$arole" "SELECT finance.set_synthetic_bank_account_active('$bank',false);" COMMIT "$(register_sql "$id" "$bank" 30)" "$bankhash"
no_line "$a" "$id"
independent deactivate-first "$bankhash" "$id"
finish_race deactivate-first 55000
no_line "$a" "$id"
[[ "$(runtime a "SELECT finance.set_synthetic_bank_account_active('$bank',true);")" == "$bank" ]]
[[ "$(runtime a "$(register_sql "$id" "$bank" 30)")" == "$id" ]]
verify_line "$a" "$id" "$bank" 30

id=$(line_id 205)
start_race admission-first "$arole" "$(register_sql "$id" "$bank" 30)" COMMIT "SELECT finance.set_synthetic_bank_account_active('$bank',false);" "$bankhash"
no_line "$a" "$id"
independent admission-first "$bankhash" "$id"
finish_race admission-first success
verify_line "$a" "$id" "$bank" 30
[[ "$(psql_ci -c "SELECT NOT is_active FROM finance.bank_accounts WHERE tenant_id='$a' AND bank_account_id='$bank'")" == t ]]
[[ "$(runtime a "$(register_sql "$id" "$bank" 30)")" == "$id" ]]
verify_line "$a" "$id" "$bank" 30
[[ "$(runtime a "SELECT finance.set_synthetic_bank_account_active('$bank',true);")" == "$bank" ]]
echo 'PASS five actual statement admission races: invisible uncommitted evidence, exact duplicate, rollback, conflicting parent and both bank lifecycle orders; independent tenant and one audit per identity'

set_gate() {
 local gate="$1" enabled="$2"
 if [[ "$gate" == module ]]; then
  psql_ci -c "SET statement_timeout='5s'; INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$enabled,'$actor','Synthetic statement authorization race' FROM platform.modules WHERE module_key='finance'"
 elif [[ "$enabled" == false ]]; then
  psql_ci -c "SET statement_timeout='5s'; DELETE FROM iam.role_grants WHERE tenant_id='$a' AND permission_key='$gate' AND role_id='c1260000-0000-0000-0000-000000000001'"
 else
  psql_ci -c "SET statement_timeout='5s'; INSERT INTO iam.role_grants VALUES('$a','c1260000-0000-0000-0000-000000000001','$gate')"
 fi
}
evidence_facts() {
 psql_ci <<SQL
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY line_id),'[]'::jsonb) FROM finance.bank_statement_lines t WHERE tenant_id='$a';
SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY event_id),'[]'::jsonb) FROM ops.audit_events t WHERE tenant_id='$a' AND entity_type='finance.bank_statement_lines';
SQL
}
completed=0
auth_race() {
 local label="$1" lock="$2" gate="$3" mode="$4" id stmt hash
 id=$(line_id $((301+completed)))
 stmt=$(register_sql "$id" "$bank" 30)
 if [[ "$mode" == replay ]]; then
  [[ "$(runtime a "$stmt")" == "$id" ]]
  verify_line "$a" "$id" "$bank" 30
 else
  no_line "$a" "$id"
 fi
 if [[ "$lock" == bank ]]; then hash="$bankhash"; else hash=$(hash_for finance-statement-line "$a" "$id"); fi
 start_race "$label" "" "SELECT pg_advisory_xact_lock($hash);" COMMIT "$stmt" "$hash"
 set_gate "$gate" false
 [[ "$(waiting "$label" "$hash")" == 1 ]] || { echo "INVALID FIXTURE: revoke not committed during wait"; return 1; }
 if psql_ci >"$tmp/$label.fresh" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION upc_account_a126;
SET statement_timeout='4s';
$stmt
SQL
 then echo "FAIL fresh call admitted $label"; return 1; fi
 grep -Fq '42501:' "$tmp/$label.fresh" || { cat "$tmp/$label.fresh"; echo "INVALID FIXTURE: fresh SQLSTATE $label"; return 1; }
 evidence_facts >"$tmp/$label.before"
 independent "$label" "$hash" "$id"
 finish_race "$label" 42501
 evidence_facts >"$tmp/$label.after"
 cmp "$tmp/$label.before" "$tmp/$label.after"
 set_gate "$gate" true
 [[ "$(runtime a "$stmt")" == "$id" ]]
 verify_line "$a" "$id" "$bank" 30
 evidence_facts >"$tmp/$label.retry-before"
 [[ "$(runtime a "$stmt")" == "$id" ]]
 evidence_facts >"$tmp/$label.retry-after"
 cmp "$tmp/$label.retry-before" "$tmp/$label.retry-after"
 completed=$((completed+1))
 echo "PASS statement authorization race $label: actual blocker, committed revoke, fresh 42501, unchanged evidence, independent tenant and exact authorized retry"
}
for lock in bank line; do
 for mode in new replay; do
  auth_race "$lock-finread-$mode" "$lock" finance.read "$mode"
  auth_race "$lock-bankread-$mode" "$lock" finance.bank_accounts.read "$mode"
  auth_race "$lock-stread-$mode" "$lock" finance.bank_statements.read "$mode"
  auth_race "$lock-stwrite-$mode" "$lock" finance.bank_statements.write "$mode"
  auth_race "$lock-module-$mode" "$lock" module "$mode"
 done
done
[[ "$completed" == 20 ]]
[[ "$(psql_ci -c "SELECT count(*)=50 FROM finance.bank_statement_lines WHERE tenant_id IN ('$a','$b')")" == t ]]
[[ "$(psql_ci -c "SELECT count(*)=50 FROM ops.audit_events WHERE tenant_id IN ('$a','$b') AND entity_type='finance.bank_statement_lines'")" == t ]]
canonical >"$tmp/canonical.after"
cmp "$tmp/canonical.before" "$tmp/canonical.after"
echo "BANK_STATEMENT_AUTH_DIAGNOSTIC completed=$completed failures=0"
echo 'PASS all twenty statement post-lock authorization races and five admission races; prior canonical finance, stock, sales, procurement and bank facts unchanged; no posting'
