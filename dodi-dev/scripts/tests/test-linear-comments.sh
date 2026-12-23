#!/usr/bin/env bash
# Comment-window honesty: linear-comments.sh pages every comment, and the claim,
# release, driver-claim and heartbeat reads see comments past the first 100.
#
# The stub serves a fixture the way Linear does: the connection is newest-first,
# `first: N, after: <cursor>` pages from the newest end, and `last: N` returns
# the OLDEST N. Every scenario puts the comment that matters at the newest end of
# a 150-comment issue, so a fixed `last: 100` read cannot see it — run against the
# pre-fix scripts, each end-to-end case fails.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$HERE/.."
bash -n "$SCRIPTS/linear-comments.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL $*" >&2; exit 1; }

# serve.py <fixture> <query> <variables-json>: one connection page.
# FAULT=no-pageinfo drops pageInfo; FAULT=repeat-cursor always returns cursor "c".
cat >"$tmp/serve.py" <<'PY'
import json, os, re, sys
fixture, query, variables = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
doc = json.load(open(fixture))
nodes = doc["nodes"]  # newest first, like Linear
fault = os.environ.get("FAULT", "")
last = re.search(r"comments\(\s*last:\s*(\d+)", query)
if last:
    n = int(last.group(1))
    page, has_next, cursor = nodes[-n:], False, None
else:
    size = int(re.search(r"comments\(\s*first:\s*(\d+)", query).group(1))
    start = int(variables.get("after") or 0)
    page = nodes[start:start + size]
    has_next = start + size < len(nodes)
    cursor = str(start + size) if has_next else None
    if fault == "repeat-cursor":
        page, has_next, cursor = nodes[:size], True, "c"
conn = {"nodes": page}
if fault != "no-pageinfo":
    conn["pageInfo"] = {"hasNextPage": has_next, "endCursor": cursor}
print(json.dumps({"data": {"issue": {"id": doc["id"], "parent": None, "comments": conn}}}))
PY

# mkfixture.py <out> <count> [special-json ...]: <count> filler comments one
# minute apart; each special {"at": <chronological index>, ...node} replaces the
# filler at that index. Written newest first.
cat >"$tmp/mkfixture.py" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
out, count = sys.argv[1], int(sys.argv[2])
base = datetime(2026, 1, 1, tzinfo=timezone.utc)
nodes = []
for i in range(count):
    ts = (base + timedelta(minutes=i)).strftime("%Y-%m-%dT%H:%M:%SZ")
    nodes.append({"id": f"c{i:03d}", "createdAt": ts, "updatedAt": ts, "body": f"filler comment {i}"})
for raw in sys.argv[3:]:
    special = json.loads(raw)
    i = special.pop("at")
    nodes[i].update(special)
json.dump({"id": "uuid-T", "nodes": list(reversed(nodes))}, open(out, "w"))
PY

# A shim dir holding copies of the scripts under test beside a stub
# linear-api.sh, so each script's $(dirname "$0") resolution picks up the stub.
make_shim() {  # $1 dir
  local d="$1"
  mkdir -p "$d"
  cp "$SCRIPTS"/{linear-comments.sh,claim.sh,release-claim.sh,driver-claim.sh,heartbeat.sh,comment-species.sh,epic-tree.sh,lane_records.py} "$d/"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "no fresh open driver claim"; exit 1' >"$d/driver-claim-status-stub.sh"
  cat >"$d/linear-api.sh" <<EOF
linear_gql() {
  echo "\$1" >>"$d/queries.log"
  case "\$1" in
    *commentCreate*) echo '{"data":{"commentCreate":{"success":true,"comment":{"id":"new"}}}}' ;;
    *commentUpdate*) python3 -c 'import json,sys; print(json.loads(sys.argv[1])["id"])' "\$2" >>"$d/updated.log"
                     echo '{"data":{"commentUpdate":{"success":true}}}' ;;
    *comments*) python3 "$tmp/serve.py" "$d/fixture.json" "\$1" "\$2" ;;
    *parent*) echo '{"data":{"issue":{"identifier":"T-1","labels":{"pageInfo":{"hasNextPage":false},"nodes":[]},"state":{"type":"started"},"parent":null}}}' ;;
    *) echo '{"data":{}}' ;;
  esac
}
EOF
}

now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
today="$(date -u +%Y-%m-%d)"

# ---------- Helper: paging, order, filtering, faults ----------
d="$tmp/helper"; make_shim "$d"
python3 "$tmp/mkfixture.py" "$d/fixture.json" 250 \
  '{"at": 3, "body": "# Ticket Claim\nold"}' \
  '{"at": 249, "body": "\n# Ticket Claim\nnewest"}'
# shellcheck disable=SC1091
out="$(source "$d/linear-api.sh"; source "$d/linear-comments.sh"; linear_issue_comments T-1)"
pages="$(grep -c 'comments(first: 100' "$d/queries.log" || true)"
[[ "$pages" -eq 3 ]] || fail "helper paging: expected 3 page requests for 250 comments, got $pages"
OUT="$out" python3 - <<'PY' || fail "helper order/completeness"
import json, os
issue = json.loads(os.environ["OUT"])["data"]["issue"]
nodes = issue["comments"]["nodes"]
assert issue["id"] == "uuid-T", issue["id"]
assert len(nodes) == 250, len(nodes)
assert [n["id"] for n in nodes] == [f"c{i:03d}" for i in range(250)], "not oldest-first"
PY
out="$(source "$d/linear-api.sh"; source "$d/linear-comments.sh"; linear_issue_comments T-1 body '# Ticket Claim')"
OUT="$out" python3 - <<'PY' || fail "helper header filter"
import json, os
nodes = json.loads(os.environ["OUT"])["data"]["issue"]["comments"]["nodes"]
assert [n["id"] for n in nodes] == ["c003", "c249"], [n["id"] for n in nodes]
PY

for fault in no-pageinfo repeat-cursor; do
  set +e
  err="$(FAULT="$fault" bash -c "source '$d/linear-api.sh'; source '$d/linear-comments.sh'; linear_issue_comments T-1" 2>&1 >/dev/null)"; rc=$?
  set -e
  [[ "$rc" -eq 2 ]] || fail "helper $fault: expected exit 2, got $rc ($err)"
done
set +e
LINEAR_COMMENTS_PAGE_CAP=2 bash -c "source '$d/linear-api.sh'; source '$d/linear-comments.sh'; linear_issue_comments T-1" >/dev/null 2>&1; rc=$?
bash -c "linear_gql() { echo 'linear-api: transport error' >&2; return 2; }; source '$d/linear-comments.sh'; linear_issue_comments T-1" >/dev/null 2>&1; rc2=$?
set -e
[[ "$rc" -eq 2 ]] || fail "helper page cap: expected exit 2, got $rc"
[[ "$rc2" -eq 2 ]] || fail "helper transport error: expected exit 2, got $rc2"

# ---------- KPR-797 pre-PR r25 (finding 1): a NUL byte reaches the strict gate ----------
# The page was held in a shell variable ($(linear_gql), and linear_gql's own
# $(curl)), which drops a NUL, so a claim's `srid-m` NUL `e` (refused by the
# gate) read as `srid-me` (revert: exit 0, the id `srid-me`). The strict form
# writes the page's bytes to the file it gates; the plain form is pinned.
d="$tmp/nul"; mkdir -p "$d/bin"
cp "$SCRIPTS"/{linear-comments.sh,lane_records.py} "$d/"
python3 - "$d/page.json" <<'PY'
import json, sys
page = {"data": {"issue": {"id": "uuid-T", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": [
    {"id": "c1", "createdAt": "2026-01-01T00:00:00Z",
     "body": "# Ticket Claim\n\n## Claim\n- Session run id: `srid-m@NUL@e`\n\n## Exit\n- Exit state: `<open>`"}]}}}}
open(sys.argv[1], "wb").write(json.dumps(page).encode("ascii").replace(b"@NUL@", b"\0"))
PY
printf 'linear_gql() { cat "%s/page.json"; }\n' "$d" >"$d/linear-api.sh"
printf '#!/usr/bin/env bash\ncat "%s/page.json"\n' "$d" >"$d/bin/curl"
chmod +x "$d/bin/curl"
# pager <strict|plain> <stub|real>: rc and stdout of one read of T-1's claims
pager() {
  local fn=linear_issue_comments api="$d/linear-api.sh"
  [[ "$1" == strict ]] && fn=linear_issue_comments_strict
  [[ "$2" == real ]] && api="$SCRIPTS/linear-api.sh"
  set +e
  P_OUT="$(PATH="$d/bin:$PATH" LINEAR_API_KEY=k bash -c "source '$api'; source '$d/linear-comments.sh'; $fn T-1 body '# Ticket Claim'" 2>"$tmp/pager.err")"
  P_RC=$?
  set -e
}
for via in stub real; do
  pager strict "$via"
  [[ "$P_RC" -eq 2 ]] || fail "r25 strict pager ($via helper): a NUL in a run id must fail the read (exit 2), got $P_RC: $P_OUT"
  pager plain "$via"
  [[ "$P_RC" -eq 0 && "$P_OUT" == *'srid-me`'* ]] || fail "r25 plain pager ($via helper, pinned: DECISION 9): exit $P_RC, $P_OUT"
done
# The control: the clean page reads through both helpers.
python3 -c 'import sys; p=sys.argv[1]; b=open(p, "rb").read(); open(p, "wb").write(b.replace(b"\0", b""))' "$d/page.json"
for via in stub real; do
  pager strict "$via"
  [[ "$P_RC" -eq 0 && "$P_OUT" == *'srid-me`'* ]] || fail "r25 strict pager control ($via helper): exit $P_RC, $P_OUT $(cat "$tmp/pager.err")"
done

# ---------- KPR-906: a pinned legacy record, deferred to the issue's state read ----------
# DOD-1140's eb6a7d44 (verbatim, fixtures/legacy-pinned-records.json) among 150
# comments. The strict form holds it back, reads the issue's state once after
# the pages, and drops it only on a done answer for the same issue; any other
# answer is exit 2, a header filter that would drop it included (revert: the
# page refused the whole read, or the record vanished without the state read).
# A read holding no pinned record makes no state read; the plain form keeps it.
d="$tmp/legacy"; mkdir -p "$d"
cp "$SCRIPTS"/{linear-comments.sh,lane_records.py} "$d/"
cat >"$d/linear-api.sh" <<EOF
linear_gql() {
  echo "\$1" >>"$d/queries.log"
  case "\$1" in
    *comments*) python3 "$tmp/serve.py" "$d/fixture.json" "\$1" "\$2" || return
                # A comment posted mid-read: the next page reads the shifted fixture.
                if [[ -f "$d/shifted.json" ]]; then mv "$d/shifted.json" "$d/fixture.json"; fi ;;
    *'state { type }'*) [[ "\${STATE_FAULT:-}" == fail ]] && { echo 'linear-api: transport error' >&2; return 2; }
                        cat "$d/state.json" ;;
    *) echo '{"data":{}}' ;;
  esac
}
EOF
special() {  # $1 chronological index, $2 comment id, $3 body source: a pinned record's id, or a literal body
  python3 - "$HERE/fixtures/legacy-pinned-records.json" "$@" <<'PY'
import json, sys
recs = {r["id"]: r["body"] for r in json.load(open(sys.argv[1]))}
print(json.dumps({"at": int(sys.argv[2]), "id": sys.argv[3], "body": recs.get(sys.argv[4], sys.argv[4])}))
PY
}
PIN=eb6a7d44-e88c-4f66-bf72-0cad2e3f210e
DRIVER_OK="$(special 20 c020 $'# Driver Claim\n\n## Claim\n- Session run id: `drv-ok`\n\n## Exit\n- Exit state: `error`')"
python3 "$tmp/mkfixture.py" "$d/clean.json" 150 "$DRIVER_OK"
python3 "$tmp/mkfixture.py" "$d/pinned.json" 150 "$DRIVER_OK" "$(special 120 "$PIN" "$PIN")"
state() {  # $1 issue id, $2 state type, written byte-for-byte (UTF-8, unescaped)
  python3 -c 'import json,sys; print(json.dumps({"data": {"issue": {"id": sys.argv[1], "state": {"type": sys.argv[2]}}}}, ensure_ascii=False))' "$1" "$2" >"$d/state.json"
}
# legacy <fixture> <strict|plain> [header-prefix]: L_RC, L_OUT, L_STATE_READS
legacy() {
  local fn=linear_issue_comments_strict
  [[ "$2" == plain ]] && fn=linear_issue_comments
  cp "$d/$1.json" "$d/fixture.json"; : >"$d/queries.log"
  set +e
  L_OUT="$(bash -c "source '$d/linear-api.sh'; source '$d/linear-comments.sh'; $fn T-1 body ${3:+\"\$1\"}" legacy ${3:+"$3"} 2>"$tmp/legacy.err")"
  L_RC=$?
  set -e
  L_STATE_READS="$(grep -c 'state { type }' "$d/queries.log" || true)"
}
ids_of() { OUT="$L_OUT" python3 -c 'import json,os; print(" ".join(n["id"] for n in json.loads(os.environ["OUT"])["data"]["issue"]["comments"]["nodes"]))'; }
for st in completed canceled; do
  state uuid-T "$st"
  legacy pinned strict
  [[ "$L_RC" -eq 0 && "$L_STATE_READS" -eq 1 ]] || fail "KPR-906 strict, $st: exit 0 after one state read, got $L_RC / $L_STATE_READS: $(cat "$tmp/legacy.err")"
  got="$(ids_of)"
  want="$(python3 -c 'print(" ".join("c%03d" % i for i in range(150) if i != 120))')"
  [[ "$got" == "$want" ]] || fail "KPR-906 strict, $st: the pinned record absent, every other node present: $got"
  legacy pinned strict '# Driver Claim'
  [[ "$L_RC" -eq 0 && "$L_STATE_READS" -eq 1 && "$(ids_of)" == c020 ]] \
    || fail "KPR-906 strict, $st, filtered: exit $L_RC, $L_STATE_READS state reads, nodes $(ids_of 2>/dev/null)"
done
for st in started duplicate unstarted Completed $'completed\xef\xbf\xbd'; do
  state uuid-T "$st"
  # The U+FFFD case: the stubbed state answer carries the real EF BF BD bytes,
  # so its refusal is the U+FFFD's (plain `completed` passes above).
  if [[ "$st" == completed?* ]]; then
    LC_ALL=C grep -qF $'"completed\xef\xbf\xbd"' "$d/state.json" \
      || fail "KPR-906 strict: the U+FFFD state answer must carry EF BF BD: $(od -An -tx1 "$d/state.json")"
  fi
  for filter in '' '# Driver Claim' '# Decision Register Entry'; do
    legacy pinned strict "$filter"
    [[ "$L_RC" -eq 2 && "$L_STATE_READS" -eq 1 && -z "$L_OUT" ]] \
      || fail "KPR-906 strict, state $st, filter '$filter': exit 2 after the state read, got $L_RC / $L_STATE_READS: ${L_OUT:0:200}"
  done
done
state uuid-OTHER completed
legacy pinned strict
[[ "$L_RC" -eq 2 ]] || fail "KPR-906 strict: a state read answering another issue must exit 2, got $L_RC"
printf '{"data":{"issue":{"id":"uuid-T","state":null}}}\n' >"$d/state.json"
legacy pinned strict
[[ "$L_RC" -eq 2 ]] || fail "KPR-906 strict: a state read with no state must exit 2, got $L_RC"
printf '{"data":{"issue":{"id":"uuid-T","state":{"type":"completed"}}}\n' >"$d/state.json"
legacy pinned strict
[[ "$L_RC" -eq 2 ]] || fail "KPR-906 strict: a torn state read must exit 2, got $L_RC"
state uuid-T completed
STATE_FAULT=fail legacy pinned strict
[[ "$L_RC" -eq 2 && "$L_STATE_READS" -eq 1 ]] || fail "KPR-906 strict: a failed state read must exit 2, got $L_RC"
# No pinned record: no state read, and the answer is the plain form's.
legacy clean plain; plain_out="$L_OUT"
legacy clean strict
[[ "$L_RC" -eq 0 && "$L_STATE_READS" -eq 0 && "$L_OUT" == "$plain_out" ]] \
  || fail "KPR-906 strict, no pinned record: exit $L_RC, $L_STATE_READS state reads, answer moved"
[[ "$(grep -c 'comments(first: 100' "$d/queries.log")" -eq 2 ]] || fail "KPR-906 strict, no pinned record: two page reads only"
# The plain form still returns the pinned record, with no state read.
legacy pinned plain
[[ "$L_RC" -eq 0 && "$L_STATE_READS" -eq 0 && " $(ids_of) " == *" $PIN "* ]] \
  || fail "KPR-906 plain: the pinned record is returned (exit $L_RC, $L_STATE_READS state reads)"
# An edited pinned record is no pin: the strict read refuses with no state read.
python3 - "$d/pinned.json" "$d/edited.json" "$PIN" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
for n in doc["nodes"]:
    if n["id"] == sys.argv[3]:
        n["body"] += " "
json.dump(doc, open(sys.argv[2], "w"))
PY
legacy edited strict
[[ "$L_RC" -eq 2 && "$L_STATE_READS" -eq 0 ]] || fail "KPR-906 strict: an edited pinned record must refuse, got $L_RC / $L_STATE_READS"

# Pre-PR r1: a pinned record edited to a valid body, repeated by a shifted
# page, survives. DOD-1140's eb6a7d44 sits last on page 1 (chronological 50 of
# 150), as fielded; a comment posted mid-read shifts page 2 by one, which
# repeats it with a repaired, valid session run id. Only the pinned version (id AND
# body hash) is dropped; the repaired one is a comment like any other (revert:
# the merge dropped every node sharing a held id, so it vanished, exit 0).
FPIN=eb6a7d44-e88c-4f66-bf72-0cad2e3f210e
REPAIRED="$(python3 - "$HERE/fixtures/legacy-pinned-records.json" "$FPIN" <<'PY'
import json, sys
b = {r["id"]: r["body"] for r in json.load(open(sys.argv[1]))}[sys.argv[2]]
r = b.replace("`drv-[Function: now]-26f5a55b`", "`drv-0123456789abcdef-26f5a55b`")
assert r != b
print(json.dumps({"at": 50, "id": sys.argv[2], "body": r}))
PY
)"
python3 "$tmp/mkfixture.py" "$d/pin50.json" 150 "$(special 50 "$FPIN" "$FPIN")"
python3 "$tmp/mkfixture.py" "$d/repaired.json" 151 "$REPAIRED"
want="$(python3 -c 'import sys; print(" ".join(sys.argv[1] if i == 50 else "c%03d" % i for i in range(150)))' "$FPIN")"
for filter in '' '# Driver Claim'; do
  state uuid-T completed
  cp "$d/repaired.json" "$d/shifted.json"
  legacy pin50 strict "$filter"
  [[ ! -e "$d/shifted.json" ]] || fail "KPR-906 r1 cross-page: the stub never shifted the fixture"
  [[ "$L_RC" -eq 0 && "$L_STATE_READS" -eq 1 ]] \
    || fail "KPR-906 r1 cross-page, filter '$filter': exit 0 after one state read, got $L_RC / $L_STATE_READS: $(cat "$tmp/legacy.err")"
  if [[ -z "$filter" ]]; then
    [[ "$(ids_of)" == "$want" ]] || fail "KPR-906 r1 cross-page: every node, the repaired record included: $(ids_of)"
  else
    [[ "$(ids_of)" == "$FPIN" ]] || fail "KPR-906 r1 cross-page, filtered: the repaired claim alone: $(ids_of)"
  fi
  OUT="$L_OUT" python3 - "$FPIN" <<'PY' || fail "KPR-906 r1 cross-page: the repaired body is the one returned"
import json, os, sys
n = [n for n in json.loads(os.environ["OUT"])["data"]["issue"]["comments"]["nodes"] if n["id"] == sys.argv[1]]
assert len(n) == 1 and "`drv-0123456789abcdef-26f5a55b`" in n[0]["body"], n
PY
done

# ---------- claim.sh: a live foreign claim at comment 150 is refused ----------
d="$tmp/claim"; make_shim "$d"
mv "$d/driver-claim-status-stub.sh" "$d/driver-claim.sh"; chmod +x "$d/driver-claim.sh"
python3 "$tmp/mkfixture.py" "$d/fixture.json" 150 \
  "{\"at\": 149, \"updatedAt\": \"$now\", \"body\": \"# Ticket Claim\n\n## Claim\n- Session run id: \`sridOTHER\`\n\n## Exit\n- Exit state: \`<open>\`\"}"
set +e
out="$(bash "$d/claim.sh" T-1 deliver-ticket sridMe 2 2>&1)"; rc=$?
set -e
[[ "$rc" -eq 3 ]] || fail "claim.sh past-100: live foreign claim must be refused (exit 3), got $rc :: $out"
grep -q 'session=sridOTHER' <<<"$out" || fail "claim.sh past-100: expected session=sridOTHER, got: $out"

# ---------- release-claim.sh: closes the NEWEST open claim, not an old one ----------
d="$tmp/release"; make_shim "$d"
claim_body='# Ticket Claim\n\n## Exit\n- Exit state: `<open>`\n- Evidence: `<pending>`\n- Exited at: `<pending>`'
python3 "$tmp/mkfixture.py" "$d/fixture.json" 150 \
  "$(python3 -c 'import json,sys; print(json.dumps({"at": 5, "body": sys.argv[1].replace("\\n", "\n")}))' "$claim_body")" \
  "$(python3 -c 'import json,sys; print(json.dumps({"at": 149, "body": sys.argv[1].replace("\\n", "\n")}))' "$claim_body")"
bash "$d/release-claim.sh" T-1 completed >/dev/null 2>&1 || fail "release-claim.sh past-100: expected exit 0"
[[ "$(cat "$d/updated.log")" == "c149" ]] || fail "release-claim.sh past-100: must close c149, closed '$(cat "$d/updated.log")'"

# ---------- driver-claim.sh status: a fresh driver claim at comment 150 is seen ----------
d="$tmp/driver"; make_shim "$d"
python3 "$tmp/mkfixture.py" "$d/fixture.json" 150 \
  "{\"at\": 149, \"body\": \"# Driver Claim\n\n## Claim\n- Session run id: \`driverA\`\n- Refreshed at: \`$now\`\n\n## Exit\n- Exit state: \`open\`\"}"
set +e
out="$(bash "$d/driver-claim.sh" status EPIC 2>&1)"; rc=$?
set -e
[[ "$rc" -eq 0 ]] || fail "driver-claim.sh status past-100: expected exit 0, got $rc :: $out"
grep -q 'driverA' <<<"$out" || fail "driver-claim.sh status past-100: expected driverA, got: $out"

# ---------- heartbeat.sh: today's heartbeat at comment 150 is refreshed in place ----------
d="$tmp/heartbeat"; make_shim "$d"
python3 "$tmp/mkfixture.py" "$d/fixture.json" 150 \
  "{\"at\": 149, \"body\": \"heartbeat ${today}T00:00:01Z host=h driver alive\"}"
out="$(cd "$d" && bash "$d/heartbeat.sh" T-1 2>&1)" || fail "heartbeat.sh past-100: expected exit 0 :: $out"
grep -q 'refreshed (in place)' <<<"$out" || fail "heartbeat.sh past-100: expected in-place refresh, got: $out"
[[ "$(cat "$d/updated.log")" == "c149" ]] || fail "heartbeat.sh past-100: must update c149"

echo "linear comments tests ok"
