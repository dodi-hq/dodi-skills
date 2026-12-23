#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCAN="$HERE/../capacity-park-scan.sh"
bash -n "$SCAN"

# ---------- Unit: the pure classify subcommand (no network, no stubs) ----------
# classify args: <label_present yes|no> <age_h> <flap_count> <age_threshold_h> <flap_threshold>
cl() { bash "$SCAN" classify "$@"; }

# Label absent -> none, regardless of history (a cleared park must never render).
[[ "$(cl no 999 9 24 3)" == none ]] || { echo "FAIL label-absent" >&2; exit 1; }
# Age just under threshold, flap 1 -> self-healing.
[[ "$(cl yes 23.9 1 24 3)" == self-healing ]] || { echo "FAIL age-under" >&2; exit 1; }
# Age just over threshold -> escalating (boundary from both sides).
[[ "$(cl yes 24.1 1 24 3)" == escalating ]] || { echo "FAIL age-over" >&2; exit 1; }
# Age EXACTLY at threshold -> escalating (pins the >= boundary on the age signal).
[[ "$(cl yes 24 1 24 3)" == escalating ]] || { echo "FAIL age-at-threshold" >&2; exit 1; }
# Age well under, flaps AT threshold -> escalating (flap signal fires independently).
[[ "$(cl yes 1 3 24 3)" == escalating ]] || { echo "FAIL flap-at-threshold" >&2; exit 1; }
# Flaps one below threshold -> self-healing.
[[ "$(cl yes 1 2 24 3)" == self-healing ]] || { echo "FAIL flap-below" >&2; exit 1; }
# Non-default thresholds flip a band the defaults would classify differently:
[[ "$(cl yes 10 1 24 3)" == self-healing ]] || { echo "FAIL nondefault-baseline" >&2; exit 1; }
[[ "$(cl yes 10 1 8 3)" == escalating ]] || { echo "FAIL nondefault-age" >&2; exit 1; }
[[ "$(cl yes 1 2 24 2)" == escalating ]] || { echo "FAIL nondefault-flap" >&2; exit 1; }
# Non-numeric threshold (e.g. a malformed --age-threshold-hours) -> fail
# loudly (non-zero exit), never silently fall through to self-healing.
set +e
cl yes 200 0 24h 3 >/dev/null 2>&1; rc=$?
set -e
[[ "$rc" -ne 0 ]] || { echo "FAIL non-numeric-threshold exit: got 0" >&2; exit 1; }

# ---------- Integration: full flow over a stubbed linear-api.sh ----------
# Shim-dir pattern (test-claim-liveness precedent): a mktemp dir holds a copy of
# capacity-park-scan.sh plus a stub linear-api.sh, so the script's
# $(dirname "$0")-relative source guard resolves to the stub. Fixtures are
# built by python (real timestamps relative to now; backticks via chr(96)).
#
# make_fixture <out.json> <labels-csv|-> <entry-spec>...
#   entry-spec: <kind>:<hours-ago>[:<gate>:<child>]   kind in CAPACITY_PARK|CAPACITY_PARK_BT|
#     CAPACITY_PARK_SPLIT|CAPACITY_PARK_BADHEAD|VERDICT_QUOTE|VERDICT_CANON|MODE|FABLE_MAKEUP|NOISE
#   CAPACITY_PARK_BT writes the kind line fully backtick-wrapped (template code-span form).
#   CAPACITY_PARK_SPLIT: bulleted bare `Kind: CAPACITY_PARK` header; Gate/Child on
#     their own bullet lines, below prose that names "Gate:" mid-sentence.
#   CAPACITY_PARK_BADHEAD: header opens Kind: CAPACITY_PARK in an unreadable shape.
#   VERDICT_QUOTE / VERDICT_CANON: coherence-verdict entries (no Kind on the
#     header line) that quote the CAPACITY_PARK template line / canon text below.
make_fixture() {
  local out="$1" labels="$2"; shift 2
  OUT="$out" LABELS="$labels" SPECS="$*" python3 <<'PY'
import json, os
from datetime import datetime, timedelta, timezone
BT = chr(96)
now = datetime.now(timezone.utc)
def iso(hours_ago):
    return (now - timedelta(hours=float(hours_ago))).strftime("%Y-%m-%dT%H:%M:%S.000Z")
labels = [] if os.environ["LABELS"] == "-" else os.environ["LABELS"].split(",")
nodes = []
for spec in os.environ["SPECS"].split():
    parts = spec.split(":")
    kind, hours = parts[0], parts[1]
    gate = parts[2] if len(parts) > 2 else "spec-authoring"
    child = parts[3] if len(parts) > 3 else "DOD-9"
    if kind == "NOISE":
        body = "# Lane Checkpoint\n\nnot a register entry"
    elif kind == "CAPACITY_PARK":
        body = ("# Decision Register Entry\n\n"
                f"Kind: CAPACITY_PARK {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}\n\n"
                f"## Session\n\n- Run id: {BT}sridX{BT}")
    elif kind == "CAPACITY_PARK_BT":
        body = ("# Decision Register Entry\n\n"
                f"{BT}Kind: CAPACITY_PARK{BT} {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}\n\n"
                f"## Session\n\n- Run id: {BT}sridX{BT}")
    elif kind == "CAPACITY_PARK_SPLIT":
        body = ("# Decision Register Entry\n\n"
                f"- {BT}Kind: CAPACITY_PARK{BT}\n"
                f"- Blocked work scope: the Gate: {BT}decoy-gate{BT} work, Child: {BT}DOD-0{BT}\n"
                f"- Gate: {BT}{gate}{BT}\n- Child: {BT}{child}{BT}\n")
    elif kind == "CAPACITY_PARK_BADHEAD":
        body = ("# Decision Register Entry\n\n"
                f"Kind: CAPACITY_PARK (wait) {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}\n")
    elif kind == "VERDICT_QUOTE":
        body = ("# Decision Register Entry\n\n"
                f"Child: {BT}DOD-5{BT} {chr(183)} Merge SHA: {BT}abc123{BT}\n\n"
                "## Verdict\n\nALIGNED\n\n## Decisions Recorded\n\n"
                "- The template's park line, quoted verbatim:\n"
                f"- {BT}Kind: CAPACITY_PARK{BT} {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}\n"
                "Kind: CAPACITY_PARK\n")
    elif kind == "VERDICT_CANON":
        body = ("# Decision Register Entry\n\n"
                f"Child: {BT}DOD-5{BT} {chr(183)} Merge SHA: {BT}def456{BT}\n\n"
                "## Canon Summary\n\n"
                f"Kind: CAPACITY_PARK {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}"
                " entries record the routed line.\n")
    elif kind == "CAPACITY_PARK_BOLD":
        body = ("# Decision Register Entry\n\n"
                f"**Kind:** CAPACITY_PARK {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}\n")
    elif kind == "CAPACITY_PARK_LINE3":
        body = ("# Decision Register Entry\n\n"
                f"Epic: {BT}EPIC-1{BT}\n"
                f"Kind: CAPACITY_PARK\n- Gate: {BT}{gate}{BT}\n- Child: {BT}{child}{BT}\n")
    elif kind == "CAPACITY_PARK_TWO":
        body = ("# Decision Register Entry\n\n"
                f"Kind: CAPACITY_PARK {chr(183)} Kind: MODE {chr(183)} Gate: {BT}{gate}{BT} {chr(183)} Child: {BT}{child}{BT}\n")
    elif kind == "VERDICT_MIDSENTENCE":
        body = ("# Decision Register Entry\n\n"
                f"Child: {BT}DOD-5{BT} {chr(183)} Merge SHA: {BT}abc123{BT}\n\n"
                "## Verdict\n\nALIGNED\n\n## Decisions Recorded\n\n"
                f"- The template's park line, {BT}Kind: CAPACITY_PARK{BT} {chr(183)} Gate: {BT}{gate}{BT}, is quoted here.\n")
    else:  # MODE / FABLE_MAKEUP
        body = ("# Decision Register Entry\n\n"
                f"Kind: {parts[0]} {chr(183)} Gate: {BT}other-gate{BT} {chr(183)} Merge SHA: {BT}abc123{BT}\n\n"
                f"## Session\n\n- Run id: {BT}sridX{BT}")
    nodes.append({"id": "c%d" % len(nodes), "createdAt": iso(hours), "body": body})
# One answer serves every query the scan sends: the label read and the paged
# comment reader's pages (one page, hasNextPage false).
doc = {"data": {"issue": {"id": "uuid-EPIC-1", "identifier": "EPIC-1",
                          "labels": {"nodes": [{"name": n} for n in labels],
                                     "pageInfo": {"hasNextPage": bool(os.environ.get("LABELS_NEXT"))}},
                          "comments": {"nodes": nodes, "pageInfo": {"hasNextPage": False, "endCursor": None}}}}}
open(os.environ["OUT"], "w").write(json.dumps(doc))
PY
}

# run_scan <fixture.json|FAIL> [extra scan args...] — prints the digest line,
# returns the scan's exit code. FAIL installs a stub whose linear_gql fails
# (transport error), per the linear-api.sh exit-2 contract.
run_scan() {
  local fixture="$1"; shift
  local shim; shim="$(mktemp -d)"
  cp "$SCAN" "$shim/capacity-park-scan.sh"
  # KPR-797 § 1: recognition and fields are register-kind.sh's, over the paged reader.
  cp "$HERE/../register-kind.sh" "$HERE/../register_kind.py" "$HERE/../linear-comments.sh" "$HERE/../lane_records.py" "$shim/"
  # RK_STUB: register-kind.sh answers exactly this text, exit 0 (KPR-797 pre-PR r4).
  if [[ -n "${RK_STUB:-}" ]]; then
    printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s\\n" "$RK_STUB"\n' >"$shim/register-kind.sh"
  fi
  if [[ "$fixture" == "FAIL" ]]; then
    printf '%s\n' 'linear_gql() { echo "linear-api: transport error" >&2; return 2; }' >"$shim/linear-api.sh"
  else
    cp "$fixture" "$shim/fixture.json"
    printf '%s\n' "linear_gql() { cat \"$shim/fixture.json\"; }" >"$shim/linear-api.sh"
  fi
  local out rc
  set +e
  out="$(bash "$shim/capacity-park-scan.sh" EPIC-1 "$@" 2>&1)"; rc=$?
  set -e
  rm -rf "$shim"
  printf '%s\n' "$out"
  return "$rc"
}

fx="$(mktemp -d)"

# (1) Label + one 2h-old park: Gate:/Child: land VERBATIM; band self-healing.
make_fixture "$fx/one.json" pending-capacity "CAPACITY_PARK:2:spec-review-final:DOD-1299"
out="$(run_scan "$fx/one.json")"
grep -q $'gate=spec-review-final\tchild=DOD-1299' <<<"$out" || { echo "FAIL verbatim gate/child: $out" >&2; exit 1; }
grep -q 'band=self-healing' <<<"$out" || { echo "FAIL one-park band: $out" >&2; exit 1; }
grep -q 'label=yes' <<<"$out" || { echo "FAIL one-park label: $out" >&2; exit 1; }

# (2) Three entries inside the 168h window + one outside -> flaps=3 (not 4),
#     and the flap signal alone escalates (newest is 2h old). One in-window
#     entry uses the fully backtick-wrapped kind line (template code-span form).
make_fixture "$fx/flap.json" pending-capacity \
  "CAPACITY_PARK:2:g1:c1" "CAPACITY_PARK_BT:50:g2:c2" "CAPACITY_PARK:100:g3:c3" "CAPACITY_PARK:200:g4:c4"
out="$(run_scan "$fx/flap.json")"
grep -q 'flaps=3@168h' <<<"$out" || { echo "FAIL flap window count: $out" >&2; exit 1; }
grep -q 'band=escalating' <<<"$out" || { echo "FAIL flap escalation: $out" >&2; exit 1; }
grep -q $'gate=g1\tchild=c1' <<<"$out" || { echo "FAIL newest-entry provenance: $out" >&2; exit 1; }

# (3) Newest comment is Kind: MODE / FABLE_MAKEUP -> contributes NOTHING:
#     age comes from the 30h-old CAPACITY_PARK (escalating on age), flaps=1,
#     provenance from the park entry, not the make-up entry.
make_fixture "$fx/kinds.json" pending-capacity \
  "FABLE_MAKEUP:1" "MODE:1" "NOISE:1" "CAPACITY_PARK:30:hard-gate:DOD-7"
out="$(run_scan "$fx/kinds.json")"
grep -q 'flaps=1@168h' <<<"$out" || { echo "FAIL kind discrimination flaps: $out" >&2; exit 1; }
grep -qE 'age_h=(29|30|31)\.[0-9]' <<<"$out" || { echo "FAIL kind discrimination age: $out" >&2; exit 1; }
grep -q 'band=escalating' <<<"$out" || { echo "FAIL steady-age escalation: $out" >&2; exit 1; }
grep -q $'gate=hard-gate\tchild=DOD-7' <<<"$out" || { echo "FAIL kind provenance: $out" >&2; exit 1; }

# (4) Entries but NO label -> band=none (re-park history must never render).
make_fixture "$fx/nolabel.json" - "CAPACITY_PARK:2:g:c"
out="$(run_scan "$fx/nolabel.json")"
grep -q 'band=none' <<<"$out" || { echo "FAIL no-label none: $out" >&2; exit 1; }
grep -q 'label=no' <<<"$out" || { echo "FAIL no-label field: $out" >&2; exit 1; }

# (5) Label but ZERO entries (defective write) -> escalating with '-' provenance.
make_fixture "$fx/noentry.json" pending-capacity "NOISE:1"
out="$(run_scan "$fx/noentry.json")"
grep -q $'age_h=-\tflaps=0@168h\tgate=-\tchild=-\tband=escalating' <<<"$out" || { echo "FAIL label-without-entry: $out" >&2; exit 1; }

# (6) Non-default thresholds are honored end-to-end: the 2h/1-flap park that is
#     self-healing under defaults escalates under --age-threshold-hours 1.
out="$(run_scan "$fx/one.json" --age-threshold-hours 1)"
grep -q 'band=escalating' <<<"$out" || { echo "FAIL threshold parameter: $out" >&2; exit 1; }

# (7) API failure -> non-zero exit, distinguishable from a clean none.
set +e
out="$(run_scan FAIL)"; rc=$?
set -e
[[ "$rc" -ne 0 ]] || { echo "FAIL api-failure exit: got 0 :: $out" >&2; exit 1; }
if grep -q 'band=' <<<"$out"; then echo "FAIL api-failure printed a band: $out" >&2; exit 1; fi

# (8) Clock skew: a future createdAt clamps age to 0; band falls to the flap
#     signal (self-healing at 1 flap).
make_fixture "$fx/skew.json" pending-capacity "CAPACITY_PARK:-5:g:c"
out="$(run_scan "$fx/skew.json")"
grep -q 'age_h=0.0' <<<"$out" || { echo "FAIL skew clamp: $out" >&2; exit 1; }
grep -q 'band=self-healing' <<<"$out" || { echo "FAIL skew band: $out" >&2; exit 1; }

# (9) The one Kind rule (KPR-797 § 1, decided "read"): a coherence-verdict
#     entry quoting the CAPACITY_PARK line as a field segment of its own
#     (VERDICT_QUOTE's bare `Kind: CAPACITY_PARK` line, VERDICT_CANON's opening
#     segment) carries a Kind field, so D99 already reads it as a non-verdict;
#     the scanner now reads it as a park too, never silently absent. Before
#     KPR-797 the header-anchored scanner skipped both.
make_fixture "$fx/verdict.json" pending-capacity "VERDICT_QUOTE:1:fake-gate:DOD-66" "VERDICT_CANON:2:fake-gate:DOD-66"
out="$(run_scan "$fx/verdict.json")"
grep -q $'flaps=2@168h\tgate=fake-gate\tchild=DOD-5' <<<"$out" || { echo "FAIL a Kind-field quote is read as a park (§ 1): $out" >&2; exit 1; }
#     A quote mid-sentence is no Kind field: it stays a verdict, never a park,
#     and never displaces a real park's age or provenance.
make_fixture "$fx/verdict2.json" pending-capacity "VERDICT_MIDSENTENCE:1:fake-gate:DOD-66" "CAPACITY_PARK:30:hard-gate:DOD-7"
out="$(run_scan "$fx/verdict2.json")"
grep -q 'flaps=1@168h' <<<"$out" || { echo "FAIL verdict quote flaps: $out" >&2; exit 1; }
grep -qE 'age_h=(29|30|31)\.[0-9]' <<<"$out" || { echo "FAIL verdict quote age: $out" >&2; exit 1; }
grep -q $'gate=hard-gate\tchild=DOD-7' <<<"$out" || { echo "FAIL verdict quote provenance: $out" >&2; exit 1; }
if grep -q 'warning:' <<<"$out"; then echo "FAIL a mid-sentence quote warned: $out" >&2; exit 1; fi

# (9b) The older shapes are now read (KPR-797 § 1): a bold header and a Kind on
#      line 3; an entry with two Kind tokens is skipped with a warning.
make_fixture "$fx/older.json" pending-capacity "CAPACITY_PARK_BOLD:3:bold-gate:DOD-21" "CAPACITY_PARK_LINE3:2:line3-gate:DOD-22"
out="$(run_scan "$fx/older.json")"
grep -q $'flaps=2@168h\tgate=line3-gate\tchild=DOD-22' <<<"$out" || { echo "FAIL older shapes read: $out" >&2; exit 1; }
make_fixture "$fx/bold.json" pending-capacity "CAPACITY_PARK_BOLD:3:bold-gate:DOD-21"
out="$(run_scan "$fx/bold.json")"
grep -q $'flaps=1@168h\tgate=bold-gate\tchild=DOD-21' <<<"$out" || { echo "FAIL the bold header read: $out" >&2; exit 1; }
make_fixture "$fx/two.json" pending-capacity "CAPACITY_PARK_TWO:1:two-gate:DOD-23" "CAPACITY_PARK:5:g5:c5"
out="$(run_scan "$fx/two.json")"
grep -q 'warning: skipped CAPACITY_PARK entry' <<<"$out" || { echo "FAIL two-token warning: $out" >&2; exit 1; }
grep -q $'flaps=1@168h\tgate=g5\tchild=c5' <<<"$out" || { echo "FAIL two-token entry counted: $out" >&2; exit 1; }

# (10) Fields come from field-shaped lines only: a bulleted bare header with
#      Gate/Child on their own bullets reads them, ignoring the prose decoy.
make_fixture "$fx/split.json" pending-capacity "CAPACITY_PARK_SPLIT:2:spec-review:DOD-11"
out="$(run_scan "$fx/split.json")"
grep -q 'flaps=1@168h' <<<"$out" || { echo "FAIL split-header recognised: $out" >&2; exit 1; }
grep -q $'gate=spec-review\tchild=DOD-11' <<<"$out" || { echo "FAIL field-shaped lines: $out" >&2; exit 1; }

# (11) A header opening Kind: CAPACITY_PARK in an unreadable shape is skipped
#      with a warning, never silently.
make_fixture "$fx/badhead.json" pending-capacity "CAPACITY_PARK_BADHEAD:2:g:c"
out="$(run_scan "$fx/badhead.json")"
grep -q 'warning: skipped CAPACITY_PARK entry' <<<"$out" || { echo "FAIL bad-header warning: $out" >&2; exit 1; }
grep -q $'flaps=0@168h\tgate=-\tchild=-\tband=escalating' <<<"$out" || { echo "FAIL bad-header counted: $out" >&2; exit 1; }

# Pre-PR r4: the band is never built from a partial read. A register-kind.sh
# capacity-of answer outside its grammar (a stray line, no final newest-gate,
# a park whose time does not read), or a label page that is not the whole set,
# exits non-zero with no digest (the old reading skipped the stray line and
# counted fewer flaps: self-healing where the parks escalate).
make_fixture "$fx/stub.json" pending-capacity "NOISE:1"
P1="park=$(python3 -c 'from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))') gate=g child=c run=r id=i1"
while IFS='|' read -r label stub; do
  [[ -n "$label" ]] || continue
  stub="${stub//\\n/$'\n'}"
  set +e
  out="$(RK_STUB="$stub" run_scan "$fx/stub.json")"; rc=$?
  set -e
  [[ "$rc" -ne 0 ]] && ! grep -q '^CAPACITY_PARK' <<<"$out" || { echo "FAIL r4 capacity-of, $label: rc=$rc $out" >&2; exit 1; }
done <<ROWS
a stray line beside a park|$P1\ngarbage\nnewest-gate=g
a park line missing a field|park=2026-10-01T00:00:00Z gate=g child=c\nnewest-gate=g
no final newest-gate|$P1
an empty answer (one blank line)| 
a park whose time does not read|park=yesterday gate=g child=c run=r id=i1\nnewest-gate=g
ROWS
# ...and the well-formed answer still reads.
out="$(RK_STUB="$P1"$'\n'"newest-gate=g" run_scan "$fx/stub.json")" || { echo "FAIL r4 capacity-of well-formed: $out" >&2; exit 1; }
grep -q $'flaps=1@168h\tgate=g\tchild=c' <<<"$out" || { echo "FAIL r4 capacity-of well-formed: $out" >&2; exit 1; }
LABELS_NEXT=1 make_fixture "$fx/labels-next.json" pending-capacity "CAPACITY_PARK:2:g:c"
set +e
out="$(run_scan "$fx/labels-next.json")"; rc=$?
set -e
[[ "$rc" -ne 0 ]] && ! grep -q '^CAPACITY_PARK' <<<"$out" || { echo "FAIL r4 partial label read: rc=$rc $out" >&2; exit 1; }
# Pre-PR r10 (class E): the label read is read by its shape. A node list that
# is not a list, a node that is not an object, and a label name that is not a
# non-empty string are a failed read (non-zero, no digest), never "no
# pending-capacity label" (revert: band=none, the parked epic's alert
# suppressed).
make_fixture "$fx/labels-shape.json" pending-capacity "CAPACITY_PARK:2:g:c"
while IFS='|' read -r label expr; do
  [[ -n "$label" ]] || continue
  EXPR="$expr" python3 - "$fx/labels-shape.json" "$fx/labels-bad.json" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1]))
d["data"]["issue"]["labels"]["nodes"] = json.loads(os.environ["EXPR"])
json.dump(d, open(sys.argv[2], "w"))
PY
  set +e
  out="$(run_scan "$fx/labels-bad.json")"; rc=$?
  set -e
  [[ "$rc" -ne 0 ]] && ! grep -q '^CAPACITY_PARK' <<<"$out" || { echo "FAIL r10 label shape, $label: rc=$rc $out" >&2; exit 1; }
done <<ROWS
nodes an object|{}
nodes null|null
nodes a string|"pending-capacity"
a node that is not an object|["pending-capacity"]
a node with a null name|[{"name": null}]
a node with no name|[{}]
a node with an empty name|[{"name": ""}]
a node with a numeric name|[{"name": 7}]
an unreadable node beside the label|[{"name": "pending-capacity"}, {"name": null}]
ROWS
# ... and a readable label set without the label is still a readable "no".
make_fixture "$fx/labels-other.json" other-label "CAPACITY_PARK:2:g:c"
out="$(run_scan "$fx/labels-other.json")" || { echo "FAIL r10 a readable label set: $out" >&2; exit 1; }
grep -q $'label=no\t.*band=none' <<<"$out" || { echo "FAIL r10 a readable label set: $out" >&2; exit 1; }

# Pre-PR r16 (class H), the reviewer's repro: the label read is decoded
# strictly. The environment hands python an invalid UTF-8 byte as a lone
# surrogate, which json.loads accepts, so `pending-capacity` followed by an
# FF byte read as another label: the parked epic read label=no, band=none, its
# alert suppressed (exit 0). A byte that is no UTF-8, a JSON escape naming a
# lone surrogate and U+FFFD are each a failed read: non-zero, no digest. The
# comment pages stay clean, so the label read alone carries the fault.
run_scan_garbled() {  # <fixture.json> <from> <to (printf %b)>
  local shim; shim="$(mktemp -d)"
  cp "$SCAN" "$shim/capacity-park-scan.sh"
  cp "$HERE/../register-kind.sh" "$HERE/../register_kind.py" "$HERE/../linear-comments.sh" "$HERE/../lane_records.py" "$shim/"
  cp "$1" "$shim/fixture.json"
  python3 - "$shim/fixture.json" "$shim/garbled.json" "$2" "$(printf '%b' "$3" | od -An -tx1 | tr -d ' \n')" <<'PY'
import sys
src, dst, old, new = sys.argv[1:]
open(dst, "wb").write(open(src, "rb").read().replace(old.encode(), bytes.fromhex(new)))
PY
  cat >"$shim/linear-api.sh" <<STUB
linear_gql() { case "\$1" in *"labels(first: 250)"*) cat "$shim/garbled.json" ;; *) cat "$shim/fixture.json" ;; esac; }
STUB
  local out rc
  set +e
  out="$(bash "$shim/capacity-park-scan.sh" EPIC-1 2>&1)"; rc=$?
  set -e
  rm -rf "$shim"
  printf '%s\n' "$out"
  return "$rc"
}
make_fixture "$fx/r16.json" pending-capacity "CAPACITY_PARK:2:g:c"
out="$(run_scan_garbled "$fx/r16.json" '"pending-capacity"' '"pending-capacity"')" \
  || { echo "FAIL r16 control: the garbling stub passes a clean read: $out" >&2; exit 1; }
grep -q $'label=yes\t' <<<"$out" || { echo "FAIL r16 control: label=yes: $out" >&2; exit 1; }
while IFS='|' read -r label to; do
  [[ -n "$label" ]] || continue
  set +e
  out="$(run_scan_garbled "$fx/r16.json" '"pending-capacity"' "$to")"; rc=$?
  set -e
  [[ "$rc" -ne 0 ]] && ! grep -q '^CAPACITY_PARK' <<<"$out" || { echo "FAIL r16 label, $label: rc=$rc $out" >&2; exit 1; }
done <<ROWS
an FF byte after the label (the reviewer's repro)|"pending-capacity\xff"
an FF byte inside the label|"pending-\xffcapacity"
a truncated character after the label|"pending-capacity\xe2\x82"
a lone-surrogate escape after the label|"pending-capacity\\\\udcff"
U+FFFD after the label|"pending-capacity\xef\xbf\xbd"
ROWS

# KPR-801 § 8: remedy= from the newest park entry's routed line, matched
# exactly; an old per-pool body reads as-recorded; no routed line reads `-`.
remedy_fixture() {  # $1 out, $2 the extra body lines (python string literal)
  OUT="$1" EXTRA="$2" python3 - <<'PY2'
import json, os
from datetime import datetime, timedelta, timezone
BT = chr(96)
iso = lambda h: (datetime.now(timezone.utc) - timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
old = {"id": "c0", "createdAt": iso(5), "body": "# Decision Register Entry\n\nKind: CAPACITY_PARK\n- Gate: " + BT + "g" + BT +
       "\n- Child: " + BT + "DOD-1" + BT + "\n- Routed line: " + BT + "ai-dispatch: routed decision=exhausted run_id=r0 retry_at=- 1:claude:fable@high=not-installed" + BT + "\n"}
new = {"id": "c1", "createdAt": iso(2), "body": "# Decision Register Entry\n\nKind: CAPACITY_PARK\n- Gate: " + BT + "g" + BT +
       "\n- Child: " + BT + "DOD-1" + BT + "\n" + os.environ["EXTRA"].replace("\\n", "\n")}
doc = {"data": {"issue": {"id": "uuid-EPIC-1", "identifier": "EPIC-1",
                          "labels": {"nodes": [{"name": "pending-capacity"}], "pageInfo": {"hasNextPage": False}},
                          "comments": {"nodes": [old, new], "pageInfo": {"hasNextPage": False, "endCursor": None}}}}}
open(os.environ["OUT"], "w").write(json.dumps(doc))
PY2
}
R='- Routed line: `ai-dispatch: routed decision=%s run_id=r1 retry_at=- %s`'
while IFS='|' read -r want extra; do
  [[ -n "$want" ]] || continue
  remedy_fixture "$fx/remedy.json" "$extra"
  out="$(run_scan "$fx/remedy.json")"
  [[ "$out" == *$'\tremedy='"$want" ]] || { echo "FAIL remedy=$want for $extra: $out" >&2; exit 1; }
done <<ROWS
capacity|$(printf -- "$R" wait '1:claude:fable@high=spaced 2:codex:astra@high=exhausted 3:grok:grok@xhigh=not-reached')
capacity|$(printf -- "$R" exhausted '1:claude:fable@high=exhausted')
install|$(printf -- "$R" exhausted '1:claude:fable@high=not-installed 2:codex:astra@high=not-installed')
both|$(printf -- "$R" exhausted '1:claude:fable@high=exhausted 2:codex:astra@high=not-installed')
-|$(printf -- "$R" exhausted '1:claude:fable@high=unheard-of')
-|$(printf -- "$R" exhausted 'no candidates')
-|- Next action: wait
as-recorded|- Fable / claude-pool disposition: exhausted\n- Astra / openai-pool disposition: not installed
ROWS
# With no entry, remedy is `-`; the existing fields and band are unchanged.
make_fixture "$fx/none.json" pending-capacity
out="$(run_scan "$fx/none.json")"
[[ "$out" == *$'\tband=escalating\tremedy=-' ]] || { echo "FAIL remedy with no entry: $out" >&2; exit 1; }

rm -rf "$fx"
echo "capacity park scan tests ok"
