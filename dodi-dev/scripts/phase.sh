#!/usr/bin/env bash
# Phase record: one small file per session key, declaring which phase of a
# phased skill (drive-epic in v1) the session is in. The Claude Code adapter
# reads it for the phase brief and the merge fence; a phased router re-reads it
# after a compaction or resume. The skill declares its own transitions.
#
# Usage:
#   phase.sh set <key> <skill> <phase> [--epic <id>] [--run <driver-run-id>]
#   phase.sh get <key>        prints skill=, phase=, file=, and epic=/run= when stored;
#                             a record naming an unknown skill/phase (or a file
#                             other than the phase's) is an error (2)
#   phase.sh clear <key>
#   phase.sh prune            removes records not written for more than 7 days
#   phase.sh phases <skill>   prints the skill's phases, one per line (read-only)
# A later `set` without --epic/--run keeps the stored values.
#
# Exit: 0 ok; 2 error (usage, unknown skill or phase, unsafe key, state home, lock);
#       3 `get` found no record (distinct from a failure, never a guard record).
# State home: $KPR_PHASE_HOME (absolute), default ~/.keepur/phase (mode 0700).
set -Eeuo pipefail
# Any unexpected operational failure is a failure (2), never "no record" (3).
trap 'exit 2' ERR

die() { echo "phase.sh: $*" >&2; exit 2; }

# Phase inventory and phase-to-file mapping — the contract the skill's phase
# files are written to. phase_list is the single source of the phases per skill;
# phase_file derives from it. Paths are relative to the plugin root.
phase_list() {
  case "$1" in
    drive-epic) printf '%s\n' ruling guard boot loop exit tree ;;
    *) return 1 ;;
  esac
}

phase_file() {
  local list p
  list="$(phase_list "$1")" || return 1
  for p in $list; do
    if [[ "$p" == "$2" ]]; then
      printf 'skills/%s/phases/%s.md\n' "$1" "$p"
      return 0
    fi
  done
  return 1
}

# owner_mode <path>: prints "<uid> <octal mode>" (BSD stat, then GNU stat).
owner_mode() {
  # Each probe's output is kept apart and trusted only if that probe succeeded
  # and printed exactly "<uid> <octal mode>": GNU `stat -f` prints filesystem
  # text to stdout while failing on the format operand.
  local out
  if out="$(stat -f '%u %Lp' "$1" 2>/dev/null)" && [[ "$out" =~ ^[0-9]+\ [0-7]+$ ]]; then
    printf '%s\n' "$out"; return 0
  fi
  if out="$(stat -c '%u %a' "$1" 2>/dev/null)" && [[ "$out" =~ ^[0-9]+\ [0-7]+$ ]]; then
    printf '%s\n' "$out"; return 0
  fi
  return 1
}

# Trust model as clean-park: the home must be a real directory (not a symlink)
# owned by this user and not group/other-writable; a chmod failure is fatal.
state_home() {
  local home="${KPR_PHASE_HOME:-$HOME/.keepur/phase}" om uid mode
  [[ "$home" == /* ]] || die "KPR_PHASE_HOME must be absolute"
  [[ ! -L "$home" ]] || die "state home $home is a symlink"
  if [[ ! -e "$home" ]]; then
    mkdir -p "$home" || die "cannot create state home $home"
    chmod 700 "$home" || die "cannot set mode 0700 on state home $home"
  fi
  [[ ! -L "$home" && -d "$home" ]] || die "state home $home is not a directory"
  om="$(owner_mode "$home")" || die "cannot stat state home $home"
  uid="${om%% *}"; mode="${om##* }"
  [[ "$uid" == "$(id -u)" ]] || die "state home $home belongs to another user"
  [[ "$mode" =~ ^[0-7]+$ ]] || die "cannot read mode of state home $home"
  (( (8#$mode & 8#022) == 0 )) || die "state home $home is group/other-writable"
  [[ -r "$home" && -w "$home" && -x "$home" ]] || die "state home $home is not accessible"
  printf '%s\n' "$home"
}

check_key() {
  [[ -n "${1:-}" && "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "unsafe or empty session key"
}

check_value() {
  [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._:+/-]*$ ]] || die "invalid $1 value"
}

# Writers (set's final rename) and prune share one lock, so prune can never
# remove a record that a concurrent set has just replaced.
#
# The lock is a symlink "$home/.lock" whose target is the owner token
# "<pid>:<host>:<nonce>": `ln -s` creates it atomically with the owner already
# recorded, so a lock never exists without an owner. The token is diagnostic
# only (who holds it). A lock is never broken automatically: proving a holder
# dead is racy when release is a separate process, so a busy lock is waited on
# and then fails closed. A holder killed by a signal the EXIT trap cannot
# handle (typically SIGKILL) while holding the lock (set holds it only for its
# final rename; prune for its scan and removals) leaves a lock that makes `set`
# and `prune` exit 2 until it is removed by hand once no phase.sh runs. `get` and `clear`
# take no lock, so readers are unaffected; reconcile-tickets' daily `prune`
# escalates a non-zero exit, which surfaces a stuck lock. Release removes only a
# link still carrying our own token; a non-link at .lock is never removed.
# KPR_PHASE_LOCK_WAIT: seconds to wait (default 10); every loop pass counts.
me="$$:$(hostname 2>/dev/null || echo host):$RANDOM$RANDOM"
held_lock=""; tmp=""

# link_acquire <path>: atomically create <path> -> $me; false if it exists.
link_acquire() {
  local d="$1"
  ln -s "$me" "$d" 2>/dev/null || return 1
  if [[ ! -L "$d" ]]; then
    rm -f "$d/$me" 2>/dev/null || true   # $d was a directory: the link landed inside it
    return 1
  fi
  [[ "$(readlink "$d")" == "$me" ]]
}
link_release() { # <path>: remove only our own link
  if [[ -L "$1" && "$(readlink "$1")" == "$me" ]]; then rm -f "$1" 2>/dev/null || true; fi
}

lock() { # <home>
  local d="$1/.lock" tries=0 wait_s="${KPR_PHASE_LOCK_WAIT:-10}" max holder
  [[ "$wait_s" =~ ^[0-9]+$ ]] || die "KPR_PHASE_LOCK_WAIT must be a non-negative integer"
  max=$(( 10#$wait_s * 10 ))   # decimal: "08" is 8, "010" is 10, never octal
  until link_acquire "$d"; do
    tries=$((tries + 1))
    if [[ $tries -gt $max ]]; then
      if holder="$(readlink "$d" 2>/dev/null)"; then
        die "state lock busy: $d is held by $holder; if no phase.sh process is running, remove it by hand"
      fi
      die "state lock busy: $d is not a symlink lock; if no phase.sh process is running, remove it by hand"
    fi
    sleep 0.1
  done
  held_lock="$d"
}
# Both release paths disarm held_lock BEFORE the external rm starts, so a signal
# during that rm can never make the EXIT trap launch a second unlink.
unlock() { held_lock=""; link_release "$1/.lock"; }

cleanup() {
  local l="$held_lock"
  held_lock=""
  [[ -z "$l" ]] || link_release "$l"
  [[ -z "$tmp" ]] || rm -f "$tmp"
}
trap cleanup EXIT

stored() { # <record text> <field>
  printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n1
}

cmd="${1:-}"
[[ -n "$cmd" ]] || die "usage: phase.sh set|get|clear|prune|phases ..."
shift

case "$cmd" in
  set)
    [[ $# -ge 3 ]] || die "usage: phase.sh set <key> <skill> <phase> [--epic <id>] [--run <id>]"
    key="$1"; skill="$2"; phase="$3"; shift 3
    check_key "$key"
    file_ref="$(phase_file "$skill" "$phase")" || die "unknown skill/phase: $skill/$phase"
    epic=""; run=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --epic) [[ $# -ge 2 ]] || die "--epic needs a value"; check_value epic "$2"; epic="$2"; shift 2 ;;
        --run) [[ $# -ge 2 ]] || die "--run needs a value"; check_value run "$2"; run="$2"; shift 2 ;;
        *) die "unknown argument: $1" ;;
      esac
    done
    home="$(state_home)"
    rec="$home/$key.rec"
    # Read the previous record once, and tolerate its removal: this read is
    # outside the lock, so a concurrent prune may delete a stale record here.
    prior=""
    [[ ! -f "$rec" ]] || prior="$(cat "$rec" 2>/dev/null)" || prior=""
    [[ -n "$epic" ]] || epic="$(stored "$prior" epic)"
    [[ -n "$run" ]] || run="$(stored "$prior" run)"
    tmp="$(mktemp "$home/.tmp.XXXXXX")" || die "cannot write state home"
    {
      printf 'skill=%s\nphase=%s\nfile=%s\n' "$skill" "$phase" "$file_ref"
      [[ -z "$epic" ]] || printf 'epic=%s\n' "$epic"
      [[ -z "$run" ]] || printf 'run=%s\n' "$run"
    } >"$tmp" || { rm -f "$tmp"; die "cannot write record"; }
    lock "$home"
    mv "$tmp" "$rec" || die "cannot write record"   # EXIT trap releases the lock and tmp
    unlock "$home"
    ;;
  get)
    [[ $# -eq 1 ]] || die "usage: phase.sh get <key>"
    check_key "$1"
    home="$(state_home)"
    rec="$home/$1.rec"
    [[ -f "$rec" ]] || exit 3
    # A record is reported only when it names a skill and phase in the
    # inventory (phase_list) and the file phase_file maps them to; anything
    # else (an unknown phase or skill, a hand-edited or stale-format record)
    # is a failure (2), never a record a consumer could act on.
    body="$(cat "$rec")" || die "cannot read record"
    r_skill="$(printf '%s\n' "$body" | sed -n 's/^skill=//p' | head -n1)"
    r_phase="$(printf '%s\n' "$body" | sed -n 's/^phase=//p' | head -n1)"
    r_file="$(printf '%s\n' "$body" | sed -n 's/^file=//p' | head -n1)"
    phase_list "$r_skill" >/dev/null || die "record for $1 names an unknown skill: ${r_skill:-<none>}"
    want="$(phase_file "$r_skill" "$r_phase")" || die "record for $1 names an unknown phase: $r_skill/${r_phase:-<none>}"
    [[ "$r_file" == "$want" ]] || die "record for $1 names file ${r_file:-<none>}, not $want for $r_skill/$r_phase"
    printf '%s\n' "$body"
    ;;
  clear)
    [[ $# -eq 1 ]] || die "usage: phase.sh clear <key>"
    check_key "$1"
    home="$(state_home)"
    rm -f "$home/$1.rec"
    ;;
  phases)
    [[ $# -eq 1 ]] || die "usage: phase.sh phases <skill>"
    phase_list "$1" || die "unknown skill: $1"
    ;;
  prune)
    [[ $# -eq 0 ]] || die "usage: phase.sh prune"
    home="$(state_home)"
    lock "$home"
    # find and remove under the lock: age is decided with writers excluded
    if ! old="$(find "$home" -maxdepth 1 -type f -name '*.rec' -mmin +10080 -print)"; then
      unlock "$home"; die "prune scan failed"
    fi
    n=0
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      rm -f "$f" || { unlock "$home"; die "cannot remove $f"; }
      n=$((n + 1))
    done <<<"$old"
    unlock "$home"
    echo "pruned $n"
    ;;
  *) die "unknown subcommand: $cmd" ;;
esac
