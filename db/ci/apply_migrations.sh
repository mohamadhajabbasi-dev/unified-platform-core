#!/usr/bin/env bash
# Full clean migration sequence shared by independent disposable CI jobs.
set -euo pipefail
: "${PG_CONTAINER:?CI service container required}"
export LC_ALL=C
# An explicit terminal migration preserves historical acceptance contracts; default remains full latest schema.
[[ "$#" -le 1 ]]
last="${1:-}"
if [[ -n "$last" ]]; then
  [[ "$last" =~ ^[0-9]{4}_[a-z0-9_]+\.sql$ && -f "db/migrations/$last" ]]
fi
[[ "$(docker exec -i "$PG_CONTAINER" psql -X -qAt -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 -c "SELECT current_database()='upc_greenfield_test' AND to_regclass('core.tenants') IS NULL")" == t ]]
for migration in db/migrations/*.sql; do
  echo "Applying $migration"
  docker exec -i "$PG_CONTAINER" psql -X -U postgres -d upc_greenfield_test -v ON_ERROR_STOP=1 < "$migration"
  if [[ -n "$last" && "${migration##*/}" == "$last" ]]; then exit 0; fi
done
[[ -z "$last" ]]
