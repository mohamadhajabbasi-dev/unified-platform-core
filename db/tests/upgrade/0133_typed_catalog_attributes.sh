#!/usr/bin/env bash
# One isolated candidate rehearsal; no live endpoints or secrets.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 "$@"; }
[[ "$(psql_ci -c "SELECT current_database()='upc_greenfield_test' AND (SELECT count(*) FROM pg_policies WHERE policyname IN ('direct_master_paid_insert','direct_master_paid_update'))=6 AND to_regprocedure('catalog.register_attribute_definition(text,text,text,text[])') IS NULL")" == t ]]
[[ "$(git hash-object db/migrations/0133_typed_catalog_attributes.sql)" == 93be773afdf561ba9db321dc7490e580d7662cce ]]
[[ "$(git hash-object db/tests/0133_typed_catalog_attributes.sql)" == 092409179ca6e0121fbb0e206f1fcb352c6e8a76 ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
snapshot() {
 psql_ci <<'SQL'
SELECT format('SELECT %L,COALESCE(jsonb_agg(j ORDER BY j::text),''[]''::jsonb) FROM (SELECT %s AS j FROM %I.%I t) q;',schemaname||'.'||tablename,
 CASE WHEN schemaname='catalog' AND tablename='attribute_definitions' THEN 'to_jsonb(t)-''value_kind''-''allowed_options''' ELSE 'to_jsonb(t)' END,schemaname,tablename)
 FROM pg_tables WHERE schemaname IN ('core','iam','crm','catalog','inventory','sales','finance','platform','ops','content','analytics','hr','procurement','web') ORDER BY schemaname,tablename
\gexec
SQL
}
relations() {
 psql_ci -c "SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f') ORDER BY 1,2,3"
}
psql_ci < db/tests/fixtures/typed_catalog/prior.sql
snapshot > "$tmp/prior"
relations > "$tmp/relations"
psql_ci < db/migrations/0133_typed_catalog_attributes.sql
snapshot > "$tmp/applied"
relations > "$tmp/relations-applied"
cmp "$tmp/prior" "$tmp/applied"
cmp "$tmp/relations" "$tmp/relations-applied"
psql_ci <<'SQL'
BEGIN;
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
DO $$ DECLARE a uuid; l record; BEGIN
 SELECT attribute_id INTO STRICT a FROM catalog.attribute_definitions WHERE attribute_key='old-color' AND value_kind='text' AND allowed_options=ARRAY[]::text[];
 IF catalog.register_attribute_definition('old-color','Historical color') IS DISTINCT FROM a THEN RAISE EXCEPTION 'FAIL historical exact replay'; END IF;
 SELECT * INTO STRICT l FROM catalog.variant_label_data('d1350000-0000-4000-8000-000000000002');
 IF l.barcodes<>ARRAY['000741']::text[] OR NOT l.attributes @> '[{"key":"old-color","kind":"text","value":"Legacy free text"}]'::jsonb THEN RAISE EXCEPTION 'FAIL historical label'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
SQL
psql_ci < db/tests/0133_typed_catalog_attributes.sql
snapshot > "$tmp/after"
cmp "$tmp/prior" "$tmp/after"
echo "PASS populated upgrade, exact historical values and relation inventory, legacy replay and rollback"
tenant=d1340000-0000-4000-8000-000000000002
wait_lock() { for i in {1..100}; do
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING(pid) WHERE a.application_name='$1' AND l.locktype='advisory' AND l.granted")" -ge 1 ]] && return 0
 sleep 0.1; done; echo "FAIL holder not observed"; return 1; }
wait_blocked() { for i in {1..100}; do
 [[ "$(psql_ci -c "SELECT count(*) FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid=ANY(pg_blocking_pids(w.pid)) WHERE w.application_name='$1' AND h.application_name='$2' AND EXISTS(SELECT 1 FROM pg_locks l WHERE l.pid=w.pid AND l.locktype='advisory' AND NOT l.granted)")" -ge 1 ]] && return 0
 sleep 0.1; done; echo "FAIL waiter not blocked"; return 1; }
# Both signatures contend on the existing canonical key. Typed vs legacy semantics conflict.
race() {
 local k="$1" first_call="$2" second_call="$3" expected="$4" first second
 psql_ci >"$tmp/holder" 2>&1 <<SQL &
SET application_name='typed_holder';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
BEGIN; SET LOCAL statement_timeout='40s';
$first_call
SELECT pg_sleep(5);
COMMIT;
SQL
 first=$!; wait_lock typed_holder
 psql_ci >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='typed_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
$second_call
SQL
 second=$!; wait_blocked typed_waiter typed_holder
 wait "$first" || { cat "$tmp/holder"; return 1; }
 if [[ "$expected" == replay ]]; then
  wait "$second" || { cat "$tmp/waiter"; return 1; }
  [[ "$(head -n1 "$tmp/holder")" == "$(head -n1 "$tmp/waiter")" ]]
 else
  if wait "$second"; then cat "$tmp/waiter"; echo "FAIL conflicting signature admitted"; return 1; fi
  grep -q "23505:" "$tmp/waiter"
 fi
 [[ "$(psql_ci -c "SELECT count(*) FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_key='$k'")" == 1 ]]
 echo "PASS actual blocked registration race: $k $expected"
}
race 'same-option' "SELECT catalog.register_attribute_definition('same-option','Option','option',ARRAY['X','Y']);" "SELECT catalog.register_attribute_definition('same-option','Option','option',ARRAY['X','Y']);" replay
race 'mixed-type' "SELECT catalog.register_attribute_definition('mixed-type','Mixed','option',ARRAY['X']);" "SELECT catalog.register_attribute_definition('mixed-type','Mixed');" conflict
# Committed permission revoke while another session is waiting on the same lock.
role=$(psql_ci -c "SELECT role_id FROM iam.roles WHERE tenant_id='$tenant' AND role_key='typed-upgrader'")
[[ -n "$role" ]]
psql_ci >"$tmp/holder" 2>&1 <<SQL &
SET application_name='typed_holder';
BEGIN; SET LOCAL statement_timeout='40s';
SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('catalog-attribute-definition','$tenant'::uuid,'revoked-type')::text,0));
DELETE FROM iam.role_grants WHERE tenant_id='$tenant' AND role_id='$role' AND permission_key='catalog.write';
SELECT pg_sleep(5);
COMMIT;
SQL
first=$!; wait_lock typed_holder
psql_ci >"$tmp/waiter" 2>&1 <<SQL &
\set VERBOSITY verbose
SET application_name='typed_waiter';
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SET statement_timeout='40s';
SELECT catalog.register_attribute_definition('revoked-type','Revoked','option',ARRAY['X']);
SQL
second=$!; wait_blocked typed_waiter typed_holder
wait "$first" || { cat "$tmp/holder"; exit 1; }
if wait "$second"; then cat "$tmp/waiter"; echo 'FAIL post-lock revoke admitted'; exit 1; fi
grep -q '42501:' "$tmp/waiter"
[[ "$(psql_ci -c "SELECT count(*) FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_key='revoked-type'")" == 0 ]]
psql_ci -c "INSERT INTO iam.role_grants(tenant_id,role_id,permission_key) VALUES('$tenant','$role','catalog.write')"
psql_ci <<'SQL'
SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.register_attribute_definition('revoked-type','Revoked','option',ARRAY['X']);
RESET SESSION AUTHORIZATION;
SQL
[[ "$(psql_ci -c "SELECT count(*) FROM catalog.attribute_definitions WHERE tenant_id='$tenant' AND attribute_key='revoked-type'")" == 1 ]]
echo "PASS actual blocked post-lock permission revoke and authorized retry"
