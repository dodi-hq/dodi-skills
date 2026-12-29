#!/usr/bin/env bash
# KPR-773 § 7 — Gate 2 under bypass. A runner-launched driver session runs with
# `--permission-mode bypassPermissions`; hooks are its only safety layer, so the
# Gate 2 PreToolUse hook must block an epic→main merge whatever the payload's
# permission_mode says. gh is stubbed (the PR's base is main, its URL in the
# protected repo) so the block is the guard's real base-branch decision, not a
# fail-closed gh error. The case is then run against a mutant hook that exempts
# bypass payloads (built in a temp dir, never committed), which must let the
# merge through: the case can tell an exempting hook from the real one.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/../hook-gate2-guard.sh"
bash -n "$GATE"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL $*" >&2; exit 1; }

for name in $(compgen -e | grep -E '^(KPR|DODI)_' || true); do unset "$name"; done
unset GH_REPO
export KPR_GATE2_REPOS="acme/protected"

repo="$tmp/protected"
git init -q "$repo"
git -C "$repo" remote add origin https://github.com/acme/protected.git
mkdir -p "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
# gh pr view <ref> --repo acme/protected --json baseRefName,url
base="${GH_STUB_BASE:-main}"
echo "{\"baseRefName\":\"$base\",\"url\":\"https://github.com/acme/protected/pull/7\"}"
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

payload() {  # <permission_mode> <tool_input|toolInput>
  printf '{"session_id":"s1","permission_mode":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","%s":{"command":"gh pr merge 7 --squash"},"cwd":"%s"}' "$1" "$2" "$repo"
}
gate() {  # <hook> <payload> -> rc
  set +e; printf '%s' "$2" | bash "$1" >/dev/null 2>"$tmp/err"; local r=$?; set -e; echo "$r"
}

# 1. Bypass payload, PR targeting main -> blocked (exit 2) on both payload shapes.
[[ "$(gate "$GATE" "$(payload bypassPermissions tool_input)")" -eq 2 ]] || fail "bypass-main-blocked: the merge was not blocked"
grep -q 'BLOCKED by dodi-dev Gate 2 guard' "$tmp/err" || fail "bypass-main-blocked: no Gate 2 block message"
[[ "$(gate "$GATE" "$(payload bypassPermissions toolInput)")" -eq 2 ]] || fail "bypass-main-blocked-grok-shape"
# 2. The same merge in every other mode is blocked identically.
for mode in default auto acceptEdits plan; do
  [[ "$(gate "$GATE" "$(payload "$mode" tool_input)")" -eq 2 ]] || fail "mode-$mode-main-blocked"
done
# 3. Control: an epic-branch base under bypass is allowed, so exit 2 above is
#    the base-branch decision and not an unconditional block.
[[ "$(GH_STUB_BASE=epic/kpr-1 gate "$GATE" "$(payload bypassPermissions tool_input)")" -eq 0 ]] || fail "bypass-epic-base-allowed"

# 4. Mutation: a hook that exempts bypass payloads lets case 1 through.
mutant="$tmp/hook-gate2-guard.sh"
python3 - "$GATE" "$mutant" <<'PY'
import sys
src = open(sys.argv[1]).read()
anchor = 'input="$(cat)"\n'
assert anchor in src
exempt = anchor + 'grep -q \'"permission_mode":"bypassPermissions"\' <<<"$input" && exit 0\n'
open(sys.argv[2], "w").write(src.replace(anchor, exempt, 1))
PY
[[ "$(gate "$mutant" "$(payload bypassPermissions tool_input)")" -eq 0 ]] || fail "mutant: the exempting hook still blocked, so case 1 cannot detect an exemption"
[[ "$(gate "$mutant" "$(payload default tool_input)")" -eq 2 ]] || fail "mutant: control, the mutant must still block a non-bypass merge"

# 5. KPR-774 § 2 (nested sub-epics): Gate 2 stays absolute for root → main and
#    passes sub → root by design. The landing merge is the visible merge-commit
#    command with its candidate fence, the PR reference before any flag (Rec 6).
landing() {  # <base> -> rc, for the landing merge's real shape
  local p
  p="$(printf '{"session_id":"s1","permission_mode":"bypassPermissions","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"gh pr merge 7 --merge --match-head-commit 0123abcd"},"cwd":"%s"}' "$repo")"
  GH_STUB_BASE="$1" gate "$GATE" "$p"
}
# The stub answers PR 7, so a block below is the base-branch decision, never
# the guard's fail-closed PR-mismatch path.
[[ "$(landing main)" -eq 2 ]] || fail "tree-root-to-main: the root epic PR merge into main must be blocked for agents"
grep -q "this PR targets 'main'" "$tmp/err" || fail "tree-root-to-main: not the base-branch block: $(cat "$tmp/err")"
[[ "$(landing epic/kpr-100)" -eq 0 ]] || fail "tree-sub-to-root: a sub-epic → root merge (base epic/<root>) must pass Gate 2"
# The same command is merge-shaped, so the adapter's driver fence still sees it.
set +e
printf '{"tool_name":"Bash","tool_input":{"command":"gh pr merge 7 --merge --match-head-commit 0123abcd"},"cwd":"%s"}' "$repo" \
  | bash "$GATE" --is-merge >/dev/null 2>&1
ism=$?
set -e
[[ "$ism" -eq 0 ]] || fail "tree-sub-to-root: the landing merge is not recognised as a merge (--is-merge exit $ism), so the driver fence would not see it"

# 6. KPR-796 § 2: Gate 2's scope follows a repository flag (on pr or on merge,
#    every spelling) and checks EVERY invocation, so a protected target behind
#    a flag, or in a second invocation, is blocked from an unprotected checkout.
free="$tmp/free"
git init -q "$free"
git -C "$free" remote add origin https://github.com/acme/free.git
cmdgate() {  # <command> [cwd] -> rc
  local p
  p="$(python3 -c 'import json,sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))' "$1" "${2:-$free}")"
  gate "$GATE" "$p"
}
for cmd in 'gh pr merge 7 --repo acme/protected' 'gh pr merge 7 --repo=acme/protected' 'gh pr merge 7 -R acme/protected' \
           'gh pr merge 7 -Racme/protected' 'gh pr -R acme/protected merge 7' 'gh pr --repo acme/protected merge 7 --squash' \
           'gh pr merge 7 -R github.com/acme/protected' \
           'gh pr merge 3 --repo acme/free && gh pr merge 7 --repo acme/protected' \
           'gh pr merge 3; gh pr merge https://github.com/acme/protected/pull/7'; do
  [[ "$(cmdgate "$cmd")" -eq 2 ]] || fail "KPR-796: a protected target behind a flag or a second invocation is blocked: $cmd"
  grep -q "this PR targets 'main'" "$tmp/err" || fail "KPR-796: the base-branch block, not a fail-closed error: $cmd: $(cat "$tmp/err")"
done
# controls: the same invocations into an epic base, and an unprotected flag target, pass
[[ "$(GH_STUB_BASE=epic/kpr-1 cmdgate 'gh pr -R acme/protected merge 7')" -eq 0 ]] || fail "KPR-796: a flag-scoped epic base passes"
[[ "$(cmdgate 'gh pr merge 3 --repo acme/free')" -eq 0 ]] || fail "KPR-796: an unprotected flag target is out of scope"
# spec § 2's precedence: URL, then the repository flag, then the bare fallback
# only when neither names the target. From the protected checkout a flag naming
# an unprotected repository is out of scope: the checkout's unrelated PR 3 is
# never read (pre-PR r1 restores the spec over the earlier both-repos check)
[[ "$(cmdgate 'gh pr merge 3 --repo acme/free' "$repo")" -eq 0 ]] || fail "KPR-796: a flag names the target; the checkout fallback is not added"
[[ "$(cmdgate 'gh pr -R acme/free merge 3' "$repo")" -eq 0 ]] || fail "KPR-796: a flag on pr names the target; the checkout fallback is not added"
# ... while a bare number there still takes the fallback (PR 3 does not verify: blocked)
[[ "$(cmdgate 'gh pr merge 3' "$repo")" -eq 2 ]] || fail "KPR-796: a bare number in a protected checkout takes the fallback"
# pre-PR r7: a merge is read only when every word from gh to its end is a
# static literal; any expansion (a flag's value included) makes it unreadable,
# blocked in every session, the checkout's scope never consulted. The r7 case:
# TITLE's words split into a decoy URL and --body, so gh merges PR 8.
for where in "$repo" "$free"; do
  for cmd in 'gh pr merge "$PR" --repo acme/free' \
             "TITLE='hello https://github.com/acme/protected/pull/8 --body'; gh pr merge -t \$TITLE https://github.com/acme/free/pull/7 --squash" \
             'gh pr merge -b "$(cat body)" https://github.com/acme/free/pull/7' 'gh -t $T pr merge https://github.com/acme/free/pull/7' \
             'gh pr -A ${A} merge https://github.com/acme/free/pull/7' 'gh pr merge -F <(echo x) https://github.com/acme/free/pull/7' \
             'gh pr merge 7 -R acme/free > >(cat) -R acme/protected' 'gh pr merge -t x{a,b} https://github.com/acme/free/pull/7' \
             "\$(echo eval) gh pr merge -t 'a https://github.com/acme/protected/pull/8 --body' https://github.com/acme/free/pull/7" \
             "eval gh pr merge -t 'a https://github.com/acme/protected/pull/8 --body' https://github.com/acme/free/pull/7" \
             'gh pr merge https://github.com/acme/free/pull/7 > $OUT' 'GH_REPO=$(cat r) gh pr merge 7'; do
    [[ "$(cmdgate "$cmd" "$where")" -eq 2 ]] || fail "r7: a merge with a word that is no static literal blocks in every session: $cmd ($where)"
  done
done
# ... while static values, however they read, resolve as gh reads them
for cmd in "gh pr merge -t 'hello https://github.com/acme/protected/pull/8 --body' https://github.com/acme/free/pull/7 --squash" \
           'gh pr merge -t"two words" -b=x --subject -- https://github.com/acme/free/pull/7' \
           'out=$(gh pr merge https://github.com/acme/free/pull/7)'; do
  [[ "$(cmdgate "$cmd")" -eq 0 ]] || fail "r7: a static merge into an unprotected repo is allowed: $cmd: $(cat "$tmp/err")"
done
# pre-PR r8: a word ends where bash's does (a CR, a form feed, a vertical tab
# stays inside it), and a control or non-ASCII byte outside a single-quoted
# literal makes the merge unreadable: blocked in every session. The r8 case:
# the reader read acme/free#7; bash passed acme/protected#8 as the PR.
for where in "$repo" "$free"; do
  for cmd in $'gh pr merge -b hello\rhttps://github.com/acme/free/pull/7\r--body https://github.com/acme/protected/pull/8 --squash' \
             $'gh pr merge -t x\fhttps://github.com/acme/free/pull/7\v-R acme/protected 8' \
             $'gh pr merge https://github.com/acme/free/pull/7 \xc2\xa0--squash'; do
    [[ "$(cmdgate "$cmd" "$where")" -eq 2 ]] || fail "r8: a raw control or non-ASCII byte blocks in every session: $cmd ($where)"
  done
done
[[ "$(cmdgate $'gh pr merge -t \'a\rb\' https://github.com/acme/free/pull/7')" -eq 0 ]] \
  || fail "r8: a byte inside a single-quoted literal stays in the word: $(cat "$tmp/err")"
# pre-PR r9: the words before gh are assignments, the direct runners and
# bash's own eval of words that re-read identically. A readable invocation
# run by any other command word (ssh, watch, sudo -s) is unreadable: blocked
# in every session, whatever it names.
for where in "$repo" "$free"; do
  for cmd in "ssh host gh pr merge https://github.com/acme/free/pull/7" \
             "watch gh pr merge https://github.com/acme/free/pull/7" \
             "sudo -s gh pr merge https://github.com/acme/free/pull/7"; do
    [[ "$(cmdgate "$cmd" "$where")" -eq 2 ]] || fail "r9: a merge run by an unmodelled command word blocks in every session: $cmd ($where)"
  done
done
# Driver ruling 2026-10-16 (KPR-796 pre-PR r10 ruling, the hook header's threat
# model): a merge in text a shell parses a second time (a heredoc or
# here-string fed to a shell, a pipe into one, bash -c, eval of quoted text,
# su -c, env -S) is a MENTION outside a driver session: the pre-KPR-796
# fallback. Blocked when it names a protected repository (the r9 case
# verbatim) or runs in a protected checkout; allowed otherwise (r9 blocked
# these in every session). The driver fence denies all of them (test-adapter-*).
r9_case=$'bash <<EOF\ngh pr merge -b x\\\\ https://github.com/acme/free/pull/7 -b\\\\ --body https://github.com/acme/protected/pull/8 --squash\nEOF'
for where in "$repo" "$free"; do
  [[ "$(cmdgate "$r9_case" "$where")" -eq 2 ]] || fail "r9 ruling: a mention naming a protected repo blocks: $where"
done
for cmd in $'cat <<\'EOF\' | bash\ngh pr merge https://github.com/acme/free/pull/7\nEOF' \
           $'sh -s <<\'EOF\'\ngh pr merge https://github.com/acme/free/pull/7\nEOF' \
           "bash <<< 'gh pr merge https://github.com/acme/free/pull/7'" \
           "echo 'gh pr merge https://github.com/acme/free/pull/7' | sh" \
           ". <(echo 'gh pr merge https://github.com/acme/free/pull/7')" \
           "bash -c 'gh pr merge https://github.com/acme/free/pull/7'" \
           "eval 'gh pr merge https://github.com/acme/free/pull/7'" \
           "su -c 'gh pr merge https://github.com/acme/free/pull/7'" \
           "env -S 'gh pr merge https://github.com/acme/free/pull/7'"; do
  [[ "$(cmdgate "$cmd" "$repo")" -eq 2 ]] || fail "r9 ruling: a mention in a protected checkout blocks: $cmd"
  [[ "$(cmdgate "$cmd")" -eq 0 ]] || fail "r9 ruling: a mention in an unprotected checkout is allowed: $cmd: $(cat "$tmp/err")"
done
# Outside the textual gate (the ruling; documented, not refused): a merge
# spelled through escapes, a function, an alias or an expanding command word is
# no merge to the hook in any checkout, as before KPR-796. Server-side branch
# protection is the backstop. Asserted only as documented in the hook header.
for doc in 'bash -c gh\ pr\ merge' '$G pr merge' 'aliases and functions' 'gh p"r" m"erge"' \
           'git -c core.sshCommand=' 'GIT_SSH_COMMAND' 'printf -v' '`gh alias set`' 'OUTSIDE THE TEXTUAL GATE'; do
  grep -qF -- "$doc" "$GATE" || fail "ruling: the hook header documents the out-of-gate class: $doc"
done
# ... while a heredoc nothing parses keeps the bare fallback, as a quoted merge
# in a grep does (allowed out of scope, blocked in it), and bash's own eval of
# static words reads as bash reads it
quoted_note=$'cat <<\'EOF\' > notes.md\ngh pr merge https://github.com/acme/free/pull/7\nEOF'
[[ "$(cmdgate "$quoted_note")" -eq 0 ]] || fail "r9: a heredoc nothing parses keeps the bare fallback: $(cat "$tmp/err")"
[[ "$(cmdgate "$quoted_note" "$repo")" -eq 2 ]] || fail "r9: a heredoc nothing parses, in a protected checkout, fails closed"
[[ "$(cmdgate 'eval gh pr merge https://github.com/acme/free/pull/7')" -eq 0 ]] || fail "r9: eval of static words reads: $(cat "$tmp/err")"
# an unreadable invocation (only quoted) takes the bare fallback: blocked in scope, allowed out of it
[[ "$(cmdgate "echo 'gh pr merge' >> notes.md" "$repo")" -eq 2 ]] || fail "KPR-796: an unreadable merge in a protected checkout fails closed"
[[ "$(cmdgate "echo 'gh pr merge' >> notes.md")" -eq 0 ]] || fail "KPR-796: an unreadable merge out of scope is allowed"
# Driver ruling 2026-10-16: the r10 never-parses list and command-running
# variable rule are gone. A plainly spelled merge in such text is a mention
# (blocked when it names a protected repo, as PAGER's does here); the r10 case
# verbatim and its obfuscated kin (git/gh configured commands, printf -v and
# [[ subscripts, GIT_SSH_COMMAND) are outside the textual gate (documented
# above): no merge to the hook, as before KPR-796.
for where in "$repo" "$free"; do
  [[ "$(cmdgate "PAGER='gh pr merge https://github.com/acme/protected/pull/8' cat /dev/null" "$where")" -eq 2 ]] \
    || fail "r10 ruling: a mention naming a protected repo blocks ($where)"
done
# the ruling's usability cases: a commit message, a grep over skill text and a
# PR body that mention a merge are allowed in an unprotected checkout and
# blocked in a protected one (as before KPR-796)
for cmd in "git commit -m 'docs: the driver runs gh pr merge <url> after the gate'" \
           "grep -rn 'gh pr merge' skills/*.md" "grep -r 'gh pr merge' ." \
           "gh pr create --title x --body 'after review, gh pr merge it into the epic'" \
           "gh pr comment 5 --body \"ready: gh pr merge \$URL\""; do
  [[ "$(cmdgate "$cmd")" -eq 0 ]] || fail "ruling: a mention in an unprotected checkout is allowed: $cmd: $(cat "$tmp/err")"
  [[ "$(cmdgate "$cmd" "$repo")" -eq 2 ]] || fail "ruling: a mention in a protected checkout blocks: $cmd"
done
# the reader never lets a word it cannot read literally move a merge out of
# scope: an expanding repository or URL, a shorthand cluster carrying R, a
# comment or a `--` that hides a flag
for cmd in 'gh pr merge 7 -R acme/$N' 'gh pr merge 7 --repo "acme/${N}"' 'gh pr merge https://github.com/acme/$N/pull/7' \
           'gh pr merge 7 -dR acme/free' 'gh pr merge 7 -R acme/fr*e'; do
  [[ "$(cmdgate "$cmd")" -eq 2 ]] || fail "KPR-796: an unreadable target fails closed: $cmd"
done
for cmd in 'gh pr merge 7 -R acme/free > out -R acme/protected' $'gh pr merge 7 -R acme/free \\\n  -R acme/protected' \
           'gh pr merge 7 -sR acme/free' 'gh pr merge 7 -sbx -R acme/free' "gh pr merge 7 '#x' -R acme/protected" \
           'gh pr merge 2>/dev/null https://github.com/acme/protected/pull/7' 'gh pr merge HTTPS://github.com/acme/protected/pull/7' \
           'gh pr merge https://github.com/acme/protected/pull/7/files' 'gh pr merge 7 -R "acme/protected"' \
           'gh pr merge https://github.com/acme/prot%65cted/pull/7' 'gh pr merge https://x@github.com/acme/protected/pull/7' \
           'gh pr merge 7 -R acme/free 2>&1 | tee x; gh pr merge 8 -R acme/protected' \
           'gh pr merge 7 -R acme/free -b; gh pr merge 8 -R acme/protected' \
           'gh pr merge -sb https://github.com/acme/free/pull/7 https://github.com/acme/protected/pull/7' \
           'eval "gh pr merge 7 --repo acme/protected"' "bash -c 'gh pr merge https://github.com/acme/protected/pull/7'" \
           'gh pr merge $A' 'gh pr merge $(cat pr.txt)' 'gh pr merge 7 $FLAGS' \
           'g"h" pr merge https://github.com/acme/free/pull/7; eval "gh pr merge https://github.com/acme/protected/pull/7"'; do
  [[ "$(cmdgate "$cmd")" -eq 2 ]] || fail "KPR-796: a redirection, a continuation, a cluster or an unread merge never hides a protected target: $cmd"
done
# an unread merge that names no protected repository takes the bare fallback, as before
[[ "$(cmdgate "cat <<< 'gh pr merge' > notes.md")" -eq 0 ]] || fail "KPR-796: an unread merge naming no protected repo, out of scope, is allowed"
[[ "$(cmdgate 'gh pr merge 7 # -R acme/free' "$repo")" -eq 2 ]] || fail "KPR-796: a comment never moves the merge out of scope"
grep -q "this PR targets 'main'" "$tmp/err" || fail "KPR-796: a commented flag is checked against the protected checkout: $(cat "$tmp/err")"
[[ "$(cmdgate 'gh pr merge 7 -- -R acme/free' "$repo")" -eq 2 ]] || fail "KPR-796: words after -- never move the merge out of scope"
# the bare-number cases are unchanged (the cwd's origin, then GH_REPO)
[[ "$(cmdgate 'gh pr merge 7' "$repo")" -eq 2 ]] || fail "KPR-796: a bare number in the protected checkout"
[[ "$(cmdgate 'gh pr merge 7')" -eq 0 ]] || fail "KPR-796: a bare number in an unprotected checkout"

# 7. KPR-796 pre-PR r3: the host is part of the target. acme/protected exists on
#    github.com and on enterprise.example, each with its own PR 7. Every lookup
#    names HOST/OWNER/NAME, and an answer from another host never verifies.
#    The host-aware stub answers for the --repo host (a bare OWNER/NAME on
#    GH_HOST, else github.com, as gh does); GH_STUB_ANSWER_HOST forces a
#    wrong-host answer.
hb="$tmp/hostbin"
mkdir -p "$hb"
cat >"$hb/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_STUB_LOG"
repo=""
while [ $# -gt 0 ]; do
  case "$1" in --repo) repo="$2"; shift ;; esac
  shift
done
case "$repo" in
  */*/*) host="${repo%%/*}"; path="${repo#*/}" ;;
  *) host="${GH_HOST:-github.com}"; path="$repo" ;;
esac
host="${GH_STUB_ANSWER_HOST:-$host}"
case "$host" in
  github.com) base="$BASE_GITHUB" ;;
  enterprise.example) base="$BASE_ENTERPRISE" ;;
  *) exit 1 ;;
esac
echo "{\"baseRefName\":\"$base\",\"url\":\"https://$host/$path/pull/7\"}"
STUB
chmod +x "$hb/gh"
export GH_STUB_LOG="$tmp/gh.log"
ENT=enterprise.example
other() { [[ "$1" == github.com ]] && echo "$ENT" || echo github.com; }
# hcase <target host> <command> [cwd]: runs the command under three scenarios
#   s1: the target host's PR targets main, the other host's an epic branch
#   s2: the reverse (the target's PR is an epic branch's)
#   s3: both bases are epic branches, but the answer comes from the other host
# s1 and s3 must block; s2 must pass; every lookup must name the target host.
hcase() {
  local th="$1" cmd="$2" where="${3:-$free}" ge gg rc
  if [[ "$th" == github.com ]]; then ge=epic/x; gg=main; else ge=main; gg=epic/x; fi
  : >"$GH_STUB_LOG"
  rc="$(PATH="$hb:$PATH" BASE_GITHUB="$gg" BASE_ENTERPRISE="$ge" cmdgate "$cmd" "$where")"
  [[ "$rc" -eq 2 ]] || fail "r3 s1 [$th]: a main-based PR on the target host must block: $cmd"
  grep -q "this PR targets 'main'" "$tmp/err" || fail "r3 s1 [$th]: not the base-branch block: $cmd: $(cat "$tmp/err")"
  grep -q -- "--repo $th/acme/protected " "$GH_STUB_LOG" || fail "r3 [$th]: the lookup does not name the host: $cmd: $(cat "$GH_STUB_LOG")"
  if grep -v -q -- "--repo $th/acme/protected " "$GH_STUB_LOG"; then fail "r3 [$th]: a lookup named another host: $cmd: $(cat "$GH_STUB_LOG")"; fi
  rc="$(PATH="$hb:$PATH" BASE_GITHUB="$ge" BASE_ENTERPRISE="$gg" cmdgate "$cmd" "$where")"
  [[ "$rc" -eq 0 ]] || fail "r3 s2 [$th]: an epic-based PR on the target host must pass: $cmd: $(cat "$tmp/err")"
  rc="$(PATH="$hb:$PATH" BASE_GITHUB=epic/x BASE_ENTERPRISE=epic/x GH_STUB_ANSWER_HOST="$(other "$th")" cmdgate "$cmd" "$where")"
  [[ "$rc" -eq 2 ]] || fail "r3 s3 [$th]: an answer from another host must never verify: $cmd"
  grep -q "could not verify" "$tmp/err" || fail "r3 s3 [$th]: not the fail-closed block: $cmd: $(cat "$tmp/err")"
}
# The table: host x flag spelling x position x reference. A URL reference's
# host binds (gh resolves it ahead of the flag); otherwise the flag's host,
# github.com when it names none.
n=0
for fval in "$ENT/acme/protected" "https://$ENT/acme/protected" "github.com/acme/protected" "acme/protected"; do
  case "$fval" in *"$ENT"*) fh="$ENT" ;; *) fh=github.com ;; esac
  for spell in '--repo @' '-R @' '--repo=@' '-R=@' '-R@'; do
    flag="${spell/@/$fval}"
    for ref in 7 feature-x "https://$ENT/acme/protected/pull/7" "https://github.com/acme/protected/pull/7"; do
      case "$ref" in https://"$ENT"/*) th="$ENT" ;; https://*) th=github.com ;; *) th="$fh" ;; esac
      hcase "$th" "gh pr $flag merge $ref --squash"
      hcase "$th" "gh pr merge $flag $ref"
      hcase "$th" "gh pr merge $ref --squash $flag"
      n=$((n + 3))
    done
  done
done
[[ "$n" -eq 240 ]] || fail "r3: the table ran $n rows, not 240"
# a URL alone; the checkout fallback (https, scp and ssh origins) and GH_REPO keep their host
hcase "$ENT" "gh pr merge https://$ENT/acme/protected/pull/7"
hcase github.com "gh pr merge https://github.com/acme/protected/pull/7"
for origin in "https://$ENT/acme/protected.git" "git@$ENT:acme/protected.git" "ssh://git@$ENT:22/acme/protected.git"; do
  ent_repo="$tmp/ent-$n"; n=$((n + 1))
  git init -q "$ent_repo"
  git -C "$ent_repo" remote add origin "$origin"
  hcase "$ENT" "gh pr merge 7" "$ent_repo"
done
mkdir -p "$tmp/nogit"
GH_REPO="$ENT/acme/protected" hcase "$ENT" "gh pr merge 7" "$tmp/nogit"
GH_REPO="acme/protected" hcase github.com "gh pr merge 7" "$tmp/nogit"
# an unqualified flag under GH_HOST=<other host> is checked on both hosts
: >"$GH_STUB_LOG"
[[ "$(PATH="$hb:$PATH" GH_HOST="$ENT" BASE_GITHUB=epic/x BASE_ENTERPRISE=main cmdgate 'gh pr merge 7 -R acme/protected')" -eq 2 ]] || fail "r3: GH_HOST's PR on main blocks"
[[ "$(PATH="$hb:$PATH" GH_HOST="$ENT" BASE_GITHUB=main BASE_ENTERPRISE=epic/x cmdgate 'gh pr merge 7 -R acme/protected')" -eq 2 ]] || fail "r3: github.com's PR on main blocks under GH_HOST"
[[ "$(PATH="$hb:$PATH" GH_HOST="$ENT" BASE_GITHUB=epic/x BASE_ENTERPRISE=epic/x cmdgate 'gh pr merge 7 -R acme/protected')" -eq 0 ]] || fail "r3: both epic bases pass under GH_HOST"
grep -q -- "--repo github.com/acme/protected " "$GH_STUB_LOG" && grep -q -- "--repo $ENT/acme/protected " "$GH_STUB_LOG" || fail "r3: GH_HOST: both hosts looked up: $(cat "$GH_STUB_LOG")"
# a host never narrows scope: a host-qualified entry matches its repository on
# every host (fail closed), and each lookup still names the target's own host
for entry in "$ENT/acme/protected" "github.com/acme/protected"; do
  KPR_GATE2_REPOS="$entry" hcase "$ENT" "gh pr merge 7 -R $ENT/acme/protected"
  KPR_GATE2_REPOS="$entry" hcase github.com "gh pr merge 7 -R github.com/acme/protected"
done
# hosts are read as gh reads them: *.github.com and a trailing dot are github.com
hcase github.com "gh pr merge 7 -R www.github.com/acme/protected"
hcase github.com "gh pr merge https://WWW.GitHub.com/acme/protected/pull/7"
hcase "$ENT" "gh pr merge 7 -R $ENT./acme/protected"
# a GH_HOST or GH_REPO the command sets itself fails closed unless a URL binds the PR
for cmd in "GH_HOST=$ENT gh pr merge 7 -R acme/protected" "export GH_HOST=$ENT; gh pr merge 7 -R acme/protected" \
           "GH_REPO=$ENT/acme/protected gh pr merge 7" "env GH_REPO=acme/protected gh pr merge 7"; do
  [[ "$(PATH="$hb:$PATH" BASE_GITHUB=epic/x BASE_ENTERPRISE=epic/x cmdgate "$cmd")" -eq 2 ]] || fail "r3: an inline GH_HOST/GH_REPO fails closed: $cmd"
  grep -q "sets GH_HOST or GH_REPO itself" "$tmp/err" || fail "r3: not the inline-env block: $cmd: $(cat "$tmp/err")"
done
hcase "$ENT" "GH_HOST=github.com gh pr merge https://$ENT/acme/protected/pull/7"
[[ "$(PATH="$hb:$PATH" BASE_GITHUB=main BASE_ENTERPRISE=main cmdgate "GH_HOST=$ENT gh pr merge 3 -R acme/free")" -eq 0 ]] || fail "r3: an inline GH_HOST out of scope is allowed"
# the bare number on github.com is unchanged except that the lookup names the host
: >"$GH_STUB_LOG"
[[ "$(PATH="$hb:$PATH" BASE_GITHUB=main BASE_ENTERPRISE=epic/x cmdgate 'gh pr merge 7' "$repo")" -eq 2 ]] || fail "r3: the bare number in the protected checkout"
[[ "$(cat "$GH_STUB_LOG")" == "pr view 7 --repo github.com/acme/protected --json baseRefName,url" ]] || fail "r3: bare-number lookup args: $(cat "$GH_STUB_LOG")"

# 8. A repository can name the branch a person merges into (merge_into in the
#    .dodi-dev.json of its default branch): blocked like main/master. This stub
#    answers both calls: the PR's base from GH_STUB_BASE, the file from FILE_*.
nb="$tmp/namedbin"
mkdir -p "$nb"
cat >"$nb/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_STUB_LOG"
if [[ "$1" == api ]]; then
  [[ -z "$FILE_ERR" ]] || printf '%s\n' "$FILE_ERR" >&2
  printf '%s' "$FILE_OUT"
  exit "$FILE_RC"
fi
while [ $# -gt 0 ]; do
  case "$1" in --repo) repo="$2"; shift ;; esac
  shift
done
echo "{\"baseRefName\":\"$GH_STUB_BASE\",\"url\":\"https://$repo/pull/7\"}"
STUB
chmod +x "$nb/gh"
named() {  # <base> <file content> [gh exit] [gh stderr] [command] -> rc
  local cmd="${5:-gh pr merge 7 -R acme/protected}"
  : >"$GH_STUB_LOG"
  PATH="$nb:$PATH" GH_STUB_BASE="$1" FILE_OUT="$2" FILE_RC="${3:-0}" FILE_ERR="${4:-}" cmdgate "$cmd"
}
missing='gh: Not Found (HTTP 404)'
file='{"ci": "x", "merge_into": "integration", "full_run": "full"}'
nofile='{"message":"Not Found","status":"404"}'
unnamed='{"ci": "x"}'
[[ "$(named integration "$file")" -eq 2 ]] || fail "named: a merge into the merge_into branch blocks"
grep -q "this PR targets 'integration'.*merge_into" "$tmp/err" || fail "named: the block names the branch: $(cat "$tmp/err")"
grep -q -- "^api --hostname github.com .*repos/acme/protected/contents/.dodi-dev.json$" "$GH_STUB_LOG" || fail "named: the file is read from the target: $(cat "$GH_STUB_LOG")"
[[ "$(named trial "$file")" -eq 0 ]] || fail "named: another branch passes: $(cat "$tmp/err")"
[[ "$(named integration "$unnamed")" -eq 0 ]] || fail "named: a file without merge_into names no branch: $(cat "$tmp/err")"
[[ "$(named integration "$nofile" 1 "$missing")" -eq 0 ]] || fail "named: a repository without the file names no branch: $(cat "$tmp/err")"
# main and master stay blocked whatever the file says, and an epic branch never needs it
for base in main master; do
  [[ "$(named "$base" "$file")" -eq 2 ]] || fail "named: $base stays blocked"
done
[[ "$(named epic/dod-1 '' 1 'gh: Server Error (HTTP 500)')" -eq 0 ]] || fail "named: an epic branch passes: $(cat "$tmp/err")"
if grep -q '^api ' "$GH_STUB_LOG"; then fail "named: an epic branch needs no second call"; fi
# every other answer fails closed
unread() {  # <label> <file content> [gh exit] [gh stderr]
  [[ "$(named trial "$2" "${3:-0}" "${4:-}")" -eq 2 ]] || fail "named: $1 must block"
  grep -q "could not read merge_into" "$tmp/err" || fail "named: $1: not the fail-closed block: $(cat "$tmp/err")"
}
unread "a server error" '' 1 'gh: Server Error (HTTP 500)'
unread "a refused login" '' 1 'gh: Bad credentials (HTTP 401)'
unread "a failure that says nothing" '' 1
unread "a 404 for want of a scope" "$nofile" 1 "$missing"$'\ngh: This API operation needs the "repo" scope.'
unread "bad JSON" '{'
unread "an empty answer" ''
unread "a list" '["integration"]'
for value in 1 null true '["integration"]' '""' '" "'; do
  unread "merge_into $value" '{"merge_into": '"$value"'}'
done
# the lookup goes to the target's own host; an unprotected repository is never looked up
[[ "$(named integration "$file" 0 '' "gh pr merge https://$ENT/acme/protected/pull/7")" -eq 2 ]] || fail "named: another host's repository"
grep -q -- "^api --hostname $ENT " "$GH_STUB_LOG" || fail "named: the lookup names the target's host: $(cat "$GH_STUB_LOG")"
[[ "$(named integration "$file" 0 '' 'gh pr merge 7 -R acme/free')" -eq 0 ]] || fail "named: an unprotected repository is untouched"
[[ ! -s "$GH_STUB_LOG" ]] || fail "named: an unprotected repository is looked up: $(cat "$GH_STUB_LOG")"

echo "hook-gate2-guard tests ok"
