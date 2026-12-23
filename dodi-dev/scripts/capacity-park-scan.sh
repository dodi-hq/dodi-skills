#!/usr/bin/env bash
# Capacity-park band scanner. Computes park age and flap count for ONE epic from
# the durable data drive-epic's hard-gate park already writes — the epic's
# `pending-capacity` label plus its `Kind: CAPACITY_PARK` decision-register
# entries — and classifies the park into a digest band. Read-only; no new
# durable writes. reconcile-step.sh's digest renders the line (KPR-801 § 5); band
# arithmetic lives HERE, never re-derived in skill prose.
#
# Usage: capacity-park-scan.sh <epic-id> [--age-threshold-hours N] [--flap-window-hours W] [--flap-threshold K]
#        capacity-park-scan.sh classify <label_present yes|no> <age_h> <flap_count> <age_threshold_h> <flap_threshold>
#          -> prints none|self-healing|escalating; pure, no network, no
#             sourcing — the testable core.
# Defaults: N=24 (assumes one daily allowance-reset cycle — an operator-
#           confirmable parameter, never a baked literal), W=168 (7 days), K=3.
#
# Output (full flow): one TSV digest line
#   CAPACITY_PARK <epic-id> label=<yes|no> age_h=<n|-> flaps=<n>@<W>h gate=<gate|-> child=<child|-> band=<none|self-healing|escalating> remedy=<capacity|install|both|as-recorded|->
#   remedy= (KPR-801 § 8) is read from the newest park entry's `Routed line:`,
#   its `<rank>:<cli>:<model>@<effort>=<disposition>` candidates matched
#   exactly (not-reached ones aside): capacity when every disposition is
#   spaced or exhausted, install when every one is not-installed, both when
#   they are mixed; as-recorded for an old body with per-pool `... pool
#   disposition:` lines; - when no routed line reads (the generic "restore a
#   Frontier target" ask).
# Exit: 0 digest printed (band may be `none`); non-zero on error — 2 for
#       API/transport failure, 1 for a malformed/parse-failure response under
#       `set -e` — NEVER readable as "no parks"; the sweep escalates on any
#       non-zero exit, not on exit=2 specifically.
#
# Semantics pinned here (this script is the arithmetic's single home):
# - Recognition and fields are register-kind.sh's (KPR-797 § 1, the register's
#   one Kind rule): an entry is a CAPACITY_PARK entry when its only Kind field
#   is CAPACITY_PARK (any line, bold forms and later ` · ` segments included);
#   an entry with two Kind tokens, or one that opens a CAPACITY_PARK Kind label
#   in a shape the rule cannot read, is skipped with a `warning:` on stderr.
#   Gate / Child are D48's field shape (the first non-empty occurrence's first
#   word). This script keeps only the band arithmetic.
# - The label is the park predicate: entries with no label are re-park history
#   and classify to `none` (a cleared park must never render).
# - park age = now minus the newest entry's createdAt (negative clock skew
#   clamps to 0); flap count = entries with createdAt inside the trailing
#   flap window. Independent signals: `>=` escalates on both.
# - Degenerate case, decided: label present with ZERO entries (a park with no
#   recorded provenance — a defective write somewhere) emits age_h=-, gate=-,
#   child=-, band=escalating WITHOUT calling classify: missing provenance must
#   reach a human (the janitor's ambiguous-evidence posture — escalate, never
#   guess).
# - The register is read through the paged comment reader: no fixed window.
set -euo pipefail

# --- pure band decision (no network, no sourcing) — the testable core ---
_classify() {
  local label_present="${1:?classify: label_present}" age_h="${2:?classify: age_h}"
  local flap_count="${3:?classify: flap_count}" age_threshold_h="${4:?classify: age_threshold_h}"
  local flap_threshold="${5:?classify: flap_threshold}"
  # Label absent: not a park, whatever the history says.
  if [[ "$label_present" != "yes" ]]; then echo none; return 0; fi
  # Capture the python call's output BEFORE testing it: set -e does not fire
  # inside an `if` condition, and (( $(...) )) reads an EMPTY substitution as
  # false — so a raised ValueError (e.g. a non-numeric --age-threshold-hours)
  # would otherwise fall through to self-healing with exit 0, the exact
  # "never silent" violation this script exists to prevent.
  local verdict
  if ! verdict="$(python3 -c "print(1 if float('$age_h') >= float('$age_threshold_h') or int('$flap_count') >= int('$flap_threshold') else 0)" 2>&1)" \
      || [[ "$verdict" != "0" && "$verdict" != "1" ]]; then
    echo "capacity-park-scan: classify: bad input (age_h=$age_h flap_count=$flap_count age_threshold_h=$age_threshold_h flap_threshold=$flap_threshold): $verdict" >&2
    return 1
  fi
  if (( verdict )); then
    echo escalating
  else
    echo self-healing
  fi
}

# Test/inspection subcommand — dispatched BEFORE any sourcing so the pure core
# needs nothing on disk beside this file.
if [[ "${1:-}" == "classify" ]]; then
  shift
  _classify "$@"
  exit 0
fi

# Source-guarded (tests may pre-stub linear_gql; the shim-dir pattern drops a
# stub linear-api.sh beside a copy of this script).
if ! declare -F linear_gql >/dev/null 2>&1; then source "$(dirname "$0")/linear-api.sh"; fi

epic="${1:?usage: capacity-park-scan.sh <epic-id> [--age-threshold-hours N] [--flap-window-hours W] [--flap-threshold K]}"
shift
age_threshold_h=24
flap_window_h=168
flap_threshold=3
while [[ $# -gt 0 ]]; do
  case "$1" in
    --age-threshold-hours) age_threshold_h="${2:?--age-threshold-hours needs a value}"; shift 2 ;;
    --flap-window-hours)   flap_window_h="${2:?--flap-window-hours needs a value}"; shift 2 ;;
    --flap-threshold)      flap_threshold="${2:?--flap-threshold needs a value}"; shift 2 ;;
    *) echo "capacity-park-scan: unknown argument: $1" >&2; exit 2 ;;
  esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/linear-comments.sh"
# Each answer's bytes as sent (pre-PR r25, finding 1's class): a NUL is
# refused in the capture's pipe (lane_records.py relay), before $(...) could
# drop it and hand the gate another spelling (`pending-capa` NUL `city`).
labels_resp="$(LINEAR_API_VERBATIM=1 linear_gql 'query($id: String!) { issue(id: $id) { identifier labels(first: 250) { pageInfo { hasNextPage } nodes { name } } } }' "{\"id\": \"$epic\"}" \
  | python3 "$HERE/lane_records.py" relay "the label read")"
# The register through the one read gate (pre-PR r17, linear_issue_comments_strict):
# the whole read is validated before the header filter narrows it.
nodes="$(linear_issue_comments_strict "$epic" body '# Decision Register Entry')"
parks="$(bash "$HERE/register-kind.sh" capacity-of <<<"$nodes" | python3 "$HERE/lane_records.py" relay "the register-kind.sh capacity-of answer")"

# NOTE: heredoc lives inside a function, not inside $(...) — bash 3.2 (macOS
# /bin/bash) cannot parse a heredoc within command substitution when the body
# contains an ODD number of backticks. The function wrapper is what's
# load-bearing here (the claim.sh precedent).
_compute_facts() {
  RESP="$labels_resp" PARKS="$parks" NODES="$nodes" FLAP_WINDOW_H="$flap_window_h" HERE="$HERE" python3 <<'PY'
import json, os, re, sys
from datetime import datetime, timezone
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
# Pre-PR r16 (class H): every fact is read strictly (lane_records.loads and
# sound). The environment hands python an invalid UTF-8 byte as a lone
# surrogate, which json.loads accepts, so `pending-capacity` with an FF byte
# read as another label: the parked epic read as unparked (band=none). A byte
# that is no UTF-8, a lone surrogate or U+FFFD is a failed read (non-zero).
try:
    # Pre-PR r17: the one read gate (lane_records.gate, gate_env).
    data = lr.gate(os.environ["RESP"], "the label read")["data"]["issue"]
    parks_text = lr.gate_env("PARKS")
    reg = lr.gate(os.environ["NODES"], "the register read")["data"]["issue"]["comments"]["nodes"]
except ValueError as e:
    raise SystemExit("capacity-park-scan: an unreadable read: %s" % e)
# Pre-PR r4: every read the band decides on is read by its grammar; anything
# else exits non-zero (never readable as "no parks" or fewer flaps). A label
# page that is not the whole set is a partial read.
if data["labels"]["pageInfo"]["hasNextPage"] is not False:
    raise SystemExit("capacity-park-scan: a partial label read for the epic")
# Pre-PR r10: the node list is a list of objects, each name a non-empty
# string, or the read failed: `{}` iterated as no labels and a null name was
# no label, so a parked epic read as unparked (band=none, its alert gone).
label_nodes = data["labels"]["nodes"]
if not isinstance(label_nodes, list) or not all(
        isinstance(l, dict) and isinstance(l.get("name"), str) and l["name"].strip() for l in label_nodes):
    raise SystemExit("capacity-park-scan: an unreadable label node list for the epic")
labels = {l["name"] for l in label_nodes}
label_present = "yes" if "pending-capacity" in labels else "no"
window_h = float(os.environ["FLAP_WINDOW_H"])
now = datetime.now(timezone.utc)
def parse_ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00"))
# register-kind.sh capacity-of rows, oldest first: park=<createdAt> gate= child= run= id=
# register-kind.sh capacity-of's answer, by its grammar (epic-step.sh's
# gather reads it the same way): `park=` lines, then exactly one final
# `newest-gate=` line. A line outside it is a failed read, never skipped.
LINE = re.compile(r"park=(\S+) gate=(\S+) child=(\S+) run=(\S+) id=(\S+)")
lines = [l for l in parks_text.splitlines() if l.strip()]
if not lines or not re.fullmatch(r"newest-gate=\S+", lines[-1]):
    raise SystemExit("capacity-park-scan: an unreadable register-kind.sh capacity-of answer (no final newest-gate)")
entries = []
for l in lines[:-1]:
    m = LINE.fullmatch(l)
    if not m:
        raise SystemExit("capacity-park-scan: an unreadable register-kind.sh capacity-of line: %r" % l)
    entries.append(dict(zip(("park", "gate", "child", "run", "id"), m.groups())))
    parse_ts(entries[-1]["park"])
count = len(entries)
if count == 0:
    print(f"{label_present}\t0\t-\t0\t-\t-\t-")
    raise SystemExit
newest = entries[-1]
# KPR-801 § 8: the remedy, from the newest entry's routed line.
CAND = re.compile(r"[0-9]+:[^:\s]+:[^@\s]+@[^=\s]+=([a-z-]+)")
body = next((n.get("body") or "" for n in reg if n.get("id") == newest["id"]), "")
routed = [l.replace("`", "") for l in body.splitlines() if re.match(r"\s*(?:[-*+]\s+)?Routed line:", l)]
dis = set()
for line in routed[:1]:
    for tok in line.split():
        m = CAND.fullmatch(tok)
        if m and m.group(1) != "not-reached":
            dis.add(m.group(1))
if dis and dis <= {"spaced", "exhausted"}:
    remedy = "capacity"
elif dis and dis == {"not-installed"}:
    remedy = "install"
elif dis and dis <= {"spaced", "exhausted", "not-installed"}:
    remedy = "both"
elif not routed and re.search(r"(?m)^\s*(?:[-*+]\s+)?\S.*pool disposition:", body):
    remedy = "as-recorded"
else:
    remedy = "-"
age_h = (now - parse_ts(newest["park"])).total_seconds() / 3600
if age_h < 0:
    age_h = 0.0  # clock-skew clamp; the band falls to the flap signal
flaps = sum(1 for c in entries
            if (now - parse_ts(c["park"])).total_seconds() / 3600 <= window_h)
print(f"{label_present}\t{count}\t{age_h:.1f}\t{flaps}\t{newest['gate']}\t{newest['child']}\t{remedy}")
PY
}
facts="$(_compute_facts)"
IFS=$'\t' read -r label_present entry_count age_h flap_count gate child remedy <<<"$facts"

if [[ "$label_present" == "yes" && "$entry_count" == "0" ]]; then
  # Label without provenance: a defective write — escalate, never guess.
  band="escalating"
else
  band="$(_classify "$label_present" "$age_h" "$flap_count" "$age_threshold_h" "$flap_threshold")"
fi

printf 'CAPACITY_PARK\t%s\tlabel=%s\tage_h=%s\tflaps=%s@%sh\tgate=%s\tchild=%s\tband=%s\tremedy=%s\n' \
  "$epic" "$label_present" "$age_h" "$flap_count" "$flap_window_h" "$gate" "$child" "$band" "$remedy"
