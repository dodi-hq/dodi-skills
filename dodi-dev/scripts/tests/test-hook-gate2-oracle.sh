#!/usr/bin/env bash
# KPR-796 pre-PR r8 — the command reader's differential oracle: its word
# boundaries must be bash's. Pre-PR r8 found the lexer splitting words on
# literal CR, form-feed and vertical-tab bytes, which bash keeps inside a
# word, so the reader resolved one PR while bash merged another. gate2-oracle.py
# runs every gate2-matrix.py case and a byte-level fuzz (every control byte and
# 20 Unicode blanks, at each word boundary and inside each word, quoted and
# not, of four base merges) through the real /bin/bash, and the host's bash 5
# when installed, with a stub gh first on PATH that writes its argv as JSON
# (no network), and holds the hook's --merge-argv reading to it (its docstring
# lists the properties). Pre-PR r9 adds the second-parse contexts (heredocs,
# here-strings, pipes into a shell, bash -c, eval, aliases, functions, …) and
# property (3): a merge bash ran that the reader did not read word for word is
# marked (refused, or kept as a mention), never taken as read. Pre-PR r10 adds
# the run-text cases (a merge in text git, gh, printf, [[, a pager, a filter,
# an arithmetic expansion or a command-running variable runs); the driver
# ruling of 2026-10-16 places them, with alias, function and expansion-spelled
# merges, outside the textual gate (the hook header's threat model): (1) still
# holds for them, (2) and (3) are not asserted. Runs: the default is a seeded sample
# of 400 cases plus every context and run-text case (CI, ~12 s on 10 cores);
# the FULL run (every case, 22,920; ~6 min on 10 cores):
#   KPR_GATE2_ORACLE=full /bin/bash dodi-dev/scripts/tests/test-hook-gate2-oracle.sh
# or in chunks, KPR_GATE2_ORACLE_PART=k/n. GATE2_ORACLE_GATE=<path> runs it
# against another copy of the hook; KPR_GATE2_ORACLE_BASH5=none|<path> picks
# the second bash.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="${GATE2_ORACLE_GATE:-$HERE/../hook-gate2-guard.sh}"
/bin/bash -n "$GATE"

for name in $(compgen -e | grep -E '^(KPR_GATE2|DODI)_' || true); do
  [[ "$name" == KPR_GATE2_ORACLE* ]] || unset "$name"
done
FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT
mkdir "$FIX/bin" "$FIX/nogit" "$FIX/runs"
# the stub gh: its argv as one JSON file per call, exit 0, nothing else
PY="$(command -v python3)"
cat >"$FIX/bin/gh" <<STUB
#!$PY
import json, os, sys, time
d = os.environ.get("GATE2_ARGV_DIR")
if d:
    with open(os.path.join(d, "%020d-%d.json" % (time.time_ns(), os.getpid())), "w") as f:
        json.dump(sys.argv[1:], f)
STUB
chmod +x "$FIX/bin/gh"

python3 "$HERE/gate2-oracle.py" "$GATE" "$FIX" "${KPR_GATE2_ORACLE:-sample}"
echo "hook gate2 oracle tests ok"
