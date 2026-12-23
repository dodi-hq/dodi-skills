#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CB="$HERE/../cleanup-branch.sh"
bash -n "$CB"

# DOD-1351 regression: origin's configured fetch refspec is restricted to
# master only (as in the dodi_v2 repo). `git fetch origin <base>` with no
# explicit refspec then leaves refs/remotes/origin/<base> stale or missing,
# and a bare `git rev-parse <maybe-missing-ref> || git rev-parse <fallback>`
# leaks the missing ref's echoed name onto stdout, corrupting $tip. Both bugs
# are exercised here against a from-scratch bare remote + restricted clone —
# a normal full-clone remote never reproduces either.

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

git init -q --bare remote.git
git clone -q remote.git seed
(
  cd seed
  git config user.email t@t.test; git config user.name t
  echo base >f.txt && git add f.txt && git commit -q -m init
  git branch -m master && git push -q origin master
  git checkout -q -b feature-branch
  echo change >>f.txt && git commit -q -am "feature commit"
  git push -q origin feature-branch
  git checkout -q -b unmerged-branch master
  echo other >>f.txt && git commit -q -am "unmerged commit"
  git push -q origin unmerged-branch
)

git clone -q remote.git clone1
cd clone1
git config user.email t@t.test; git config user.name t
# Restrict AFTER cloning: mirrors a real remote whose fetch refspec never
# covered non-master branches in the first place.
git config remote.origin.fetch "+refs/heads/master:refs/remotes/origin/master"

# Land the squash merge on master only after the restriction is in place, so
# refs/remotes/origin/master (if fetched the buggy way) would also be stale —
# fetch_and_track_ref must force it current regardless.
(
  cd ../seed
  git checkout -q master
  git merge -q --squash feature-branch
  git commit -q -m "squash merge feature-branch"
  git rev-parse HEAD >"$tmp/merge_sha"
  git push -q origin master
)
merge_sha="$(cat "$tmp/merge_sha")"

# --- Case 1: squash-merged branch, proven via verified SHA -> cleaned, exit 0.
set +e
out="$(bash "$CB" feature-branch master "" . "$merge_sha" 2>&1)"
rc=$?
set -e
[[ "$rc" -eq 0 ]] || { echo "FAIL squash-clean: expected exit 0, got $rc ($out)" >&2; exit 1; }
grep -q "^cleaned feature-branch" <<<"$out" || { echo "FAIL squash-clean: expected 'cleaned feature-branch', got: $out" >&2; exit 1; }

# --- Case 2: genuinely unmerged branch -> refused, never reaches the deletion
# steps. This also exercises resolve_branch_tip's "ref legitimately absent"
# path (unmerged-branch was never fetched under the restricted refspec) —
# a corrupted two-line $tip would otherwise crash merge-base with a garbage
# ref argument instead of cleanly reporting "nothing to clean".
set +e
out2="$(bash "$CB" unmerged-branch master 2>&1)"
rc2=$?
set -e
[[ "$rc2" -ne 0 ]] || { echo "FAIL unmerged: expected non-zero exit, got 0 ($out2)" >&2; exit 1; }
grep -qE "nothing to clean|REFUSED" <<<"$out2" || { echo "FAIL unmerged: expected a refusal message, got: $out2" >&2; exit 1; }

# --- Case 3: the Bug-1 vector — a branch with a local head but NO
# remote-tracking ref. Cases 1 and 2 cannot reach it: clone1 was cloned before
# the refspec was restricted, so refs/remotes/origin/<branch> exists for both
# and resolve_branch_tip returns on its first lookup. Only a purely local
# branch forces the fallback, where the old
#   `git rev-parse <missing> || git rev-parse <fallback>`
# chain leaked the missing ref's echoed name onto stdout and produced a
# two-line $tip — non-empty, so it passed the -z guard and then crashed the
# merge-base/patch-id calls with a garbage ref (DOD-1351).
git fetch origin master --quiet
git branch local-only refs/remotes/origin/master
[[ -z "$(git rev-parse --verify -q refs/remotes/origin/local-only 2>/dev/null)" ]] \
  || { echo "FAIL local-only: precondition — remote-tracking ref must not exist" >&2; exit 1; }
set +e
out3="$(bash "$CB" local-only master 2>&1)"
rc3=$?
set -e
[[ "$rc3" -eq 0 ]] || { echo "FAIL local-only: expected exit 0, got $rc3 ($out3)" >&2; exit 1; }
grep -q "^cleaned local-only" <<<"$out3" || { echo "FAIL local-only: expected 'cleaned local-only', got: $out3" >&2; exit 1; }

# --- Case 4 (KPR-797 pre-PR r2): the worktree is removed with --force, so its
# cleanliness is re-read at the moment of removal. A merged branch checked out
# in a worktree holding a tracked edit, or an untracked file outside .keepur/,
# is refused with nothing deleted; an untracked file under .keepur/ alone is
# cleaned; and a file appearing after the first check (here, a pre-push hook
# fired by the remote branch's deletion) is caught by the re-check before the
# forced removal, the worktree and its file kept. Revert: the files deleted.
wt_case() {  # <branch>: a merged branch (tip on master) checked out in its worktree
  git branch -f "$1" refs/remotes/origin/master
  git push -q origin "$1"
  git worktree add -q "$tmp/wt-$1" "$1"
}
run_cb() { set +e; CB_OUT="$(bash "$CB" "$1" master "$tmp/wt-$1" . 2>&1)"; CB_RC=$?; set -e; }
on_remote() { git ls-remote --exit-code --heads origin "$1" >/dev/null 2>&1; }
git fetch origin master --quiet
wt_case wt-untracked
echo wip >"$tmp/wt-wt-untracked/new.ts"
run_cb wt-untracked
[[ "$CB_RC" == 1 && "$CB_OUT" == *"REFUSED"*"new.ts"* && -f "$tmp/wt-wt-untracked/new.ts" ]] && on_remote wt-untracked \
  || { echo "FAIL dirty: an untracked file outside .keepur/ must refuse with nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-tracked
echo edit >>"$tmp/wt-wt-tracked/f.txt"
run_cb wt-tracked
[[ "$CB_RC" == 1 && "$CB_OUT" == *"REFUSED"*"f.txt"* ]] && on_remote wt-tracked && grep -q edit "$tmp/wt-wt-tracked/f.txt" \
  || { echo "FAIL dirty: a tracked edit must refuse: $CB_RC $CB_OUT" >&2; exit 1; }
# Pre-PR r7: a name made only of line feeds is dirt too. Dirtiness is the
# status reader's exit code, never its printed text (revert: the name prints
# as nothing once command substitution strips it, both checks pass, and the
# forced removal deletes the file).
wt_case wt-lf
lf_name=$'\n\n'  # never $(printf ...): command substitution strips it to nothing
printf 'wip\n' >"$tmp/wt-wt-lf/$lf_name"
run_cb wt-lf
[[ "$CB_RC" == 1 && "$CB_OUT" == *"REFUSED"*'\n\n'* && -f "$tmp/wt-wt-lf/$lf_name" ]] && on_remote wt-lf \
  || { echo "FAIL dirty: a line-feed-only name outside .keepur/ must refuse with nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-receipts
mkdir -p "$tmp/wt-wt-receipts/.keepur" && echo '{}' >"$tmp/wt-wt-receipts/.keepur/receipt.json"
run_cb wt-receipts
[[ "$CB_RC" == 0 && ! -d "$tmp/wt-wt-receipts" ]] && ! on_remote wt-receipts \
  || { echo "FAIL dirty: an untracked .keepur/ alone is cleaned: $CB_RC $CB_OUT" >&2; exit 1; }
# Pre-PR r27 (finding 2's class, the git-grammar sweep): the status answer is
# read whole by git's grammar. A torn answer at exit 0 (an entry without its
# NUL terminator, a rename without its source, a code git does not write, an
# empty record) is a failed read: exit 2, nothing deleted (revert: the torn
# `?? .keepur/receipt.json` read clean, exit 0, the branch and worktree gone).
# A torn tip (a short HEAD answer at exit 0) is a failed read too.
real_git_r27="$(command -v git)"
mkdir -p "$tmp/gitshim-r27"
cat >"$tmp/gitshim-r27/git" <<SHIM
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = status ] && [ -n "\${R27_STATUS:-}" ]; then printf "\$R27_STATUS"; exit 0; fi
  if [ "\$a" = "HEAD^{commit}" ] && [ -n "\${R27_HEAD:-}" ]; then printf '%s\\n' "\$R27_HEAD"; exit 0; fi
done
exec "$real_git_r27" "\$@"
SHIM
chmod +x "$tmp/gitshim-r27/git"
r27=0
for torn in '?? .keepur/receipt.json' 'R  f.txt\000' 'XY f.txt\000' ' M f.txt\000\000' '?? .keepur/r\000 M f.txt'; do
  r27=$((r27 + 1))
  wt_case "wt-r27-$r27"
  set +e; CB_OUT="$(R27_STATUS="$torn" PATH="$tmp/gitshim-r27:$PATH" bash "$CB" "wt-r27-$r27" master "$tmp/wt-wt-r27-$r27" . 2>&1)"; CB_RC=$?; set -e
  [[ "$CB_RC" == 2 && -d "$tmp/wt-wt-r27-$r27" ]] && on_remote "wt-r27-$r27" && git rev-parse --verify -q "refs/heads/wt-r27-$r27" >/dev/null \
    || { echo "FAIL r27: a torn status answer $(printf %q "$torn") must be exit 2, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
done
wt_case wt-r27-ok
set +e; CB_OUT="$(R27_STATUS='?? .keepur/receipt.json\000' PATH="$tmp/gitshim-r27:$PATH" bash "$CB" wt-r27-ok master "$tmp/wt-wt-r27-ok" . 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && ! -d "$tmp/wt-wt-r27-ok" ]] && ! on_remote wt-r27-ok \
  || { echo "FAIL r27 control: a whole status naming only .keepur/ is clean: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-r27-head
set +e; CB_OUT="$(R27_HEAD=abc123 PATH="$tmp/gitshim-r27:$PATH" bash "$CB" wt-r27-head master "$tmp/wt-wt-r27-head" . 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 2 && -d "$tmp/wt-wt-r27-head" ]] && on_remote wt-r27-head \
  || { echo "FAIL r27: a torn worktree HEAD answer must be exit 2, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
# Pre-PR r28 (finding 1): every re-read of a tip is an object id. The local
# branch's re-read just before its delete answering nothing at exit 0 (here
# the branch also advanced to an unmerged commit at that moment) is a failed
# read: exit 2, the branch kept at its new tip (revert: now_tip="" passed the
# movement guard, `git branch -D` ran, exit 0 "cleaned", the unmerged commit
# deleted). A torn re-read likewise; and the worktree HEAD's re-read before
# its forced removal (revert: an empty re-read answered "moved", exit 1).
unmerged_r28="$(git rev-parse --verify -q refs/remotes/origin/unmerged-branch)"
mkdir -p "$tmp/gitshim-r28"
cat >"$tmp/gitshim-r28/git" <<SHIM
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = "\${R28_REF:-}" ]; then
    n=\$(( \$(cat "$tmp/r28-count" 2>/dev/null || echo 0) + 1 ))
    echo "\$n" >"$tmp/r28-count"
    if [ "\$n" = "\${R28_AT:-0}" ]; then
      [ -z "\${R28_ADVANCE:-}" ] || "$real_git_r27" update-ref "\$R28_ADVANCE" "$unmerged_r28"
      printf '%s' "\${R28_ANSWER:-}"; exit 0
    fi
  fi
done
exec "$real_git_r27" "\$@"
SHIM
chmod +x "$tmp/gitshim-r28/git"
r28_n=0
for answer in '' 'abc123' "$unmerged_r28$(printf '\n')x"; do
  r28_n=$((r28_n + 1)); b="t-r28-$r28_n"
  git branch -f "$b" refs/remotes/origin/master
  rm -f "$tmp/r28-count"
  set +e
  CB_OUT="$(R28_REF="refs/heads/$b^{commit}" R28_AT=2 R28_ADVANCE="refs/heads/$b" R28_ANSWER="$answer" \
    PATH="$tmp/gitshim-r28:$PATH" bash "$CB" "$b" master "" . 2>&1)"; CB_RC=$?
  set -e
  [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* && "$(git rev-parse --verify -q "refs/heads/$b")" == "$unmerged_r28" ]] \
    || { echo "FAIL r28: the local tip's re-read answering $(printf %q "$answer") at exit 0 must be exit 2, the branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
done
wt_case wt-r28-head
rm -f "$tmp/r28-count"
set +e
CB_OUT="$(R28_REF='HEAD^{commit}' R28_AT=2 PATH="$tmp/gitshim-r28:$PATH" bash "$CB" wt-r28-head master "$tmp/wt-wt-r28-head" . 2>&1)"; CB_RC=$?
set -e
[[ "$CB_RC" == 2 && -d "$tmp/wt-wt-r28-head" ]] && git rev-parse --verify -q refs/heads/wt-r28-head >/dev/null \
  || { echo "FAIL r28: an empty re-read of the worktree HEAD must be exit 2, the worktree and branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
# Pre-PR r28 (finding 3's class): a branch or base git cannot hold as a ref
# is a usage error, exit 2, nothing read or deleted.
for bad in 'x.lock' 'x.' 'a..b' 'a//b' '/a' 'a@{1}'; do
  set +e; CB_OUT="$(bash "$CB" "$bad" master "" . 2>&1)"; CB_RC=$?; set -e
  [[ "$CB_RC" == 2 ]] || { echo "FAIL r28: the branch $(printf %q "$bad") must be exit 2: $CB_RC $CB_OUT" >&2; exit 1; }
done
# Control: a valid non-ASCII branch reads and cleans.
git branch -f "r28-straße" refs/remotes/origin/master
set +e; CB_OUT="$(bash "$CB" "r28-straße" master "" . 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned r28-straße"* ]] \
  || { echo "FAIL r28 control: a valid non-ASCII branch must clean: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-late
printf '#!/bin/sh\necho late >"%s/wt-wt-late/late.ts"\n' "$tmp" >.git/hooks/pre-push
chmod +x .git/hooks/pre-push
run_cb wt-late
rm -f .git/hooks/pre-push
[[ "$CB_RC" == 1 && "$CB_OUT" == *"REFUSED"*"late.ts"* && -f "$tmp/wt-wt-late/late.ts" ]] \
  || { echo "FAIL dirty: a file appearing after the first check must be caught at the removal: $CB_RC $CB_OUT" >&2; exit 1; }

# --- Case 5 (KPR-797 pre-PR r3): every tip the cleanup deletes is proven —
# the local branch, origin's branch as read live, and the worktree's HEAD.
# A proven tip never licenses deleting another; one unproven tip refuses the
# whole cleanup with nothing deleted. The reviewer's repro is "local ahead":
# an older merged remote tip beside a newer unmerged local commit (revert:
# exit 0, the local commit deleted by git branch -D).
git fetch origin master --quiet
M="$(git rev-parse refs/remotes/origin/master)"
extra() { git commit-tree "$1^{tree}" -p "$1" -m "$2"; }  # a commit past <1>, on no base
case_state() {  # <branch> <local sha|-> <remote sha|-> [stale tracking sha]
  # The tracking ref follows origin, as in a normal clone (the reviewer's
  # setup: the old proof preferred it); a 4th argument leaves a stale one.
  git branch -D "$1" >/dev/null 2>&1 || true
  git push -q origin --delete "$1" >/dev/null 2>&1 || true
  git update-ref -d "refs/remotes/origin/$1" 2>/dev/null || true
  [[ "$2" == - ]] || git branch -f "$1" "$2"
  [[ "$3" == - ]] || { git push -q origin "$3:refs/heads/$1"; git update-ref "refs/remotes/origin/$1" "$3"; }
  [[ -z "${4:-}" ]] || git update-ref "refs/remotes/origin/$1" "$4"
}
has_local() { git rev-parse --verify -q "refs/heads/$1" >/dev/null; }
# label | branch | local | remote | verified sha | want rc
# (merged = a tip on master; ahead = a commit past it on no base)
run_row() {
  local label="$1" b="$2" l="$3" r="$4" v="$5" want="$6" out rc=0
  case_state "$b" "$l" "$r" "${7:-}"
  out="$(bash "$CB" "$b" master "" . "$v" 2>&1)" || rc=$?
  if [[ "$rc" != "$want" ]]; then echo "FAIL tips ($label): want exit $want, got $rc ($out)" >&2; exit 1; fi
  if [[ "$want" == 1 ]]; then  # refused: nothing deleted
    { [[ "$l" == - ]] || has_local "$b"; } && { [[ "$r" == - ]] || on_remote "$b"; } \
      || { echo "FAIL tips ($label): a refusal deleted a tip ($out)" >&2; exit 1; }
    [[ "$out" == *REFUSED* ]] || { echo "FAIL tips ($label): want a REFUSED message ($out)" >&2; exit 1; }
  else
    ! has_local "$b" && ! on_remote "$b" || { echo "FAIL tips ($label): cleaned but a tip remains ($out)" >&2; exit 1; }
  fi
}
A="$(extra "$M" "unmerged local work")"
B="$(extra "$M" "unmerged remote work")"
C="$(extra "$A" "more local work")"
run_row "true merge: local == remote" t-eq "$M" "$M" "" 0
run_row "true merge: local ahead of the merged remote (the repro)" t-lahead "$A" "$M" "" 1
run_row "true merge: remote ahead of the merged local" t-rahead "$M" "$B" "" 1
run_row "true merge: diverged" t-div "$A" "$B" "" 1
run_row "true merge: remote gone, local merged" t-rgone "$M" - "" 0
run_row "true merge: remote gone, local unmerged" t-rgone2 "$A" - "" 1
run_row "true merge: remote gone, a stale merged tracking ref, local unmerged" t-stale "$A" - "" 1 "$M"
run_row "true merge: local gone, remote merged" t-lgone "-" "$M" "" 0
run_row "true merge: local gone, remote unmerged" t-lgone2 - "$B" "" 1
# Squash proof: S squashes the branch tip R2 (two commits, R1 then R2).
git checkout -q -B sq-work refs/remotes/origin/master
echo s1 >>f.txt && git commit -q -am "squash work 1"; R1="$(git rev-parse HEAD)"
echo s2 >>f.txt && git commit -q -am "squash work 2"; R2="$(git rev-parse HEAD)"
git checkout -q --detach refs/remotes/origin/master
git merge -q --squash "$R2" >/dev/null && git commit -q -m "squash merge sq" && S="$(git rev-parse HEAD)"
git push -q origin "$S:refs/heads/master"
git checkout -q --detach "$S"; git branch -D sq-work >/dev/null
git fetch origin master --quiet
work_on() {  # <base> <line>: a commit past <base> adding <line> (real content, never an empty diff)
  git checkout -q --detach "$1" && echo "$2" >>f.txt && git commit -q -am "$2" && git rev-parse HEAD
}
R3="$(work_on "$R2" "past the squash")"
D="$(work_on "$R1" "diverged from the squashed tip")"
git checkout -q --detach "$S"
run_row "squash: local == remote" s-eq "$R2" "$R2" "$S" 0
run_row "squash: local behind the squashed remote (contained)" s-lbehind "$R1" "$R2" "$S" 0
run_row "squash: local ahead of the squashed remote" s-lahead "$R3" "$R2" "$S" 1
run_row "squash: remote ahead of the squashed local" s-rahead "$R2" "$R3" "$S" 1
run_row "squash: diverged" s-div "$D" "$R2" "$S" 1
run_row "squash: remote gone, local squashed" s-rgone "$R2" - "$S" 0
run_row "squash: local gone, remote squashed" s-lgone - "$R2" "$S" 0
run_row "squash: a reachable SHA of other content proves nothing" s-wrong "$R2" "$R2" "$M" 1
# Pre-PR r7: the squash proof keeps every content byte. A tip whose net diff
# differs from the squash only in whitespace ("s2" squashed, "s 2" on the tip)
# or only in a binary file's content is unmerged work (revert to the default,
# whitespace-stripping patch-id over a non-binary diff: both cleaned, exit 0).
W="$(work_on "$R1" "s 2")"
git checkout -q --detach "$S"
run_row "squash: a tip differing from the squash only in whitespace" s-ws "$W" "$W" "$S" 1
bin_on() {  # <base> <bytes>: a commit past <base> setting b.bin to <bytes>
  git checkout -q --detach "$1" && printf "$2" >b.bin && git add b.bin && git commit -q -m "bin $2" && git rev-parse HEAD
}
Rb="$(bin_on "$S" 'x\0a')"
Wb="$(bin_on "$S" 'y\0b')"
git checkout -q --detach "$S"
git merge -q --squash "$Rb" >/dev/null && git commit -q -m "squash merge bin" && Sb="$(git rev-parse HEAD)"
git push -q origin "$Sb:refs/heads/master"
git fetch origin master --quiet
run_row "squash: a tip differing from the squash only in binary content" s-bin "$Wb" "$Wb" "$Sb" 1
run_row "squash: the binary tip the squash carries" s-bin-ok "$Rb" "$Rb" "$Sb" 0
# Pre-PR r8: the squash proof is content containment, never a patch id. A
# patch id drops hunk locations, so a tip making the squash's edit to another
# copy of a repeated block carried the squash's id (revert to r7's verbatim
# patch-id: exit 0, the unmerged block-2 edit deleted).
rep_line() {  # <base> <n> <text>: a commit past <base> setting line <n> of r.txt to <text>
  git checkout -q --detach "$1" && awk -v n="$2" -v t="$3" 'NR == n { $0 = t } { print }' r.txt >r.tmp \
    && mv r.tmp r.txt && git commit -q -am "r.txt:$2 $3" && git rev-parse HEAD
}
git checkout -q --detach "$Sb"
printf 'x\nx\nx\nv=1\nx\nx\nx\nv=1\nx\nx\nx\n' >r.txt && git add r.txt && git commit -q -m "repeated blocks"
Rr="$(git rev-parse HEAD)"
S8="$(rep_line "$Rr" 4 v=2)"  # the squash: block 1
T8="$(rep_line "$Rr" 8 v=2)"  # the tip: the same edit to block 2
git push -q origin "$S8:refs/heads/master"
git fetch origin master --quiet
run_row "squash: the squash's edit made to another copy of a repeated block" s-rep "$T8" "$T8" "$S8" 1
# Containment still proves the common squash: the base moved on in the tip's
# own file (another hunk) before the squash landed.
Tm="$(rep_line "$Rr" 11 y)"
X="$(rep_line "$S8" 1 z)"
git checkout -q --detach "$X" && git merge -q --squash "$Tm" >/dev/null && git commit -q -m "squash merge tm"
Sm="$(git rev-parse HEAD)"
git push -q origin "$Sm:refs/heads/master"
git fetch origin master --quiet
run_row "squash: the base moved in the tip's file before the squash (contained)" s-moved "$Tm" "$Tm" "$Sm" 0
# The proof reads no merge attributes: under `merge=union`, git merge-tree
# resolves a tip that deletes the line the squash changed to the squash's own
# tree (clean and equal), yet the deletion is unmerged work.
git checkout -q --detach "$Sm" && printf 'a\nx\nb\n' >u.txt && git add u.txt && git commit -q -m "u base"
Ru="$(git rev-parse HEAD)"
printf 'a\ny\nb\n' >u.txt && git commit -q -am "u squash" && Su="$(git rev-parse HEAD)"
git checkout -q --detach "$Ru" && printf 'a\nb\n' >u.txt && git commit -q -am "u tip" && Tu="$(git rev-parse HEAD)"
git push -q origin "$Su:refs/heads/master"
git fetch origin master --quiet
printf 'u.txt merge=union\n' >.git/info/attributes
run_row "squash: a tip deleting the line the squash changed, under merge=union" s-union "$Tu" "$Tu" "$Su" 1
rm -f .git/info/attributes
git checkout -q --detach "$Su"
# The worktree's HEAD is a tip too: a detached HEAD past the merged branch
# is refused, the worktree and both branch tips kept.
case_state t-wt "$M" "$M"
git worktree add -q --detach "$tmp/wt-t-wt" "$C"
set +e; out="$(bash "$CB" t-wt master "$tmp/wt-t-wt" . 2>&1)"; rc=$?; set -e
[[ "$rc" == 1 && "$out" == *REFUSED* && -d "$tmp/wt-t-wt" ]] && has_local t-wt && on_remote t-wt \
  || { echo "FAIL tips: a worktree HEAD past the merge must refuse, nothing deleted: $rc $out" >&2; exit 1; }
# A push past the proof between the read and the delete fails the lease:
# exit 2, the local branch kept (the pre-push hook moves origin's tip first).
case_state t-race "$M" "$M"
printf '#!/bin/sh\ngit push -q --no-verify origin %s:refs/heads/t-race -f\n' "$B" >.git/hooks/pre-push
chmod +x .git/hooks/pre-push
set +e; out="$(bash "$CB" t-race master "" . 2>&1)"; rc=$?; set -e
rm -f .git/hooks/pre-push
[[ "$rc" == 2 ]] && has_local t-race && on_remote t-race \
  || { echo "FAIL tips: a remote moved past the proof must fail its lease, the local kept: $rc $out" >&2; exit 1; }

# Pre-PR r4: a failed read of the local branch is an error (exit 2), never
# "already gone": at the first read nothing is deleted, and at the re-read
# just before the deletion the branch is kept (the old reading took a failed
# re-read as an absent tip and deleted the branch unproven). A git shim fails
# every show-ref / rev-parse of the branch's ref, from the start or only once
# the remote delete has been pushed.
real_git="$(command -v git)"
mkdir -p "$tmp/gitshim"
cat >"$tmp/gitshim/git" <<SHIM
#!/bin/sh
if [ "\$1" = push ]; then touch "$tmp/gitshim/pushed"; fi
case "\$1" in
  show-ref|rev-parse)
    for a in "\$@"; do
      case "\$a" in
        *refs/heads/"\$FAIL_REF"*)
          if [ "\$FAIL_MODE" = always ] || [ -e "$tmp/gitshim/pushed" ]; then exit 128; fi ;;
      esac
    done ;;
esac
exec "$real_git" "\$@"
SHIM
chmod +x "$tmp/gitshim/git"
for mode in always after-push; do
  b="t-rr-$mode"
  case_state "$b" "$M" "$M"
  rm -f "$tmp/gitshim/pushed"
  set +e; out="$(FAIL_REF="$b" FAIL_MODE="$mode" PATH="$tmp/gitshim:$PATH" bash "$CB" "$b" master "" . 2>&1)"; rc=$?; set -e
  [[ "$rc" == 2 && "$out" != *"cleaned $b"* ]] && has_local "$b" \
    || { echo "FAIL r4: a failed local-branch read ($mode) must be exit 2 with the branch kept: $rc $out" >&2; exit 1; }
  if [[ "$mode" == always ]]; then
    on_remote "$b" || { echo "FAIL r4: a failed first read deleted origin's $b" >&2; exit 1; }
  fi
done
# Pre-PR r8: a failed tree read inside the containment proof is exit 2, the
# branch kept on both sides (never a proof, never "not merged").
mkdir -p "$tmp/gitshim-dt"
cat >"$tmp/gitshim-dt/git" <<SHIM
#!/bin/sh
if [ "\$1" = diff-tree ]; then exit 128; fi
exec "$real_git" "\$@"
SHIM
chmod +x "$tmp/gitshim-dt/git"
case_state s-dt "$R2" "$R2"
set +e; out="$(PATH="$tmp/gitshim-dt:$PATH" bash "$CB" s-dt master "" . "$S" 2>&1)"; rc=$?; set -e
[[ "$rc" == 2 && "$out" != *"cleaned s-dt"* ]] && has_local s-dt && on_remote s-dt \
  || { echo "FAIL r8: a failed tree read in the squash proof must be exit 2 with nothing deleted: $rc $out" >&2; exit 1; }

# Pre-PR r13 (class F): the worktree path is read strictly. Only a provably
# absent path is "no worktree" (already removed); a path that is present but
# no directory, or whose existence cannot be read (an unsearchable parent,
# here hiding a detached worktree HEAD past the merge), is exit 2 with nothing
# deleted (revert: `[[ -d ]]` read each as no worktree, so the worktree's HEAD
# went unproven and both merged branch tips were deleted, exit 0 "cleaned").
r13_cb() {  # <label> <branch> <worktree arg> <want rc>
  case_state "$2" "$M" "$M"
  set +e; out="$(bash "$CB" "$2" master "$3" . 2>&1)"; rc=$?; set -e
  chmod -R u+rwx "$tmp/r13" 2>/dev/null || true
  if [[ "$4" == 2 ]]; then
    [[ "$rc" == 2 && "$out" != *"cleaned $2"* ]] && has_local "$2" && on_remote "$2" \
      || { echo "FAIL r13 ($1): want exit 2 with both tips kept: $rc $out" >&2; exit 1; }
  else
    [[ "$rc" == "$4" && "$out" == *"cleaned $2"* ]] && ! has_local "$2" && ! on_remote "$2" \
      || { echo "FAIL r13 ($1): want exit $4, cleaned: $rc $out" >&2; exit 1; }
  fi
}
mkdir -p "$tmp/r13/locked"
git worktree add -q --detach "$tmp/r13/locked/wt" "$C"
chmod 000 "$tmp/r13/locked"
r13_cb "a worktree under an unsearchable parent" t-r13-locked "$tmp/r13/locked/wt" 2
git worktree remove --force "$tmp/r13/locked/wt"
ln -s "$tmp/r13/gone" "$tmp/r13/wt-dangling"
r13_cb "a dangling-symlink worktree path" t-r13-dangling "$tmp/r13/wt-dangling" 2
: >"$tmp/r13/wt-file"
r13_cb "a worktree path that is a file" t-r13-file "$tmp/r13/wt-file" 2
r13_cb "a provably absent worktree path (already removed)" t-r13-absent "$tmp/r13/none/wt" 0
# A local branch the delete cannot remove (here, checked out in another
# worktree) is exit 2, never "already gone" (revert: exit 0 "cleaned", the
# branch kept). The remote tip, proven merged, has already gone.
case_state t-r13-held "$M" "$M"
git worktree add -q "$tmp/r13/wt-held" t-r13-held
set +e; out="$(bash "$CB" t-r13-held master "" . 2>&1)"; rc=$?; set -e
[[ "$rc" == 2 && "$out" != *"cleaned t-r13-held"* && "$out" != *"already gone"* ]] && has_local t-r13-held \
  || { echo "FAIL r13: an undeletable local branch must be exit 2, never already gone: $rc $out" >&2; exit 1; }
git worktree remove --force "$tmp/r13/wt-held"
# Pre-PR r14 (class G): the worktree's existence is decided on the path as
# given, the spelling `git -C` opens. A detached worktree past the merge,
# reached through a symlinked directory followed by `..` (link -> real/sub,
# so link/../wt is real/wt; its text alone reads as r14/wt, which does not
# exist), is refused with nothing deleted (revert: an abspath collapsed
# link/.. lexically, read the worktree as absent, left its HEAD unproven and
# deleted both merged tips, exit 0 "cleaned", the worktree left behind). A
# missing directory followed by `..` is undecided: exit 2, nothing deleted.
mkdir -p "$tmp/r14/real/sub"; ln -s "$tmp/r14/real/sub" "$tmp/r14/link"
git worktree add -q --detach "$tmp/r14/real/wt" "$C"
case_state t-r14-link "$M" "$M"
set +e; out="$(bash "$CB" t-r14-link master "$tmp/r14/link/../wt" . 2>&1)"; rc=$?; set -e
[[ "$rc" == 1 && "$out" == *REFUSED* && -d "$tmp/r14/real/wt" ]] && has_local t-r14-link && on_remote t-r14-link \
  || { echo "FAIL r14: a worktree HEAD past the merge behind link/.. must refuse, nothing deleted: $rc $out" >&2; exit 1; }
git worktree remove --force "$tmp/r14/real/wt"
r13_cb "a worktree path behind a missing directory and .." t-r14-none "$tmp/r14/none/../wt" 2
# Pre-PR r14 (class G, the sweep): the removal names the worktree by the path
# as given, never through git's suffix match. `git worktree remove` first
# matches its argument against the tail of every registered worktree path,
# so a relative `wt` naming a plain directory here (its HEAD this checkout's
# own, merged) removed another registered worktree ending in `/wt` whose
# unmerged HEAD was never read (revert: exit 0 "cleaned", that worktree gone
# with its unmerged commit). Now a directory that is no registered worktree
# is refused, the other worktree and the local branch kept (exit 2 until
# pre-PR r32, which refuses any directory that is not the branch's own
# worktree, exit 1, before anything is deleted).
git worktree add -q --detach "$tmp/r14/other/wt" "$C"
mkdir wt
case_state t-r14-sfx "$M" "$M"
set +e; out="$(bash "$CB" t-r14-sfx master wt . 2>&1)"; rc=$?; set -e
[[ "$rc" == 1 && "$out" == *REFUSED* && "$out" != *"cleaned t-r14-sfx"* && -d "$tmp/r14/other/wt" ]] && has_local t-r14-sfx \
  && on_remote t-r14-sfx \
  || { echo "FAIL r14: a plain directory must never remove another worktree by its suffix: $rc $out" >&2; exit 1; }
rmdir wt; git worktree remove --force "$tmp/r14/other/wt"

# Pre-PR r29 (finding 2): every git answer a decision reads is validated on
# git's bytes, before a shell capture can drop or rewrite any of them. `$(...)`
# drops a NUL and every trailing LF, so a tip answered `20 hex` NUL `20 hex`
# (or the id followed by extra LFs) read as the whole tip: the local tip's
# read, its re-read before the delete, origin's tip, the worktree HEAD and its
# re-read, and the merge-base each passed and the branch was deleted (revert:
# exit 0 "cleaned"). Each is now a failed read: exit 2, nothing deleted past
# it. The shim alters git's stdout as bytes, at one call of one read.
cat >"$tmp/gitshim-r29.py" <<'SHIM'
import os, subprocess, sys
real, args = os.environ["R29_REAL"], sys.argv[1:]
hit = os.environ["R29_REF"] in args and not (os.environ.get("R29_SKIP") and os.environ["R29_SKIP"] in args)
n = 0
if hit:
    cpath = os.environ["R29_COUNT"]
    n = (int(open(cpath).read()) if os.path.exists(cpath) else 0) + 1
    open(cpath, "w").write(str(n))
r = subprocess.run([real] + args, stdout=subprocess.PIPE)
out = r.stdout
if hit and n == int(os.environ["R29_AT"]) and r.returncode == 0 and out:
    v = out.rstrip(b"\n")
    out = v[:20] + b"\0" + v[20:] + b"\n" if os.environ["R29_MODE"] == "nul" else v + b"\n\n\n"
    open(os.environ["R29_COUNT"] + ".applied", "w").write("1")
sys.stdout.buffer.write(out)
sys.exit(r.returncode)
SHIM
mkdir -p "$tmp/gitshim-r29"
printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$tmp/gitshim-r29.py" >"$tmp/gitshim-r29/git"
chmod +x "$tmp/gitshim-r29/git"
r29_cb() {  # <label> <ref arg> <call> <mode> <skip> <cleanup args...>: CB_RC, CB_OUT; fails unless the fault was applied
  local label="$1" ref="$2" at="$3" mode="$4" skip="$5"
  shift 5
  rm -f "$tmp/r29-count" "$tmp/r29-count.applied"
  set +e
  CB_OUT="$(R29_REAL="$real_git_r27" R29_REF="$ref" R29_AT="$at" R29_MODE="$mode" R29_SKIP="$skip" R29_COUNT="$tmp/r29-count" \
    PATH="$tmp/gitshim-r29:$PATH" bash "$CB" "$@" 2>&1)"; CB_RC=$?
  set -e
  [[ -f "$tmp/r29-count.applied" ]] || { echo "FAIL r29 $label ($mode): the fault was never applied" >&2; exit 1; }
}
git fetch origin master --quiet
r29_n=0
for mode in nul lfs; do
  # The local tip, its first read and its re-read before the delete.
  for at in 1 2; do
    r29_n=$((r29_n + 1)); b="t-r29-$r29_n"
    git branch -f "$b" refs/remotes/origin/master
    r29_cb "local tip read $at" "refs/heads/$b^{commit}" "$at" "$mode" "" "$b" master "" .
    [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* ]] && git rev-parse --verify -q "refs/heads/$b" >/dev/null \
      || { echo "FAIL r29: the local tip's read $at answering a $mode-damaged id must be exit 2, the branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
  done
  # Origin's tip.
  r29_n=$((r29_n + 1)); b="t-r29-$r29_n"
  git branch -f "$b" refs/remotes/origin/master
  git push -q origin "$b"
  r29_cb "remote tip" "refs/remotes/origin/$b^{commit}" 1 "$mode" "" "$b" master "" .
  [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* ]] && on_remote "$b" && git rev-parse --verify -q "refs/heads/$b" >/dev/null \
    || { echo "FAIL r29: origin's tip answering a $mode-damaged id must be exit 2, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
  # The worktree HEAD, its first read and its re-read before the forced removal.
  for at in 1 2; do
    r29_n=$((r29_n + 1)); b="t-r29-$r29_n"
    wt_case "$b"
    r29_cb "worktree HEAD read $at" 'HEAD^{commit}' "$at" "$mode" "" "$b" master "$tmp/wt-$b" .
    [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* && -d "$tmp/wt-$b" ]] && git rev-parse --verify -q "refs/heads/$b" >/dev/null \
      || { echo "FAIL r29: the worktree HEAD's read $at answering a $mode-damaged id must be exit 2, the worktree and branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
  done
done
# The merge-base direct_proof reads beside a verified squash SHA: a branch one
# commit past origin/master, squash-merged onto it (its tree, a new commit).
git fetch origin master --quiet
M29="$(git rev-parse refs/remotes/origin/master)"
X29="$(printf 'r29\n' | git hash-object -w --stdin)"
T29="$( (git ls-tree "$M29"; printf '100644 blob %s\tr29.txt\n' "$X29") | git mktree)"
TIP29="$(git commit-tree "$T29" -p "$M29" -m 'r29 work')"
SQ29="$(git commit-tree "$T29" -p "$M29" -m 'r29 squash')"
git push -q origin "$SQ29:refs/heads/master"
git fetch origin master --quiet
for mode in nul lfs; do
  b="t-r29-mb-$mode"
  git branch -f "$b" "$TIP29"
  r29_cb "merge-base" merge-base 1 "$mode" --is-ancestor "$b" master "" . "$SQ29"
  [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* ]] && [[ "$(git rev-parse --verify -q "refs/heads/$b")" == "$TIP29" ]] \
    || { echo "FAIL r29: the merge-base answering a $mode-damaged id must be exit 2, the branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
done
# Controls: the same reads answered whole clean (the shim passes git through).
b=t-r29-mb-ok
git branch -f "$b" "$TIP29"
set +e; CB_OUT="$(bash "$CB" "$b" master "" . "$SQ29" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned $b"*"content containment"* ]] \
  || { echo "FAIL r29 control: the squash-merged branch must clean: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case t-r29-ok
set +e
CB_OUT="$(R29_REAL="$real_git_r27" R29_REF=none R29_AT=1 R29_MODE=nul R29_COUNT="$tmp/r29-count" \
  PATH="$tmp/gitshim-r29:$PATH" bash "$CB" t-r29-ok master "$tmp/wt-t-r29-ok" . 2>&1)"; CB_RC=$?
set -e
[[ "$CB_RC" == 0 && ! -d "$tmp/wt-t-r29-ok" ]] && ! on_remote t-r29-ok \
  || { echo "FAIL r29 control: a merged branch in its worktree must clean through the shim: $CB_RC $CB_OUT" >&2; exit 1; }

# Pre-PR r31 (finding 1): every path the containment proof reads from git is
# a repository-relative tree path (lane_records.tree_path) before any
# comparison. A child adding sub/r31.txt, which the squash does not hold, is
# refused (exit 1); one diff-tree read answering that path as `../`, `/`,
# `./` or with a doubled `/` matched no path of the other read, and the
# unmatched addition read as contained (revert: exit 0 "cleaned", the
# unmerged work deleted). Each is now a failed read: exit 2, nothing deleted.
cat >"$tmp/gitshim-r31.py" <<'SHIM'
import os, subprocess, sys
real, args = os.environ["R31_REAL"], sys.argv[1:]
hit = args[:1] == ["diff-tree"]
n = 0
if hit:
    cpath = os.environ["R31_COUNT"]
    n = (int(open(cpath).read()) if os.path.exists(cpath) else 0) + 1
    open(cpath, "w").write(str(n))
r = subprocess.run([real] + args, stdout=subprocess.PIPE)
out = r.stdout
if hit and n == int(os.environ["R31_AT"]) and r.returncode == 0 and out.endswith(b"\0"):
    mode = os.environ["R31_MODE"]
    hurt = {"dotdot": lambda p: b"../" + p, "abs": lambda p: b"/" + p, "dot": lambda p: b"./" + p,
            "dslash": lambda p: p.replace(b"/", b"//", 1) if b"/" in p else b"bad//" + p}[mode]
    recs = out[:-1].split(b"\0")
    got = b"\0".join(hurt(x) if i % 2 else x for i, x in enumerate(recs)) + b"\0"
    if got != out:
        out = got
        open(cpath + ".applied", "w").write("1")
sys.stdout.buffer.write(out)
sys.exit(r.returncode)
SHIM
mkdir -p "$tmp/gitshim-r31"
printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$tmp/gitshim-r31.py" >"$tmp/gitshim-r31/git"
chmod +x "$tmp/gitshim-r31/git"
git fetch origin master --quiet
M31="$(git rev-parse refs/remotes/origin/master)"
X31="$(printf 'r31\n' | git hash-object -w --stdin)"
S31="$(printf '100644 blob %s\tr31.txt\n' "$X31" | git mktree)"
T31="$( (git ls-tree "$M31"; printf '040000 tree %s\tsub\n' "$S31") | git mktree)"
TIP31="$(git commit-tree "$T31" -p "$M31" -m 'r31 work: adds sub/r31.txt')"
SQ31="$(git commit-tree "$M31^{tree}" -p "$M31" -m 'r31 squash: without sub/r31.txt')"
git push -q origin "$SQ31:refs/heads/master"
git fetch origin master --quiet
# The control: the unmerged addition is refused.
git branch -f t-r31-ok "$TIP31"
set +e; CB_OUT="$(bash "$CB" t-r31-ok master "" . "$SQ31" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED* ]] && [[ "$(git rev-parse --verify -q refs/heads/t-r31-ok)" == "$TIP31" ]] \
  || { echo "FAIL r31 control: a child adding a path the squash lacks must be refused: $CB_RC $CB_OUT" >&2; exit 1; }
for mode in dotdot abs dot dslash; do
  for at in 1 2; do
    b="t-r31-$mode-$at"
    git branch -f "$b" "$TIP31"
    rm -f "$tmp/r31-count" "$tmp/r31-count.applied"
    set +e
    CB_OUT="$(R31_REAL="$real_git_r27" R31_AT="$at" R31_MODE="$mode" R31_COUNT="$tmp/r31-count" \
      PATH="$tmp/gitshim-r31:$PATH" bash "$CB" "$b" master "" . "$SQ31" 2>&1)"; CB_RC=$?
    set -e
    [[ -f "$tmp/r31-count.applied" ]] || { echo "FAIL r31 ($mode, diff-tree read $at): the fault was never applied" >&2; exit 1; }
    [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* ]] && [[ "$(git rev-parse --verify -q "refs/heads/$b")" == "$TIP31" ]] \
      || { echo "FAIL r31: diff-tree read $at answering a $mode path must be exit 2, the branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
  done
done
# A valid nested non-ASCII path still reads (Ruling 9): a child adding
# sub/Straße.txt that the squash holds exactly cleans.
X31b="$(printf 'r31b\n' | git hash-object -w --stdin)"
S31b="$(printf '100644 blob %s\tStra\303\237e.txt\n' "$X31b" | git mktree)"
T31b="$( (git ls-tree "$SQ31"; printf '040000 tree %s\tsub\n' "$S31b") | git mktree)"
TIP31b="$(git commit-tree "$T31b" -p "$SQ31" -m 'r31 work: a nested non-ASCII path')"
SQ31b="$(git commit-tree "$T31b" -p "$SQ31" -m 'r31 squash: holds it')"
git push -q origin "$SQ31b:refs/heads/master"
git fetch origin master --quiet
git branch -f t-r31-de "$TIP31b"
set +e; CB_OUT="$(bash "$CB" t-r31-de master "" . "$SQ31b" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned t-r31-de"*"content containment"* ]] \
  || { echo "FAIL r31 control: a squash holding a nested non-ASCII path must clean: $CB_RC $CB_OUT" >&2; exit 1; }
# Pre-PR r31 (the identity sweep): the verified merge SHA is one id and a hex
# object name; a padded or empty-looking id, or a rev expression, is a usage
# error (exit 2), nothing deleted (revert: the padded SHA failed git's read,
# exit 2, but `refs/remotes/origin/master` passed as a SHA).
git branch -f t-r31-sha "$TIP31b"
for bad in " $SQ31b" "$SQ31b " "refs/remotes/origin/master" "${SQ31b:0:6}" " "; do
  set +e; CB_OUT="$(bash "$CB" t-r31-sha master "" . "$bad" 2>&1)"; CB_RC=$?; set -e
  [[ "$CB_RC" == 2 && "$CB_OUT" == *"unreadable argument"* ]] && [[ "$(git rev-parse --verify -q refs/heads/t-r31-sha)" == "$TIP31b" ]] \
    || { echo "FAIL r31: a verified merge SHA '$bad' must be a usage error, the branch kept: $CB_RC $CB_OUT" >&2; exit 1; }
done
set +e; CB_OUT="$(bash "$CB" t-r31-sha master "" . "${SQ31b:0:12}" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned t-r31-sha"* ]] \
  || { echo "FAIL r31 control: an abbreviated hex merge SHA must still prove: $CB_RC $CB_OUT" >&2; exit 1; }

# Pre-PR r32 (finding 1): the merge proof reads refs/remotes/origin/<base>,
# fully qualified. A local branch or tag named `origin/master` pointing at an
# unmerged child won `origin/master` as typed: the child read "reachable from
# origin/master" and was deleted locally and on origin (revert: exit 0
# "cleaned"). Now refused, exit 1, both tips kept.
git fetch origin master --quiet
M32="$(git rev-parse refs/remotes/origin/master)"
U32="$(git commit-tree "$M32^{tree}" -p "$M32" -m 'r32 unmerged work')"
for kind in branch tag; do
  b="t-r32-$kind"
  case_state "$b" "$U32" "$U32"
  git "$kind" origin/master "$U32"
  set +e; CB_OUT="$(bash "$CB" "$b" master "" . 2>&1)"; CB_RC=$?; set -e
  if [[ "$kind" == branch ]]; then git branch -D origin/master >/dev/null; else git tag -d origin/master >/dev/null; fi
  [[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED* ]] && has_local "$b" && on_remote "$b" \
    || { echo "FAIL r32: a $kind named origin/master holding the unmerged child must refuse, both tips kept: $CB_RC $CB_OUT" >&2; exit 1; }
done
# The verified merge SHA names a commit as an object (lib-git-refs.sh
# commit_of_hex): an abbreviated SHA shadowed by a branch of its name read
# that branch's commit (here the base before the squash: revert, REFUSED).
git branch -f t-r32-sha "$TIP31b"
git branch "${SQ31b:0:12}" "$SQ31"
set +e; CB_OUT="$(bash "$CB" t-r32-sha master "" . "${SQ31b:0:12}" 2>&1)"; CB_RC=$?; set -e
git branch -D "${SQ31b:0:12}" >/dev/null
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned t-r32-sha"*"content containment"* ]] \
  || { echo "FAIL r32: an abbreviated merge SHA shadowed by a branch of its name must still prove: $CB_RC $CB_OUT" >&2; exit 1; }

# Pre-PR r32 (finding 4, r31's regression): git lists an untracked nested
# repository as `nested/`, which r31's tree-path grammar refused: exit 2
# "unreadable status" where 22794d09 answered REFUSED (exit 1); and an
# untracked nested repository under the receipt cache, `.keepur/x/`, was
# skipped by name and now also exit 2 (revert: exit 2 for both). Valid
# output reads: the nested repository and an untracked directory's file are
# dirt (REFUSED, exit 1, nothing deleted); `.keepur/x/` is skipped (cleaned).
wt_case wt-r32-nested
git init -q "$tmp/wt-wt-r32-nested/nested"
run_cb wt-r32-nested
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED*"nested/"* && -d "$tmp/wt-wt-r32-nested/nested/.git" ]] && on_remote wt-r32-nested \
  || { echo "FAIL r32: an untracked nested repository must refuse as dirt, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-r32-dir
mkdir -p "$tmp/wt-wt-r32-dir/d/e" && echo f >"$tmp/wt-wt-r32-dir/d/e/f"
run_cb wt-r32-dir
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED*"d/e/f"* && -f "$tmp/wt-wt-r32-dir/d/e/f" ]] && on_remote wt-r32-dir \
  || { echo "FAIL r32: an untracked directory's file must refuse as dirt, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-r32-keepur
mkdir -p "$tmp/wt-wt-r32-keepur/.keepur" && git init -q "$tmp/wt-wt-r32-keepur/.keepur/x"
run_cb wt-r32-keepur
[[ "$CB_RC" == 0 && ! -d "$tmp/wt-wt-r32-keepur" ]] && ! on_remote wt-r32-keepur \
  || { echo "FAIL r32: an untracked nested repository under .keepur/ is the receipt cache's, cleaned: $CB_RC $CB_OUT" >&2; exit 1; }

# Pre-PR r32 (finding 5): a status answer missing a record never reads as
# clean alone. A shim drops the dirty record from every status answer (an
# untracked wip.ts, or a tracked edit of f.txt): the worktree read clean and
# was force-removed with the file (revert: exit 0 "cleaned", the file gone).
# The independent second read (tracked changes against HEAD, untracked paths)
# refuses it, exit 1, nothing deleted; a failed second read is exit 2.
cat >"$tmp/gitshim-r32s.py" <<'SHIM'
import os, subprocess, sys
real, args = os.environ["R32S_REAL"], sys.argv[1:]
if "ls-files" in args and os.environ.get("R32S_FAIL") == "ls-files":
    sys.exit(128)
r = subprocess.run([real] + args, stdout=subprocess.PIPE)
out = r.stdout
if "status" in args and r.returncode == 0 and out.endswith(b"\0"):
    recs = out[:-1].split(b"\0")
    kept = [x for x in recs if x[3:] != os.environ["R32S_DROP"].encode()]
    if len(kept) != len(recs):
        out = b"".join(x + b"\0" for x in kept)
        open(os.environ["R32S_MARK"], "w").write("1")
sys.stdout.buffer.write(out)
sys.exit(r.returncode)
SHIM
mkdir -p "$tmp/gitshim-r32s"
printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$tmp/gitshim-r32s.py" >"$tmp/gitshim-r32s/git"
chmod +x "$tmp/gitshim-r32s/git"
r32s_cb() {  # <branch> <dropped path> [fail]: CB_RC, CB_OUT
  rm -f "$tmp/r32s.applied"
  set +e
  CB_OUT="$(R32S_REAL="$real_git_r27" R32S_DROP="$2" R32S_FAIL="${3:-}" R32S_MARK="$tmp/r32s.applied" \
    PATH="$tmp/gitshim-r32s:$PATH" bash "$CB" "$1" master "$tmp/wt-$1" . 2>&1)"; CB_RC=$?
  set -e
  [[ -f "$tmp/r32s.applied" ]] || { echo "FAIL r32 ($1): the status omission was never applied" >&2; exit 1; }
}
git fetch origin master --quiet
wt_case wt-r32s-untracked
echo wip >"$tmp/wt-wt-r32s-untracked/wip.ts"
r32s_cb wt-r32s-untracked wip.ts
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED*"wip.ts"* && -f "$tmp/wt-wt-r32s-untracked/wip.ts" ]] && on_remote wt-r32s-untracked \
  || { echo "FAIL r32: a status answer omitting an untracked file must refuse by the second read: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-r32s-tracked
echo edit >>"$tmp/wt-wt-r32s-tracked/f.txt"
r32s_cb wt-r32s-tracked f.txt
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED*"f.txt"* ]] && grep -q edit "$tmp/wt-wt-r32s-tracked/f.txt" && on_remote wt-r32s-tracked \
  || { echo "FAIL r32: a status answer omitting a tracked edit must refuse by the second read: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-r32s-fail
mkdir -p "$tmp/wt-wt-r32s-fail/.keepur" && echo '{}' >"$tmp/wt-wt-r32s-fail/.keepur/r.json"
r32s_cb wt-r32s-fail .keepur/r.json ls-files
[[ "$CB_RC" == 2 && -d "$tmp/wt-wt-r32s-fail" ]] && on_remote wt-r32s-fail \
  || { echo "FAIL r32: a failed second read must be exit 2, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
wt_case wt-r32s-ok
mkdir -p "$tmp/wt-wt-r32s-ok/.keepur" && echo '{}' >"$tmp/wt-wt-r32s-ok/.keepur/r.json"
r32s_cb wt-r32s-ok .keepur/r.json
[[ "$CB_RC" == 0 && ! -d "$tmp/wt-wt-r32s-ok" ]] && ! on_remote wt-r32s-ok \
  || { echo "FAIL r32 control: the receipt cache alone reads clean by both reads: $CB_RC $CB_OUT" >&2; exit 1; }

# Pre-PR r32 (finding 3): the worktree argument is bound to the branch. A
# clean worktree of another lane (its branch merged, its live `.keepur/`
# manifest beside it) named for a merged child was force-removed with the
# manifest (revert: exit 0 "cleaned", the other lane's worktree gone). Now
# refused, exit 1, nothing deleted; a detached worktree likewise. Control:
# the branch's own worktree, spelled with a trailing `/`, cleans.
git fetch origin master --quiet
wt_case t-r32-other
mkdir -p "$tmp/wt-t-r32-other/.keepur" && echo '{"row": 1}' >"$tmp/wt-t-r32-other/.keepur/dispatch-manifest.jsonl"
case_state t-r32-child "$(git rev-parse refs/remotes/origin/master)" "$(git rev-parse refs/remotes/origin/master)"
set +e; CB_OUT="$(bash "$CB" t-r32-child master "$tmp/wt-t-r32-other" . 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED*"refs/heads/t-r32-child"* && -f "$tmp/wt-t-r32-other/.keepur/dispatch-manifest.jsonl" ]] \
  && has_local t-r32-child && on_remote t-r32-child && on_remote t-r32-other \
  || { echo "FAIL r32: another lane's worktree must never be removed for this branch: $CB_RC $CB_OUT" >&2; exit 1; }
git worktree add -q --detach "$tmp/wt-t-r32-det" refs/remotes/origin/master
set +e; CB_OUT="$(bash "$CB" t-r32-child master "$tmp/wt-t-r32-det" . 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED* && -d "$tmp/wt-t-r32-det" ]] && has_local t-r32-child && on_remote t-r32-child \
  || { echo "FAIL r32: a detached worktree is no branch's own: $CB_RC $CB_OUT" >&2; exit 1; }
git worktree remove --force "$tmp/wt-t-r32-det"
set +e; CB_OUT="$(bash "$CB" t-r32-other master "$tmp/wt-t-r32-other/" . 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && ! -d "$tmp/wt-t-r32-other" ]] && ! on_remote t-r32-other \
  || { echo "FAIL r32 control: the branch's own worktree must clean: $CB_RC $CB_OUT" >&2; exit 1; }

# Pre-PR r32 (finding 2): each diff-tree answer the containment proof reads
# is proven whole before any path of it is read. A child adds r32a.txt (the
# squash holds it) and r32b.txt (the squash lacks it): refused, exit 1. One
# well-formed record omitted from either diff-tree read (r32b.txt's) read as
# "the tip never changed it" or "the squash holds it" (revert: exit 0
# "cleaned", the unmerged work deleted locally and on origin). Now exit 2,
# nothing deleted. Controls: whole answers still prove a squash holding both,
# and one replacing a file with a directory (a D/F change, both directions of
# the rebuild).
cat >"$tmp/gitshim-r32.py" <<'SHIM'
import os, subprocess, sys
real, args = os.environ["R32_REAL"], sys.argv[1:]
hit = args[:1] == ["diff-tree"]
n = 0
if hit:
    cpath = os.environ["R32_COUNT"]
    n = (int(open(cpath).read()) if os.path.exists(cpath) else 0) + 1
    open(cpath, "w").write(str(n))
r = subprocess.run([real] + args, stdout=subprocess.PIPE)
out = r.stdout
if hit and n == int(os.environ["R32_AT"]) and r.returncode == 0 and out.endswith(b"\0"):
    recs = out[:-1].split(b"\0")
    pairs = [(recs[i], recs[i + 1]) for i in range(0, len(recs), 2)]
    kept = [m + b"\0" + p + b"\0" for m, p in pairs if p != os.environ["R32_DROP"].encode()]
    if len(kept) != len(pairs):
        out = b"".join(kept)
        open(cpath + ".applied", "w").write("1")
sys.stdout.buffer.write(out)
sys.exit(r.returncode)
SHIM
mkdir -p "$tmp/gitshim-r32"
printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$tmp/gitshim-r32.py" >"$tmp/gitshim-r32/git"
chmod +x "$tmp/gitshim-r32/git"
git fetch origin master --quiet
M32b="$(git rev-parse refs/remotes/origin/master)"
XA="$(printf 'r32a\n' | git hash-object -w --stdin)"
XB="$(printf 'r32b\n' | git hash-object -w --stdin)"
T32="$( (git ls-tree "$M32b"; printf '100644 blob %s\tr32a.txt\n100644 blob %s\tr32b.txt\n' "$XA" "$XB") | git mktree)"
TIP32="$(git commit-tree "$T32" -p "$M32b" -m 'r32 work: adds r32a.txt and r32b.txt')"
SQT32="$( (git ls-tree "$M32b"; printf '100644 blob %s\tr32a.txt\n' "$XA") | git mktree)"
SQ32="$(git commit-tree "$SQT32" -p "$M32b" -m 'r32 squash: r32a.txt only')"
git push -q origin "$SQ32:refs/heads/master"
git fetch origin master --quiet
git branch -f t-r32-omit-ok "$TIP32"
set +e; CB_OUT="$(bash "$CB" t-r32-omit-ok master "" . "$SQ32" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 1 && "$CB_OUT" == *REFUSED* ]] && [[ "$(git rev-parse --verify -q refs/heads/t-r32-omit-ok)" == "$TIP32" ]] \
  || { echo "FAIL r32 control: a child adding a path the squash lacks must be refused: $CB_RC $CB_OUT" >&2; exit 1; }
for at in 1 2; do
  b="t-r32-omit-$at"
  case_state "$b" "$TIP32" "$TIP32"
  rm -f "$tmp/r32-count" "$tmp/r32-count.applied"
  set +e
  CB_OUT="$(R32_REAL="$real_git_r27" R32_AT="$at" R32_DROP=r32b.txt R32_COUNT="$tmp/r32-count" \
    PATH="$tmp/gitshim-r32:$PATH" bash "$CB" "$b" master "" . "$SQ32" 2>&1)"; CB_RC=$?
  set -e
  [[ -f "$tmp/r32-count.applied" ]] || { echo "FAIL r32 (diff-tree read $at): the omission was never applied" >&2; exit 1; }
  [[ "$CB_RC" == 2 && "$CB_OUT" != *"cleaned $b"* ]] && has_local "$b" && on_remote "$b" \
    || { echo "FAIL r32: diff-tree read $at omitting an unmerged record must be exit 2, nothing deleted: $CB_RC $CB_OUT" >&2; exit 1; }
done
SQ32h="$(git commit-tree "$T32" -p "$SQ32" -m 'r32 squash: both')"
git push -q origin "$SQ32h:refs/heads/master"
git fetch origin master --quiet
git branch -f t-r32-held "$TIP32"
set +e; CB_OUT="$(bash "$CB" t-r32-held master "" . "$SQ32h" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned t-r32-held"*"content containment"* ]] \
  || { echo "FAIL r32 control: a squash holding every path must clean: $CB_RC $CB_OUT" >&2; exit 1; }
DF1="$( (git ls-tree "$SQ32h" | grep -v '	r32a.txt$'; printf '100644 blob %s\tr32a.txt\n' "$XB") | git mktree)"
B32="$(git commit-tree "$DF1" -p "$SQ32h" -m 'r32 base: r32a.txt changed')"
SUB32="$(printf '100644 blob %s\tx\n' "$XA" | git mktree)"
DF2="$( (git ls-tree "$B32" | grep -v '	r32a.txt$'; printf '040000 tree %s\tr32a.txt\n' "$SUB32") | git mktree)"
TDF="$(git commit-tree "$DF2" -p "$B32" -m 'r32 work: r32a.txt becomes a directory')"
SQDF="$(git commit-tree "$DF2" -p "$B32" -m 'r32 squash: the directory')"
git push -q origin "$SQDF:refs/heads/master"
git fetch origin master --quiet
git branch -f t-r32-df "$TDF"
set +e; CB_OUT="$(bash "$CB" t-r32-df master "" . "$SQDF" 2>&1)"; CB_RC=$?; set -e
[[ "$CB_RC" == 0 && "$CB_OUT" == *"cleaned t-r32-df"*"content containment"* ]] \
  || { echo "FAIL r32 control: a squash holding a file-to-directory change must clean: $CB_RC $CB_OUT" >&2; exit 1; }

echo "cleanup-branch tests ok"
