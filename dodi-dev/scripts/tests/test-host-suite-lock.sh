#!/usr/bin/env bash
# host-suite-lock.sh (KPR-522 spec § 3.7): take, held, release; the owner
# file's fields; the wait rule (a live owner waited on, bounded; a dead or
# unknown owner refused at once, never broken); `break` prints the owner and
# clears, refuses a live owner and binds to the owner it printed, and breaks
# are serialized behind the `<path>.breaking` mutex (held -> refused at once,
# never waited on or broken; released on every way out); release on
# exit, on a failing command and on TERM — once per take, safe against a
# re-take mid-release, and only once the command's process group is seen
# gone (else the lock is kept); a lock that is not the run's own is never
# removed; an owner is published by link(2), never overwritten, and a take
# that cannot bind its owner to the directory it made is abandoned (KPR-758
# review round 4); break removes an owner-less lock only by one rmdir, so a
# taker publishing after its judgment keeps the lock (round 5), and refuses
# an owner it cannot judge dead; `run` serves its waiters in arrival order
# through the sibling `<path>.queue` (KPR-999). A temp lock path per case — never the
# host's real $HOME/.keepur/host-suite.lock. This file is the protocol's pin.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HSL="$HERE/../host-suite-lock.sh"
bash -n "$HSL"

tmp="$(mktemp -d)"
bg_pids=()
cleanup() {
  for p in "${bg_pids[@]:-}"; do [[ -n "$p" ]] && kill -KILL -- "-$p" 2>/dev/null || true; done
  # Jobs still running in this shell, and only those (a reaped pid is not
  # listed). TERM first: a `run` stops its command group before it exits.
  for p in $(jobs -rp); do kill -TERM "$p" 2>/dev/null || true; done
  for _ in $(seq 1 150); do [[ -z "$(jobs -rp)" ]] && break; sleep 0.02; done
  for p in $(jobs -rp); do kill -KILL "$p" 2>/dev/null || true; done
  chmod -R u+rwx "$tmp" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

fail=0
die() { echo "FAIL $*" >&2; fail=1; }
export KEEPUR_HOST_SUITE_LOCK="$tmp/lk/host-suite.lock"
lock="$KEEPUR_HOST_SUITE_LOCK"
owner="$lock/owner.json"
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$owner" "$1"; }
# A pid that ran and is gone.
dead_pid() { bash -c 'echo $$'; }
write_owner() { # pid host startedAt
  mkdir -p "$lock"
  python3 - "$owner" "$1" "$2" "$3" <<'PY'
import json, sys
path, pid, host, started = sys.argv[1:]
json.dump({"pid": int(pid), "holder": "suite-runner:test", "startedAt": started, "host": host, "command": "suite"}, open(path, "w"), indent=2)
PY
}
now_iso() { python3 -c 'from datetime import datetime, timezone; n=datetime.now(timezone.utc); print(n.strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (n.microsecond // 1000))'; }

# Case 1: free → run takes it, the command sees the owner file with the five
# fields and its own shell's pid, and the lock is gone after.
[[ "$(bash "$HSL" status)" == "free" ]] || die "case-1: status of a fresh path is not free"
bash "$HSL" run -- bash -c '
  set -euo pipefail
  o="$KEEPUR_HOST_SUITE_LOCK/owner.json"
  test -f "$o"
  python3 - "$o" "$PPID" <<'"'"'PY'"'"'
import json, re, socket, sys
d = json.load(open(sys.argv[1]))
assert sorted(d) == ["command", "holder", "host", "pid", "startedAt"], d
assert d["pid"] == int(sys.argv[2]), (d["pid"], sys.argv[2])
assert d["host"] == socket.gethostname()
assert d["holder"].startswith("host-suite-lock.sh:")
assert d["command"].startswith("bash -c "), d["command"]
assert re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$", d["startedAt"])
PY
  stat -f %Lp "$KEEPUR_HOST_SUITE_LOCK" 2>/dev/null | grep -qx 700 || stat -c %a "$KEEPUR_HOST_SUITE_LOCK" | grep -qx 700
' || die "case-1: the owner file inside the run is not the pinned format"
[[ ! -e "$lock" ]] || die "case-1: the lock was not released after the run"
[[ -z "$(ls -A "$tmp/lk")" ]] || die "case-1: the take or release left litter beside the lock: $(ls -A "$tmp/lk")"

# Case 2: the exit code passes through, and a failing command still releases.
rc=0; bash "$HSL" run -- bash -c 'exit 7' || rc=$?
[[ "$rc" -eq 7 ]] || die "case-2: exit code $rc, expected 7"
[[ ! -e "$lock" ]] || die "case-2: a failing command left the lock held"

# Case 3: held by a live owner (this test's shell) → wait 0 refuses at once,
# exit 75, naming the owner; a bounded wait refuses after the wait; the lock
# is untouched by both.
write_owner "$$" "$(hostname)" "$(now_iso)"
before="$(cat "$owner")"
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=0 bash "$HSL" run -- touch "$tmp/ran" 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 ]] || die "case-3: wait 0 on a live owner exited $rc, expected 75"
[[ "$err" == *"pid $$ (holder suite-runner:test"* ]] || die "case-3: the refusal does not name the owner: $err"
[[ "$err" == *"stayed held through the 0 ms wait"* ]] || die "case-3: the refusal does not say it was live: $err"
[[ ! -e "$tmp/ran" ]] || die "case-3: the command ran without the lock"
start=$SECONDS
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=1500 KEEPUR_HOST_SUITE_LOCK_POLL_MS=200 bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 ]] || die "case-3: the bounded wait exited $rc, expected 75"
(( SECONDS - start >= 1 )) || die "case-3: the bounded wait did not wait"
[[ "$err" == *"waiting up to 1500 ms"* ]] || die "case-3: the wait was not announced: $err"
[[ "$(cat "$owner")" == "$before" ]] || die "case-3: a refused run touched the lock"
[[ "$(bash "$HSL" status | head -1)" == "held live: its pid $$ is running" ]] || die "case-3: status does not read the owner live"

# Case 4: a live owner that releases mid-wait → the waiter takes it.
rm -rf "$lock"
bash "$HSL" run -- sleep 2 &
bg_pids+=("$!")
for _ in $(seq 1 100); do [[ -f "$owner" ]] && break; sleep 0.05; done
[[ -f "$owner" ]] || die "case-4: the background run never took the lock"
rc=0; KEEPUR_HOST_SUITE_LOCK_WAIT_MS=20000 KEEPUR_HOST_SUITE_LOCK_POLL_MS=200 bash "$HSL" run -- touch "$tmp/ran-after" 2>/dev/null || rc=$?
[[ "$rc" -eq 0 && -e "$tmp/ran-after" ]] || die "case-4: the waiter did not take the released lock (exit $rc)"
wait || true
[[ ! -e "$lock" ]] || die "case-4: the lock is still held after both runs"

# Case 5: a dead owner → refused without waiting, never broken.
write_owner "$(dead_pid)" "$(hostname)" "$(now_iso)"
before="$(cat "$owner")"
start=$SECONDS
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 ]] || die "case-5: a dead owner exited $rc, expected 75"
(( SECONDS - start < 10 )) || die "case-5: a dead owner was waited on"
[[ "$err" == *"is not running"* && "$err" == *"never broken automatically"* ]] || die "case-5: the refusal does not say dead/no-break: $err"
[[ "$(cat "$owner")" == "$before" ]] || die "case-5: the dead owner's lock was broken"

# Case 6: break prints the owner and clears; break on a free path is a no-op.
dead="$(field pid)"
out="$(bash "$HSL" break)" || die "case-6: break failed"
[[ "$out" == *"held dead by pid $dead"* && "$out" == *"cleared"* ]] || die "case-6: break did not print the owner: $out"
[[ ! -e "$lock" ]] || die "case-6: break left the lock"
[[ ! -e "$lock.breaking" ]] || die "case-6: a successful break left its break mutex"
out="$(bash "$HSL" break)" || die "case-6: break on a free path failed"
[[ "$out" == free* ]] || die "case-6: break on a free path said: $out"

# Case 7: unknown owners — malformed, owner-less, another host — refuse at
# once; a path with stray contents is not broken.
mkdir -p "$lock"; printf '{ half' > "$owner"
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 && "$err" == *"not JSON"* ]] || die "case-7: a malformed owner: exit $rc: $err"
rm -f "$owner"
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 && "$err" == *"has no owner.json"* ]] || die "case-7: an owner-less lock: exit $rc: $err"
write_owner "$$" "some-other-host" "$(now_iso)"
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 && "$err" == *"is not this host"* ]] || die "case-7: a foreign host: exit $rc: $err"
touch "$lock/stray"
rc=0; bash "$HSL" break >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 && -e "$owner" && -e "$lock/stray" ]] || die "case-7: break removed a lock holding stray files (exit $rc)"
[[ ! -e "$lock.breaking" ]] || die "case-7: a refused break left its break mutex"
rm -rf "$lock"

# Case 8: a reused pid (the owner's pid runs but started after the take) is dead.
write_owner "$$" "$(hostname)" "2000-01-01T00:00:00.000Z"
[[ "$(bash "$HSL" status | head -1)" == *"dead: its pid $$ is running but started"* ]] || die "case-8: a reused pid did not read dead"
rm -rf "$lock"

# Case 9: TERM to the run releases once the command has ended.
bash "$HSL" run -- sleep 30 &
runner=$!
for _ in $(seq 1 100); do [[ -f "$owner" ]] && break; sleep 0.05; done
[[ -f "$owner" ]] || die "case-9: the run never took the lock"
pkill -TERM -P "$runner" sleep 2>/dev/null || true
kill -TERM "$runner" 2>/dev/null || true
rc=0; wait "$runner" || rc=$?
[[ "$rc" -eq 143 ]] || die "case-9: a TERM-ed run exited $rc, expected 143"
[[ ! -e "$lock" ]] || die "case-9: a TERM-ed run left the lock"

# Case 10: the run never removes a lock that is not its own (its own lock
# removed by hand - break refuses a live owner - and another owner's taken).
rc=0; err="$(bash "$HSL" run -- bash -c "rm -rf '$lock' && mkdir '$lock' && printf '%s' '{\"pid\": 1, \"holder\": \"k\", \"startedAt\": \"2026-10-05T00:00:00.000Z\", \"host\": \"h\", \"command\": \"c\"}' > '$owner'" 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"not released"* ]] || die "case-10: exit $rc: $err"
[[ "$(field holder)" == "k" ]] || die "case-10: the run removed another owner's lock"
rm -rf "$lock"

# bash 3.2 (the CI runner's /bin/bash) reads quotes in a heredoc that sits
# inside $( ... ): one apostrophe in a Python comment below opens a quote and
# the whole file fails to parse, so CI runs no case and still passes. Keep
# apostrophes out of comments in these heredocs; check with /bin/bash -n.

# Case 12: the release is safe against the lock being re-taken between its
# owner check and its removal (KPR-758 review round 1): the core's own
# release, with a break-and-retake by another owner injected just before its
# rename. The other owner's lock is left whole at the path, no tombstone is
# left behind, and the run says it was not released.
rm -rf "$lock"
rc=0; err="$(python3 - "$HSL" "$lock" 2>&1 <<'PY'
import json, os, re, shutil, sys
script, lock = sys.argv[1], sys.argv[2]
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass  # the core dispatcher refuses the noop command; its functions are defined
os.makedirs(os.path.dirname(lock), exist_ok=True)
mine = {"pid": os.getpid(), "holder": "case-12", "startedAt": "2026-10-05T00:00:00.000Z", "host": "h", "command": "mine"}
theirs = dict(mine, holder="the-next-owner", command="theirs")
assert ns["try_take"](lock, mine)
real_rename = os.rename
def racing_rename(a, b):
    if a == lock:
        shutil.rmtree(lock)          # an operator break
        os.mkdir(lock)               # ... and the take of the next owner
        with open(os.path.join(lock, "owner.json"), "w") as f:
            f.write(ns["owner_text"](theirs))
    os.rename = real_rename
    return real_rename(a, b)
os.rename = racing_rename
ns["release"](mine)
with open(os.path.join(lock, "owner.json")) as f:
    assert json.load(f)["holder"] == "the-next-owner", "the next owner's lock was removed"
left = [e for e in os.listdir(os.path.dirname(lock)) if ".released." in e]
assert left == [], left
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"changed owner"* ]] || die "case-12: a lock re-taken mid-release: exit $rc: $err"
rm -rf "$lock"

# Case 13: ONE release per take, whatever signals land around it: a TERM/INT
# storm at the run and its children, from the take on, never cuts the
# release short — the lock path and its tombstones are all gone.
for round in $(seq 1 10); do
  (
    bash "$HSL" run -- sleep 0.1 &
    runner=$!
    for _ in $(seq 1 200); do [[ -f "$owner" ]] && break; sleep 0.01; done
    while kill -0 "$runner" 2>/dev/null; do
      kill -TERM "$runner" 2>/dev/null || true
      pkill -TERM -P "$runner" 2>/dev/null || true
      kill -INT "$runner" 2>/dev/null || true
      pkill -INT -P "$runner" 2>/dev/null || true
      sleep 0.005
    done
    wait "$runner" || true
  ) 2>/dev/null
  [[ ! -e "$lock" ]] || die "case-13 (round $round): a signalled release left the lock"
  for t in "$lock".released.*; do [[ -e "$t" ]] && die "case-13 (round $round): a signalled release left a tombstone $t"; done
  rm -rf "$lock"
done

# Case 14: cancellation never releases while the suite's tree runs (KPR-758
# review round 2): the command is its own process group; a descendant that
# ignores TERM keeps the lock held after the run is TERM-ed, and the lock goes
# once that descendant exits - inside KEEPUR_HOST_SUITE_LOCK_STOP_MS.
rm -rf "$lock"
KEEPUR_HOST_SUITE_LOCK_STOP_MS=20000 bash "$HSL" run -- bash -c "bash -c 'trap \"\" TERM; touch \"$tmp/stubborn\"; sleep 3' & wait" 2>"$tmp/c14.err" &
runner=$!
bg_pids+=("$runner")
for _ in $(seq 1 200); do [[ -e "$tmp/stubborn" ]] && break; sleep 0.05; done
[[ -e "$tmp/stubborn" ]] || die "case-14: the stubborn descendant never started"
[[ "$(field pid)" == "$runner" ]] || die "case-14: the owner is not the run's own pid"
start=$SECONDS
kill -TERM "$runner"
sleep 1
[[ -f "$owner" && "$(field pid)" == "$runner" ]] || die "case-14: the lock was released while a descendant still ran"
rc=0; wait "$runner" || rc=$?
[[ "$rc" -eq 143 ]] || die "case-14: a TERM-ed run exited $rc, expected 143"
(( SECONDS - start >= 2 )) || die "case-14: the run did not wait for its descendant"
[[ ! -e "$lock" ]] || die "case-14: the lock was not released once the descendant exited: $(cat "$tmp/c14.err")"

# Case 15: a group still running past the stop bound KEEPS the lock and says
# so; the operator stops it, then break clears it.
rm -f "$tmp/stubborn"
KEEPUR_HOST_SUITE_LOCK_STOP_MS=300 bash "$HSL" run -- bash -c "bash -c 'trap \"\" TERM; touch \"$tmp/stubborn\"; sleep 30' & wait" 2>"$tmp/c15.err" &
runner=$!
for _ in $(seq 1 200); do [[ -e "$tmp/stubborn" ]] && break; sleep 0.05; done
kill -TERM "$runner"
rc=0; wait "$runner" || rc=$?
err="$(cat "$tmp/c15.err")"
[[ "$rc" -eq 143 ]] || die "case-15: exit $rc, expected 143"
[[ "$err" == *"is KEPT held"*"host-suite-lock.sh break"* ]] || die "case-15: the run did not say it kept the lock: $err"
[[ -f "$owner" && "$(field pid)" == "$runner" ]] || die "case-15: the lock was released while its group still ran"
pg="$(sed -n 's/.*(pgid \([0-9][0-9]*\)).*/\1/p' <<<"$err" | head -1)"
[[ -n "$pg" ]] || die "case-15: the kept message names no pgid: $err"
bg_pids+=("$pg")
kill -KILL -- "-$pg" 2>/dev/null || true
out="$(bash "$HSL" break)" || die "case-15: break of the kept lock failed"
[[ "$out" == *"held dead by pid $runner"*"cleared"* && ! -e "$lock" ]] || die "case-15: break did not clear the kept lock: $out"

# Case 16: a command that ends leaving a straggler in its group: the
# straggler is TERM-ed and seen gone before the release; the exit code is
# the command's.
rm -f "$tmp/straggler.pid"
rc=0; bash "$HSL" run -- bash -c "sleep 30 & echo \$! > '$tmp/straggler.pid'; exit 4" 2>/dev/null || rc=$?
[[ "$rc" -eq 4 ]] || die "case-16: exit $rc, expected 4"
[[ ! -e "$lock" ]] || die "case-16: the lock was left after the straggler"
sp="$(cat "$tmp/straggler.pid")"
if kill -0 "$sp" 2>/dev/null; then die "case-16: the straggler $sp outlived the release"; kill -KILL "$sp" 2>/dev/null || true; fi

# Case 17: break refuses a LIVE owner (this test's shell), touching nothing.
write_owner "$$" "$(hostname)" "$(now_iso)"
before="$(cat "$owner")"
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"refuses a LIVE owner"* ]] || die "case-17: break of a live owner: exit $rc: $err"
[[ "$(cat "$owner")" == "$before" ]] || die "case-17: break touched a live owner's lock"
[[ ! -e "$lock.breaking" ]] || die "case-17: a break refused on a live owner left its break mutex"
rm -rf "$lock"

# Case 18: break binds to the owner it printed (KPR-758 review round 2): a
# release and a new take landing between its judgment and its detach - the
# core's own break, with that race injected just before its rename. The new
# owner's lock is put back whole, break refuses, no tombstone is left.
rc=0; err="$(python3 - "$HSL" "$lock" "$(dead_pid)" 2>&1 <<'PY'
import json, os, re, shutil, socket, sys
script, lock, dead = sys.argv[1], sys.argv[2], int(sys.argv[3])
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass
os.environ["KEEPUR_HOST_SUITE_LOCK"] = lock
os.makedirs(os.path.dirname(lock), exist_ok=True)
stale = {"pid": dead, "holder": "case-18:stale", "startedAt": "2026-10-05T00:00:00.000Z", "host": socket.gethostname(), "command": "stale"}
assert ns["try_take"](lock, stale)
fresh = dict(stale, pid=os.getpid(), holder="case-18:fresh", command="fresh", startedAt=ns["datetime"].now(ns["timezone"].utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))
real_rename = os.rename
def racing_rename(a, b):
    if a == lock:
        os.rename = real_rename
        shutil.rmtree(lock)              # the stale lock released ...
        assert ns["try_take"](lock, fresh)  # ... and the take of a new owner
    return real_rename(a, b)
os.rename = racing_rename
code = 0
try:
    ns["break_lock"]()
except SystemExit as e:
    code = e.code
assert code == 2, code
with open(os.path.join(lock, "owner.json")) as f:
    assert json.load(f)["holder"] == "case-18:fresh", "break removed the new owner's lock"
left = [e for e in os.listdir(os.path.dirname(lock)) if ".broken." in e or ".breaking" in e]
assert left == [], left
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"changed while it was being broken"*"put back"* ]] || die "case-18: break raced by a re-take: exit $rc: $err"
rm -rf "$lock"

# Case 19: two breaks never both act on one judged owner (KPR-758 review
# round 3): D dead; break 1 (the core's own, in-process) holds the break
# mutex; at its detach a second break (the real script) runs and is refused
# at once naming break 1, and A cannot take the lock D still holds; break 1
# clears D and releases the mutex; A takes the lock; the second break, now
# holding the mutex, re-reads the lock, sees A live and refuses - A's lock
# stays whole at the path, no tombstone or mutex is left behind.
rc=0; err="$(python3 - "$HSL" "$lock" "$(dead_pid)" 2>&1 <<'PY'
import json, os, re, socket, subprocess, sys
script, lock, dead = sys.argv[1], sys.argv[2], int(sys.argv[3])
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass
os.environ["KEEPUR_HOST_SUITE_LOCK"] = lock
os.makedirs(os.path.dirname(lock), exist_ok=True)
d = {"pid": dead, "holder": "case-19:D", "startedAt": "2026-10-05T00:00:00.000Z", "host": socket.gethostname(), "command": "dead"}
assert ns["try_take"](lock, d)
a = dict(d, pid=os.getpid(), holder="case-19:A", command="suite A", startedAt=ns["now_started"]())
def second_break():
    return subprocess.run(["bash", script, "break"], capture_output=True, text=True, timeout=30)
seen = {}
real_rename = os.rename
def racing_rename(src_, dst):
    if src_ == lock and "first" not in seen:
        os.rename = real_rename
        r = second_break()  # judges while break 1 holds the mutex
        seen["first"] = r
        assert not ns["try_take"](lock, a), "A took the lock D still holds"
    return real_rename(src_, dst)
os.rename = racing_rename
code = 0
try:
    ns["break_lock"]()
except SystemExit as e:
    code = e.code
os.rename = real_rename
assert code in (0, None), code
r1 = seen["first"]
assert r1.returncode == 2, (r1.returncode, r1.stderr)
assert "holds the break mutex" in r1.stderr and ("pid %d" % os.getpid()) in r1.stderr, r1.stderr
assert not os.path.lexists(lock + ".breaking"), "break 1 did not release the mutex"
assert ns["try_take"](lock, a), "A could not take the cleared lock"
before = open(os.path.join(lock, "owner.json")).read()
r2 = second_break()
assert r2.returncode == 2 and "refuses a LIVE owner" in r2.stderr and "case-19:A" in r2.stderr, (r2.returncode, r2.stderr)
assert open(os.path.join(lock, "owner.json")).read() == before, "the second break touched A's lock"
left = [e for e in os.listdir(os.path.dirname(lock)) if ".broken." in e or ".breaking" in e]
assert left == [], left
print("case-19 ok")
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"case-19 ok"* ]] || die "case-19: two breaks around a re-take: exit $rc: $err"
rm -rf "$lock"

# Case 20: the break mutex held by a LIVE break (this test's shell) refuses
# at once, naming it; neither the lock nor the mutex is touched, and a run
# (an ordinary taker) never looks at the mutex.
write_owner "$(dead_pid)" "$(hostname)" "$(now_iso)"
before="$(cat "$owner")"
mkdir -p "$lock.breaking"
python3 - "$lock.breaking/owner.json" "$$" "$(hostname)" "$(now_iso)" <<'PY'
import json, sys
path, pid, host, started = sys.argv[1:]
json.dump({"pid": int(pid), "holder": "host-suite-lock.sh break:test", "startedAt": started, "host": host, "command": "break"}, open(path, "w"), indent=2)
PY
mutex_before="$(cat "$lock.breaking/owner.json")"
start=$SECONDS
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"holds the break mutex"*"pid $$ (holder host-suite-lock.sh break:test"*"held live"* ]] || die "case-20: break under a held mutex: exit $rc: $err"
(( SECONDS - start < 10 )) || die "case-20: break waited on the mutex"
[[ "$(cat "$owner")" == "$before" ]] || die "case-20: a refused break touched the lock"
[[ "$(cat "$lock.breaking/owner.json")" == "$mutex_before" ]] || die "case-20: a refused break touched the mutex"
rm -rf "$lock"
rc=0; bash "$HSL" run -- true || rc=$?
[[ "$rc" -eq 0 && ! -e "$lock" ]] || die "case-20: a run with the break mutex held did not take and release the lock (exit $rc)"

# Case 21: a crashed breaker's mutex (dead pid, or no owner file) is never
# broken: break refuses, naming the manual step; once the operator removes
# it by hand, break clears the lock and leaves no mutex.
write_owner "$(dead_pid)" "$(hostname)" "$(now_iso)"
mkdir -p "$lock.breaking"
python3 - "$lock.breaking/owner.json" "$(dead_pid)" "$(hostname)" "$(now_iso)" <<'PY'
import json, sys
path, pid, host, started = sys.argv[1:]
json.dump({"pid": int(pid), "holder": "host-suite-lock.sh break:test", "startedAt": started, "host": host, "command": "break"}, open(path, "w"), indent=2)
PY
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"held dead"*"remove $lock.breaking by hand"* ]] || die "case-21: break under a crashed breaker's mutex: exit $rc: $err"
[[ -e "$owner" && -e "$lock.breaking/owner.json" ]] || die "case-21: a refused break removed the lock or the stale mutex"
rm -f "$lock.breaking/owner.json"
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"has no owner.json"*"remove $lock.breaking by hand"* && -e "$owner" ]] || die "case-21: break under an owner-less mutex: exit $rc: $err"
rm -rf "$lock.breaking"
out="$(bash "$HSL" break)" || die "case-21: break after the mutex was removed by hand failed"
[[ "$out" == *"cleared"* && ! -e "$lock" && ! -e "$lock.breaking" ]] || die "case-21: break did not clear once the mutex was removed: $out"
for t in "$lock".breaking.*; do [[ -e "$t" ]] && die "case-21: a released mutex left a tombstone $t"; done

# Case 22: publication never overwrites a replacement lock (KPR-758 review
# round 4): taker A (the core's own acquire) pauses after its mkdir; a real
# `break` clears A's owner-less directory after the settle; B takes it and
# publishes; A resumes. A's link meets B's owner.json (EEXIST): A is not
# taken (exit 75) and B's take - the only one - and its owner.json are
# untouched; nothing is left beside the lock.
rm -rf "$lock"
rc=0; err="$(python3 - "$HSL" "$lock" 2>&1 <<'PY'
import os, re, socket, subprocess, sys
script, lock = sys.argv[1], sys.argv[2]
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass
os.environ["KEEPUR_HOST_SUITE_LOCK"] = lock
os.environ["KEEPUR_HOST_SUITE_LOCK_WAIT_MS"] = "0"
b = {"pid": os.getpid(), "holder": "case-22:B", "startedAt": ns["now_started"](), "host": socket.gethostname(), "command": "suite B"}
seen = {}
real_link = os.link
def paused_link(src_, dst):
    os.link = real_link
    # A is paused here, after its mkdir, before its publication
    br = subprocess.run(["bash", script, "break"], capture_output=True, text=True, timeout=30)
    assert br.returncode == 0 and "cleared" in br.stdout, (br.returncode, br.stdout, br.stderr)
    seen["b"] = ns["try_take"](lock, b)
    seen["b_ino"] = os.lstat(lock).st_ino
    return real_link(src_, dst)
os.link = paused_link
got = ns["acquire"](os.getpid(), "suite A")
os.link = real_link
assert got == 75, got
assert seen["b"] is True, seen
with open(os.path.join(lock, "owner.json")) as f:
    assert f.read() == ns["owner_text"](b), "B's owner.json was touched"
assert os.lstat(lock).st_ino == seen["b_ino"], "B's directory was replaced"
assert os.listdir(lock) == ["owner.json"], os.listdir(lock)
left = sorted(e for e in os.listdir(os.path.dirname(lock)) if e != os.path.basename(lock))
assert left == [], left
print("case-22 ok")
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"case-22 ok"* && "$err" == *"was not taken"*"cleared and taken again"* ]] || die "case-22: a paused taker resuming into a replacement lock: exit $rc: $err"
rm -rf "$lock"

# Case 23: the variant where the paused taker A publishes FIRST, into the
# directory B made: B's own link meets A's owner (EEXIST) and B aborts; A
# finds the directory is not the one it made and aborts too. Neither take
# counts, A's owner record is left in B's directory (not provably A's to
# remove) for an operator break, and nothing is left beside the lock.
rc=0; err="$(python3 - "$HSL" "$lock" 2>&1 <<'PY'
import os, re, socket, subprocess, sys
script, lock = sys.argv[1], sys.argv[2]
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass
os.environ["KEEPUR_HOST_SUITE_LOCK"] = lock
os.makedirs(os.path.dirname(lock), exist_ok=True)
a = {"pid": os.getpid(), "holder": "case-23:A", "startedAt": "2026-10-05T00:00:00.000Z", "host": socket.gethostname(), "command": "suite A"}
b = dict(a, holder="case-23:B", command="suite B", startedAt=ns["now_started"]())
seen = {}
real_link = os.link
def a_link(a_src, a_dst):
    os.link = real_link
    br = subprocess.run(["bash", script, "break"], capture_output=True, text=True, timeout=30)
    assert br.returncode == 0 and "cleared" in br.stdout, (br.returncode, br.stdout, br.stderr)
    def b_link(b_src, b_dst):
        os.link = real_link
        real_link(a_src, a_dst)       # A resumes first: into the B directory
        return real_link(b_src, b_dst)
    os.link = b_link
    try:
        seen["b"] = ns["try_take"](lock, b)
    except ns["Abandoned"] as e:
        seen["b"] = "abandoned: %s" % e
    os.link = real_link
    return None                       # the A link has happened
os.link = a_link
try:
    seen["a"] = ns["try_take"](lock, a)
except ns["Abandoned"] as e:
    seen["a"] = "abandoned: %s" % e
os.link = real_link
assert str(seen["b"]).startswith("abandoned: ") and "cleared and taken again" in seen["b"], seen
assert str(seen["a"]).startswith("abandoned: ") and "did not make" in seen["a"], seen
with open(os.path.join(lock, "owner.json")) as f:
    assert f.read() == ns["owner_text"](a), "the published owner was overwritten"
left = sorted(e for e in os.listdir(os.path.dirname(lock)) if e != os.path.basename(lock))
assert left == [], left
print("case-23 ok")
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"case-23 ok"* ]] || die "case-23: a paused taker publishing first into a replacement directory: exit $rc: $err"
rm -rf "$lock"

# Case 24: break never detaches a live taker's lock (KPR-758 review round
# 5, the reviewer's interleaving): taker A (the core's own take, in a
# thread) pauses after its mkdir; the core's own break judges A's
# owner-less directory after the settle; at break's removal A resumes,
# publishes, passes its checks and "starts its suite"; then break removes
# what it judged, and taker C tries to take. Exactly one take counts (A's):
# break refuses (exit 2, an owner just appeared), A's lock is whole at the
# path (same directory, its owner), C is not taken, nothing is left beside
# the lock. The hook fires on a rename OR an rmdir of the lock path, so a
# break that detaches instead of rmdir-ing fails here.
rm -rf "$lock"
rc=0; err="$(python3 - "$HSL" "$lock" 2>&1 <<'PY'
import os, re, socket, sys, threading
script, lock = sys.argv[1], sys.argv[2]
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass
os.environ["KEEPUR_HOST_SUITE_LOCK"] = lock
os.makedirs(os.path.dirname(lock), exist_ok=True)
a = {"pid": os.getpid(), "holder": "case-24:A", "startedAt": ns["now_started"](), "host": socket.gethostname(), "command": "suite A"}
c = dict(a, holder="case-24:C", command="suite C", startedAt="2026-10-05T00:00:01.000Z")
owner_path = os.path.join(lock, "owner.json")
a_paused, a_go, seen = threading.Event(), threading.Event(), {}
real_link, real_rename, real_rmdir = os.link, os.rename, os.rmdir
def link(s, d):
    if d == owner_path and "a_paused" not in seen:
        seen["a_paused"] = True
        a_paused.set()
        a_go.wait(30)                    # A is paused after its mkdir
    return real_link(s, d)
os.link = link
def take_a():
    try:
        seen["a"] = ns["try_take"](lock, a)
    except Exception as e:
        seen["a"] = "error: %r" % e
    seen["a_ino"] = os.lstat(lock).st_ino if os.path.lexists(lock) else None
t = threading.Thread(target=take_a)
t.start()
assert a_paused.wait(30), "A never paused"
def removal(real):
    def hooked(p, *rest):
        if p == lock and "removal" not in seen:
            seen["removal"] = real.__name__
            a_go.set()                   # A publishes, checks, starts its suite
            t.join(30)
            assert seen["a"] is True, seen
            try:
                return real(p, *rest)    # the removal by break of what it judged
            finally:
                try:
                    seen["c"] = ns["try_take"](lock, c)
                except ns["Abandoned"] as e:
                    seen["c"] = "abandoned: %s" % e
        return real(p, *rest)
    hooked.__name__ = real.__name__
    return hooked
os.rename, os.rmdir = removal(real_rename), removal(real_rmdir)
code = 0
try:
    ns["break_lock"]()
except SystemExit as e:
    code = e.code
os.link, os.rename, os.rmdir = real_link, real_rename, real_rmdir
t.join(30)
assert seen["a"] is True, seen
assert seen.get("c") is False, ("C took the lock while A held it", seen)
assert code == 2, (code, seen)
assert seen.get("removal") == "rmdir", seen
assert os.lstat(lock).st_ino == seen["a_ino"], "A's directory was replaced"
with open(owner_path) as f:
    assert f.read() == ns["owner_text"](a), "A's owner.json was touched"
assert os.listdir(lock) == ["owner.json"], os.listdir(lock)
left = sorted(e for e in os.listdir(os.path.dirname(lock)) if e != os.path.basename(lock))
assert left == [], left
assert ns["release"](a) == 0 and not os.path.lexists(lock)
print("case-24 ok")
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"case-24 ok"* && "$err" == *"no longer empty"*"nothing was removed"* ]] || die "case-24: break raced by a taker publishing into the owner-less lock it judged: exit $rc: $err"
rm -rf "$lock"

# Case 25: break refuses an owner it cannot judge dead - a malformed owner
# file, an owner of another host, an owner-less directory holding strays -
# removing nothing and naming the manual step; an empty owner-less directory
# it clears.
mkdir -p "$lock"; printf '{ half' > "$owner"
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"cannot read"*"rm -r $lock"* && -e "$owner" ]] || die "case-25: break of a malformed owner: exit $rc: $err"
write_owner "$(dead_pid)" "some-other-host" "$(now_iso)"
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"is not this host"*"rm -r $lock"* && -e "$owner" ]] || die "case-25: break of a foreign-host owner: exit $rc: $err"
rm -f "$owner"; touch "$lock/stray"
rc=0; err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"no owner file but holds"*"rm -r $lock"* && -e "$lock/stray" ]] || die "case-25: break of an owner-less lock with strays: exit $rc: $err"
rm -f "$lock/stray"
out="$(bash "$HSL" break)" || die "case-25: break of an empty owner-less lock failed"
[[ "$out" == *"held unknown"*"cleared"* && ! -e "$lock" ]] || die "case-25: break did not clear an empty owner-less lock: $out"
[[ -z "$(ls -A "$tmp/lk")" ]] || die "case-25: break left litter beside the lock: $(ls -A "$tmp/lk")"

# ---- the waiter queue (KPR-999) ------------------------------------------
queue="$lock.queue"
ticket_count() { local n=0 f; for f in "$queue"/*.ticket; do [[ -e "$f" ]] && n=$((n+1)); done; echo "$n"; }
wait_tickets() { for _ in $(seq 1 600); do [[ "$(ticket_count)" -eq "$1" ]] && return 0; sleep 0.02; done; return 1; }
wait_file() { for _ in $(seq 1 600); do [[ -e "$1" ]] && return 0; sleep 0.02; done; return 1; }
write_ticket() { # name pid host startedAt
  mkdir -p "$queue"
  python3 - "$queue/$1" "$2" "$3" "$4" <<'PY'
import json, sys
path, pid, host, started = sys.argv[1:]
json.dump({"pid": int(pid), "holder": "case-queue:planted", "startedAt": started, "host": host, "command": "planted"}, open(path, "w"), indent=2)
PY
}
cat > "$tmp/hold.sh" <<'SH'
touch "$1"
# Ends by itself once its directory is gone, so no failed run can strand it.
while [[ ! -e "$2" && -d "${2%/*}" ]]; do sleep 0.02; done
SH
# Starts a holder that keeps the lock until $tmp/go exists; sets holder_pid.
start_holder() {
  rm -f "$tmp/held" "$tmp/go"
  bash "$HSL" run -- bash "$tmp/hold.sh" "$tmp/held" "$tmp/go" 2>/dev/null &
  holder_pid=$!
  wait_file "$tmp/held" || die "queue: the holder never took the lock"
}
# order_of <log>: the log's lines joined by spaces.
order_of() { tr '\n' ' ' < "$1" | sed 's/ $//'; }

# Case 26: three waiters are served in arrival order, whatever their polling:
# the first to arrive polls slowest and the last fastest, so a race on polling
# alone would run them backwards.
rm -rf "$lock"; log="$tmp/c26.log"; : > "$log"
start_holder
w_pids=""
n=0
for spec in w1:800 w2:200 w3:20; do
  n=$((n+1))
  KEEPUR_HOST_SUITE_LOCK_POLL_MS="${spec#*:}" KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo ${spec%:*} >> '$log'" 2>/dev/null &
  w_pids="$w_pids $!"
  wait_tickets "$n" || die "case-26: waiter ${spec%:*} never joined the queue"
done
touch "$tmp/go"
wait "$holder_pid" || true
for p in $w_pids; do wait "$p" || die "case-26: waiter $p failed"; done
[[ "$(order_of "$log")" == "w1 w2 w3" ]] || die "case-26: served out of order: $(order_of "$log")"
[[ ! -e "$lock" && ! -e "$queue" ]] || die "case-26: the lock or the queue was left behind"

# Case 27: a holder that runs again lands behind the waiter already queued,
# though the lock reads free when it arrives (the 2026-11-05 starvation).
rm -rf "$lock"; log="$tmp/c27.log"; : > "$log"
start_holder
KEEPUR_HOST_SUITE_LOCK_POLL_MS=1500 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo waiter >> '$log'" 2>/dev/null &
w=$!
wait_tickets 1 || die "case-27: the waiter never joined the queue"
touch "$tmp/go"
wait "$holder_pid" || true
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo rerun >> '$log'" 2>/dev/null &
r=$!
wait "$w" || die "case-27: the waiter failed"
wait "$r" || die "case-27: the re-run failed"
[[ "$(order_of "$log")" == "waiter rerun" ]] || die "case-27: the re-run jumped the waiter: $(order_of "$log")"

# Case 28: only the head may take: a live ticket ahead keeps a later run off a
# FREE lock; at wait 0 that run is refused at once, naming the ticket; it
# leaves the queue and the ticket ahead is untouched.
rm -rf "$lock" "$queue"
write_ticket "1.$$.aa.ticket" "$$" "$(hostname)" "$(now_iso)"
before="$(cat "$queue/1.$$.aa.ticket")"
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=0 bash "$HSL" run -- touch "$tmp/c28-ran" 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 && "$err" == *"is free but 1 waiter(s) queued ahead"*"pid $$"* ]] || die "case-28: a run behind a live ticket on a free lock: exit $rc: $err"
[[ ! -e "$tmp/c28-ran" && ! -e "$lock" ]] || die "case-28: the run took the lock past the head"
[[ "$(ticket_count)" -eq 1 && "$(cat "$queue/1.$$.aa.ticket")" == "$before" ]] || die "case-28: the ticket ahead was disturbed, or the run stayed queued"
rm -rf "$queue"

# Case 29: a dead waiter is reaped: one killed in the queue does not hold up
# the waiter behind it; planted tickets of a gone pid and of a reused pid
# (the owner rule) are removed by the next run, which takes a free lock at once.
rm -rf "$lock"; log="$tmp/c29.log"; : > "$log"
start_holder
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo killed >> '$log'" 2>/dev/null &
w1=$!
wait_tickets 1 || die "case-29: w1 never joined the queue"
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo survivor >> '$log'" 2>"$tmp/c29.err" &
w2=$!
wait_tickets 2 || die "case-29: w2 never joined the queue"
kill -KILL "$w1"
wait "$w1" 2>/dev/null || true
touch "$tmp/go"
wait "$holder_pid" || true
wait "$w2" || die "case-29: the waiter behind a dead one failed"
[[ "$(order_of "$log")" == "survivor" ]] || die "case-29: wrong runs: $(order_of "$log")"
[[ "$(cat "$tmp/c29.err")" == *"removed the queue ticket of a dead waiter"* ]] || die "case-29: the reap was not reported: $(cat "$tmp/c29.err")"
[[ ! -e "$queue" ]] || die "case-29: the queue outlived its last ticket"
write_ticket "1.$(dead_pid).ab.ticket" "$(dead_pid)" "$(hostname)" "$(now_iso)"
write_ticket "2.$$.cd.ticket" "$$" "$(hostname)" "2000-01-01T00:00:00.000Z"
start=$SECONDS
rc=0; KEEPUR_HOST_SUITE_LOCK_WAIT_MS=0 bash "$HSL" run -- touch "$tmp/c29-ran" 2>/dev/null || rc=$?
[[ "$rc" -eq 0 && -e "$tmp/c29-ran" ]] || die "case-29: dead tickets ahead blocked the run (exit $rc)"
[[ ! -e "$queue" ]] || die "case-29: dead tickets were not reaped: $(ls -A "$queue")"

# Case 30: a ticket that cannot be judged (malformed, another host) never
# wedges the queue: it is passed over, left in place, and shown by status.
rm -rf "$lock" "$queue"
mkdir -p "$queue"; printf '{ half' > "$queue/1.1.ab.ticket"
write_ticket "2.$$.cd.ticket" "$$" "some-other-host" "$(now_iso)"
mkfifo "$queue/3.1.ab.ticket"
printf '\377\376' > "$queue/4.1.ab.ticket"
printf '{"pid": 99999999999999999999, "holder": "h", "startedAt": "2026-10-05T00:00:00.000Z", "host": "%s", "command": "c"}' "$(hostname)" > "$queue/5.1.ab.ticket"
rc=0; KEEPUR_HOST_SUITE_LOCK_WAIT_MS=0 bash "$HSL" run -- touch "$tmp/c30-ran" 2>/dev/null || rc=$?
[[ "$rc" -eq 0 && -e "$tmp/c30-ran" ]] || die "case-30: an unjudgeable ticket blocked the run (exit $rc)"
[[ "$(ticket_count)" -eq 5 ]] || die "case-30: an unjudgeable ticket was removed"
out="$(bash "$HSL" status)"
[[ "$out" == "free"*"queued 5, next first:"*"1. unknown: ticket 1.1.ab.ticket - the owner file is not JSON"*"2. unknown:"*"is not this host"*"3. unknown: ticket 3.1.ab.ticket - the ticket is not a regular file"*"4. unknown: ticket 4.1.ab.ticket - the ticket cannot be judged"*"5. unknown: ticket 5.1.ab.ticket - the ticket cannot be judged"* ]] || die "case-30: status: $out"
rm -rf "$queue"

# Case 31: the break path is unchanged by a queue: a dead owner refuses every
# run at once, including one not at the head, and is never broken; break
# clears it and leaves the queue alone; the waiter then takes in its turn.
rm -rf "$lock" "$queue"
write_owner "$(dead_pid)" "$(hostname)" "$(now_iso)"
write_ticket "1.$$.aa.ticket" "$$" "$(hostname)" "$(now_iso)"
before="$(cat "$queue/1.$$.aa.ticket")"
owner_before="$(cat "$owner")"
start=$SECONDS
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 75 && "$err" == *"never broken automatically"* ]] || die "case-31: a dead owner with a queue: exit $rc: $err"
(( SECONDS - start < 10 )) || die "case-31: a dead owner was waited on"
[[ "$(cat "$owner")" == "$owner_before" ]] || die "case-31: the dead owner was broken"
out="$(bash "$HSL" break)" || die "case-31: break failed"
[[ "$out" == *"cleared"* && ! -e "$lock" && ! -e "$lock.breaking" ]] || die "case-31: break: $out"
[[ "$(ticket_count)" -eq 1 && "$(cat "$queue/1.$$.aa.ticket")" == "$before" ]] || die "case-31: break touched the queue"
rc=0; KEEPUR_HOST_SUITE_LOCK_WAIT_MS=0 bash "$HSL" run -- true 2>/dev/null || rc=$?
[[ "$rc" -eq 75 ]] || die "case-31: a run took a broken lock past the head (exit $rc)"
rm -rf "$queue"
rc=0; write_owner "$$" "$(hostname)" "$(now_iso)"
write_ticket "1.$$.aa.ticket" "$$" "$(hostname)" "$(now_iso)"
err="$(bash "$HSL" break 2>&1)" || rc=$?
[[ "$rc" -eq 2 && "$err" == *"refuses a LIVE owner"* ]] || die "case-31: break of a live owner with a queue: exit $rc: $err"
[[ "$(ticket_count)" -eq 1 ]] || die "case-31: a refused break touched the queue"
rm -rf "$lock" "$queue"

# Case 32: status shows the queue next-first and changes nothing; with nobody
# queued it prints exactly what it always did.
rm -rf "$lock"; log="$tmp/c32.log"; : > "$log"
start_holder
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo a >> '$log'" 2>/dev/null &
wa=$!
wait_tickets 1 || die "case-32: a never joined the queue"
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- bash -c "echo b >> '$log'" 2>/dev/null &
wb=$!
wait_tickets 2 || die "case-32: b never joined the queue"
out="$(bash "$HSL" status)"
[[ "$out" == "held live: its pid $holder_pid is running"*"queued 2, next first:"*"1. live: pid $wa "*"2. live: pid $wb "* ]] || die "case-32: status: $out"
[[ "$(ticket_count)" -eq 2 ]] || die "case-32: status changed the queue"
touch "$tmp/go"
wait "$holder_pid" || true; wait "$wa" || true; wait "$wb" || true
[[ "$(bash "$HSL" status)" == "free" ]] || die "case-32: status after the queue drained: $(bash "$HSL" status)"

# Case 33: every way out leaves the queue: a TERM while queued (143), a wait
# that runs out (75); and a queue that cannot be written degrades to an
# unqueued take rather than blocking it.
rm -rf "$lock"
start_holder
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- touch "$tmp/c33-ran" 2>/dev/null &
w=$!
wait_tickets 1 || die "case-33: the waiter never joined the queue"
kill -TERM "$w"
rc=0; wait "$w" || rc=$?
[[ "$rc" -eq 143 && ! -e "$tmp/c33-ran" ]] || die "case-33: a TERM-ed waiter exited $rc, expected 143 with no run"
[[ "$(ticket_count)" -eq 0 && ! -e "$queue" ]] || die "case-33: a TERM-ed waiter stayed queued"
rc=0; KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=200 bash "$HSL" run -- true 2>/dev/null || rc=$?
[[ "$rc" -eq 75 && ! -e "$queue" ]] || die "case-33: a timed-out waiter: exit $rc, queue left: $(ls -A "$queue" 2>/dev/null)"
touch "$tmp/go"
wait "$holder_pid" || true
: > "$queue"
rc=0; err="$(bash "$HSL" run -- true 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"this run is not queued"* && ! -e "$lock" ]] || die "case-33: an unwritable queue: exit $rc: $err"
rm -f "$queue"
# A queue that cannot be listed: a run arriving then goes unqueued, and a run
# already queued when it stops being readable drops out of the queue and takes.
mkdir -p "$queue"; chmod 300 "$queue"
rc=0; err="$(KEEPUR_HOST_SUITE_LOCK_WAIT_MS=0 bash "$HSL" run -- touch "$tmp/c33-unlisted" 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 0 && -e "$tmp/c33-unlisted" && "$err" == *"this run is not queued"* ]] || die "case-33: an unlistable queue on arrival: exit $rc: $err"
chmod 700 "$queue"; rmdir "$queue"
start_holder
KEEPUR_HOST_SUITE_LOCK_POLL_MS=20 KEEPUR_HOST_SUITE_LOCK_WAIT_MS=60000 bash "$HSL" run -- touch "$tmp/c33-degraded" 2>"$tmp/c33.err" &
w=$!
wait_tickets 1 || die "case-33: the waiter never joined the queue"
chmod 300 "$queue"
for _ in $(seq 1 600); do grep -q "cannot be read; this run is not queued" "$tmp/c33.err" && break; sleep 0.02; done
touch "$tmp/go"
wait "$holder_pid" || true
rc=0; wait "$w" || rc=$?
[[ "$rc" -eq 0 && -e "$tmp/c33-degraded" ]] || die "case-33: a queued run whose queue became unreadable: exit $rc: $(cat "$tmp/c33.err")"
[[ "$(cat "$tmp/c33.err")" == *"this run is not queued"* ]] || die "case-33: the degrade was not said: $(cat "$tmp/c33.err")"
chmod 700 "$queue" 2>/dev/null || true; rm -rf "$queue"
[[ -z "$(ls -A "$tmp/lk")" ]] || die "case-33: the queue cases left litter beside the lock: $(ls -A "$tmp/lk")"

# Case 34: publication order (KPR-999 review rounds 3 to 5). B reads an empty
# queue and pauses; A publishes; C sees A and publishes; B resumes and ties A.
# A ticket C saw stays ahead of C whichever way the overlapping pair falls, and
# no ticket moves once published. Reading a directory named like a ticket leaks
# no descriptor.
rm -rf "$lock" "$queue"
rc=0; err="$(python3 - "$HSL" "$lock" 2>&1 <<'PY'
import os, re, socket, sys
script, lock = sys.argv[1], sys.argv[2]
src = open(script).read()
core = re.search(r"\nHSL_PY='\n(.*?)\n'\n", src, re.S).group(1)
ns = {"__name__": "hsl_core"}
sys.argv = ["hsl", "noop"]
try:
    exec(compile(core, "hsl-core", "exec"), ns)
except SystemExit:
    pass
q = ns["queue_dir"](lock)
os.makedirs(os.path.dirname(lock), exist_ok=True)
rec = {"pid": 100, "holder": "case-34", "startedAt": "2026-10-05T00:00:00.000Z", "host": socket.gethostname(), "command": "c"}
real_queued = ns["queued"]
seen = {}
def stale_read(d):
    got = real_queued(d)
    if "a" not in seen:
        ns["queued"] = real_queued
        seen["a"] = ns["publish_ticket"](d, dict(rec, pid=200))
        seen["c"] = ns["publish_ticket"](d, dict(rec, pid=300))
        ns["queued"] = stale_read
    return got
ns["queued"] = stale_read
b = ns["publish_ticket"](q, rec)
ns["queued"] = real_queued
order = real_queued(q)
assert sorted(order) == sorted([seen["a"], seen["c"], b]), order
assert order.index(seen["a"]) < order.index(seen["c"]), (order, seen)
assert seen["a"].startswith("1.200.") and seen["c"].startswith("2.300.") and b.startswith("1.100."), (order, seen)
for n in order:
    ns["drop_ticket"](q, n)
assert not os.path.lexists(q), "the queue outlived its tickets"
os.mkdir(q)
os.mkdir(os.path.join(q, "1.1.ab.ticket"))
before = len(os.listdir("/dev/fd"))
for _ in range(200):
    r = ns["read_ticket"](q, "1.1.ab.ticket")
    assert r[1] == "unknown" and "not a regular file" in r[2], r
assert len(os.listdir("/dev/fd")) == before, "read_ticket leaked descriptors"
print("case-34 ok")
PY
)" || rc=$?
[[ "$rc" -eq 0 && "$err" == *"case-34 ok"* ]] || die "case-34: publication order: exit $rc: $err"
rm -rf "$lock" "$queue"

# Case 11: usage and config errors exit 2.
rc=0; bash "$HSL" run >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || die "case-11: run with no command exited $rc, expected 2"
rc=0; KEEPUR_HOST_SUITE_LOCK=relative/lock bash "$HSL" status >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || die "case-11: a relative lock path exited $rc, expected 2"
rc=0; KEEPUR_HOST_SUITE_LOCK_WAIT_MS=soon bash "$HSL" run -- true >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || die "case-11: a bad wait exited $rc, expected 2"
rc=0; KEEPUR_HOST_SUITE_LOCK_STOP_MS=soon bash "$HSL" run -- true >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 && ! -e "$lock" ]] || die "case-11: a bad stop bound exited $rc, expected 2 (lock untaken)"
rc=0; bash "$HSL" run -- "$tmp/no-such-command" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 127 && ! -e "$lock" ]] || die "case-11: a missing command exited $rc, expected 127 with the lock released"

if [[ "$fail" -ne 0 ]]; then exit 1; fi
echo "host-suite-lock tests ok"
