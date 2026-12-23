#!/usr/bin/env bash
# KPR-1038 — epic-push.sh keeps a main-sync merge commit, against local bare
# repositories (bash 3.2: CI's /bin/bash).
#
# A sync (`git merge origin/main`) pushed through epic-push.sh lands with its
# parents intact: the printed SHA is the lane's merge, its second parent is
# main's head, and `git merge-base origin/main <epic>` is main's head, so the
# epic diff holds only the epic's own files. A fix commit on top of a sync
# pushes the same way. When the epic branch moved after the sync, the run is
# refused (exit 2), nothing pushed and the lane untouched; merging the moved
# tip and running again lands it. A remote that moves between fetch and push
# is refused on the retry, never rebased. Linear unpushed commits still rebase
# onto a moved tip.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PUSH="$HERE/../epic-push.sh"
/bin/bash -n "$PUSH"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
B=epic/kpr-1
fails=0

fail() { echo "FAIL $*" >&2; fails=$((fails + 1)); }
g() { local d="$1"; shift; git -C "$d" "$@"; }
mk() { # mk <repo> <file> [text]: commit one file, print nothing
  printf '%s\n' "${3:-$2}" >"$1/$2"; g "$1" add "$2"; g "$1" commit -q -m "$2"
}
tip() { g "$origin" rev-parse "refs/heads/$1"; }
# run <lane> [VAR=value...] [epic-push args...]: sets rc, out, err
run() {
  local wt="$1"; shift
  local envs=""
  while [ $# -gt 0 ] && [ "${1#*=}" != "$1" ] && [ "${1#--}" = "$1" ]; do envs="$envs $1"; shift; done
  rc=0
  # shellcheck disable=SC2086 # envs is a word list of VAR=value assignments without spaces
  env $envs /bin/bash "$PUSH" --worktree "$wt" --remote origin --branch "$B" "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
  out="$(cat "$tmp/out")"; err="$(cat "$tmp/err")"
}
ans() { printf '%s\n' "$out" | sed -n "s/^$1=//p"; }
clone() { # clone <name> <branch>: a fresh clone of origin at <branch>
  git clone -q -b "$2" "$origin" "$tmp/$1"
}

# --- fixture: main with a base commit; the epic branch off it with one commit; main moves on.
origin="$tmp/origin.git"
git init -q --bare "$origin"
git init -q "$tmp/seed"
g "$tmp/seed" checkout -q -b main
mk "$tmp/seed" base.md
g "$tmp/seed" push -q "$origin" main
g "$tmp/seed" push -q "$origin" "main:refs/heads/$B"
clone lane "$B"
lane="$tmp/lane"
mk "$lane" epic-1.md
g "$lane" push -q origin "$B"
clone mainline main
mk "$tmp/mainline" main-1.md
mk "$tmp/mainline" main-2.md
g "$tmp/mainline" push -q origin main
main_head="$(tip main)"

# --- 1. A sync push keeps the merge: merge-base with origin/main is main's head.
g "$lane" fetch -q origin
g "$lane" merge -q --no-edit origin/main
merge="$(g "$lane" rev-parse HEAD)"
remote_before="$(tip "$B")"
run "$lane" --artifact missing.md
[ "$rc" = 2 ] && [ "$(tip "$B")" = "$remote_before" ] && [ "$(g "$lane" rev-parse HEAD)" = "$merge" ] \
  || fail "merge path, missing artifact: exit $rc, remote $(tip "$B"), want refused with nothing pushed: $err"
run "$lane" --artifact epic-1.md
[ "$rc" = 0 ] || fail "sync push: exit $rc: $err"
[ "$(ans pushed)" = yes ] || fail "sync push: pushed=$(ans pushed)"
[ "$(ans artifact | cut -d' ' -f2)" = epic-1.md ] || fail "sync push: no artifact line: $out"
[ "$(ans sha)" = "$merge" ] || fail "sync push: sha=$(ans sha), the lane's merge was $merge (rewritten)"
[ "$(tip "$B")" = "$merge" ] || fail "sync push: the remote epic is $(tip "$B"), not the merge $merge"
[ "$(g "$lane" rev-parse HEAD)" = "$merge" ] || fail "sync push: the lane moved off its merge"
[ "$(g "$origin" rev-parse "$merge^2")" = "$main_head" ] || fail "sync push: the merge's second parent is not main's head"
[ "$(g "$origin" rev-list --parents -n 1 "$B" | wc -w | tr -d ' ')" = 3 ] || fail "sync push: the epic tip is not a two-parent merge"
g "$lane" fetch -q origin
mb="$(g "$lane" merge-base origin/main "origin/$B")"
[ "$mb" = "$main_head" ] || fail "sync push: merge-base origin/main $B is $mb, not main's head $main_head"
files="$(g "$lane" diff --name-only "origin/main...origin/$B" | tr '\n' ' ')"
[ "$files" = "epic-1.md " ] || fail "sync push: the epic diff shows main's files: $files"

# --- 2. A fix commit on top of a sync pushes the same way (no rebase, merge-base stays main's head).
mk "$tmp/mainline" main-3.md
g "$tmp/mainline" push -q origin main
main_head="$(tip main)"
g "$lane" fetch -q origin
g "$lane" merge -q --no-ff --no-edit origin/main
mk "$lane" fix-1.md
fixed="$(g "$lane" rev-parse HEAD)"
run "$lane"
[ "$rc" = 0 ] && [ "$(ans sha)" = "$fixed" ] && [ "$(tip "$B")" = "$fixed" ] \
  || fail "sync + fix: exit $rc sha=$(ans sha) remote=$(tip "$B"), want $fixed: $err"
[ "$(g "$origin" merge-base main "$B")" = "$main_head" ] || fail "sync + fix: merge-base is not main's head"

# --- 3. The epic branch moved after the sync: refused, nothing pushed, the lane untouched; merge it and rerun.
mk "$tmp/mainline" main-4.md
g "$tmp/mainline" push -q origin main
main_head="$(tip main)"
clone other "$B"
other="$tmp/other"
mk "$other" other-1.md
g "$other" push -q origin "$B"
moved="$(tip "$B")"
g "$lane" fetch -q origin main
g "$lane" merge -q --no-edit origin/main
before="$(g "$lane" rev-parse HEAD)"
run "$lane"
[ "$rc" = 2 ] || fail "moved epic: exit $rc, want 2 (refused): $out $err"
case "$err" in *"hold a merge"*"$moved"*) ;; *) fail "moved epic: the refusal does not name the merge and the moved tip: $err" ;; esac
[ -z "$out" ] || fail "moved epic: an answer was printed: $out"
[ "$(tip "$B")" = "$moved" ] || fail "moved epic: the remote moved to $(tip "$B")"
[ "$(g "$lane" rev-parse HEAD)" = "$before" ] || fail "moved epic: the lane's HEAD was rewritten"
[ "$(g "$lane" symbolic-ref HEAD)" = "refs/heads/$B" ] || fail "moved epic: the lane is off its branch"
[ -z "$(g "$lane" status --porcelain --untracked-files=no)" ] || fail "moved epic: the lane is dirty"
[ ! -d "$lane/.git/rebase-merge" ] && [ ! -d "$lane/.git/rebase-apply" ] || fail "moved epic: a rebase was left in progress"
g "$lane" merge -q --no-edit "origin/$B"
again="$(g "$lane" rev-parse HEAD)"
run "$lane"
[ "$rc" = 0 ] && [ "$(ans sha)" = "$again" ] || fail "moved epic, re-merged: exit $rc sha=$(ans sha), want $again: $err"
[ "$(g "$origin" merge-base main "$B")" = "$main_head" ] || fail "moved epic, re-merged: merge-base is not main's head"
g "$origin" merge-base --is-ancestor "$moved" "$B" || fail "moved epic, re-merged: the other lane's commit is lost"

# --- 4. The remote moves between fetch and push: the retry refuses, never rebasing the merge.
mk "$tmp/mainline" main-5.md
g "$tmp/mainline" push -q origin main
g "$other" pull -q --no-rebase --no-edit origin "$B"
mk "$other" other-2.md
real_git="$(command -v git)"
mkdir -p "$tmp/shim"
cat >"$tmp/shim/git" <<EOF
#!/bin/sh
# On the first push, another lane pushes first: the remote moves between fetch and push.
for a in "\$@"; do
  if [ "\$a" = push ] && [ ! -e "$tmp/raced" ]; then
    : >"$tmp/raced"
    "$real_git" -C "$other" push -q origin "$B" >/dev/null 2>&1
    break
  fi
done
exec "$real_git" "\$@"
EOF
chmod +x "$tmp/shim/git"
g "$lane" fetch -q origin main
g "$lane" merge -q --no-edit origin/main
before="$(g "$lane" rev-parse HEAD)"
run "$lane" "PATH=$tmp/shim:$PATH"
[ -e "$tmp/raced" ] || fail "race: the shim never ran"
raced="$(g "$other" rev-parse HEAD)"
[ "$rc" = 2 ] || fail "race: exit $rc, want 2 (refused on the retry): $out $err"
[ "$(tip "$B")" = "$raced" ] || fail "race: the remote is $(tip "$B"), not the other lane's $raced"
[ "$(g "$lane" rev-parse HEAD)" = "$before" ] || fail "race: the lane's merge was rewritten"

# --- 5. Linear unpushed commits still rebase onto a moved tip.
g "$lane" reset -q --hard "origin/$B"
g "$lane" pull -q --ff-only origin "$B"
mk "$lane" lane-2.md
lin="$(g "$lane" rev-parse HEAD)"
mk "$other" other-3.md
g "$other" push -q origin "$B"
run "$lane"
[ "$rc" = 0 ] && [ "$(ans pushed)" = yes ] || fail "linear: exit $rc pushed=$(ans pushed): $err"
[ "$(ans sha)" != "$lin" ] && [ "$(tip "$B")" = "$(ans sha)" ] || fail "linear: not rebased: sha=$(ans sha)"
[ "$(g "$origin" rev-list --merges "$(g "$other" rev-parse HEAD)..$B" | wc -l | tr -d ' ')" = 0 ] \
  || fail "linear: the rebase introduced a merge"

if [ "$fails" -gt 0 ]; then
  echo "epic-push merge tests: $fails failure(s)" >&2
  exit 1
fi
echo "epic-push merge tests ok"
