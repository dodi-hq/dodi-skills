#!/usr/bin/env bash
# Delete a branch (remote + worktree + local) only after verifying it is merged
# — never by name. Every tip the cleanup deletes is proven (KPR-797 pre-PR
# r3): the local branch, origin's branch as read live, and the worktree's
# HEAD; one unproven tip refuses the whole cleanup. Accepted proofs, per tip:
#   1. The tip is reachable from origin/<base> (true merge / fast-forward).
#   2. A verified merge SHA is supplied (the SHA verify-merge.sh printed for the
#      branch's PR), reachable from origin/<base>, and its tree contains every
#      change the tip makes past its merge-base (squash_contains below) — the
#      chain of trust for SQUASH merges, which rewrite the SHA so proof 1 can
#      never hold.
#   3. The tip is an ancestor of a tip proven by 1 or 2.
# Squash merges are the primary merge mode: callers should always thread the
# SHA from verify-merge.sh through. Without it, a squash-merged branch is
# refused (fail closed).
#
# The worktree is removed with --force (its untracked receipt cache, `.keepur/`,
# would otherwise block the removal), so its cleanliness is re-read at the
# moment of removal (KPR-797 pre-PR r2): any tracked change or any untracked
# file outside `.keepur/` refuses the cleanup, before anything is deleted and
# again immediately before the removal; a failed status read is an error.
#
# The worktree argument, when it names a directory, must be the worktree git
# lists checked out on refs/heads/<branch> (KPR-797 pre-PR r32), before
# anything is deleted and again at the removal; any other directory is
# refused (exit 1) with nothing removed.
#
# The worktree path is read strictly (KPR-797 pre-PR r13): only a provably
# absent path is "no worktree" (already removed); one that is present but no
# directory, or whose existence cannot be read, is an error, and so is a
# local branch the delete cannot remove (never "already gone").
#
# Usage: cleanup-branch.sh <branch> <base-branch> [worktree-path] [repo-dir=.] [verified-merge-sha]
# Exit: 0 cleaned; 1 refused (not verifiably merged, or the worktree is dirty); 2 error.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib-git-refs.sh"

# A missing or empty branch or base is a usage error, exit 2 (KPR-797 pre-PR
# r27, the identity sweep): `${n:?}` exited 1, the documented "refused".
[[ $# -ge 2 && -n "$1" && -n "$2" ]] \
  || { echo "usage: cleanup-branch.sh <branch> <base-branch> [worktree-path] [repo-dir] [verified-merge-sha]" >&2; exit 2; }
branch="$1"
base="$2"
worktree="${3:-}"
repo_dir="${4:-.}"
verified_sha="${5:-}"
# Every argument is text and a token (lane_records.gate_args: strict UTF-8, no
# lone surrogate, no U+FFFD), and the repository is entered, or the answer is
# an error, exit 2 (KPR-797 pre-PR r27, the matrix's cleanup-branch.sh entry:
# a branch spelled with a byte that does not read named no ref and answered
# 1, "nothing to clean"; `cd` failing under `set -e` exited 1, "refused"; as
# verify-merge.sh reads its arguments since r18).
# The branch and base are names git can hold as refs/heads/<name> (pre-PR
# r28, finding 3's class: lane_records.ref_name, git's ref-name rules): a
# name git cannot hold names no branch, a usage error, never "nothing to
# clean".
# The verified merge SHA, when given, is one id (pre-PR r31, the identity
# sweep: lane_records.ident) and a hex object name, 7 to 64 digits (a register
# entry's Merge SHA may be abbreviated): never a rev expression or a padded id.
python3 -I -c 'import re, sys; sys.path.insert(0, sys.argv[1]); import lane_records as lr; a = lr.gate_args(sys.argv[2:])
for n in a[:2]:
    lr.ref_name("refs/heads/" + n, full=True)
if len(a) > 4 and a[4] != "" and not re.fullmatch(r"[0-9a-f]{7,64}", lr.ident(a[4], "the verified merge SHA")):
    sys.exit(2)' \
  "$HERE" "$@" 2>/dev/null || { echo "cleanup-branch: an unreadable argument; nothing deleted" >&2; exit 2; }
cd "$repo_dir" || { echo "cleanup-branch: cannot enter $repo_dir; nothing deleted" >&2; exit 2; }

fetch_and_track_ref origin "$base"
# Every read of the base is of refs/remotes/origin/<base>, fully qualified
# (KPR-797 pre-PR r32, finding 1): git resolves `origin/<base>` as typed
# through refs/heads/ and refs/tags/ first, so a local branch named
# `origin/master` (pointing at the unmerged child) made the child read
# "reachable from origin/master" and it was deleted locally and on origin.
base_ref="refs/remotes/origin/$base"

# Every tip the cleanup deletes (KPR-797 pre-PR r3): the local branch, the
# remote branch as origin holds it NOW (read live, never a stale tracking
# ref), and the worktree's HEAD. Each must be contained in the merge by the
# proof rule below, or the cleanup is refused with nothing deleted: proving
# one tip (say an older merged remote tip) never licenses deleting another
# (a newer unmerged local commit).
# A tip git answered is an object id, or the read failed (KPR-797 pre-PR
# r27, the git-grammar sweep): an empty or torn answer at exit 0 is never
# "no such tip", which would leave that tip unproven yet deleted.
# Read from git's bytes (pre-PR r29, finding 2): `$(...)` drops a NUL and
# every trailing LF before any shell test sees them, so `20 hex` NUL `20 hex`
# read as a whole tip and the branch was deleted. git_oid <what> <git args>
# pipes git's stdout through lane_records.oid_answer (strict UTF-8, exactly
# one value, the machine-token gate, an object id), the one validator, before
# the capture: its answer is the id and LF, or the pipe fails (pipefail: git's
# own failure too). Every tip and merge-base below is read through it.
git_oid() {
  local what="$1"
  shift
  git "$@" | python3 -I "$HERE/lane_records.py" oid-answer "$what"
}
# The local branch's tip (pre-PR r4): exit 0 printing it, 1 when there is no
# such branch, 2 when the read fails (never read as "already gone"). The tip
# is an object id, every read of it (pre-PR r28, finding 1): an empty or torn
# answer at exit 0 is a failed read (exit 2) wherever it is read, so the
# re-read before the delete never reads "" as "no tip to compare" and
# deletes a tip that moved past its proof.
local_branch_tip() {
  local r=0 t
  git show-ref --verify --quiet "refs/heads/$1" || r=$?
  case "$r" in
    0) t="$(git_oid "the tip of $1" rev-parse --verify -q "refs/heads/$1^{commit}")" \
         || { echo "cleanup-branch: cannot read the tip of $1" >&2; return 2; }
       printf '%s\n' "$t" ;;
    1) return 1 ;;
    *) echo "cleanup-branch: cannot read whether $1 exists (git show-ref: exit $r)" >&2; return 2 ;;
  esac
}
rc=0
local_tip="$(local_branch_tip "$branch")" || rc=$?
case "$rc" in 0) ;; 1) local_tip="" ;; *) exit 2 ;; esac
remote_tip=""
rc=0
git ls-remote --exit-code --heads origin "refs/heads/$branch" >/dev/null 2>&1 || rc=$?
case "$rc" in
  0) fetch_and_track_ref origin "$branch" || { echo "cleanup-branch: cannot fetch origin's $branch" >&2; exit 2; }
     remote_tip="$(git_oid "origin's tip" rev-parse --verify -q "refs/remotes/origin/$branch^{commit}")" \
       || { echo "cleanup-branch: cannot read origin's $branch after the fetch" >&2; exit 2; } ;;
  2) ;;  # origin holds no such branch
  *) echo "cleanup-branch: cannot read whether origin holds $branch (git ls-remote: exit $rc)" >&2; exit 2 ;;
esac
if [[ -z "$local_tip" && -z "$remote_tip" ]]; then
  echo "cleanup-branch: $branch has no local or remote ref; nothing to clean" >&2
  exit 1
fi
# path_kind <path>: `dir`, `absent` or `other`, read strictly (KPR-797
# pre-PR r13, class F): `absent` only when the path provably does not exist
# (its nearest existing ancestor is a directory); exit 2 when that cannot be
# decided (an unsearchable directory, an ancestor or the path itself a
# symlink that does not resolve). `[[ -d ]]` read every such error as "no
# worktree", so its HEAD went unproven and the cleanup still answered cleaned.
# The test is strict_path.py's one rule, decided on the path as given, the
# spelling `git -C` opens (pre-PR r14, class G: an abspath of it read a
# worktree behind `link/..` as absent, so its unmerged HEAD went unproven).
path_kind() {
  python3 -I -c '
import importlib.util, os, stat, sys
try:
    spec = importlib.util.spec_from_file_location("strict_path", os.path.join(sys.argv[2], "strict_path.py"))
    SP = importlib.util.module_from_spec(spec); spec.loader.exec_module(SP)
    p = sys.argv[1]
    print(("dir" if stat.S_ISDIR(os.stat(p).st_mode) else "other") if SP.present(p) else "absent")
except (OSError, ImportError, SyntaxError):
    sys.exit(2)' "$1" "$HERE"
}
worktree_kind() {  # the worktree argument's kind: dir or absent; exit 2 otherwise
  local k
  if [[ -z "$worktree" ]]; then echo absent; return 0; fi
  k="$(path_kind "$worktree")" || { echo "cleanup-branch: cannot read whether the worktree $worktree exists; nothing deleted past this point" >&2; return 2; }
  case "$k" in
    dir|absent) echo "$k" ;;
    *) echo "cleanup-branch: $worktree exists but is not a directory; repair it, nothing deleted past this point" >&2; return 2 ;;
  esac
}
# worktree_bound: exit 0 when the worktree argument is the worktree git lists
# checked out on refs/heads/<branch>, 1 when it is not, 2 when that cannot be
# read (KPR-797 pre-PR r32, finding 3): the argument was never checked
# against the branch, so a clean, proven worktree of another lane (named by
# a caller's mistake) was force-removed with its live `.keepur/` manifest
# and receipts. The list is read whole by git's grammar
# (lane_records.worktree_list); the paths are compared as files (device and
# inode), so any spelling of the listed path binds and no other path does.
worktree_bound() {
  local wl r=0
  wl="$(mktemp)"
  git worktree list --porcelain -z >"$wl" || r=$?
  if [[ "$r" != 0 ]]; then
    rm -f "$wl"
    echo "cleanup-branch: cannot read the worktree list (git worktree list: exit $r)" >&2
    return 2
  fi
  python3 -I -c '
import importlib.util, os, sys
try:
    spec = importlib.util.spec_from_file_location("lane_records", os.path.join(sys.argv[4], "lane_records.py"))
    LR = importlib.util.module_from_spec(spec); spec.loader.exec_module(LR)
    stanzas = LR.worktree_list(LR.strict(open(sys.argv[1], "rb").read(), "the worktree list"))
    arg = os.stat(sys.argv[2])
except (OSError, ImportError, SyntaxError, ValueError):
    sys.exit(2)
for w in stanzas:
    if w["branch"] != "refs/heads/" + sys.argv[3]:
        continue
    try:
        st = os.stat(w["path"])
    except FileNotFoundError:
        continue  # a prunable entry: no directory, so not the argument
    except OSError:
        sys.exit(2)
    if (st.st_dev, st.st_ino) == (arg.st_dev, arg.st_ino):
        sys.exit(0)
sys.exit(1)' "$wl" "$worktree" "$branch" "$HERE" || r=$?
  rm -f "$wl"
  case "$r" in
    0) return 0 ;;
    1) echo "cleanup-branch: REFUSED — $worktree is not the worktree git lists checked out on refs/heads/$branch; nothing deleted past this point" >&2
       return 1 ;;
    *) echo "cleanup-branch: an unreadable worktree list; nothing deleted past this point" >&2; return 2 ;;
  esac
}
bind_worktree() {  # exit 1 or 2 unless the worktree argument is the branch's own
  local r=0
  worktree_bound || r=$?
  [[ "$r" == 0 ]] || exit "$r"
}
wt_kind="$(worktree_kind)" || exit 2
wt_head=""
if [[ "$wt_kind" == dir ]]; then
  bind_worktree  # before anything is read from it or deleted
  wt_head="$(git_oid "the worktree HEAD" -C "$worktree" rev-parse --verify -q "HEAD^{commit}")" \
    || { echo "cleanup-branch: cannot read the HEAD of $worktree" >&2; exit 2; }
fi

# is_ancestor <a> <b>: exit 0 yes, 1 no; any other answer is an error (exit 2).
is_ancestor() {
  local r=0
  git merge-base --is-ancestor "$1" "$2" || r=$?
  [[ "$r" == 0 || "$r" == 1 ]] || { echo "cleanup-branch: cannot read whether $1 is in $2 (git exit $r)" >&2; exit 2; }
  return "$r"
}
sha_note=""
# The verified SHA names a commit as an object, never as a ref (pre-PR r32,
# finding 1's sweep: lib-git-refs.sh commit_of_hex): an abbreviated SHA that
# a branch or tag of the same name shadows read that ref's commit instead.
if [[ -n "$verified_sha" ]]; then
  verified_sha="$(commit_of_hex "$verified_sha")" \
    || { echo "cleanup-branch: the verified merge SHA ${5} names no single commit in this repository; nothing deleted" >&2; exit 2; }
fi
if [[ -n "$verified_sha" ]] && ! is_ancestor "$verified_sha" "$base_ref"; then
  sha_note=" The supplied merge SHA ($verified_sha) is not reachable from origin/$base, so it proves nothing."
  verified_sha=""
fi
# squash_contains <squash> <merge-base> <tip>: exit 0 when <squash>'s tree
# contains every change <tip> makes past <merge-base>, 1 when that is not
# proven, 2 when a read fails. Content containment, never a patch id (pre-PR
# r8): a patch id drops hunk locations, so a different edit of a repeated
# block carried the squash's id and an unmerged tip was deleted.
#   Per path the tip changed (raw tree diffs, no rename pairing): the squash
#   holds the tip's exact entry (mode and object; for a deletion, neither has
#   one); or all three are regular files, the squash carries any mode change
#   the tip made, and `git merge-file` merging the tip's version into the
#   squash's over the merge-base's is clean and returns the squash's bytes.
#   Every other path (one the tip added or deleted that the squash does not
#   match exactly, a symlink or submodule that differs, a binary file, a
#   conflicting merge) is unproven: a proof that cannot decide refuses, never
#   cleans; a failed read is exit 2.
# Why it cannot pass on unmerged content: merge-file, with no side favoured,
# applies each tip hunk that the squash does not change identically (or
# conflicts); a hunk applied to the squash's bytes (an insert, a delete or a
# replacement of an unchanged span) leaves output that differs from them. So
# a clean merge equal to the squash means every tip hunk is already there,
# wherever it sits in the file; a path the tip never changed holds the
# merge-base's content, which origin/<base> already contains. merge-file
# reads no attributes, merge drivers or merge.default (the `merge=union` that
# makes `git merge-tree` resolve a tip's deletion to the squash's line), and
# the tree diffs are pinned to raw, unabbreviated, repository-wide output.
# Each tree diff is proven whole before any path of it is read (pre-PR r32,
# finding 2): a path missing from a diff-tree answer read as "the tip never
# changed it" (first read) or "the squash holds it" (second read), so one
# omitted, well-formed record deleted unmerged work. Positive evidence: in a
# temporary index, the diff's one side with every listed path set to its
# other side's entry must write exactly the other side's tree, in both
# directions (each listed entry checked on both sides, and no change left
# out); any failed read or a different tree is exit 2, never "contained".
squash_contains() {
  python3 -I -c '
import importlib.util, os, subprocess, sys, tempfile
REG, HEX, OCT = (b"100644", b"100755"), set(b"0123456789abcdef"), set(b"01234567")
def git(*a):
    return subprocess.run(("git",) + a, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
def changes(a, b):  # path -> (mode in a, object in a, mode in b, object in b) for every path that differs
    p = git("diff-tree", "-r", "-z", "--raw", "--no-renames", "--no-relative", "--ignore-submodules=none",
            a + "^{tree}", b + "^{tree}")
    items = p.stdout.split(b"\0")
    if p.returncode != 0 or items.pop() != b"" or len(items) % 2:
        sys.exit(2)
    out = {}
    for meta, path in zip(items[0::2], items[1::2]):
        f = meta.split(b" ")
        if len(f) != 5 or f[0][:1] != b":" or not path or path in out:
            sys.exit(2)
        # Each path a path (pre-PR r29, the machine-token gate beside the
        # grammar: lane_records.strict and path): one damaged in a single
        # read (U+FFFD, a byte that does not decode) matched no path of the
        # other read, which reads as "the squash holds the tip entry".
        # Pre-PR r31 (finding 1): and a repository-relative tree path
        # (lane_records.tree_path, the one grammar of every git path read):
        # `../file`, `/file`, `./file` or `bad//file` in one read matched no
        # path of the other, and an unmerged addition read as contained.
        LR.tree_path(LR.strict(path, "a diff-tree path"), "a diff-tree path")
        ma, mb, oa, ob = f[0][1:], f[1], f[2], f[3]
        if (any(len(m) != 6 or not set(m) <= OCT for m in (ma, mb))
                or any(len(o) not in (40, 64) or not set(o) <= HEX for o in (oa, ob))
                or f[4] not in (b"A", b"D", b"M", b"T")):
            sys.exit(2)
        out[path] = (ma, oa, mb, ob)
    return out
def tree_of(rev):  # the tree id of <rev> (a full object id), read whole
    p = git("rev-parse", "--verify", "-q", rev + "^{tree}")
    if p.returncode != 0:
        sys.exit(2)
    return LR.oid_answer(p.stdout, "a tree id")
def whole(a, b, ch):  # the diff-tree answer <ch> (a -> b) lists every change: proven, or exit 2
    for frm, to, side in ((a, b, 1), (b, a, 0)):
        rows = []
        for path, entry in ch.items():
            mode, obj = entry[2 * side], entry[2 * side + 1]
            rows.append((b"0 " + obj if set(mode) == {48} else mode + b" " + obj) + b"\t" + path + b"\0")
        with tempfile.TemporaryDirectory() as d:
            env = dict(os.environ, GIT_INDEX_FILE=os.path.join(d, "index"))
            cfg = ("-c", "core.splitIndex=false", "-c", "index.sparse=false", "-c", "core.fsmonitor=false")
            steps = ((("read-tree", frm + "^{tree}"), b""), (("update-index", "-z", "--index-info"), b"".join(rows)),
                     (("write-tree",), b""))
            for args, data in steps:
                p = subprocess.run(("git",) + cfg + args, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
                if p.returncode != 0:
                    sys.exit(2)
        if LR.oid_answer(p.stdout, "the rebuilt tree") != tree_of(to):
            sys.exit(2)  # the answer left a change out, or misstated one side of a listed entry
def blob(oid):
    p = git("cat-file", "blob", oid.decode())
    if p.returncode != 0:
        sys.exit(2)
    return p.stdout
def merges_to_squash(so, bo, to):  # merge-file: the tip over the base into the squash, clean and unchanged
    want = blob(so)
    with tempfile.TemporaryDirectory() as d:
        files = [os.path.join(d, n) for n in ("squash", "base", "tip")]
        for fn, data in zip(files, (want, blob(bo), blob(to))):
            with open(fn, "wb") as fh:
                fh.write(data)
        m = git("-c", "merge.conflictStyle=merge", "merge-file", "-p", "-q", *files)
    return m.returncode == 0 and m.stdout == want
spec = importlib.util.spec_from_file_location("lane_records", os.path.join(sys.argv[4], "lane_records.py"))
LR = None
def main(squash, base, tip):
    global LR
    LR = importlib.util.module_from_spec(spec); spec.loader.exec_module(LR)
    touched, differs = changes(base, tip), changes(squash, tip)
    whole(base, tip, touched)
    whole(squash, tip, differs)
    for path, (bm, bo, tm, to) in touched.items():
        if path not in differs:
            continue  # the squash holds the tip entry exactly
        sm, so, tm2, to2 = differs[path]
        if (tm2, to2) != (tm, to):
            sys.exit(2)  # the two reads disagree on the tip
        if bm not in REG or sm not in REG or tm not in REG or (sm != tm and tm != bm):
            sys.exit(1)
        if not merges_to_squash(so, bo, to):
            sys.exit(1)
    sys.exit(0)
try:
    main(*sys.argv[1:4])
except SystemExit:
    raise
except BaseException:
    sys.exit(2)' "$1" "$2" "$3" "$HERE"
}
# The proof rule, per tip: (1) the tip is reachable from origin/<base>; or
# (2) the supplied SHA is reachable from base AND contains this tip's changes
# past its merge-base (squash_contains; a reachable SHA without them proves
# nothing); or (3) the tip is an ancestor of a tip proven by (1) or (2):
# every commit it holds is in that proven tip.
direct_proof() {  # <tip>: prints the proof, or nothing
  local t="$1" mb r=0
  if is_ancestor "$t" "$base_ref"; then
    echo "tip $t reachable from origin/$base"
    return
  fi
  [[ -n "$verified_sha" ]] || return 0
  # An object id, or the read failed (pre-PR r28: an empty answer at exit 0
  # is no merge-base).
  mb="$(git_oid "the merge-base" merge-base "$t" "$base_ref")" \
    || { echo "cleanup-branch: cannot read the merge-base of $t" >&2; exit 2; }
  squash_contains "$verified_sha" "$mb" "$t" || r=$?
  case "$r" in
    0) echo "squash merge $verified_sha contains $t's changes past $mb (content containment) and is reachable from origin/$base" ;;
    1) ;;
    *) echo "cleanup-branch: cannot read whether $verified_sha contains $t's changes (exit $r)" >&2; exit 2 ;;
  esac
}
tips=()
for t in "$local_tip" "$remote_tip" "$wt_head"; do
  [[ -n "$t" && " ${tips[*]:-} " != *" $t "* ]] && tips+=("$t")
done
proven=() proofs=() unproven=()
for t in "${tips[@]}"; do
  p="$(direct_proof "$t")" || exit 2
  if [[ -n "$p" ]]; then proven+=("$t"); proofs+=("$p"); fi
done
for t in "${tips[@]}"; do
  [[ " ${proven[*]:-} " == *" $t "* ]] && continue
  covered=""
  for q in "${proven[@]:-}"; do
    [[ -n "$q" ]] && is_ancestor "$t" "$q" && { covered="$q"; break; }
  done
  if [[ -n "$covered" ]]; then
    proofs+=("tip $t contained in the proven tip $covered")
  else
    unproven+=("$t")
  fi
done
if (( ${#unproven[@]} > 0 )); then
  echo "cleanup-branch: REFUSED — $branch: tip(s) ${unproven[*]} not verifiably merged into origin/$base (local=${local_tip:--} remote=${remote_tip:--} worktree=${wt_head:--}); every tip the cleanup would delete must be reachable from origin/$base, carry the verified squash SHA's content, or be contained in such a tip. For squash merges, pass the SHA that verify-merge.sh printed as the 5th argument; commit work past the merge belongs on a new branch, never deleted.$sha_note" >&2
  exit 1
fi
proof="$(IFS=';'; echo "${proofs[*]}")"

# The worktree's changes, every untracked file included, except untracked
# paths under the receipt cache `.keepur/`, by `git status` and, when it
# reads clean, by an independent second read that must agree (pre-PR r32):
# exit 0 clean, 3 dirty (each path
# printed one per line, control characters escaped, for the message only),
# 2 on a failed or unreadable status read. Dirtiness is the exit code, never
# the printed text (pre-PR r7): a name made only of line feeds prints as
# nothing once a command substitution strips it, and read as clean.
worktree_dirty() {
  local st rc=0
  st="$(mktemp)"
  git -C "$1" status --porcelain=v1 -z --untracked-files=all >"$st" || rc=$?
  if [[ "$rc" != 0 ]]; then
    rm -f "$st"
    echo "cleanup-branch: cannot read the status of $1 (git status: exit $rc)" >&2
    return 2
  fi
  # Read whole by git's grammar (KPR-797 pre-PR r27, finding 2's class:
  # lane_records.porcelain_status): an entry without its NUL terminator, an
  # empty record, a rename without its source or a code git does not write
  # is a failed read (exit 2), never clean (a torn `?? .keepur/x` read clean).
  python3 -I -c '
import importlib.util, os, subprocess, sys
try:
    spec = importlib.util.spec_from_file_location("lane_records", os.path.join(sys.argv[2], "lane_records.py"))
    LR = importlib.util.module_from_spec(spec); spec.loader.exec_module(LR)
    # Strictly decoded, each path a path (pre-PR r29: lane_records.strict
    # and the path rule of porcelain_status): a byte that does not read, or a path
    # holding U+FFFD, is a failed read, never a dirty or a skipped path.
    entries = LR.porcelain_status(LR.strict(open(sys.argv[1], "rb").read(), "the status"))
    dirt = [p for code, p, _ in entries if not (code == "??" and p.startswith(".keepur/"))]
    if not dirt:
        # Pre-PR r32 (finding 5): clean only when an independent second read
        # agrees (lane_records.second_read: tracked changes against HEAD and
        # every untracked path, `.keepur/` excluded by the same rule): a
        # status answer missing a record read as clean and the worktree was
        # force-removed with the omitted file.
        def git(*a):
            return subprocess.run(("git", "-C", sys.argv[3]) + a, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL)
        d = git("diff", "--no-ext-diff", "--exit-code", "--name-only", "-z", "HEAD", "--")
        o = git("ls-files", "--others", "--exclude-standard", "-z")
        if o.returncode != 0:
            sys.exit(2)
        dirt = LR.second_read(d.returncode, LR.strict(d.stdout, "the changes"), LR.strict(o.stdout, "the untracked paths"))
except (OSError, ImportError, SyntaxError, ValueError):
    sys.exit(2)
out = ["".join(c if c.isprintable() else repr(c)[1:-1] for c in p) for p in dirt]
if out:
    print("\n".join(out))
    sys.exit(3)' "$st" "$HERE" "$1" || rc=$?
  rm -f "$st"
  case "$rc" in
    0|3) return "$rc" ;;
    *) echo "cleanup-branch: an unreadable status of $1" >&2; return 2 ;;
  esac
}
refuse_dirty() {
  local dirty rc=0
  dirty="$(worktree_dirty "$1")" || rc=$?
  case "$rc" in 0|3) ;; *) exit 2 ;; esac
  if [[ "$rc" == 3 ]]; then
    echo "cleanup-branch: REFUSED — worktree $1 has uncommitted changes or untracked files outside .keepur/ ($(head -n 20 <<<"$dirty" | tr '\n' ' ')); commit or remove them before cleanup, never force" >&2
    exit 1
  fi
}
if [[ "$wt_kind" == dir ]]; then
  refuse_dirty "$worktree"  # before anything is deleted
fi

# Each deletion is bound to the tip proven above: the remote by a lease (a
# push past the proof makes the delete fail, with nothing local deleted), the
# worktree and the local branch by a re-read just before each goes.
if [[ -n "$remote_tip" ]]; then
  git push --quiet --force-with-lease="refs/heads/$branch:$remote_tip" origin --delete "$branch" \
    || { echo "cleanup-branch: cannot delete origin's $branch at the proven tip $remote_tip (it moved, or the push failed); nothing local deleted" >&2; exit 2; }
else
  echo "cleanup-branch: remote branch already gone"
fi
wt_kind="$(worktree_kind)" || exit 2  # re-read at the removal: gone meanwhile is gone
if [[ "$wt_kind" == dir ]]; then
  bind_worktree  # still the branch's own at the forced removal
  refuse_dirty "$worktree"  # at the moment of the forced removal
  # Read as the first reading was (pre-PR r28, finding 1's class): an
  # object id, or the read failed (exit 2), never "moved".
  now_head="$(git_oid "the worktree HEAD" -C "$worktree" rev-parse --verify -q "HEAD^{commit}")" \
    || { echo "cleanup-branch: cannot re-read the HEAD of $worktree; kept" >&2; exit 2; }
  if [[ "$now_head" != "$wt_head" ]]; then
    echo "cleanup-branch: REFUSED — the HEAD of $worktree moved past the proven tip ($wt_head -> ${now_head:--}); kept" >&2
    exit 1
  fi
  # By the path as given, never git's suffix match (pre-PR r14, class G):
  # `git worktree remove` first matches its argument against the tail of
  # every registered worktree path, so a relative `wt` naming a plain
  # directory removed another worktree ending in `/wt`, its HEAD never read.
  # A trailing `/` matches no tail, so git resolves the path itself; one
  # that is no registered worktree is an error, nothing removed.
  git worktree remove "${worktree%/}/" --force \
    || { echo "cleanup-branch: cannot remove the worktree $worktree (not a registered worktree, or the removal failed); kept" >&2; exit 2; }
fi
if [[ -n "$local_tip" ]]; then
  rc=0
  now_tip="$(local_branch_tip "$branch")" || rc=$?
  case "$rc" in 0) ;; 1) now_tip="" ;; *) exit 2 ;; esac  # a failed re-read deletes nothing
  # local_branch_tip answers an object id at exit 0 (pre-PR r28, finding 1):
  # an empty re-read never reaches here as "no tip to compare".
  if [[ "$rc" == 0 && "$now_tip" != "$local_tip" ]]; then
    echo "cleanup-branch: REFUSED — local $branch moved past the proven tip ($local_tip -> $now_tip); kept" >&2
    exit 1
  fi
  # A failed delete is "already gone" only when a re-read shows the branch
  # gone (pre-PR r13): one still present (checked out in another worktree,
  # say) is an error, never a cleaned branch.
  if ! derr="$(git branch -D "$branch" 2>&1 >/dev/null)"; then
    rc=0
    local_branch_tip "$branch" >/dev/null || rc=$?
    case "$rc" in
      1) echo "cleanup-branch: local branch already gone" ;;
      0) echo "cleanup-branch: cannot delete the local $branch ($(head -n 1 <<<"$derr")); kept" >&2; exit 2 ;;
      *) exit 2 ;;
    esac
  fi
else
  echo "cleanup-branch: local branch already gone"
fi
git worktree prune
echo "cleaned $branch ($proof)"
