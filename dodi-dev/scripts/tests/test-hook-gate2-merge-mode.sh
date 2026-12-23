#!/usr/bin/env bash
# hook-gate2-guard.sh --is-merge (KPR-791): the guard's own merge-command
# predicate, exposed for the Claude Code adapter's driver fence. It must agree
# with the hook mode on every payload: merge-shaped exactly when the hook goes
# past its "not a PR merge → allow" exit. Never touches the network: every
# merge payload here is out of scope or fails closed before gh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/../hook-gate2-guard.sh"
bash -n "$GATE"

for name in $(compgen -e | grep -E '^(KPR|DODI)_' || true); do unset "$name"; done
FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT
# A gh that must never be reached by the mode.
mkdir "$FIX/bin"
printf '#!/usr/bin/env bash\necho "gh reached" >&2\nexit 99\n' >"$FIX/bin/gh"
chmod +x "$FIX/bin/gh"
export PATH="$FIX/bin:$PATH"

mode_exit() { # mode_exit <payload> → prints the --is-merge exit code
  set +e
  printf '%s' "$1" | bash "$GATE" --is-merge 2>"$FIX/err"
  local got=$?
  set -e
  if grep -q "gh reached" "$FIX/err"; then echo "FAIL --is-merge reached gh" >&2; exit 1; fi
  echo "$got"
}
hook_exit() { # hook_exit <payload> [args...] → prints the hook-mode exit code
  local payload="$1"; shift
  set +e
  printf '%s' "$payload" | bash "$GATE" "$@" 2>/dev/null
  local got=$?
  set -e
  echo "$got"
}
expect() { # expect <want> <got> <label>
  [[ "$1" == "$2" ]] || { echo "FAIL $3: expected $1, got $2" >&2; exit 1; }
}

# Merge-shaped (exit 0): the hook goes on to scope/base checks for these.
# cwd /tmp has no origin remote, so the hook fails closed (2) on every one.
for cmd in 'gh pr merge 5' 'gh pr merge 5 --squash' 'gh  pr	merge' 'cd x && gh pr merge 7' \
           "grep -r 'gh pr merge' ." 'echo gh pr merge'; do
  payload="$(python3 -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}, "cwd": "/tmp"}))' "$cmd")"
  expect 0 "$(mode_exit "$payload")" "merge-shaped: $cmd"
  expect 2 "$(hook_exit "$payload")" "hook goes past the merge filter: $cmd"
  grok="$(python3 -c 'import json,sys; print(json.dumps({"toolInput": {"command": sys.argv[1]}, "cwd": "/tmp"}))' "$cmd")"
  expect 0 "$(mode_exit "$grok")" "merge-shaped (toolInput): $cmd"
done

# Not merge-shaped (exit 3, never 1: 1 is a generic error the adapter denies): the hook allows these at its merge filter.
for cmd in 'git status' 'gh pr view 5' 'gh pr create --base main' 'GH PR MERGE 5' 'ghpr merge' ''; do
  payload="$(python3 -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}, "cwd": "/tmp"}))' "$cmd")"
  expect 3 "$(mode_exit "$payload")" "not merge-shaped: '$cmd'"
  expect 0 "$(hook_exit "$payload")" "hook allows: '$cmd'"
done
expect 3 "$(mode_exit '{}')" "empty payload object"
expect 0 "$(hook_exit '{}')" "hook allows an empty payload object"

# Unparseable payloads: the same raw-text fallback as the hook.
expect 0 "$(mode_exit 'not-json gh pr merge 5')" "unparseable merge"
expect 2 "$(hook_exit 'not-json gh pr merge 5')" "hook fails closed on unparseable merge"
expect 3 "$(mode_exit 'not-json git status')" "unparseable non-merge"
expect 0 "$(hook_exit 'not-json git status')" "hook allows unparseable non-merge"

# Hook mode is unchanged by any argument other than --is-merge.
payload='{"tool_input":{"command":"gh pr merge 5"},"cwd":"/tmp"}'
expect 2 "$(hook_exit "$payload" --other)" "hook ignores an unknown argument"
expect 0 "$(hook_exit '{"tool_input":{"command":"ls"}}' --other)" "hook ignores an unknown argument (non-merge)"

# KPR-796 § 2: the one command reader. --is-merge recognises a repository flag
# placed on `pr` (which escaped recognition before), in every spelling.
for cmd in 'gh pr -R acme/x merge 5' 'gh pr --repo acme/x merge 5' 'gh pr --repo=acme/x merge 5' \
           'gh pr -Racme/x merge 5' 'gh pr -R=acme/x merge 5' 'gh   pr  -R  acme/x  merge'; do
  payload="$(python3 -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}, "cwd": "/tmp"}))' "$cmd")"
  expect 0 "$(mode_exit "$payload")" "KPR-796: a repository flag on pr is merge-shaped: $cmd"
  expect 0 "$(hook_exit "$payload")" "KPR-796: out of scope by its flag (acme/x is not protected): $cmd"
  export KPR_GATE2_REPOS=acme/x
  expect 2 "$(hook_exit "$payload")" "KPR-796: in scope by its flag, the hook checks it (gh fails closed): $cmd"
  unset KPR_GATE2_REPOS
done

# --merge-target: the merge's target from the command text alone (never gh).
target_out() { # target_out <command> → prints the mode's output, then exit=<code>
  local payload got
  payload="$(python3 -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}, "cwd": "/tmp"}))' "$1")"
  set +e
  out="$(printf '%s' "$payload" | GH_REPO=other/elsewhere bash "$GATE" --merge-target 2>"$FIX/err")"
  got=$?
  set -e
  if grep -q "gh reached" "$FIX/err"; then echo "FAIL --merge-target reached gh" >&2; exit 1; fi
  printf '%s\nexit=%s\n' "$out" "$got"
}
U=https://github.com/acme/x/pull/7
WANT=$'host=github.com\nrepository=acme/x\nnumber=7\nurl=https://github.com/acme/x/pull/7\nexit=0'
# resolvable: a literal URL, alone or with an agreeing repository flag in each
# spelling, on pr or on merge, after other flags, behind a directory change or
# a GH_REPO assignment (gh resolves the URL ahead of each)
for cmd in "gh pr merge $U" "gh pr merge $U --merge --match-head-commit 0123abcd" \
           "gh pr merge --squash --match-head-commit 0123abcd $U" \
           "gh pr merge $U --repo acme/x" "gh pr merge $U --repo=acme/x" "gh pr merge $U -R acme/x" \
           "gh pr merge $U -Racme/x" "gh pr merge $U -R=acme/x" "gh pr merge $U -R github.com/acme/x" \
           "gh pr merge $U --repo ACME/X" "gh pr -R acme/x merge $U" "gh pr --repo=acme/x merge $U" \
           "cd /somewhere/else && gh pr merge $U" "GH_REPO=other/y gh pr merge $U" \
           "export GH_REPO=other/y; cd .. && gh pr merge \"$U\" --squash" "gh pr merge $U 2>&1 | tail -n 5" \
           "gh pr merge 2>/dev/null $U" $'gh pr merge \\\n  '"$U"; do
  got="$(target_out "$cmd")"
  [[ "$got" == "$WANT" ]] || { echo "FAIL KPR-796: --merge-target resolves [$cmd]: $got" >&2; exit 1; }
done
# unresolvable (exit 4): a bare number (with or without a flag), a branch, a
# variable, a substitution, no PR, two merges, a flag that disagrees with the
# URL, a merge the token reader cannot read
for cmd in 'gh pr merge 7' 'gh pr merge 7 --repo acme/x' 'gh pr -R acme/x merge 7' 'gh pr merge mokie/kpr-1' \
           'gh pr merge $PR' 'gh pr merge "$(gh pr list --json url -q .[0].url)"' 'gh pr merge `cat pr.txt`' \
           'gh pr merge --squash' 'gh pr merge' "gh pr merge $U && gh pr merge https://github.com/acme/x/pull/8" \
           "gh pr merge $U; gh pr merge 8" "gh pr merge $U --repo acme/y" "gh pr merge $U -R ghe.example.com/acme/x" \
           "gh pr -R acme/y merge $U" "gh pr merge $U/files" "gh pr merge http://github.com/acme/x/pull/7" \
           "grep -r 'gh pr merge $U' ." "gh pr merge '$U" "# gh pr merge $U" 'git status' \
           "g\"h\" pr merge $U" "gh pr \\merge $U" "gh pr merge $U \$FLAGS" "gh pr merge $U; echo 'gh pr merge'" \
           "gh pr merge -t \$TITLE $U --squash" "gh pr merge -t \"\$T\" $U" "gh -b \$(cat b) pr merge $U" \
           "gh pr merge $U -F <(echo x)" "eval gh pr merge -t 'a b' $U" "\$RUN gh pr merge $U"; do
  got="$(target_out "$cmd")"
  [[ "$got" == *$'\nexit=4' && "$got" == unresolvable=* && "$got" != *repository=* ]] || \
    { echo "FAIL KPR-796: --merge-target refuses [$cmd]: $got" >&2; exit 1; }
done
# pre-PR r8: bash keeps a CR, a form feed, a vertical tab or a Unicode blank
# inside a word; any control or non-ASCII byte outside a single-quoted literal
# makes the merge unreadable. The r8 case: the reader saw acme/other#7, bash
# passed acme/protected#8 as the PR.
for cmd in $'gh pr merge -b hello\rhttps://github.com/acme/other/pull/7\r--body https://github.com/acme/protected/pull/8 --squash' \
           $'gh pr merge \f'"$U" $'gh pr merge '"$U"$'\v--squash' $'gh pr merge -t "a\rb" '"$U" \
           $'gh pr merge \xc2\xa0'"$U" $'FOO=\xe3\x80\x80 gh pr merge '"$U" $'gh pr merge '"$U"$' --squash\r'; do
  got="$(target_out "$cmd")"
  [[ "$got" == *$'\nexit=4' && "$got" == *"control or non-ASCII byte"* ]] || \
    { echo "FAIL KPR-796 r8: --merge-target refuses a raw byte [$cmd]: $got" >&2; exit 1; }
done
# pre-PR r9: a merge in text a shell parses a second time is refused: the r9
# heredoc (the reader saw acme/other#7, bash passed acme/protected#8), a
# here-string, a pipe into a shell, a string bash -c or eval runs (each a
# mention: never resolved, so a driver session denies it), a command word the
# reader does not model. (A merge spelled through an alias, a function or an
# expanding command word — `f(){ gh "$@"; }; f pr merge`, `$G pr merge` — is
# outside the textual gate, driver ruling 2026-10-16: see the hook header.)
for cmd in $'bash <<EOF\ngh pr merge -b x\\\\ https://github.com/acme/other/pull/7 -b\\\\ --body https://github.com/acme/protected/pull/8 --squash\nEOF' \
           $'cat <<\'EOF\' > notes.md\ngh pr merge '"$U"$'\nEOF' "bash <<< 'gh pr merge $U'" "echo 'gh pr merge $U' | bash" \
           "bash -c 'gh pr merge $U'" "eval 'gh pr merge $U'" "ssh host gh pr merge $U" "timeout 60 gh pr merge $U" \
           "git commit -m 'gh pr merge $U'" "gh pr comment 5 --body 'then gh pr merge $U'"; do
  got="$(target_out "$cmd")"
  [[ "$got" == *$'\nexit=4' && "$got" == unresolvable=* && "$got" != *repository=* ]] || \
    { echo "FAIL KPR-796 r9: --merge-target refuses text a shell parses again [$cmd]: $got" >&2; exit 1; }
done
# ... while bash's own eval of static words, and a merge after a heredoc, resolve
for cmd in "eval gh pr merge $U" $'cat <<\'EOF\' > notes.md\nnotes\nEOF\ngh pr merge '"$U"; do
  got="$(target_out "$cmd")"
  [[ "$got" == "$WANT" ]] || { echo "FAIL KPR-796 r9: --merge-target resolves [$cmd]: $got" >&2; exit 1; }
done
# ... while inside a single-quoted literal it stays in the word, as bash keeps it
got="$(target_out $'gh pr merge -t \'a\rb\xc2\xa0c\' '"$U")"
[[ "$got" == "$WANT" ]] || { echo "FAIL KPR-796 r8: --merge-target resolves a single-quoted byte: $got" >&2; exit 1; }
set +e; out="$(printf 'not-json gh pr merge %s' "$U" | bash "$GATE" --merge-target 2>/dev/null)"; got=$?; set -e
expect 4 "$got" "KPR-796: --merge-target on an unparseable payload"

echo "hook gate2 merge-mode tests ok"
