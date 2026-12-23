#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PH="$HERE/../phase.sh"
bash -n "$PH"

tmp="$(mktemp -d)"
bg=()
cleanup() {
  local p
  for p in ${bg[@]+"${bg[@]}"}; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done
  rm -rf "$tmp"
}
trap cleanup EXIT
REAL_HOME="$HOME"
export KPR_PHASE_HOME="$tmp/home"
export HOME="$tmp/fakehome"   # a default-home leak would land here, never in the real ~

fail() { echo "FAIL $*" >&2; exit 1; }
status() { local s=0; "$@" >/dev/null 2>&1 || s=$?; echo "$s"; }
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p"; }

# No record: empty output, status 3 (distinct from the failure status 2).
out="$(bash "$PH" get sess-a)" && fail "get with no record exited 0"
[[ -z "$out" ]] || fail "no-record get printed output"
[[ "$(status bash "$PH" get sess-a)" == 3 ]] || fail "no-record status must be 3"
[[ "$(status bash "$PH" get 'bad key')" == 2 ]] || fail "failure status must be 2"
[[ ! -e "$HOME/.keepur" ]] || fail "default home touched despite KPR_PHASE_HOME"

# Critical flow: guard -> boot(epic,run) -> loop keeps both -> exit -> clear.
bash "$PH" set sess-a drive-epic guard
out="$(bash "$PH" get sess-a)"
[[ "$(field "$out" phase)" == guard ]] || fail "guard phase"
[[ -z "$(field "$out" epic)" && -z "$(field "$out" run)" ]] || fail "guard must carry no epic/run"
bash "$PH" set sess-a drive-epic boot --epic KPR-1 --run run-9
bash "$PH" set sess-a drive-epic loop
out="$(bash "$PH" get sess-a)"
[[ "$(field "$out" phase)" == loop && "$(field "$out" epic)" == KPR-1 && "$(field "$out" run)" == run-9 ]] || fail "loop must keep epic and run"
bash "$PH" set sess-a drive-epic exit --run run-10
out="$(bash "$PH" get sess-a)"
[[ "$(field "$out" phase)" == exit && "$(field "$out" epic)" == KPR-1 && "$(field "$out" run)" == run-10 ]] || fail "exit keeps epic, takes new run"
bash "$PH" clear sess-a
[[ "$(status bash "$PH" get sess-a)" == 3 ]] || fail "clear must remove the record"
bash "$PH" clear sess-a   # clearing nothing is fine

# Phase -> file mapping (the contract the drive-epic phase files are written to).
for p in ruling guard boot loop exit tree; do
  bash "$PH" set sess-m drive-epic "$p"
  [[ "$(field "$(bash "$PH" get sess-m)" file)" == "skills/drive-epic/phases/$p.md" ]] || fail "file mapping for $p"
done

# Unknown phase/skill and bad args fail cleanly with no write.
bash "$PH" clear sess-m
[[ "$(status bash "$PH" set sess-u drive-epic nope)" == 2 ]] || fail "unknown phase"
[[ "$(status bash "$PH" set sess-u other-skill loop)" == 2 ]] || fail "unknown skill"
[[ "$(status bash "$PH" set sess-u drive-epic loop --bogus x)" == 2 ]] || fail "unknown flag"
[[ "$(status bash "$PH" set ../escape drive-epic loop)" == 2 ]] || fail "path-traversal key"
[[ "$(status bash "$PH" get sess-u)" == 3 ]] || fail "failed set must not write"
[[ "$(status bash "$PH" nonsense)" == 2 ]] || fail "unknown subcommand"
[[ "$(KPR_PHASE_HOME=relative status bash "$PH" get x)" == 2 ]] || fail "relative home"

# get validates the stored record against the inventory (phase_list): a record
# naming an unknown phase or skill, or a file other than its phase's, is a
# failure (2) with nothing on stdout, never a record (0) or no record (3).
bash "$PH" set sess-v drive-epic loop --epic KPR-1 --run run-1
recv="$KPR_PHASE_HOME/sess-v.rec"
printf 'skill=drive-epic\nphase=unknown\nfile=skills/drive-epic/phases/unknown.md\nepic=KPR-1\nrun=run-1\n' >"$recv"
out="$(bash "$PH" get sess-v 2>/dev/null)" && fail "unknown phase in record exited 0"
[[ -z "$out" ]] || fail "unknown-phase get printed a record"
[[ "$(status bash "$PH" get sess-v)" == 2 ]] || fail "unknown phase in record must exit 2"
err="$(bash "$PH" get sess-v 2>&1 >/dev/null || true)"
[[ "$err" == *"unknown phase"* ]] || fail "unknown phase must be named"
printf 'skill=other-skill\nphase=loop\nfile=skills/other-skill/phases/loop.md\n' >"$recv"
[[ "$(status bash "$PH" get sess-v)" == 2 ]] || fail "unknown skill in record must exit 2"
printf 'skill=drive-epic\nphase=loop\nfile=skills/drive-epic/phases/boot.md\n' >"$recv"
[[ "$(status bash "$PH" get sess-v)" == 2 ]] || fail "mismatched file in record must exit 2"
printf 'phase=loop\nfile=skills/drive-epic/phases/loop.md\n' >"$recv"
[[ "$(status bash "$PH" get sess-v)" == 2 ]] || fail "record without skill must exit 2"
printf 'skill=drive-epic\nphase=loop\nfile=skills/drive-epic/phases/loop.md\nepic=KPR-1\n' >"$recv"
out="$(bash "$PH" get sess-v)" || fail "a valid hand-written record must read"
[[ "$(field "$out" phase)" == loop && "$(field "$out" epic)" == KPR-1 ]] || fail "valid record fields"
bash "$PH" clear sess-v

# Isolation: one session's key never sees another's record.
bash "$PH" set sess-1 drive-epic boot --epic KPR-1 --run r1
[[ "$(status bash "$PH" get sess-2)" == 3 ]] || fail "other key sees record"
[[ "$(status bash "$PH" get sess-)" == 3 ]] || fail "prefix key sees record"
bash "$PH" set sess-2 drive-epic guard
bash "$PH" clear sess-2
[[ "$(field "$(bash "$PH" get sess-1)" epic)" == KPR-1 ]] || fail "clear of one key touched another"

# prune: only records older than 7 days go.
bash "$PH" set old-8d drive-epic loop
bash "$PH" set old-6d drive-epic loop
touch -t "$(date -u -v-8d +%Y%m%d%H%M 2>/dev/null || date -u -d '8 days ago' +%Y%m%d%H%M)" "$KPR_PHASE_HOME/old-8d.rec"
touch -t "$(date -u -v-6d +%Y%m%d%H%M 2>/dev/null || date -u -d '6 days ago' +%Y%m%d%H%M)" "$KPR_PHASE_HOME/old-6d.rec"
out="$(bash "$PH" prune)"
[[ "$out" == "pruned 1" ]] || fail "prune count: $out"
[[ "$(status bash "$PH" get old-8d)" == 3 ]] || fail "8-day record kept"
[[ "$(status bash "$PH" get old-6d)" == 0 ]] || fail "6-day record removed"
[[ "$(status bash "$PH" get sess-1)" == 0 ]] || fail "fresh record removed"

# Filesystem failure is exit 2, never 3 (the adapter's fence tells them apart).
if [[ "$(id -u)" != 0 ]]; then
  bash "$PH" set sess-fs drive-epic loop
  chmod 000 "$KPR_PHASE_HOME"
  s_get="$(status bash "$PH" get sess-fs)"; s_prune="$(status bash "$PH" prune)"
  chmod 700 "$KPR_PHASE_HOME"
  [[ "$s_get" == 2 ]] || fail "inaccessible home: get must exit 2, got $s_get"
  [[ "$s_prune" == 2 ]] || fail "inaccessible home: prune must exit 2, got $s_prune"
fi
echo x >"$tmp/notadir"
[[ "$(KPR_PHASE_HOME="$tmp/notadir" status bash "$PH" get x)" == 2 ]] || fail "home is a file: get must exit 2"
[[ "$(KPR_PHASE_HOME="$tmp/notadir/sub" status bash "$PH" set x drive-epic loop)" == 2 ]] || fail "uncreatable home: set must exit 2"

# Writers and prune share a lock: a held lock fails both with 2 (never 3/0),
# and a stale-looking record replaced concurrently survives prune.
H="$KPR_PHASE_HOME"; me_host="$(hostname 2>/dev/null || echo host)"
nodebris() { [[ -z "$(find "$H" -maxdepth 1 -name '.tmp.*' -print)" ]]; }
fast() { KPR_PHASE_LOCK_WAIT=1 status bash "$PH" "$@"; }

# A lock is never broken, whatever its token: live pid, dead pid, other host.
# Both commands exit 2 within the wait, the lock is intact, no .tmp.* is left,
# and the diagnostic names the .lock path and its token.
sleep 300 & live=$!; bg+=("$live")
sleep 0 & dead=$!; wait "$dead"
for tok in "$live:$me_host:t1" "$dead:$me_host:t3" "999999:other-host-x:t2"; do
  ln -s "$tok" "$H/.lock"
  start=$SECONDS
  [[ "$(fast set sess-l drive-epic loop)" == 2 ]] || fail "set must honor lock $tok"
  [[ "$(fast prune)" == 2 ]] || fail "prune must honor lock $tok"
  (( SECONDS - start <= 6 )) || fail "wait not bounded for $tok"
  [[ -L "$H/.lock" && "$(readlink "$H/.lock")" == "$tok" ]] || fail "lock $tok was removed or changed"
  nodebris || fail "tmp record left after lock failure ($tok)"
  [[ ! -e "$H/.lock.break" && ! -L "$H/.lock.break" ]] || fail ".lock.break created ($tok)"
  [[ "$(status bash "$PH" get sess-l)" == 3 ]] || fail "failed set must not write ($tok)"
  out="$(KPR_PHASE_LOCK_WAIT=1 bash "$PH" set sess-l drive-epic loop 2>&1 >/dev/null || true)"
  [[ "$out" == *"$H/.lock"* && "$out" == *"$tok"* && "$out" == *"by hand"* ]] || fail "diagnostic must name .lock, token and hand removal: $out"
  rm -f "$H/.lock"
done
# An old .lock.break from an earlier build is ignored: not required, not removed.
ln -s "$dead:$me_host:t5" "$H/.lock.break"
[[ "$(fast set sess-l drive-epic loop)" == 0 ]] || fail "stale .lock.break must be ignored"
[[ -L "$H/.lock.break" && ! -e "$H/.lock" && ! -L "$H/.lock" ]] || fail "break link touched or lock left"
rm -f "$H/.lock.break"; bash "$PH" clear sess-l
kill "$live" 2>/dev/null || true; wait "$live" 2>/dev/null || true

# Unremovable/foreign things at .lock never busy-loop past the wait and are untouched.
for kind in file dir; do
  if [[ $kind == file ]]; then : >"$H/.lock"; else mkdir "$H/.lock"; : >"$H/.lock/x"; fi
  start=$SECONDS
  [[ "$(fast set sess-l drive-epic loop)" == 2 ]] || fail "$kind at .lock: set must exit 2"
  [[ "$(fast prune)" == 2 ]] || fail "$kind at .lock: prune must exit 2"
  (( SECONDS - start <= 6 )) || fail "$kind at .lock: wait not bounded"
  [[ -e "$H/.lock" ]] || fail "$kind at .lock was removed"
  [[ -z "$(find "$H/.lock" -type l 2>/dev/null)" ]] || fail "stray link inside $kind lock"
  nodebris || fail "tmp record left ($kind)"
  rm -rf "$H/.lock"
done
# Lock wait must be a non-negative integer.
for w in abc -1 1.5; do
  [[ "$(KPR_PHASE_LOCK_WAIT="$w" status bash "$PH" prune)" == 2 ]] || fail "bad lock wait '$w' must exit 2"
done
[[ "$(KPR_PHASE_LOCK_WAIT=abc status bash "$PH" set sess-w drive-epic loop)" == 2 ]] || fail "bad lock wait: set"
[[ "$(status bash "$PH" get sess-w)" == 3 ]] || fail "bad lock wait must not write"

# State-home trust: symlinked and group/other-writable homes are refused.
# (A foreign-owned home needs root to construct; not tested here.)
mkdir "$tmp/real"; chmod 700 "$tmp/real"; ln -s "$tmp/real" "$tmp/linkhome"
[[ "$(KPR_PHASE_HOME="$tmp/linkhome" status bash "$PH" get x)" == 2 ]] || fail "symlinked home must exit 2"
[[ "$(KPR_PHASE_HOME="$tmp/linkhome" status bash "$PH" set x drive-epic loop)" == 2 ]] || fail "symlinked home: set"
for m in 770 707 777 702 720; do
  mkdir "$tmp/wr"; chmod "$m" "$tmp/wr"
  [[ "$(KPR_PHASE_HOME="$tmp/wr" status bash "$PH" get x)" == 2 ]] || fail "home mode $m must exit 2"
  rmdir "$tmp/wr"
done
mkdir "$tmp/ok"; chmod 755 "$tmp/ok"
[[ "$(KPR_PHASE_HOME="$tmp/ok" status bash "$PH" get x)" == 3 ]] || fail "755 home is acceptable"
# Lock wait is decimal: leading zeros are not octal.
for w in 08 010 0; do
  [[ "$(KPR_PHASE_LOCK_WAIT="$w" status bash "$PH" prune)" == 0 ]] || fail "lock wait '$w' must be accepted as decimal"
done

# stat portability: a GNU-like stat (-f prints filesystem text and fails, -c works)
# must not leak -f output into the parse; garbage output must exit 2.
mkdir "$tmp/shim-gnu" "$tmp/shim-bad" "$tmp/shome"; chmod 700 "$tmp/shome"
cat >"$tmp/shim-gnu/stat" <<EOS
#!/bin/sh
if [ "\$1" = "-f" ]; then echo "  File: \"\$3\""; echo "    ID: 0 Namelen: 255 Type: ext2/ext3"; exit 1; fi
if [ "\$1" = "-c" ]; then echo "\$(id -u) 700"; exit 0; fi
exit 1
EOS
cat >"$tmp/shim-bad/stat" <<'EOS'
#!/bin/sh
echo "garbage output"; exit 0
EOS
chmod +x "$tmp/shim-gnu/stat" "$tmp/shim-bad/stat"
g() { PATH="$tmp/shim-gnu:$PATH" KPR_PHASE_HOME="$tmp/shome" "$@"; }
[[ "$(status g bash "$PH" set gk drive-epic loop)" == 0 ]] || fail "GNU-like stat: set"
[[ "$(status g bash "$PH" get gk)" == 0 ]] || fail "GNU-like stat: get"
[[ "$(status g bash "$PH" prune)" == 0 ]] || fail "GNU-like stat: prune"
b() { PATH="$tmp/shim-bad:$PATH" KPR_PHASE_HOME="$tmp/shome" "$@"; }
[[ "$(status b bash "$PH" set gk drive-epic loop)" == 2 ]] || fail "garbage stat: set must exit 2"
[[ "$(status b bash "$PH" get gk)" == 2 ]] || fail "garbage stat: get must exit 2"
[[ "$(status b bash "$PH" prune)" == 2 ]] || fail "garbage stat: prune must exit 2"
old_ts="$(date -u -v-8d +%Y%m%d%H%M 2>/dev/null || date -u -d '8 days ago' +%Y%m%d%H%M)"
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  bash "$PH" set race drive-epic loop
  touch -t "$old_ts" "$KPR_PHASE_HOME/race.rec"
  bash "$PH" set race drive-epic guard & p1=$!
  bash "$PH" prune >/dev/null & p2=$!
  wait "$p1" "$p2"
  [[ "$(field "$(bash "$PH" get race)" phase)" == guard ]] || { [[ "$(status bash "$PH" get race)" == 3 ]] && fail "prune removed a fresh replacement (iteration $i)"; }
  bash "$PH" clear race
done
[[ ! -e "$KPR_PHASE_HOME/.lock" && ! -L "$KPR_PHASE_HOME/.lock" ]] || fail "lock left behind"

# Release disarms before the external rm: a SIGTERM during unlock's rm must not
# make the EXIT trap launch a second unlink (which could delete a lock another
# process just acquired). The rm shim signals phase.sh on its first .lock removal
# (without removing); on any second .lock removal it swaps in another holder's
# lock and then removes whatever is there - the double-unlink hazard.
mkdir "$tmp/shim-rm" "$tmp/rhome"; chmod 700 "$tmp/rhome"
cat >"$tmp/shim-rm/rm" <<'EOS'
#!/bin/sh
for a in "$@"; do case "$a" in */.lock) lk="$a";; esac; done
if [ -n "${lk:-}" ]; then
  echo x >>"$RM_COUNT"
  if [ "$(wc -l <"$RM_COUNT")" -eq 1 ]; then kill -TERM "$PPID"; exit 0; fi
  /bin/rm -f "$lk"; ln -s "other:host:newholder" "$lk"; /bin/rm -f "$lk"
  exit 0
fi
exec /bin/rm "$@"
EOS
chmod +x "$tmp/shim-rm/rm"
: >"$tmp/rm-count"
rs="$( { PATH="$tmp/shim-rm:$PATH" RM_COUNT="$tmp/rm-count" KPR_PHASE_HOME="$tmp/rhome" bash "$PH" set sess-r drive-epic loop >/dev/null 2>&1; echo $?; } 2>/dev/null )"
[[ "$rs" == 143 ]] || fail "SIGTERM during unlock: expected 143, got $rs"
[[ "$(wc -l <"$tmp/rm-count" | tr -d ' ')" == 1 ]] || fail "unlock was re-run by the EXIT trap (double unlink)"
rm -f "$tmp/rhome/.lock"

# Unit bullet: set with epic only / run only, and a later set keeps what it was not given.
bash "$PH" set sess-p drive-epic boot --epic KPR-7
out="$(bash "$PH" get sess-p)"
[[ "$(field "$out" epic)" == KPR-7 && -z "$(field "$out" run)" ]] || fail "epic-only set"
bash "$PH" set sess-p drive-epic loop --run r-7
out="$(bash "$PH" get sess-p)"
[[ "$(field "$out" epic)" == KPR-7 && "$(field "$out" run)" == r-7 ]] || fail "run-only set must keep epic"
bash "$PH" set sess-p drive-epic exit --epic KPR-8
out="$(bash "$PH" get sess-p)"
[[ "$(field "$out" epic)" == KPR-8 && "$(field "$out" run)" == r-7 ]] || fail "epic override must keep run"
[[ "$(field "$out" skill)" == drive-epic ]] || fail "skill field"
bash "$PH" clear sess-p
[[ "$(status bash "$PH" get sess-p)" == 3 ]] || fail "clear sess-p"

# phases lists the canonical inventory read-only; every listed phase is settable.
[[ "$(bash "$PH" phases drive-epic | tr '\n' ' ')" == "ruling guard boot loop exit tree " ]] || fail "phases drive-epic inventory"
[[ "$(status bash "$PH" phases nope)" == 2 ]] || fail "phases unknown skill must exit 2"
[[ "$(status bash "$PH" phases)" == 2 ]] || fail "phases without a skill must exit 2"
for p in $(bash "$PH" phases drive-epic); do
  bash "$PH" set sess-ph drive-epic "$p" || fail "listed phase $p must be settable"
done
bash "$PH" clear sess-ph

# prune removes nothing but old *.rec records: other old files survive; empty prune reports 0.
printf 'keep\n' >"$KPR_PHASE_HOME/notes.txt"
touch -t "$(date -u -v-30d +%Y%m%d%H%M 2>/dev/null || date -u -d '30 days ago' +%Y%m%d%H%M)" "$KPR_PHASE_HOME/notes.txt"
[[ "$(bash "$PH" prune)" == "pruned 0" ]] || fail "prune with nothing old must report 0"
[[ -f "$KPR_PHASE_HOME/notes.txt" ]] || fail "prune removed a non-record file"
rm -f "$KPR_PHASE_HOME/notes.txt"

# Default state home (KPR_PHASE_HOME unset) resolves under $HOME/.keepur/phase, mode 0700 --
# here the fake HOME, so the operator's real state home is never involved.
( unset KPR_PHASE_HOME
  [[ "$(status bash "$PH" get dflt)" == 3 ]] || exit 11
  bash "$PH" set dflt drive-epic guard || exit 12
  [[ -f "$HOME/.keepur/phase/dflt.rec" ]] || exit 13
  [[ "$(stat -f %Lp "$HOME/.keepur/phase" 2>/dev/null || stat -c %a "$HOME/.keepur/phase")" == 700 ]] || exit 14
) || fail "default state home under fake HOME (step $?)"
[[ "$HOME" == "$tmp/fakehome" && "$HOME" != "$REAL_HOME" ]] || fail "HOME not isolated"
[[ -z "$(find "$KPR_PHASE_HOME" -maxdepth 1 -name 'dflt.rec')" ]] || fail "default-home write leaked into the override home"

echo "phase tests ok"
