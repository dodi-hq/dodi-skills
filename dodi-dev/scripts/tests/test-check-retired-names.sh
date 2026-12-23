#!/usr/bin/env bash
# Unit test for scripts/check-retired-names.py (KPR-1078 spec section 3.10): a
# clean tree passes; a file naming the retired product fails with file and line,
# in any case, in a `services/<name>/` path or a `<NAME>_` variable; a path
# holding the name fails; the top-level `docs/` alone is exempt; the real tree
# passes. The name is assembled from fragments here, so this file never holds it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-retired-names.py"

n_lo='flo''rist'
n_up='FLO''RIST'
n_ti='Flo''rist'

tmp="$(mktemp -d)"
# A directory a case made unreadable is restored first, so the cleanup can remove it.
trap 'chmod -R u+rwx "$tmp" 2>/dev/null || true; rm -rf "$tmp"' EXIT
fail=0
rc=0; err=""
run() { # root
  rc=0
  err="$(python3 "$CHECK" "$1" 2>&1 >/dev/null)" || rc=$?
}
fresh() { # a clean tree under $tmp/t
  rm -rf "$tmp/t"
  mkdir -p "$tmp/t/dodi-dev/skills/x" "$tmp/t/docs/specs" "$tmp/t/scripts"
  printf 'nothing to see\nhere either\n' > "$tmp/t/dodi-dev/skills/x/SKILL.md"
  printf 'echo ok\n' > "$tmp/t/scripts/a.sh"
  printf 'history: the old product was here\n' > "$tmp/t/docs/specs/old.md"
}
expect_pass() { # label
  run "$tmp/t"
  if [[ "$rc" -ne 0 ]]; then echo "FAIL $1: expected pass, got rc=$rc: $err" >&2; fail=1; fi
}
expect_fail() { # label needle
  run "$tmp/t"
  if [[ "$rc" -ne 1 ]]; then echo "FAIL $1: expected exit 1, got rc=$rc: $err" >&2; fail=1
  elif [[ "$err" != *"$2"* ]]; then echo "FAIL $1: stderr lacks '$2': $err" >&2; fail=1; fi
}

fresh
expect_pass clean-tree

# The word in text, in each case, names the file and the line.
for w in "$n_lo" "$n_up" "$n_ti"; do
  fresh
  printf 'line one\nsee the %s notes\n' "$w" >> "$tmp/t/dodi-dev/skills/x/SKILL.md"
  expect_fail "text-$w" "dodi-dev/skills/x/SKILL.md:4: names it"
done
fresh
printf 'set %s_UNIT first\n' "$n_up" > "$tmp/t/scripts/a.sh"
expect_fail variable-name "scripts/a.sh:1: names it"
fresh
printf 'edit services/%s/CLAUDE.md\n' "$n_lo" > "$tmp/t/scripts/a.sh"
expect_fail path-in-text "scripts/a.sh:1: names it"
fresh
printf 'a\nb\nc\nd %s\n' "$n_lo" > "$tmp/t/scripts/a.sh"
expect_fail line-number "scripts/a.sh:4: names it"

# A path holding the word fails, a file name or a directory name alike.
fresh
printf 'clean text\n' > "$tmp/t/scripts/${n_lo}-mode.sh"
expect_fail file-name "scripts/${n_lo}-mode.sh: the path names it"
fresh
mkdir -p "$tmp/t/services/$n_lo"
printf 'clean text\n' > "$tmp/t/services/$n_lo/notes.md"
expect_fail directory-name "services/$n_lo/notes.md: the path names it"

# Only the top-level docs/ is exempt: a docs directory elsewhere is checked.
fresh
printf 'about %s\n' "$n_lo" > "$tmp/t/docs/specs/old.md"
mkdir -p "$tmp/t/docs/plans"
printf 'about %s\n' "$n_ti" > "$tmp/t/docs/plans/${n_lo}-plan.md"
expect_pass docs-exempt
fresh
mkdir -p "$tmp/t/dodi-dev/docs"
printf 'about %s\n' "$n_lo" > "$tmp/t/dodi-dev/docs/n.md"
expect_fail nested-docs-not-exempt "dodi-dev/docs/n.md:1: names it"

# A binary file is read too, and a file name is no exemption.
fresh
printf '\000\001 %s \377\n' "$n_lo" > "$tmp/t/scripts/blob.bin"
expect_fail binary-file "scripts/blob.bin:1: names it"

# Every hit is listed, not only the first.
fresh
printf '%s\n' "$n_lo" > "$tmp/t/scripts/a.sh"
printf '%s\n' "$n_up" > "$tmp/t/dodi-dev/skills/x/SKILL.md"
run "$tmp/t"
if [[ "$rc" -ne 1 || "$err" != *"scripts/a.sh:1"* || "$err" != *"dodi-dev/skills/x/SKILL.md:1"* ]]; then
  echo "FAIL lists-every-hit: rc=$rc: $err" >&2; fail=1
fi

# A usage error is exit 2, never a pass.
rc=0; python3 "$CHECK" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || { echo "FAIL usage-no-root: expected exit 2, got $rc" >&2; fail=1; }
rc=0; python3 "$CHECK" "$tmp/does-not-exist" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || { echo "FAIL usage-missing-root: expected exit 2, got $rc" >&2; fail=1; }

# Whatever the check cannot read or scan fails it, exit 3, never a pass. chmod is no
# barrier to root, so the unreadable-directory cases run only for a non-root user.
expect_unread() { # label needle
  run "$tmp/t"
  if [[ "$rc" -ne 3 ]]; then echo "FAIL $1: expected exit 3, got rc=$rc: $err" >&2; fail=1
  elif [[ "$err" != *"$2"* ]]; then echo "FAIL $1: stderr lacks '$2': $err" >&2; fail=1; fi
}
if [[ "$(id -u)" -ne 0 ]]; then
  fresh
  mkdir "$tmp/t/scripts/locked"; printf 'clean\n' > "$tmp/t/scripts/locked/b.sh"
  chmod 000 "$tmp/t/scripts/locked"
  expect_unread unreadable-subdirectory "scripts/locked: unreadable"
  chmod 755 "$tmp/t/scripts/locked"
  fresh
  mkdir "$tmp/t/scripts/noexec"; printf 'clean\n' > "$tmp/t/scripts/noexec/b.sh"
  chmod 444 "$tmp/t/scripts/noexec"
  expect_unread unsearchable-subdirectory "scripts/noexec/b.sh: unreadable"
  chmod 755 "$tmp/t/scripts/noexec"
  fresh
  chmod 000 "$tmp/t/scripts/a.sh"
  expect_unread unreadable-file "scripts/a.sh: unreadable"
  chmod 644 "$tmp/t/scripts/a.sh"
  fresh
  chmod 000 "$tmp/t"
  expect_unread unreadable-root ".: unreadable"
  chmod 755 "$tmp/t"
  # A hit and an unreadable path in one run: both listed, exit 3.
  fresh
  printf '%s\n' "$n_lo" > "$tmp/t/dodi-dev/skills/x/SKILL.md"
  chmod 000 "$tmp/t/scripts/a.sh"
  expect_unread hit-and-unreadable "dodi-dev/skills/x/SKILL.md:1: names it"
  chmod 644 "$tmp/t/scripts/a.sh"
else
  echo "note: running as root, chmod cannot make a path unreadable: the unreadable-path cases are skipped" >&2
fi
# A symlink, to a file or a directory, or a broken one, is never followed: it fails the check.
fresh
printf 'about %s\n' "$n_lo" > "$tmp/outside.txt"
ln -s "$tmp/outside.txt" "$tmp/t/scripts/link.txt"
expect_unread file-symlink "scripts/link.txt: unreadable"
fresh
mkdir "$tmp/outside-dir"; printf 'about %s\n' "$n_lo" > "$tmp/outside-dir/n.md"
ln -s "$tmp/outside-dir" "$tmp/t/scripts/linkdir"
expect_unread directory-symlink "scripts/linkdir: unreadable"
fresh
ln -s "$tmp/does-not-exist" "$tmp/t/scripts/broken"
expect_unread broken-symlink "scripts/broken: unreadable"
# A named pipe is not a regular file: reported, never opened (an open would hang).
fresh
mkfifo "$tmp/t/scripts/pipe"
expect_unread non-regular-file "scripts/pipe: unreadable"
# A UTF-16 file names it too: NUL bytes do not hide the word.
fresh
printf '%s\n' "$n_lo" | iconv -f UTF-8 -t UTF-16LE > "$tmp/t/scripts/wide.txt"
expect_fail utf16-file "scripts/wide.txt:1: names it"

# Diagnostics name the physical line, whatever the bytes. Only CR, LF and CRLF end a line.
exact() { # label expected-line (the whole hit list must equal it)
  run "$tmp/t"
  got="$(printf '%s\n' "$err" | grep -E '^scripts/' || true)"
  if [[ "$rc" -ne 1 || "$got" != "$2" ]]; then echo "FAIL $1: rc=$rc want '$2' got '$got'" >&2; fail=1; fi
}
fresh
printf '\303\205 %s\n' "$n_lo" > "$tmp/t/scripts/a.sh"
exact utf8-a-ring "scripts/a.sh:1: names it"
fresh
printf 'a\014b\nc\013d %s\ne\n' "$n_lo" > "$tmp/t/scripts/a.sh"
exact form-feed-vertical-tab "scripts/a.sh:2: names it"
fresh
printf 'a\035b\302\205c\342\200\250d\n%s\n' "$n_up" > "$tmp/t/scripts/a.sh"
exact other-separators "scripts/a.sh:2: names it"
fresh
printf 'one\r\ntwo\r\n%s\r\nfour\r\n' "$n_ti" > "$tmp/t/scripts/a.sh"
exact crlf-text "scripts/a.sh:3: names it"
fresh
printf 'one\rtwo\r%s\r' "$n_lo" > "$tmp/t/scripts/a.sh"
exact lone-cr "scripts/a.sh:3: names it"
fresh
printf 'one\r\ntwo\r\n%s\r\n' "$n_lo" | iconv -f UTF-8 -t UTF-16LE > "$tmp/t/scripts/a.sh"
exact utf16le-crlf "scripts/a.sh:3: names it"
fresh
printf 'one\r\ntwo\r\n%s\r\n' "$n_lo" | iconv -f UTF-8 -t UTF-16BE > "$tmp/t/scripts/a.sh"
exact utf16be-crlf "scripts/a.sh:3: names it"
fresh
printf 'one\ntwo\n%s' "$n_lo" > "$tmp/t/scripts/a.sh"
exact last-line-no-newline "scripts/a.sh:3: names it"
fresh
printf '%s\n\n%s\n' "$n_lo" "$n_up" > "$tmp/t/scripts/a.sh"
exact two-hits-two-lines "$(printf 'scripts/a.sh:1: names it\nscripts/a.sh:3: names it')"
fresh
printf 'clean\n' > "$tmp/t/scripts/$(printf 'a\nb')-${n_lo}.sh"
exact newline-in-path 'scripts/a\nb-'"$n_lo"'.sh: the path names it'

# The real tree passes, and the check and its test name no retired product.
run "$REPO_ROOT"
if [[ "$rc" -ne 0 ]]; then echo "FAIL real-tree: rc=$rc: $err" >&2; fail=1; fi
for f in "$CHECK" "$HERE/test-check-retired-names.sh"; do
  if grep -qi "$n_lo" "$f"; then echo "FAIL self-clean: $f names it" >&2; fail=1; fi
done

[[ "$fail" -eq 0 ]] || exit 1
echo "check-retired-names tests ok"
