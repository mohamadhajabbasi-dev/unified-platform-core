#!/usr/bin/env bash
# Current-schema adapter for immutable historical restore fixtures.
# 0135 adds a following CHECK constraint; pg_dump now emits a comma on both
# old and re-parsed attribute_definitions_display_name_check lines.
# Preserve every assertion and full schema comparison; change only the two
# exact expected line terminators in a temporary copy, never the tracked input.
set -euo pipefail
export LC_ALL=C
[[ "${GITHUB_ACTIONS:-}" == true && "${PG_CONTAINER:-}" =~ ^[0-9a-f]{12,64}$ ]]
cd "$(git rev-parse --show-toplevel)"
[[ $# == 1 ]]
case "$1" in
 statement)
  src=db/tests/recovery/tenant_bank_statement_restore_rehearsal.sh
  hash=2f5adbd30566555d4cf9c0e563dc2e4e0cebd567 ;;
 encrypted)
  src=db/tests/recovery/tenant_bank_integrated_encrypted_restore.sh
  hash=9c39fcc43d85c85904dd7a2924720ee697609410 ;;
 *) exit 2 ;;
esac
[[ "$(git hash-object "$src")" == "$hash" ]]
[[ -f db/migrations/0135_catalog_option_retirement.sql ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$src" "$tmp/current.sh" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text(encoding="utf-8")
lines = source.splitlines(keepends=True)
prefix = '    "    CONSTRAINT attribute_definitions_display_name_check CHECK ('
indices = [i for i, line in enumerate(lines) if line.startswith(prefix)]
if len(indices) != 2 or indices[1] != indices[0] + 1:
    raise SystemExit("FAIL unexpected immutable comparator input")
before = lines.copy()
for i in indices:
    line = lines[i]
    suffix = '",\n' if line.endswith('",\n') else '"\n'
    if not line.endswith(suffix) or not line[:-len(suffix)].endswith(')))'):
        raise SystemExit("FAIL unexpected CHECK terminator")
    lines[i] = line[:-len(suffix)] + ',' + suffix
    if lines[i].replace(',' + suffix, suffix, 1) != before[i]:
        raise SystemExit("FAIL non-punctuation change")
if sum(a != b for a,b in zip(before, lines)) != 2:
    raise SystemExit("FAIL comparator delta count")
Path(sys.argv[2]).write_text(''.join(lines), encoding="utf-8")
print("PASS immutable restore fixture adapter: two exact expected lines gain comma; all predicates and assertions retained")
PY
bash -n "$tmp/current.sh"
bash "$tmp/current.sh"
[[ "$(git hash-object "$src")" == "$hash" ]]
