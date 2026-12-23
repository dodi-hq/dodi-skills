#!/usr/bin/env bash
# Arm and execute the deterministic clean-park protocol.
#
# Usage:
#   clean-park.sh begin <request.json>
#   clean-park.sh run <record>
#   clean-park.sh finish <record> --refresher-stopped
#   clean-park.sh status <record>
#   clean-park.sh interrupt <record> --reason <text> --workers-stopped [--refresher-stopped]
#
# A driver `lane-only` record parks one lane: ticket-scoped settle check, no
# finish, no refresher stop, and its interrupt needs no --refresher-stopped.
# A releasing driver record's begin is refused while another open claim of
# its run on the epic's children is not bound to an interrupted lane-only
# record of this session (KPR-797 § 11: park lanes 1..N-1, then release).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$here/clean-park.py" "$@"
