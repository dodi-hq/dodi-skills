#!/usr/bin/env bash
# plugin-release.sh — release dodi-dev (KPR-1075): take the version on
# origin/main to its dodi-dev-vX.Y.Z tag on origin, fast-forward the release
# checkout, and bring Claude Code, Codex and Grok Build to that version,
# reading each one back. A person runs it by hand, through the plugin-release
# skill or directly.
#
# Usage:
#   plugin-release.sh           the release
#   plugin-release.sh --check   the same preflight, then what a run would do;
#                               its only write is the fetch
#
# The run acts on the release checkout DODI_RELEASE_CHECKOUT names (absolute;
# default ~/.dodi-dev/release; no legacy fallback), never on this script's own
# location, so it runs from any copy: an installed plugin root it replaces,
# or a checkout at origin/main. The rules live in plugin_release.py.
#
# Exit: 0 everything is done (a run with nothing to do included); 1 a write
# step failed, a guard check held a step, or a runtime did not read back the
# target (steps already done stay done, and a re-run continues); 2 usage;
# 3 refused in preflight, nothing written beyond the fetch.
#
# exec, so bash reads nothing more of this file once the Python core starts;
# -I, so the core imports nothing from the directory the run may replace (nor
# reads any PYTHON* variable). CDPATH is cleared for the one cd, so the core
# is always the file beside this one, never a same-named directory elsewhere;
# -P, so the cd resolves the directory as the kernel does (`<dir>/link/..` is
# where the link leads) and never lexically.
# Every other outside value is checked at the core's input boundary.
set -euo pipefail
HERE="$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)"
exec python3 -I "$HERE/plugin_release.py" "$@"
