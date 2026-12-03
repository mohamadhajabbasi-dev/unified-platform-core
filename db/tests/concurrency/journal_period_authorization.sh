#!/usr/bin/env bash
# Synthetic diagnostic only: committed authorization revocation during journal/period waits.
set -euo pipefail
export LC_ALL=C
: "${PG_CONTAINER:?Disposable CI service required}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
n=0
for migration in db/migrations/*.sql; do
 [[ "$(basename "$migration")" == 0125_* ]] && break
 psql_ci < "$migration"
 n=$((n+1))
done
[[ "$n" == 124 ]]
# Check actual deployed source against the last definition across the complete pinned migration set.
source_check() {
python3 - "$PG_CONTAINER" "$1" <<'PY'
import pathlib, re, subprocess, sys
targets = [
 ("finance","require_access","text",1,"0008"),
 ("finance","write_entry","uuid,text,text,text,jsonb,uuid,uuid",1,"0008"),
 ("finance","post_manual","text,text,text,jsonb",1,"0008"),
 ("finance","open_period","text,date,date",1,"0009"),
 ("finance","lock_periods","uuid",1,"0009"),
 ("finance","assign_period","",1,"0034"),
 ("finance","try_inventory_period_barrier","uuid,boolean",1,"0052"),
 ("finance","guard_inventory_period_mutation","",1,"0053"),
 ("finance","close_period","uuid",1,"0055"),
 ("iam","has_permission","text",1,"0002"),
 ("platform","module_enabled","text",2,"0055"),
 ("platform","module_enabled","text,timestamptz",2,"0055"),
]
def query(sql):
    return subprocess.check_output(["docker","exec",sys.argv[1],"psql","-X","-qAt","-U","postgres","-d","upc_greenfield_test","-v","ON_ERROR_STOP=1","-c",sql], text=True).strip()
limit=int(sys.argv[2])
files=[p for p in sorted(pathlib.Path("db/migrations").glob("*.sql")) if int(p.name[:4])<=limit]
for schema,name,args,overloads,latest in targets:
    signature=f"{schema}.{name}({args})"
    if limit==125 and schema=='finance' and name in ('write_entry','open_period'):
        latest='0125'
    pattern=re.compile(r"\bCREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+"+re.escape(schema+"."+name)+r"\s*\(([^)]*)\)\s+RETURNS\b.*?\bAS\s+(\$[A-Za-z_0-9]*\$)(.*?)\2", re.I|re.S)
    matches=[]
    for p in files:
        for m in pattern.finditer(p.read_text()):
            decl=m.group(1).strip()
            count=len(decl.split(",")) if decl else 0
            if count==(len(args.split(",")) if args else 0):
                matches.append((p.name,m.group(3)))
    assert matches and matches[-1][0].startswith(latest+"_"), (signature,"unexpected last source definition", [p for p,_ in matches])
    body=bytes.fromhex(query("SELECT encode(convert_to(prosrc,'UTF8'),'hex') FROM pg_proc WHERE oid='"+signature+"'::regprocedure")).decode()
    assert body.strip()==matches[-1][1].strip(), (signature,"deployed body differs")
    assert query("SELECT count(*) FROM pg_proc WHERE pronamespace='"+schema+"'::regnamespace AND proname='"+name+"'")==str(overloads), (signature,"unexpected overload")
    print("SOURCE CHECK",signature,[p for p,_ in matches])
PY
}
source_check 124
psql_ci <<'SQL'
SELECT pg_get_functiondef(oid),proowner::regrole,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE oid IN (
 'finance.require_access(text)'::regprocedure,'finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)'::regprocedure,
 'finance.post_manual(text,text,text,jsonb)'::regprocedure,'finance.open_period(text,date,date)'::regprocedure,
 'finance.lock_periods(uuid)'::regprocedure,'finance.assign_period()'::regprocedure,
 'finance.try_inventory_period_barrier(uuid,boolean)'::regprocedure,'finance.guard_inventory_period_mutation()'::regprocedure,
 'finance.close_period(uuid)'::regprocedure,'iam.has_permission(text)'::regprocedure,
 'platform.module_enabled(text)'::regprocedure,'platform.module_enabled(text,timestamptz)'::regprocedure);
SELECT schemaname,tablename,policyname,roles,cmd,qual,with_check FROM pg_policies
 WHERE schemaname IN ('finance','iam','platform') ORDER BY schemaname,tablename,policyname;
SELECT tgrelid::regclass,tgname,pg_get_triggerdef(oid) FROM pg_trigger
 WHERE NOT tgisinternal AND tgrelid IN ('finance.journal_entries'::regclass,'finance.journal_lines'::regclass,'finance.fiscal_periods'::regclass,'iam.role_grants'::regclass,'platform.tenant_module_grants'::regclass) ORDER BY tgrelid,tgname;
CREATE ROLE upc_jp_auth_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_jp_auth_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_runtime TO upc_jp_auth_a,upc_jp_auth_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES
 ('a9600000-0000-0000-0000-000000000001','jp-auth-a','Synthetic A'),
 ('a9600000-0000-0000-0000-000000000002','jp-auth-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES
 ('b9600000-0000-0000-0000-000000000001','test','jp-auth-a'),
 ('b9600000-0000-0000-0000-000000000002','test','jp-auth-b');
INSERT INTO iam.memberships(tenant_id,user_id) VALUES
 ('a9600000-0000-0000-0000-000000000001','b9600000-0000-0000-0000-000000000001'),
 ('a9600000-0000-0000-0000-000000000002','b9600000-0000-0000-0000-000000000002');
INSERT INTO iam.db_principals VALUES
 ('upc_jp_auth_a','a9600000-0000-0000-0000-000000000001','b9600000-0000-0000-0000-000000000001'),
 ('upc_jp_auth_b','a9600000-0000-0000-0000-000000000002','b9600000-0000-0000-0000-000000000002');
INSERT INTO iam.roles(tenant_id,role_key) SELECT tenant_id,'jp-auth-editor' FROM core.tenants WHERE tenant_key IN ('jp-auth-a','jp-auth-b');
INSERT INTO iam.role_grants SELECT r.tenant_id,r.role_id,p.permission_key FROM iam.roles r CROSS JOIN iam.permissions p
 WHERE r.role_key='jp-auth-editor' AND p.permission_key IN ('finance.read','finance.post.manual','finance.period.manage');
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='jp-auth-editor';
INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason)
 SELECT m.tenant_id,p.module_id,true,m.user_id,'Synthetic journal/period authorization' FROM iam.memberships m CROSS JOIN platform.modules p
 WHERE m.tenant_id IN ('a9600000-0000-0000-0000-000000000001','a9600000-0000-0000-0000-000000000002') AND p.module_key='finance';
INSERT INTO finance.accounts(tenant_id,account_id,account_code,name,account_type,currency) VALUES
 ('a9600000-0000-0000-0000-000000000001','c9600000-0000-0000-0000-000000000001','asset','Synthetic A asset','asset','IRR'),
 ('a9600000-0000-0000-0000-000000000001','d9600000-0000-0000-0000-000000000001','liability','Synthetic A liability','liability','IRR'),
 ('a9600000-0000-0000-0000-000000000002','c9600000-0000-0000-0000-000000000002','asset','Synthetic B asset','asset','IRR'),
 ('a9600000-0000-0000-0000-000000000002','d9600000-0000-0000-0000-000000000002','liability','Synthetic B liability','liability','IRR');
DO $$
DECLARE r text; f text;
BEGIN
 FOR r IN SELECT unnest(ARRAY['upc_jp_auth_a','upc_jp_auth_b']) LOOP
  IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r AND (rolsuper OR rolbypassrls)) OR pg_has_role(r,'upc_finance_executor','MEMBER') THEN
   RAISE EXCEPTION 'INVALID FIXTURE: privileged actor %',r;
  END IF;
  IF NOT has_function_privilege(r,'finance.post_manual(text,text,text,jsonb)','EXECUTE') OR NOT has_function_privilege(r,'finance.open_period(text,date,date)','EXECUTE') THEN RAISE EXCEPTION 'INVALID FIXTURE: missing public operation ACL'; END IF;
  FOR f IN SELECT unnest(ARRAY['finance.require_access(text)','finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)','finance.lock_periods(uuid)','finance.assign_period()','finance.try_inventory_period_barrier(uuid,boolean)','finance.guard_inventory_period_mutation()']) LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'INVALID FIXTURE: private function exposed %',f; END IF;
  END LOOP;
  FOR f IN SELECT unnest(ARRAY['finance.journal_entries','finance.journal_lines','finance.fiscal_periods']) LOOP
   IF has_table_privilege(r,f,'INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'INVALID FIXTURE: direct write %',f; END IF;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid IN ('finance.post_manual(text,text,text,jsonb)'::regprocedure,'finance.open_period(text,date,date)'::regprocedure) AND (proowner<>'upc_finance_executor'::regrole OR NOT prosecdef OR provolatile<>'v' OR NOT COALESCE(proconfig @> ARRAY['search_path=pg_catalog'],false))) THEN RAISE EXCEPTION 'INVALID FIXTURE: unexpected target metadata'; END IF;
 IF (SELECT count(*) FROM pg_class WHERE oid IN ('finance.journal_entries'::regclass,'finance.journal_lines'::regclass,'finance.fiscal_periods'::regclass) AND relrowsecurity AND relforcerowsecurity)<>3 THEN RAISE EXCEPTION 'INVALID FIXTURE: RLS not forced'; END IF;
END $$;
SQL
a=a9600000-0000-0000-0000-000000000001
b=a9600000-0000-0000-0000-000000000002
actor=b9600000-0000-0000-0000-000000000001
d=$(psql_ci -c "SELECT (clock_timestamp() AT TIME ZONE 'UTC')::date")
runtime() {
 local side="$1" stmt="$2"
 psql_ci <<SQL
SET SESSION AUTHORIZATION upc_jp_auth_$side;
SET statement_timeout='65s';
$stmt
SQL
}
for side in a b; do
 runtime "$side" "SELECT finance.open_period('current','$d'::date-1,'$d'::date+3);" >/dev/null
done
set_gate() {
 local kind="$1" target="$2" enabled="$3"
 if [[ "$kind" == permission ]]; then
  if [[ "$enabled" == false ]]; then
   psql_ci -c "SET statement_timeout='5s'; DELETE FROM iam.role_grants WHERE tenant_id='$a' AND permission_key='$target' AND role_id=(SELECT role_id FROM iam.roles WHERE tenant_id='$a' AND role_key='jp-auth-editor')"
  else
   psql_ci -c "SET statement_timeout='5s'; INSERT INTO iam.role_grants SELECT tenant_id,role_id,'$target' FROM iam.roles WHERE tenant_id='$a' AND role_key='jp-auth-editor'"
  fi
 else
  psql_ci -c "SET statement_timeout='5s'; INSERT INTO platform.tenant_module_grants(tenant_id,module_id,enabled,decided_by,reason) SELECT '$a',module_id,$enabled,'$actor','Synthetic journal/period authorization race' FROM platform.modules WHERE module_key='finance'"
 fi
}
facts() {
 local tenant="$1"
 psql_ci <<SQL
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t WHERE tenant_id=%L;',schemaname||'.'||tablename,schemaname,tablename,'$tenant')
 FROM pg_tables WHERE schemaname IN ('finance','procurement','inventory','sales','ops')
 AND EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema=schemaname AND c.table_name=tablename AND c.column_name='tenant_id')
 ORDER BY schemaname,tablename
\gexec
SQL
}
manual_sql() {
 local side="$1" key="$2" suffix=1
 [[ "$side" == a ]] || suffix=2
 printf "SELECT finance.post_manual('%s','IRR','Synthetic adjustment',jsonb_build_array(jsonb_build_object('account_id','c9600000-0000-0000-0000-00000000000%s','amount',100),jsonb_build_object('account_id','d9600000-0000-0000-0000-00000000000%s','amount',-100)));" "$key" "$suffix" "$suffix"
}
period_sql() {
 local key="$1" offset="$2"
 printf "SELECT finance.open_period('%s','%s'::date+%s,'%s'::date+%s+2);" "$key" "$d" "$offset" "$d" "$offset"
}
authorized() {
 local perm=finance.post.manual
 [[ "$1" == manual ]] || perm=finance.period.manage
 runtime a "SELECT iam.has_permission('$perm') AND platform.module_enabled('finance');"
}
verify_result() {
 local side="$1" op="$2" id="$3" key="$4" offset="$5" tenant="$a" suffix=1
 if [[ "$side" == b ]]; then tenant="$b"; suffix=2; fi
 [[ "$id" =~ ^[0-9a-f-]{36}$ ]]
 if [[ "$op" == manual ]]; then
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.journal_entries j JOIN finance.fiscal_periods p USING(tenant_id,period_id) WHERE j.tenant_id='$tenant' AND j.entry_id='$id' AND j.source_key='manual:$key' AND j.currency='IRR' AND j.posted_by='b9600000-0000-0000-0000-00000000000$suffix' AND p.period_name='current' AND p.dates @> (j.posted_at AT TIME ZONE 'UTC')::date")" == t ]]
  [[ "$(psql_ci -c "SELECT count(*)=2 AND sum(amount)=0 AND count(*) FILTER(WHERE account_id='c9600000-0000-0000-0000-00000000000$suffix' AND amount=100)=1 AND count(*) FILTER(WHERE account_id='d9600000-0000-0000-0000-00000000000$suffix' AND amount=-100)=1 FROM finance.journal_lines WHERE tenant_id='$tenant' AND entry_id='$id'")" == t ]]
 else
  [[ "$(psql_ci -c "SELECT count(*)=1 FROM finance.fiscal_periods WHERE tenant_id='$tenant' AND period_id='$id' AND period_name='$key' AND dates=daterange('$d'::date+$offset,'$d'::date+$offset+2,'[)') AND opened_by='b9600000-0000-0000-0000-00000000000$suffix' AND closed_at IS NULL")" == t ]]
 fi
}
# Positive controls: valid manual/period API, rollback, exact replay and no extra facts.
for op in manual period; do
 key="positive-$op"; offset=10
 if [[ "$op" == manual ]]; then stmt=$(manual_sql a "$key"); else stmt=$(period_sql "$key" "$offset"); fi
 facts "$a" >"$tmp/positive-$op.before"
 runtime a "BEGIN; $stmt ROLLBACK;" >/dev/null
 facts "$a" >"$tmp/positive-$op.after"
 cmp "$tmp/positive-$op.before" "$tmp/positive-$op.after"
 id=$(runtime a "$stmt")
 verify_result a "$op" "$id" "$key" "$offset"
 facts "$a" >"$tmp/replay-$op.before"
 [[ "$(runtime a "$stmt")" == "$id" ]]
 facts "$a" >"$tmp/replay-$op.after"
 cmp "$tmp/replay-$op.before" "$tmp/replay-$op.after"
done
echo 'PASS journal/period positive controls: balanced manual entry, valid fiscal period, rollback and exact replay'

# Real populated upgrade across both independent synthetic tenants.
for side in a b; do
 for op in manual period; do
  key="upgrade-$op"; offset=15
  if [[ "$op" == manual ]]; then stmt=$(manual_sql "$side" "$key"); else stmt=$(period_sql "$key" "$offset"); fi
  id=$(runtime "$side" "$stmt")
  verify_result "$side" "$op" "$id" "$key" "$offset"
  printf '%s\n' "$stmt" >"$tmp/upgrade-$side-$op.stmt"
  printf '%s\n' "$id" >"$tmp/upgrade-$side-$op.id"
 done
done
[[ "$(psql_ci -c "SELECT count(*) FROM finance.journal_entries WHERE tenant_id IN ('$a','$b')")" == 3 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM finance.journal_lines WHERE tenant_id IN ('$a','$b')")" == 6 ]]
[[ "$(psql_ci -c "SELECT count(*) FROM finance.fiscal_periods WHERE tenant_id IN ('$a','$b')")" == 5 ]]
snapshot_upgrade() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 ORDER BY schemaname,tablename
\gexec
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.oid,p.proowner,p.proacl,p.prosecdef,p.provolatile,p.proconfig,p.prorettype,
 CASE WHEN p.oid IN ('finance.write_entry(uuid,text,text,text,jsonb,uuid,uuid)'::regprocedure,'finance.open_period(text,date,date)'::regprocedure) THEN '[target body]' ELSE pg_get_functiondef(p.oid) END
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND p.prokind='f'
 ORDER BY n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
SELECT n.nspname,c.relname,c.oid,c.relowner,c.relacl,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') AND c.relkind IN ('r','p','v','m')
 ORDER BY n.nspname,c.relname;
SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check FROM pg_policies ORDER BY schemaname,tablename,policyname;
SELECT n.nspname,c.relname,k.conname,pg_get_constraintdef(k.oid) FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY n.nspname,c.relname,k.conname;
SELECT schemaname,tablename,indexname,indexdef FROM pg_indexes WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY schemaname,tablename,indexname;
SELECT n.nspname,c.relname,t.tgname,pg_get_triggerdef(t.oid),t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE NOT t.tgisinternal AND n.nspname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY n.nspname,c.relname,t.tgname;
SQL
}
snapshot_upgrade >"$tmp/upgrade.before"
psql_ci < db/migrations/0125_journal_period_post_lock_authorization.sql
snapshot_upgrade >"$tmp/upgrade.after"
cmp "$tmp/upgrade.before" "$tmp/upgrade.after"
source_check 125
for side in a b; do
 for op in manual period; do
  [[ "$(runtime "$side" "$(cat "$tmp/upgrade-$side-$op.stmt")")" == "$(cat "$tmp/upgrade-$side-$op.id")" ]]
 done
done
snapshot_upgrade >"$tmp/upgrade.replay"
cmp "$tmp/upgrade.after" "$tmp/upgrade.replay"
echo 'PASS committed 0125 upgrade: three journals, six lines, five periods, all prior synthetic rows, other functions, target identity/ACL and RLS preserved'

failures=0
completed=0
race() {
 local label="$1" op="$2" lock="$3" kind="$4" target="$5" mode="$6"
 local offset=$((30+completed*3)) stmt stmt_b replay='' hash result result_b h w ready=0 blocked=0
 if [[ "$op" == manual ]]; then
  stmt=$(manual_sql a "$label"); stmt_b=$(manual_sql b "$label")
 else
  stmt=$(period_sql "$label" "$offset"); stmt_b="$stmt"
 fi
 if [[ "$lock" == journal ]]; then
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('finance-journal','$a'::uuid,'manual:$label')::text,0)")
 else
  hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('finance-period','$a'::uuid)::text,0)")
 fi
 [[ "$(authorized "$op")" == t ]]
 if [[ "$mode" == replay ]]; then
  replay=$(runtime a "$stmt")
  verify_result a "$op" "$replay" "$label" "$offset"
  [[ "$(runtime a "$stmt")" == "$replay" ]]
 else
  if [[ "$op" == manual ]]; then
   [[ "$(psql_ci -c "SELECT count(*) FROM finance.journal_entries WHERE tenant_id='$a' AND source_key='manual:$label'")" == 0 ]]
  else
   [[ "$(psql_ci -c "SELECT count(*) FROM finance.fiscal_periods WHERE tenant_id='$a' AND period_name='$label'")" == 0 ]]
  fi
 fi
 psql_ci >"$tmp/$label.h" 2>&1 <<SQL &
SET application_name='upc_jp_$label-holder';
BEGIN;
SET LOCAL statement_timeout='50s';
SELECT pg_advisory_xact_lock($hash);
SELECT pg_sleep(25);
COMMIT;
SQL
 h=$!
 for i in $(seq 1 100); do
  if [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_jp_$label-holder' AND s.wait_event='PgSleep' AND l.locktype='advisory' AND l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]]; then ready=1; break; fi
  sleep .1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/$label.h"; echo "INVALID FIXTURE: holder ($label)"; return 1; }
 psql_ci >"$tmp/$label.w" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='upc_jp_$label-waiter';
SET SESSION AUTHORIZATION upc_jp_auth_a;
SET statement_timeout='65s';
$stmt
SQL
 w=$!
 waiting() {
  psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='upc_jp_$label-waiter' AND h.application_name='upc_jp_$label-holder' AND l.locktype='advisory' AND NOT l.granted AND l.classid=(($hash::bigint>>32)&4294967295)::oid AND l.objid=($hash::bigint&4294967295)::oid AND l.objsubid=1"
 }
 for i in $(seq 1 100); do
  if [[ "$(waiting)" == 1 ]]; then blocked=1; break; fi
  sleep .1
 done
 [[ "$blocked" == 1 ]] || { cat "$tmp/$label.w"; echo "INVALID FIXTURE: waiter ($label)"; return 1; }
 # Observe the existing shared barrier at the manual INSERT trigger's period wait.
 if [[ "$op" == manual && "$lock" == period ]]; then
  barrier_hash=$(psql_ci -c "SELECT hashtextextended(jsonb_build_array('inventory-period-barrier','$a'::uuid)::text,0)")
  [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity s JOIN pg_locks l USING(pid) WHERE s.application_name='upc_jp_$label-waiter' AND l.locktype='advisory' AND l.granted AND l.mode='ShareLock' AND l.classid=(($barrier_hash::bigint>>32)&4294967295)::oid AND l.objid=($barrier_hash::bigint&4294967295)::oid AND l.objsubid=1")" == 1 ]] || { echo "INVALID FIXTURE: expected shared barrier not observed ($label)"; return 1; }
  echo "OBSERVED existing shared inventory-period barrier ($label)"
 fi
 set_gate "$kind" "$target" false
 [[ "$(authorized "$op")" == f ]]
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: revocation not committed during wait ($label)"; return 1; }
 if psql_ci >"$tmp/$label.fresh" 2>&1 <<SQL
\set VERBOSITY verbose
SET SESSION AUTHORIZATION upc_jp_auth_a;
SET statement_timeout='4s';
$stmt
SQL
 then echo "INVALID FIXTURE: fresh call admitted ($label)"; return 1; fi
 grep -Fq '42501:' "$tmp/$label.fresh" || { cat "$tmp/$label.fresh"; echo "INVALID FIXTURE: fresh denial SQLSTATE ($label)"; return 1; }
 facts "$a" >"$tmp/$label.before"
 result_b=$(runtime b "$stmt_b")
 verify_result b "$op" "$result_b" "$label" "$offset"
 [[ "$(waiting)" == 1 ]] || { echo "INVALID FIXTURE: B did not complete during wait ($label)"; return 1; }
 wait "$h" || { cat "$tmp/$label.h"; return 1; }
 if wait "$w"; then
  echo "FAIL authorization race $label: operation returned after committed revocation"
  cat "$tmp/$label.w"
  failures=$((failures+1))
 elif grep -Fq '42501:' "$tmp/$label.w"; then
  echo "PASS authorization race $label: committed revocation rejected after actual advisory wait"
 else
  cat "$tmp/$label.w"
  echo "INVALID FIXTURE: unexpected SQLSTATE ($label)"
  return 1
 fi
 facts "$a" >"$tmp/$label.after"
 if ! cmp -s "$tmp/$label.before" "$tmp/$label.after"; then
  echo "FAIL rejected-admission invariant $label: tenant A facts changed"
  failures=$((failures+1))
 fi
 set_gate "$kind" "$target" true
 [[ "$(authorized "$op")" == t ]]
 result=$(runtime a "$stmt")
 verify_result a "$op" "$result" "$label" "$offset"
 if [[ "$mode" == replay ]]; then [[ "$result" == "$replay" ]]; fi
 facts "$a" >"$tmp/$label.retry-before"
 [[ "$(runtime a "$stmt")" == "$result" ]]
 facts "$a" >"$tmp/$label.retry-after"
 cmp "$tmp/$label.retry-before" "$tmp/$label.retry-after"
 completed=$((completed+1))
 echo "OBSERVED journal/period race $label: exact blocker, committed revoke, fresh denial, independent tenant and authorized retry"
}
for mode in new replay; do
 race "manual-journal-perm-$mode" manual journal permission finance.post.manual "$mode"
 race "manual-journal-module-$mode" manual journal module finance "$mode"
 race "open-period-perm-$mode" period period permission finance.period.manage "$mode"
 race "open-period-module-$mode" period period module finance "$mode"
done
race manual-period-perm-new manual period permission finance.post.manual new
race manual-period-module-new manual period module finance new
[[ "$completed" == 10 ]]
echo "JOURNAL_PERIOD_AUTH_DIAGNOSTIC completed=$completed failures=$failures"
[[ "$failures" == 0 ]]
echo 'PASS all ten actual journal/period authorization races'
