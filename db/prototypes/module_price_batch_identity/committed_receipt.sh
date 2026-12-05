#!/usr/bin/env bash
# REVIEW-127: actual multi-session receipt and group-lock rehearsal in a
# disposable clone of the committed 0131 synthetic database. No live access.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
base=upc_greenfield_test
clone=upc_greenfield_receipt_test
pbase() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$base" -v ON_ERROR_STOP=1 "$@"; }
control() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
pclone() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d "$clone" -v ON_ERROR_STOP=1 "$@"; }
[[ "$(pbase -c "SELECT current_database()='upc_greenfield_test' AND to_regprocedure('iam.current_member_permissions()') IS NOT NULL AND (SELECT count(*) FROM platform.tenant_module_price_quotes)=13")" == t ]]
[[ "$(control -c "SELECT NOT EXISTS(SELECT 1 FROM pg_database WHERE datname='$clone')")" == t ]]
tmp=$(mktemp -d)
created=0
cleanup() {
 if [[ "$created" == 1 ]]; then control -c "DROP DATABASE $clone WITH (FORCE)" >/dev/null || true; fi
 rm -rf "$tmp"
}
trap cleanup EXIT
control -c "CREATE DATABASE $clone TEMPLATE $base"
created=1
# Reuse exact already-tested prototype DDL; do not copy a second price writer.
{ printf 'BEGIN;\n'; awk '/^ALTER TABLE platform.tenant_module_price_quotes ADD COLUMN batch_id/{on=1} /^CREATE TEMP TABLE convergence_prior/{exit} on{print}' db/prototypes/module_price_batch_identity/rehearsal.sql; printf '\nCOMMIT;\n'; } >"$tmp/setup.sql"
grep -q 'CREATE FUNCTION platform.record_module_price_quote_internal' "$tmp/setup.sql"
pclone <"$tmp/setup.sql"
pclone <db/prototypes/module_price_batch_identity/receipt.sql
[[ "$(pclone -c "SELECT NOT has_function_privilege('upc_runtime','platform.read_module_price_quote_batch_receipt(uuid,uuid)','EXECUTE') AND has_function_privilege('upc_platform_approver','platform.read_module_price_quote_batch_receipt(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('upc_platform_approver','platform.record_module_price_quote_internal(uuid,text,text,date,date,numeric,text,bigint,uuid)','EXECUTE')")" == t ]]
snapshot() {
 pclone <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web')
 AND (schemaname,tablename) NOT IN (('platform','tenant_module_price_quotes'),('ops','audit_events')) ORDER BY schemaname,tablename
\gexec
SQL
}
snapshot >"$tmp/domain-before"
pclone -c "SELECT to_jsonb(q) FROM platform.tenant_module_price_quotes q ORDER BY tenant_id,quote_id" >"$tmp/quotes-before"
pclone -c "SELECT to_jsonb(a) FROM ops.audit_events a ORDER BY tenant_id,event_id" >"$tmp/audit-before"
a=b0000000-0000-0000-0000-000000000001
b=b0000000-0000-0000-0000-000000000002
g=c8960000-0000-4000-8000-000000000001
g2=c8960000-0000-4000-8000-000000000002
g3=c8960000-0000-4000-8000-000000000003
d=2099-04-01
e=2099-05-01
line() { printf "jsonb_build_object('moduleKey','%s','requestKey','%s','expectedRevision',0,'amount',%s,'currency','IRR')" "$1" "$2" "$3"; }
x=$(line commerce receipt-a 410)
y=$(line catalog receipt-b 510)
z=$(line inventory receipt-c 610)
w=$(line sales receipt-d 710)
batch() { printf "SELECT * FROM platform.record_module_price_quote_batch('%s','%s','%s','%s',jsonb_build_array(%s,%s)) ORDER BY request_key;" "$1" "$d" "$e" "$2" "$3" "$4"; }
readback() { printf "SELECT * FROM platform.read_module_price_quote_batch_receipt('%s','%s') ORDER BY request_key;" "$1" "$2"; }
readonly() {
 pclone <<SQL
SET SESSION AUTHORIZATION $1;
BEGIN READ ONLY;
$(readback "$2" "$3")
COMMIT;
SQL
}
wait_lock() {
 local name="$1" sql="$2"
 for i in {1..100}; do
  [[ "$(pclone -c "$sql")" == t ]] && return 0
  sleep 0.1
 done
 echo "FAIL missing lock observation $name"; return 1
}
race() {
 local phase="$1" group="$2" left="$3" right="$4" loser_group="$5" loser_left="$6" loser_right="$7" expected="$8"
 local holder waiter
 pclone >"$tmp/$phase-holder" 2>&1 <<SQL &
SET application_name='receipt_${phase}_holder';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
BEGIN;
SET LOCAL statement_timeout='40s';
$(batch "$a" "$group" "$left" "$right")
SELECT pg_sleep(8);
COMMIT;
SQL
 holder=$!
 wait_lock "$phase holder" "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity s USING(pid) WHERE s.application_name='receipt_${phase}_holder' AND l.locktype='advisory' AND l.granted)"
 # A fresh transaction cannot see the not-yet-committed receipt.
 [[ -z "$(readonly upc_paid_menu_admin "$a" "$group")" ]]
 pclone >"$tmp/$phase-waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='receipt_${phase}_waiter';
SET SESSION AUTHORIZATION upc_paid_menu_admin;
SET statement_timeout='40s';
$(batch "$a" "$loser_group" "$loser_left" "$loser_right")
SQL
 waiter=$!
 wait_lock "$phase waiter" "SELECT EXISTS(SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='receipt_${phase}_waiter' AND h.application_name='receipt_${phase}_holder' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted))"
 wait "$holder" || { cat "$tmp/$phase-holder"; return 1; }
 grep -E '^receipt-[a-z]+\|' "$tmp/$phase-holder" >"$tmp/$phase-expected"
 [[ "$(wc -l <"$tmp/$phase-expected")" == 2 ]]
 readonly upc_paid_menu_admin "$a" "$group" >"$tmp/$phase-receipt"
 cmp "$tmp/$phase-expected" "$tmp/$phase-receipt"
 if [[ "$expected" == replay ]]; then
  wait "$waiter" || { cat "$tmp/$phase-waiter"; return 1; }
  grep -E '^receipt-[a-z]+\|' "$tmp/$phase-waiter" >"$tmp/$phase-replayed"
  cmp "$tmp/$phase-expected" "$tmp/$phase-replayed"
 else
  if wait "$waiter"; then cat "$tmp/$phase-waiter"; echo 'FAIL conflicting group accepted'; return 1; fi
  grep -q '23505:' "$tmp/$phase-waiter" || { cat "$tmp/$phase-waiter"; return 1; }
 fi
 echo "PASS actual $phase blocker, invisible before COMMIT, exact committed receipt and $expected"
}
race exact_replay "$g" "$x" "$y" "$g" "$y" "$x" replay
# Same new group id but changed payload after holder commits.
race conflicting_group "$g2" "$z" "$w" "$g2" "$z" "$(line sales receipt-d 711)" conflict
[[ -z "$(readonly upc_paid_menu_admin "$b" "$g")" ]]
[[ -z "$(readonly upc_paid_menu_admin "$a" "$g3")" ]]
# Separate actor: use an existing synthetic staff login only in the clone.
pclone -c "UPDATE iam.platform_staff_assignments SET is_superadmin=true WHERE login_role='upc_paid_menu_staff'"
[[ -z "$(readonly upc_paid_menu_staff "$a" "$g")" ]]
pclone -c "UPDATE iam.platform_staff_assignments SET is_superadmin=false WHERE login_role='upc_paid_menu_staff'"
if readonly upc_paid_menu_staff "$a" "$g" >"$tmp/staff" 2>&1; then echo 'FAIL staff receipt'; exit 1; fi
grep -q 'Active platform billing administrator required' "$tmp/staff"
if pclone >"$tmp/write-mode" 2>&1 <<SQL
SET SESSION AUTHORIZATION upc_paid_menu_admin;
$(readback "$a" "$g")
SQL
then echo 'FAIL receipt outside read only'; exit 1; fi
grep -q 'Receipt recovery requires READ ONLY transaction' "$tmp/write-mode"
pclone -c "UPDATE iam.platform_staff_assignments SET revoked_at=clock_timestamp() WHERE login_role='upc_paid_menu_admin'"
if readonly upc_paid_menu_admin "$a" "$g" >"$tmp/revoked" 2>&1; then echo 'FAIL revoked receipt'; exit 1; fi
grep -q 'Active platform billing administrator required' "$tmp/revoked"
pclone -c "UPDATE iam.platform_staff_assignments SET revoked_at=NULL WHERE login_role='upc_paid_menu_admin'"
readonly upc_paid_menu_admin "$a" "$g" >"$tmp/restored"
cmp "$tmp/exact_replay-expected" "$tmp/restored"
# Inject failure on the second shared audit, then prove no committed group
# or line exists and the original key can be retried after trigger removal.
pclone <<'SQL'
CREATE FUNCTION ops.receipt_fixture_reject() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $f$
BEGIN
 IF NEW.entity_type='platform.tenant_module_price_quotes' AND
 (SELECT count(*) FROM platform.tenant_module_price_quotes q WHERE q.batch_id='c8960000-0000-4000-8000-000000000003' AND q.tenant_id=NEW.tenant_id)=2
 THEN RAISE EXCEPTION 'Synthetic receipt second audit failure'; END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER receipt_fixture_reject BEFORE INSERT ON ops.audit_events FOR EACH ROW EXECUTE FUNCTION ops.receipt_fixture_reject();
SQL
# Use distinct term for the third group to start at revision zero.
d=2099-05-01
e=2099-06-01
u=$(line commerce receipt-e 420)
v=$(line catalog receipt-f 520)
if pclone >"$tmp/audit-failure" 2>&1 <<SQL
SET SESSION AUTHORIZATION upc_paid_menu_admin;
$(batch "$a" "$g3" "$u" "$v")
SQL
then echo 'FAIL injected audit failure not raised'; exit 1; fi
grep -q 'Synthetic receipt second audit failure' "$tmp/audit-failure"
[[ -z "$(readonly upc_paid_menu_admin "$a" "$g3")" ]]
[[ "$(pclone -c "SELECT count(*) FROM platform.tenant_module_price_quotes WHERE request_key IN ('receipt-e','receipt-f')")" == 0 ]]
pclone <<'SQL'
DROP TRIGGER receipt_fixture_reject ON ops.audit_events;
DROP FUNCTION ops.receipt_fixture_reject();
SQL
pclone >"$tmp/retry" <<SQL
SET SESSION AUTHORIZATION upc_paid_menu_admin;
$(batch "$a" "$g3" "$u" "$v")
SQL
readonly upc_paid_menu_admin "$a" "$g3" >"$tmp/retry-read"
cmp "$tmp/retry" "$tmp/retry-read"
snapshot >"$tmp/domain-after"
cmp "$tmp/domain-before" "$tmp/domain-after"
pclone -c "SELECT to_jsonb(q) FROM platform.tenant_module_price_quotes q WHERE q.batch_id IS NULL ORDER BY tenant_id,quote_id" >"$tmp/quotes-after"
cmp "$tmp/quotes-before" "$tmp/quotes-after"
pclone -c "SELECT to_jsonb(a) FROM ops.audit_events a WHERE NOT EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes q WHERE q.batch_id IS NOT NULL AND q.tenant_id=a.tenant_id AND q.quote_id=a.entity_id AND a.entity_type='platform.tenant_module_price_quotes') ORDER BY tenant_id,event_id" >"$tmp/audit-after"
cmp "$tmp/audit-before" "$tmp/audit-after"
[[ "$(pclone -c "SELECT (SELECT count(*) FROM platform.tenant_module_price_quotes WHERE batch_id IS NOT NULL)=6 AND NOT EXISTS(SELECT 1 FROM platform.tenant_module_price_quotes q WHERE q.batch_id IS NOT NULL AND (SELECT count(*) FROM ops.audit_events a WHERE a.tenant_id=q.tenant_id AND a.entity_id=q.quote_id AND a.actor_user_id=q.quoted_by AND a.event_type='module-price-version-appended' AND a.entity_type='platform.tenant_module_price_quotes')<>1)")" == t ]]
echo 'PASS actor-only committed receipt, tenant isolation, read-only gate, revocation, second-audit rollback/retry and exact historical invariance'
control -c "DROP DATABASE $clone"
created=0
echo 'PASS disposable receipt clone removed; primary synthetic database untouched'
