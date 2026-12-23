#!/usr/bin/env bash
# KPR-796 pre-PR r6 — the command reader's adversarial matrix. Four rounds of
# review each found one more spelling or position of a merge invocation the
# reader missed (the last: a repository flag before `pr`, `gh -R X pr merge`);
# this matrix replaces those point fixes. gate2-matrix.py generates merge
# commands across the flag's spelling and position, the ref's form, the
# invocation prefix, the wrapper, the joiner and the invocation count, and
# checks --is-merge, --merge-target and the hook against gh's own reading (its
# docstring lists the axes and the properties). gh is stubbed; nothing touches
# the network.
# Pre-PR r7 adds a flag-value dimension (every value-taking flag, at every
# level, its value static or an expansion: an expansion makes the merge
# unreadable). Runs: the default is a seeded sample of 450 cases (CI, ~15 s on
# 10 cores); the FULL matrix (every case, 14,064; ~8 min on 10 cores):
#   KPR_GATE2_MATRIX=full /bin/bash dodi-dev/scripts/tests/test-hook-gate2-matrix.sh
# or in chunks (each ~4 min), KPR_GATE2_MATRIX_PART=1/2 then 2/2 beside it.
# KPR_GATE2_MATRIX_SEED=<n> draws another sample; MATRIX_JOBS=<n> sets the
# parallelism; GATE2_MATRIX_GATE=<path> runs it against another copy of the hook.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="${GATE2_MATRIX_GATE:-$HERE/../hook-gate2-guard.sh}"
/bin/bash -n "$GATE"

for name in $(compgen -e | grep -E '^(KPR_GATE2|DODI)_' || true); do
  [[ "$name" == KPR_GATE2_MATRIX* ]] || unset "$name"
done
FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT
mkdir "$FIX/bin" "$FIX/nogit"
# gh pr view [REF] --repo HOST/OWNER/NAME --json baseRefName,url: the base is
# main in acme/protected and an epic branch elsewhere; the URL is the asked repo's.
cat >"$FIX/bin/gh" <<'STUB'
#!/bin/bash
repo="" ref=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) repo="$2"; shift 2 ;;
    --json) shift 2 ;;
    pr|view) shift ;;
    *) ref="$1"; shift ;;
  esac
done
num=1
case "$ref" in
  */pull/*) num="${ref##*/pull/}" ;;
  ''|*[!0-9]*) ;;
  *) num="$ref" ;;
esac
base=epic/x
case "$repo" in */acme/protected) base=main ;; esac
printf '{"baseRefName":"%s","url":"https://%s/pull/%s"}\n' "$base" "$repo" "$num"
STUB
chmod +x "$FIX/bin/gh"

python3 "$HERE/gate2-matrix.py" "$GATE" "$FIX" "${KPR_GATE2_MATRIX:-sample}"
echo "hook gate2 matrix tests ok"
