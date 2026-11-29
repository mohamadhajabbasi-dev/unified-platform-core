#!/usr/bin/env bash
# Execute the immutable BUILD-078 fixture against its verified historical schema.
# The full current-tree migration guard and current-schema writer test remain separate.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
export LC_ALL=C
root=$(git rev-parse --show-toplevel)
cd "$root"
baseline='cd70148a70ab9528b6d977b06b47db04f62a1696'
git cat-file -e "$baseline^{commit}"
git merge-base --is-ancestor "$baseline" HEAD
python3 db/check_migrations.py
mapfile -t migrations < <(git ls-tree -r --name-only "$baseline" -- db/migrations | grep -E '^db/migrations/[0-9]{4}_[a-z0-9_]+\.sql$')
mapfile -t tests < <(git ls-tree -r --name-only "$baseline" -- db/tests | grep -E '^db/tests/[0-9]{4}_[a-z0-9_]+\.sql$')
[[ "${#migrations[@]}" == 110 && "${#tests[@]}" == 110 ]]
paths=( "${migrations[@]}" "${tests[@]}" db/check_migrations.py db/tests/recovery/tenant_restore_rehearsal.sh )
# Refuse any modification or deletion of a historical input, even in the working tree.
git diff --exit-code "$baseline" -- "${paths[@]}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# No extra migration files, test copies or database instances are persisted in the repo.
git archive "$baseline" -- "${paths[@]}" | tar -x -C "$tmp"
(
 cd "$tmp"
 [[ "$(find db/migrations -maxdepth 1 -type f -name '*.sql' | wc -l)" == 110 ]]
 [[ "$(find db/tests -maxdepth 1 -type f -name '*.sql' | wc -l)" == 110 ]]
 python3 db/check_migrations.py
 bash db/tests/recovery/tenant_restore_rehearsal.sh
)
echo 'PASS immutable historical restore fixture: exact verified 110 migration/test pairs, original assertions and current-tree guard retained'
