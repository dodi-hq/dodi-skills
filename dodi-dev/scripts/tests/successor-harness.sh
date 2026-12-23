# shellcheck shell=bash
# Shared offline harness for the successor tests (sourced, never run).
#
# - HOME is a temporary directory, so every successor state path
#   (~/.keepur/successors/...) lands inside it and the operator's real state is
#   never touched.
# - A shim directory holds copies of the real scripts (the successor scripts,
#   and the ticket-claim and reap scripts) beside a stub linear-api.sh whose
#   linear_gql answers from fixtures/fake-linear.py over one JSON state file
#   (the shim-dir pattern of test-capacity-park-scan.sh), so driver-claim.sh
#   and successor.sh see the same durable fake.
# - SUCCESSOR_NOW is the fake clock (epoch seconds) for the local records and
#   the fake's createdAt stamps.
SH_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH_FAKE="$SH_SRC/tests/fixtures/fake-linear.py"

sh_fail() { echo "FAIL $*" >&2; exit 1; }

sh_setup() {
  SH_TMP="$(mktemp -d)"
  export HOME="$SH_TMP/home"; mkdir -p "$HOME"
  SH_SHIM="$SH_TMP/shim"; SH_LOG="$SH_TMP/calls"
  mkdir -p "$SH_SHIM" "$SH_LOG"
  local f
  for f in successor.sh driver-claim.sh linear-comments.sh heartbeat.sh epic-tree.sh tree-step.sh \
           register_kind.py origin_binding.py register-kind.sh lane_records.py claim.sh release-claim.sh reap-workers.sh comment-species.sh \
           strict_path.py; do
    [[ -f "$SH_SRC/$f" ]] && cp "$SH_SRC/$f" "$SH_SHIM/$f"
  done
  export FAKE_LINEAR_STATE="$SH_TMP/linear.json"
  cat >"$SH_SHIM/linear-api.sh" <<STUB
linear_gql() { python3 "$SH_FAKE" "\$FAKE_LINEAR_STATE" "\$1" "\${2:-}"; }
STUB
  export LINEAR_API_KEY="lin_api_TESTKEYVALUE_must_never_leak"
  unset DRIVER_CLAIMS_TSV DRIVER_ALL_CLAIMS_TSV   # a test run inside a session stays offline-clean
  SH_T0=1791374400   # 2026-10-07T12:00:00Z
  export SUCCESSOR_NOW="$SH_T0"
  SUCC="$SH_SHIM/successor.sh"; DCS="$SH_SHIM/driver-claim.sh"
  SUCC_HOME="$HOME/.keepur/successors"
  sh_linear_init KPR-1
  trap 'sh_teardown' EXIT
}

# Every process this run started has this run's temp dir in its argv: end
# them by that, never by a recorded pid.
sh_teardown() {
  pkill -KILL -f -- "$SH_TMP" 2>/dev/null || true
  /bin/rm -rf "$SH_TMP"
}

# sh_linear_init <identifier>... : a fresh fake with these epics (team t1,
# started); the key in use belongs to the automation identity usr-automation.
sh_linear_init() {
  python3 - "$FAKE_LINEAR_STATE" "$@" <<'PY'
import json, sys
issues = {i: {"uuid": "u-" + i, "identifier": i, "url": "https://linear.app/k/issue/" + i,
              "state": "started", "team": "t1", "labels": [], "comments": []} for i in sys.argv[2:]}
json.dump({"issues": issues, "labels": {}, "seq": 0, "fail": [], "faults": [], "viewer": "usr-automation", "hooks": []}, open(sys.argv[1], "w"))
PY
  : >"$FAKE_LINEAR_STATE.log"
}

sh_iso() { python3 -c 'import sys,datetime; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))' "$1"; }

# sh_edit '<python using st>' : mutate the fake's state.
sh_edit() {
  python3 - "$FAKE_LINEAR_STATE" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
exec(sys.argv[2])
json.dump(st, open(sys.argv[1], "w"))
PY
}

# sh_claim <issue> <srid> <open|stale|exit-state> <created-epoch> : a driver
# claim written before KPR-869 (no Origin line: it reads as operator).
sh_claim() {
  local refreshed
  if [[ "$3" == stale ]]; then refreshed="2000-01-01T00:00:00Z"; else refreshed="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; fi
  local state="$3"; [[ "$state" == stale ]] && state=open
  sh_comment "$1" "$(sh_iso "$4")" "# Driver Claim

Epic: \`u-$1\`

## Claim

- Session run id: \`$2\`
- Refreshed at: \`$refreshed\`

## Exit

- Exit state: \`$state\`
- Released at: \`<pending>\`"
}

# sh_comment <issue> <createdAt-iso> <body> : authored by the automation
# identity, or by $SH_AUTHOR when set (empty: no author).
sh_comment() {
  python3 - "$FAKE_LINEAR_STATE" "$1" "$2" "$3" "${SH_AUTHOR-usr-automation}" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st["seq"] += 1
st["issues"][sys.argv[2]]["comments"].append({"id": "f%d" % st["seq"], "createdAt": sys.argv[3], "body": sys.argv[4],
                                               "user": sys.argv[5] or None})
json.dump(st, open(sys.argv[1], "w"))
PY
}

# sh_release <issue> <srid> <exit-state> : close every open claim of that run.
sh_release() {
  sh_edit "
for c in st['issues']['$1']['comments']:
    if c['body'].startswith('# Driver Claim') and '\`$2\`' in c['body']:
        c['body'] = c['body'].replace('- Exit state: \`open\`', '- Exit state: \`$3\`')"
}

# sh_ready <issue> <created-epoch> : an `# Epic PR Ready` comment (KPR-835).
sh_ready() { sh_comment "$1" "$(sh_iso "$2")" $'# Epic PR Ready\n\nPR: https://github.com/acme/x/pull/1'; }
# sh_resumption <issue> <created-epoch> [origin] [actor] [run] : a
# `# Successor Resumption` record, authored as sh_comment authors.
sh_resumption() {
  sh_comment "$1" "$(sh_iso "$2")" "# Successor Resumption

Actor: ${4:-$1}
Origin: ${3:-operator}
From-run: ${5:-runRes}
Resumed-at: $(sh_iso "$2" | sed 's/\.000Z$/Z/')"
}

# sh_child <epic> <child-identifier> [state] : a child issue of <epic> (KPR-835).
sh_child() {
  sh_edit "st['issues']['$2'] = {'uuid': 'u-$2', 'identifier': '$2', 'url': 'https://linear.app/k/issue/$2', 'state': '${3:-started}', 'team': 't1', 'labels': [], 'comments': [], 'parent': '$1'}"
}

# sh_label <issue> <name>... : put workspace labels on an issue (KPR-774).
sh_label() {
  local i="$1"; shift
  sh_edit "
for n in '$*'.split():
    st['labels']['lbl-' + n] = {'name': n, 'team': None}
    if 'lbl-' + n not in st['issues']['$i']['labels']:
        st['issues']['$i']['labels'].append('lbl-' + n)"
}
# sh_tree <root> <sub-epic>... : a root and its sub-epics, every one `epic`.
sh_tree() {
  local r="$1" s; shift
  sh_label "$r" epic
  for s in "$@"; do sh_child "$r" "$s"; sh_label "$s" epic; done
}

sh_labels() { python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(" ".join(st["labels"][l]["name"] for l in st["issues"][sys.argv[2]]["labels"]))' "$FAKE_LINEAR_STATE" "$1"; }
sh_count() {  # <issue> <header> -> number of comments starting with header
  python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(sum(1 for c in st["issues"][sys.argv[2]]["comments"] if c["body"].startswith(sys.argv[3])))' "$FAKE_LINEAR_STATE" "$1" "$2"
}
sh_last() {  # <issue> <header> -> body of the newest such comment
  python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); b=[c["body"] for c in st["issues"][sys.argv[2]]["comments"] if c["body"].startswith(sys.argv[3])]; print(b[-1] if b else "")' "$FAKE_LINEAR_STATE" "$1" "$2"
}
sh_fail_on() { sh_edit "st['fail'] = [s for s in '''$*'''.split('|') if s]"; }
# sh_fault <operation> <kind> <applied|unapplied> [variables-substring] : the
# fake's next such mutation answers wrongly, once (kinds in fake-linear.py), and
# lands its write only when `applied`. Test-side only (KPR-840).
sh_fault() {
  python3 - "$FAKE_LINEAR_STATE" "$1" "$2" "$3" "${4:-}" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st.setdefault("faults", []).append({"op": sys.argv[2], "kind": sys.argv[3], "apply": sys.argv[4] == "applied", "match": sys.argv[5]})
json.dump(st, open(sys.argv[1], "w"))
PY
}
# sh_hook <query-substring> <python using st/os/json> [skip] : runs once inside
# the fake before it answers the first query containing the substring — a
# concurrent write landing in the middle of another script's read. With skip
# N, the first N such queries pass and it runs on the next (KPR-849).
sh_hook() {
  python3 - "$FAKE_LINEAR_STATE" "$1" "$2" "${3:-0}" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st.setdefault("hooks", []).append({"on": sys.argv[2], "code": sys.argv[3], "skip": int(sys.argv[4])})
json.dump(st, open(sys.argv[1], "w"))
PY
}

# run <cmd...> -> out, err, rc (never aborts the test)
run() { set +e; out="$("$@" 2>"$SH_TMP/err")"; rc=$?; err="$(cat "$SH_TMP/err")"; set -e; }
kv() { sed -n "s/^$1=//p" <<<"$out" | head -n 1; }
