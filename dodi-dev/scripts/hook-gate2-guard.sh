#!/usr/bin/env bash
# PreToolUse hook (matchers: Bash, and since KPR-796 Monitor, whose
# `command` payload is the same shape) — client-side Gate 2 guard.
#
# Scope: only Gate-2-protected repositories (where a merged epic PR
# auto-deploys to production). The protected set comes from KPR_GATE2_REPOS
# (comma- or space-separated; each entry is a repo `name` or `owner/name`);
# an unset or empty KPR_GATE2_REPOS falls back to the legacy DODI_GATE2_REPOS
# name, then to the default: dodi_v2. A `gh pr merge` in any other repository
# is out of scope and allowed — this guard must never block merges in
# unprotected repos.
#
# In scope, blocks any `gh pr merge` whose PR targets main/master, or the
# branch that `merge_into` names in the .dodi-dev.json of the repository's
# default branch: a person's merge there is the approval to ship. An epic/...
# base is allowed without reading that file; a repository without the file
# names no such branch, and any other failure to read it blocks. Fails
# CLOSED: the merge is blocked whenever the hook payload cannot be parsed for
# a merge-shaped command, the target repository cannot be determined, or the
# PR's base branch cannot be verified against the target repository. The base
# is resolved with an explicit `--repo HOST/OWNER/NAME` (never gh's own repo
# inference, never a bare OWNER/NAME that gh would resolve on its default
# host) and the answer is accepted only if the returned PR URL belongs to that
# repository on that host — a ref resolved against a different repo or host
# (seen under gh account/host ambiguity) is a wrong answer, not a pass. A
# target with no host (a bare `-R OWNER/NAME`, a bare GH_REPO) is checked on
# github.com and, when GH_HOST names another host, there too; a command that
# sets GH_HOST or GH_REPO itself fails closed unless its PR is a URL. Hosts
# are read as gh reads them (an SSH alias resolved, *.github.com is
# github.com). Scope never depends on the host: a KPR_GATE2_REPOS entry,
# `host/owner/name` included, matches its repository on every host.
# Server-side branch protection remains the authoritative enforcement.
#
# One command reader (KPR-796 § 2) serves the hook and both modes below. It
# recognises every `gh pr merge` in the command text — a flag at any level gh
# routes through included (`gh -R <repo> pr merge …`, `gh pr -R <repo> merge
# …`), read as gh's own command routing reads it — and reads each invocation's
# PR reference and repository flag in every spelling gh accepts (`--repo X`,
# `--repo=X`, `-R X`, `-RX`, `-R=X`), before `pr`, on `pr` or on `merge`.
# The structural rule (pre-PR r7, spec § 2's "a variable or a substitution"):
# a merge invocation is READ only when every word from the `gh` command word
# to the invocation's end — each flag value, at the root, on `pr` and on
# `merge`, and each redirection target included — is a static literal after
# quote removal: no parameter, command, arithmetic or process substitution,
# backquote, unquoted glob, brace or tilde, no `$'…'`/`$"…"`; nothing before
# gh may extend or rewrite those words (an expanding command word, xargs or
# parallel), and under `eval` (the one second parse modelled, since pre-PR r9)
# each must read as the same one word a second time. Words end where
# bash's do (a space, a tab, a newline, an operator; never a CR, a form feed, a
# vertical tab or a Unicode blank), and a control or non-ASCII byte anywhere in
# the invocation's simple command outside a single-quoted literal makes it
# unreadable (pre-PR r8; tests/test-hook-gate2-oracle.sh holds the words to
# bash's own argv). Pre-PR r9: a heredoc's body is data, never the outer
# shell's commands; the words before gh are assignments, the direct runners
# (command, exec, env, time, nice, nohup, sudo — not `sudo -s`/`-i`, `env -S`)
# and bash's own `eval` of words that re-read identically, nothing else (ssh,
# su, watch, xargs, an unknown command may parse or extend gh's words). Any
# other merge invocation is unreadable: --merge-target refuses it, and the hook
# blocks it in every session, with no reasoning about which repository it
# might reach. An adversarial matrix (tests/test-hook-gate2-matrix.sh) holds the
# reader to every spelling, position, prefix, wrapper, invocation count and
# flag value form. Line continuations are joined and redirections skipped as
# bash does; a shorthand cluster carrying a value letter after a boolean one is
# never read as a literal target. The hook checks EVERY invocation, its
# repository taken in spec § 2's precedence: the PR URL's; else its repository
# flag's; else the unchanged bare fallback's (the payload cwd's `origin`, then
# GH_REPO), used only when neither a URL nor a flag names the target (a flag
# beside an empty or blank PR reference is checked together with the fallback,
# never in place of it); an unreadable flag, or a PR named by an unreadable
# URL, fails closed. A repository flag naming a protected repository, or a
# protected target in a second merge, is therefore checked rather than missed
# (a fail-closed tightening; server-side protection stays authoritative behind
# the bare fallback).
#
# Mentions. Recognition stays textual (KPR-791): `gh … pr … merge` that the
# words do not read as an invocation — in a quoted string, a heredoc body, a
# here-string, a comment, a commit message or PR body, a grep pattern, text
# bash -c or eval runs — is a MENTION. --is-merge recognises it and
# --merge-target never resolves it, so in a driver session (the adapter's fence)
# it is denied as unresolvable: spec § 2's sanctioned false positive. In every
# other session the hook applies the pre-KPR-796 fallback to it: blocked when
# the command, its quotes and backslashes removed, names a protected repository,
# or when the bare fallback (cwd `origin`, then GH_REPO) is protected or
# unknown; otherwise allowed.
#
# Threat model (driver ruling 2026-10-16, KPR-796 pre-PR r10). This gate and the
# driver fence guard against ACCIDENTAL and agent-mistake merges — a readable
# merge command aimed at the wrong base — not against adversarial obfuscation.
# OUTSIDE THE TEXTUAL GATE, as spec § 2 already places a merge gh performs
# through an alias or a raw API call, is a merge a second interpreter executes
# from obfuscated or expanded text: commands git or gh run from configuration
# (`git -c core.sshCommand=…`, `-c alias.x='!…'`, pagers, credential helpers,
# `gh alias set`), commands other tools run from their options (grep --filter,
# rg --pre, sort --compress-program, find -exec, less `+!`), env-var-configured
# commands (GIT_SSH_COMMAND, PAGER, EDITOR, BASH_ENV, …), splices that spell gh,
# `pr` or `merge` through an expansion or escapes (`p$()r`, `$G pr merge`,
# `$'\x67h'`, `gh p"r" m"erge"`, `bash -c gh\ pr\ merge…`), arithmetic
# subscripts (`a[$(…)]` under `$((…))`, `${y[x]}`, printf -v, [[ -eq), shell
# aliases and functions, raw `gh api` merges, and a mention's run-time
# arguments (`bash -c 'gh pr merge "$1"' _ "$PR"`). Such text is a mention or
# no merge at all to this hook; server-side branch protection is the backstop.
#
# Mode `--is-merge` (KPR-791, the Claude Code adapter's driver fence): reads
# the same payload and answers only whether this guard recognises a merge
# command in it — the identical predicate, including the unparseable-payload
# case — with no scope or base-branch check: exit 0 merge-shaped, 3 not.
# "Not a merge" is a distinct code (3), never 1: 1 is bash's generic error
# and the status a signal-killed child reads as, so the adapter treats every
# code but 0 and 3 as an error and denies (fail closed).
#
# Mode `--merge-target` (KPR-796 § 2, the adapter's coherence link): read-only,
# it resolves the merge's target from the command text alone, and answers
# only for a self-contained target: exactly one merge invocation whose PR is a
# literal pull-request URL (https://<host>/<owner>/<name>/pull/<n>), with no
# repository flag naming another repository. It prints host=,
# repository=<owner/name>, number= and url= (exit 0). Anything else is
# unresolvable (exit 4, one unresolvable=<reason> line): no merge invocation
# it can read, or two or more; a PR given as a number, a branch, a variable
# or a substitution; any word of the merge that is no static literal (the
# rule above); a flag that disagrees with the URL. gh resolves a PR URL
# ahead of every repository override (a flag, GH_REPO, a directory change,
# the checkout's remotes and default repository), so the URL alone binds the
# target; a number's repository depends on state no hook can see.
#
# Mode `--merge-argv` (pre-PR r8, test-facing, read-only): prints the
# reader's own lines — `argv=<json>` per merge invocation (the words gh would
# receive; `argv=!` when unreadable), `wrapped=yes|no` (a command word runs
# gh), `inv=` and `merge=` — and exits 0; the differential oracle compares
# them with what bash passes a stub gh.
#
# Without one of those exact first arguments the script is the PreToolUse
# hook (any other argument is ignored, as before).
set -uo pipefail

mode=""
case "${1:-}" in --is-merge|--merge-target|--merge-argv) mode="$1" ;; esac

block() {
  echo "BLOCKED by dodi-dev Gate 2 guard: $1" >&2
  exit 2
}

lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# The fallback recognition when the payload is not JSON or the reader cannot
# run: `gh`, `pr` and `merge` as words in that order on one line (the input's
# newlines joined first), any words between them — a superset of the reader's
# MERGE pattern below, so a flag value the shell quotes or substitutes never
# hides a merge from it.
merge_re='(^|[^[:alnum:]_.-])gh[[:space:]](.*[[:space:]])?pr[[:space:]](.*[[:space:]])?merge'

input="$(cat)"

# read_command: the one command reader, over the payload in HOOK_IN. Prints
#   parse=ok|fail          fail: the payload is not JSON
#   merge=yes|no           the textual recognition over the command
#   inv=<ref>TAB<repo>TAB<url repo>
#                          one per invocation: ref `-` when none is given, `?`
#                          when empty or blank, `!` when the invocation is
#                          unreadable (a word that is no static literal, words
#                          fed or rewritten before gh), names a URL no hook can
#                          read or more than one PR; repo the last repository flag's
#                          [host/]owner/name (host only when the flag names
#                          one), `?` when any flag is unreadable, `-` when
#                          none, `~` for a mention (a merge recognised in the
#                          text that the words do not read; its ref is `?`);
#                          url repo the host/owner/name
#                          a URL ref names
#   target=<host> <owner/name> <number> <url>, or unresolvable=<reason>
read_command() {
  HOOK_IN="$input" python3 - <<'PY'
import json, os, re

raw = os.environ["HOOK_IN"]
SP = r"[ \t\n\r\f\v]"
# The textual recognition: `gh`, flag words (each with an optional value word),
# `pr`, flag words, `merge` — a flag at any level gh routes through (`gh -R X pr
# merge`, `gh pr -R X merge`, `gh --admin=true pr merge`). A word never spans a
# command separator; a value never starts with `-`, so the match stays linear.
_CH = r"""(?:"[^"]*"|'[^']*'|[^ \t\n\r\f\v"';&|()`<>])"""
_OPT = r"(?:" + SP + r"+-" + _CH + r"*(?:" + SP + r"+(?!-)" + _CH + r"+)?)*"
MERGE = re.compile(r"gh" + _OPT + SP + r"+pr" + _OPT + SP + r"+merge")
PR_URL = re.compile(r"https://([A-Za-z0-9.-]+)/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/([0-9]+)/?")
# Gate 2's reading of a URL-shaped PR reference (any scheme case, a trailing path)
# (literal owner/name characters only: a `%` escape or userinfo is unreadable)
SCOPE_URL = re.compile(r"(?i:https?)://([A-Za-z0-9.-]+)(?::[0-9]+)?/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/[0-9]+(?:[/?#].*)?")
# the merge subcommand's flags that take a value (every other flag is boolean)
VALUE = {"-b", "--body", "-F", "--body-file", "-t", "--subject", "--match-head-commit", "-A", "--author-email"}
# a value shorthand with its value joined (`-tX`, `-t=X`): one word, as pflag reads it
JOINED = re.compile(r"-[bFtA].+")
PART = re.compile(r"[A-Za-z0-9_.-]+")
# a byte bash may read otherwise than the reader (a control byte, any non-ASCII
# byte): outside a single-quoted literal it makes a merge unreadable (pre-PR r8)
RAW = re.compile(r"[^\x20-\x7e\t\n]")
try:
    d = json.loads(raw)
    ti = (d.get("tool_input") or d.get("toolInput") or {}) if isinstance(d, dict) else {}
    command = ti.get("command", "") if isinstance(ti, dict) else ""
    command = command if isinstance(command, str) else ""
    parsed = True
except Exception:
    command, parsed = raw, False
print("parse=" + ("ok" if parsed else "fail"))
flat = command.replace("\\\n", "")
# every `gh` is tried, overlapping: a merge nested in another's flag value
# (`gh -t "$(gh pr merge …)" pr merge …`) is a merge of its own
_found = [mt for mt in (MERGE.match(flat, at.start()) for at in re.finditer("gh", flat)) if mt]
textual = len(_found)

class Unreadable(Exception):
    pass


def lex(s):
    """bash's words, as far as a merge invocation needs them: a list of
    ("w", text, expands, plain, splits, start, end) words (start and end the
    word's offsets in s), ("sep",) for a command separator (; & && | ||
    |& ( ) newline), ("open",) and ("close",) around the command of an
    unquoted substitution (`$(…)`, a backquoted command, `<(…)`, `>(…)`: its
    own command, inside the outer command, whose words resume after it) and
    ("redir",) for a redirection operator, whose target is the next word (an
    fd number glued before it is part of the operator). A line continuation
    joins its lines; a `#` at a word's start comments to the line's end;
    quotes are removed. `expands`: the word carries a parameter, a command or
    process substitution, a glob, a brace or a tilde bash would still expand
    (or a `$'…'`/`$"…"` quote), so it is not a static literal; `plain`: no
    quote or escape in it (the text recognition reads it as written);
    `splits`: an expansion outside double quotes, which bash may split into
    more words. A word's 8th field, `raw`: it carries, outside a single-quoted
    literal, a byte that is neither printable ASCII, a space, a tab nor a
    newline (pre-PR r8): such a merge is unreadable. Words end where bash's
    do: at a space, a tab, a newline or an operator, never at a CR, a form
    feed, a vertical tab or a Unicode blank, which bash keeps inside the word
    (test-hook-gate2-oracle.sh holds the words to bash's own). Unbalanced
    quotes raise Unreadable. A separator token carries its operator (`|`,
    `||`, `|&`, `&`, `&&`, `;`, newline, `(`, `)`).

    Heredocs (pre-PR r9): a heredoc's body is data, never the outer shell's
    commands — its lines are skipped, from the newline that ends the
    operator's line to its delimiter line (`<<-` strips leading tabs; an
    unquoted delimiter's body joins a backslash-newline first, as bash
    does; several heredocs on one line are read in order). A delimiter
    the shell would expand, or an operator with no delimiter word, makes
    the rest of the command data. A merge written in a body is a merge
    the words do not read."""
    out, i, n = [], 0, len(s)
    cur, exp, plain, split, start, bt = None, False, True, False, 0, False
    stack, subopen = [], False  # open `(`s (a substitution's or a subshell's)
    sq = []  # the current word's single-quoted spans (start, end offsets in s)
    hd_wait, hd_pending = None, []  # a heredoc operator awaiting its delimiter; the bodies due

    def end():
        nonlocal cur, exp, plain, split, sq, hd_wait
        if cur is not None:
            raw, at = [], start
            for a, b in sq:
                raw.append(s[at:a])
                at = b
            raw.append(s[at:i])
            text = "".join(cur)
            out.append(("w", text, exp, plain, split, start, i,
                        RAW.search("".join(raw)) is not None))
            if hd_wait is not None:
                # the delimiter: quoted when any quote or escape is in it; one
                # the shell would expand is never guessed (the rest is data)
                hd_pending.append((None if exp or not text else text, not plain, hd_wait == "<<-"))
                hd_wait = None
        cur, exp, plain, split, sq = None, False, True, False, []

    def bodies(j):
        """Skip the due heredoc bodies from offset j (a line's start): the
        offset after the last one's delimiter line."""
        for delim, quoted, strip in hd_pending:
            while True:
                if delim is None or j >= n:
                    j = n
                    break
                k = s.find("\n", j)
                k = n if k < 0 else k
                line = s[j:k]
                while not quoted and k < n and (len(line) - len(line.rstrip("\\"))) % 2:
                    k2 = s.find("\n", k + 1)
                    k2 = n if k2 < 0 else k2
                    line, k = line[:-1] + s[k + 1:k2], k2
                if (line.lstrip("\t") if strip else line) == delim:
                    j = min(k + 1, n)
                    break
                j = k + 1
        hd_pending.clear()
        return j

    def skip_sub(j):
        """The offset just past the `)` closing the `$(` whose `(` is at j,
        quotes inside it honoured (inside double quotes the substitution is
        part of the word, never read as a command)."""
        depth = 0
        while j < n:
            ch = s[j]
            if ch == "\\":
                j += 2
                continue
            if ch == "'":
                k = s.find("'", j + 1)
                if k < 0:
                    raise Unreadable()
                j = k + 1
                continue
            if ch == '"':
                j = skip_dq(j + 1)
                continue
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    return j + 1
            j += 1
        raise Unreadable()

    def skip_dq(j):
        """The offset just past the `"` closing a double-quoted string that
        opens before j (no text kept: a caller inside a substitution)."""
        while j < n:
            if s[j] == "\\":
                j += 2
                continue
            if s[j] == '"':
                return j + 1
            if s[j] == "$" and s[j + 1:j + 2] == "(":
                j = skip_sub(j + 1)
                continue
            j += 1
        raise Unreadable()

    while i < n:
        c = s[i]
        was_sub, subopen = subopen, False
        if c == "\\" and s[i + 1:i + 2] == "\n":
            i += 2
            continue
        if c in " \t":
            end()
            i += 1
            continue
        if c == "#" and cur is None:
            while i < n and s[i] != "\n":
                i += 1
            continue
        if c == "`":
            # a backquoted command is its own command inside the outer one, as
            # `$(` is: the opening quote stands in the outer word as a substitution
            if not bt:
                if cur is None:
                    cur, start = [], i
                cur.append(c)
                exp = split = True
            end()
            out.append(("close",) if bt else ("open",))
            bt, i = not bt, i + 1
            continue
        if c == "(":
            end()
            stack.append(was_sub)
            out.append(("open",) if was_sub else ("sep", "("))
            i += 1
            continue
        if c == ")":
            end()
            out.append(("close",) if stack and stack.pop() else ("sep", ")"))
            i += 1
            continue
        if c in "\n;|" or (c == "&" and s[i + 1:i + 2] != ">"):
            end()
            op = s[i:i + 2] if s[i:i + 2] in ("||", "|&", "&&", ";;") else c
            out.append(("sep", op))
            i += len(op)
            if hd_wait is not None:  # a heredoc operator with no delimiter word: the rest is data
                hd_wait, i = None, n
            elif c == "\n" and hd_pending:
                i = bodies(i)
            continue
        if c in "<>" and s[i + 1:i + 2] == "(":
            # a process substitution: a word bash expands, its command read as
            # its own command, as `$(` is
            if cur is None:
                cur, start = [], i
            cur.append(c)
            exp = split = subopen = True
            i += 1
            continue
        if c in "<>&":
            if cur is not None and plain and "".join(cur).isdigit():
                cur, exp, plain, split = None, False, True, False  # `2>`: the fd is the operator's
            else:
                end()
            if hd_wait is not None:  # a heredoc operator with no delimiter word: the rest is data
                hd_wait, i = None, n
                continue
            if s.startswith("<<<", i):
                i += 3  # a here-string: its word is the redirection's target (data)
            elif s.startswith("<<", i):
                hd_wait = "<<-" if s.startswith("<<-", i) else "<<"
                i += len(hd_wait)
            else:
                while i < n and s[i] in "<>&|-":
                    i += 1
            out.append(("redir",))
            continue
        if cur is None:
            cur, start = [], i
        if c == "'":
            j = s.find("'", i + 1)
            if j < 0:
                raise Unreadable()
            cur.extend(s[i + 1:j])
            sq.append((i + 1, j))
            plain, i = False, j + 1
            continue
        if c == '"':
            j, plain = i + 1, False
            while True:
                if j >= n:
                    raise Unreadable()
                if s[j] == "\\" and j + 1 < n:
                    # inside double quotes a backslash escapes only $ ` " \ and a newline
                    if s[j + 1] in '$`"\\':
                        cur.append(s[j + 1])
                    elif s[j + 1] != "\n":
                        cur.append(s[j:j + 2])
                    j += 2
                    continue
                if s[j] == '"':
                    break
                if s[j] in "$`":
                    exp = True
                    if s[j:j + 2] == "$(":
                        k = skip_sub(j + 1)
                        cur.extend(s[j:k])
                        j = k
                        continue
                cur.append(s[j])
                j += 1
            i = j + 1
            continue
        if c == "\\":
            cur.append(s[i + 1:i + 2])
            plain, i = False, i + 2
            continue
        if c in "$`*?[]{}~":
            exp = split = True
            subopen = c == "$"
        cur.append(c)
        i += 1
    end()
    return out


def repo_flag(t, nxt):
    """(value, words consumed) for a repository flag word, else (False, 0); a
    value is None when it cannot be read. Only a static invocation is read,
    so every word here is a literal. A shorthand cluster carrying a value
    letter after a boolean one (`-dR x`, `-sbx`) reads as an unreadable flag:
    pflag's split is never guessed. A value shorthand with its value joined
    (`-tX`, `-t=X`) is no repository flag."""
    w = t[1]
    if w in ("-R", "--repo"):
        return (nxt[1] if nxt else None), (2 if nxt else 1)
    if w.startswith("--repo="):
        return w[len("--repo="):], 1
    if w.startswith("-R") and len(w) > 2:
        return (w[3:] if w[2] == "=" else w[2:]), 1
    if JOINED.fullmatch(w):
        return False, 0
    if re.fullmatch(r"-[^-].+", w) and set(w[1:]) & set("bFtAR"):
        return None, 1
    return False, 0


def hostn(h):
    """A host as gh names it: lowercased, no trailing dot, any *.github.com
    (www., ssh., api.) is github.com."""
    h = h.lower().rstrip(".")
    return "github.com" if h.endswith(".github.com") else h


def norm(v):
    """(host or None, owner/name lowercased) of a -R value ([HOST/]OWNER/NAME
    or a URL), or (None, None) when it names no repository the reader can read."""
    if v is None:
        return None, None
    v = re.sub(r"^[A-Za-z]+://", "", v).rstrip("/")
    v = v[:-4] if v.endswith(".git") else v
    parts = v.split("/")
    if not all(PART.fullmatch(x) for x in parts):
        return None, None
    if len(parts) == 2:
        return None, v.lower()
    if len(parts) == 3:
        return parts[0].lower(), "/".join(parts[1:]).lower()
    return None, None


try:
    toks = lex(command)
    lexed = True
except Unreadable:  # unbalanced quotes: nothing is readable
    toks, lexed = [], False


def word(k):
    return toks[k] if 0 <= k < len(toks) and toks[k][0] == "w" else None


class Uncertain(Exception):
    pass


# gh's routing (cobra's Command.Find) from `gh` to `merge`. At each level a
# flag word with no `=` that the level does not know as a boolean takes the
# next word as its value, whatever it is (`gh -t pr pr merge` merges); any
# other flag word is skipped; `--` ends the routing; the first other word is
# the subcommand. The root knows --help and --version as booleans, `pr` knows
# --help (its -R/--repo takes a value); neither has a boolean shorthand. Every
# flag word stays in the merge's own arguments, where gh parses it (a
# repository flag before `pr` included). A word the shell would still expand
# at a routing position is Uncertain.
ROOT_BOOLS, PR_BOOLS = {"help", "version"}, {"help"}


def route(ws, bools):
    k = 0
    while k < len(ws):
        t = ws[k]
        if t[2]:
            raise Uncertain()
        w = t[1]
        if w == "--":
            return None
        if w.startswith("-") and "=" not in w and (
                (w.startswith("--") and w[2:] not in bools) or len(w) == 2):
            if k + 1 < len(ws) and ws[k + 1][4]:
                raise Uncertain()  # a value that may split moves every later word
            k += 2
            continue
        if w and not w.startswith("-"):
            return k
        k += 1
    return None


def merge_args(ws):
    """gh's arguments to `merge` (every word but the routing's `pr` and
    `merge`), or None when gh would not route these words to `gh pr merge`."""
    k = route(ws, ROOT_BOOLS)
    if k is None or ws[k][1] != "pr":
        return None
    rest = ws[:k] + ws[k + 1:]
    k = route(rest, PR_BOOLS)
    if k is None or rest[k][1] != "merge":
        return None
    return rest[:k] + rest[k + 1:], rest[k]


ASSIGN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
# command words before gh that run it as given, never parsing its words again
DIRECT = {"command", "exec", "env", "time", "nice", "nohup", "sudo", "!", "{",
          "if", "then", "else", "elif", "do", "while", "until"}
# a character a second shell parse (eval) would read differently
RESHELL = re.compile(r"""[\s'"\\$`;&|()<>*?\[\]{}~#!]""")
# a DIRECT word's flag that makes it parse its words again: `sudo -s`/`-i`
# (a shell's -c), `env -S` (its own splitting)
REPARSE_FLAG = {"sudo": re.compile(r"-[A-Za-z]*[si][A-Za-z]*|--shell|--login"),
                "env": re.compile(r"-[A-Za-z]*S.*|--split-string(=.*)?")}


def static_reason(g, ws, redirs, prefix):
    """None when the merge invocation is readable: every word from gh to its
    end (a redirection's target included) is a static literal after quote
    removal, and nothing before gh rewrites or extends those words. Else why
    not: the invocation is unreadable, whatever it names."""
    words = [g] + ws + redirs
    if indirect:
        return indirect
    if any(t[7] for t in prefix + words):
        return "the merge carries a control or non-ASCII byte outside a single-quoted literal"
    if any(t[2] for t in words):
        return "a word of the merge is no static literal (a parameter, a substitution, a glob, a brace or a tilde the shell expands)"
    for t in prefix:
        if t[2] and t[1] != "{" and not ASSIGN.match(t[1]):
            return "the command word before gh is one the shell expands"
        if os.path.basename(t[1]) in ("xargs", "parallel"):
            return "gh is run by %s, which appends words the hook cannot see" % os.path.basename(t[1])
    # pre-PR r9: the words before gh are assignments, the DIRECT words (with
    # their flags and numeric values) and `eval`, nothing else. Any other
    # command word (ssh, su, watch, bash, script, an unknown one) may parse
    # gh's words a second time, by a grammar the hook never guesses: refused.
    # The one modelled second parse is bash's own `eval`, and only when every
    # word reads as the same one word again (test-hook-gate2-oracle.sh holds
    # it to bash's argv).
    runner = None
    for t in prefix:
        w, b = t[1], os.path.basename(t[1])
        if ASSIGN.match(w) or w.isdigit():
            continue
        if w.startswith("-"):
            if runner in REPARSE_FLAG and REPARSE_FLAG[runner].fullmatch(w):
                return "gh is run by %s %s, which parses its words again" % (runner, w)
            continue
        if b == "eval":
            if any(not x[1] or RESHELL.search(x[1]) for x in words):
                return "gh is run by eval, and a word would not read the same a second time"
            runner = b
            continue
        if b not in DIRECT:
            return "gh is run by %r, a command the hook does not model (it may parse gh's words again)" % w
        runner = b
    return None


# an alias or a function defined in a command that names `pr` and `merge` can
# route any word to gh (`f(){ gh "$@"; }; f pr merge …`, `gh(){ …; }`): every
# merge invocation in it is unreadable. (A merge spelled only through the alias
# or function is outside the textual gate: see the header.)
DEFINES = re.compile(r"(?:^|[\s;&|(){}])(?:alias|function)\s|[^\s;&|()<>]\s*\(\s*\)")
WORD_PR = re.compile(r"(?<![A-Za-z0-9_.-])pr(?![A-Za-z0-9_.-])")
WORD_MERGE = re.compile(r"(?<![A-Za-z0-9_.-])merge(?![A-Za-z0-9_.-])")
norm_all = re.sub(r"""['"\\]""", "", command.replace("\\\n", ""))  # quotes, escapes, continuations removed
indirect = ("the command defines an alias or a function beside a merge's words, so which words reach gh is never read"
            if DEFINES.search(norm_all) and WORD_PR.search(norm_all) and WORD_MERGE.search(norm_all) else None)


invs, seg, segs, consumed = [], 0, [], set()
for i, tok in enumerate(toks):
    if tok[0] == "sep":
        seg = i + 1
        continue
    if tok[0] == "open":  # a substitution's command: the outer command resumes at its close
        segs.append(seg)
        seg = i + 1
        continue
    if tok[0] == "close":
        seg = segs.pop() if segs else i + 1
        continue
    g = word(i)
    if not g or i in consumed or os.path.basename(g[1]) != "gh":
        continue
    if i and toks[i - 1][0] == "redir":  # a redirection's target (`> gh`, `<<< gh`), never a command word
        continue
    # the simple command's words after gh: a substitution's own command is
    # skipped (its words are the shell's, read on their own), a redirection's
    # target is bash's, kept for the static check
    ws, redirs, j, depth, used = [], [], i + 1, 0, []
    while j < len(toks):
        kind = toks[j][0]
        if kind == "open":
            depth += 1
        elif kind == "close":
            if not depth:
                break
            depth -= 1
        elif depth:
            pass
        elif kind == "sep":
            break
        elif kind == "redir":
            if word(j + 1):
                redirs.append(toks[j + 1])
                used.append(j + 1)
                j += 1
        else:
            ws.append(toks[j])
            used.append(j)
        j += 1
    try:
        r = merge_args(ws)
    except Uncertain:
        # gh's routing passes through a word the shell still expands: a merge
        # when `pr` and then `merge` follow (and unreadable, below)
        texts = [t[1] for t in ws]
        p_at = texts.index("pr") if "pr" in texts else len(texts)
        m_at = texts.index("merge", p_at) if "merge" in texts[p_at:] else None
        r = ([t for x, t in enumerate(ws) if x not in (p_at, m_at)], ws[m_at]) if m_at is not None else None
    if r is None:
        continue
    consumed.update(used)
    args, m = r
    # plain: the text recognition reads exactly this invocation's span
    plain = g[3] and MERGE.fullmatch(command[g[6] - 2:m[6]].replace("\\\n", "")) is not None
    prefix, d = [], 0
    for x in range(seg, i):
        kind = toks[x][0]
        d += kind == "open"
        d -= kind == "close"
        if kind == "w" and not d and not (x and toks[x - 1][0] == "redir"):
            prefix.append(toks[x])
    why = static_reason(g, ws, redirs, prefix)
    # the words gh receives (its argv after the command word), for --merge-argv
    # and whether a command word runs it (`env`, `time`, an unknown one: gh runs only if it does)
    print("argv=" + ("!" if why else json.dumps([t[1] for t in ws])))
    print("wrapped=" + ("yes" if any(not ASSIGN.match(t[1]) for t in prefix) else "no"))
    if why:
        invs.append(([], [], plain, why))
        continue
    # a static invocation, read as gh reads it
    flags, pos, ended = [], [], False
    k = 0
    while k < len(args):
        t = args[k]
        nxt = args[k + 1] if k + 1 < len(args) else None
        if ended:
            pos.append(t)
            k += 1
            continue
        if t[1] == "--":  # after `--` every word is positional
            ended, k = True, k + 1
            continue
        v, n_ = repo_flag(t, nxt)
        if n_:
            flags.append(v)
            k += n_
            continue
        if t[1] in VALUE:
            k += 2 if nxt else 1  # pflag takes the next word, whatever it is
            continue
        if not t[1].startswith("-") or t[1] == "-":
            pos.append(t)
        k += 1
    invs.append((pos, flags, plain, None))
for pos, flags, plain, why in invs:
    # ref: `-` none; `?` unreadable (scoped by the flag and the bare fallback,
    # blocked in scope); `!` an unreadable invocation, a URL-shaped path no
    # hook can read, or more than one PR (blocked in every session). url: the
    # repository a URL-shaped ref names, or `-`.
    ref, url = (pos[0][1] if pos else "-"), "-"
    if why or len(pos) > 1:  # gh takes one PR; which word it took is never guessed
        ref = "!"
    elif not ref or re.search(r"\s", ref):
        ref = "?"
    elif "://" in ref:
        u = SCOPE_URL.fullmatch(ref)
        ref, url = (ref, "%s/%s/%s" % (hostn(u.group(1)), u.group(2), u.group(3))) if u else ("!", "-")
    # gh takes the last repository flag; any flag the reader cannot read makes the reading `?`.
    # The host is kept ([HOST/]OWNER/NAME): a merge on another host is another repository.
    if not flags:
        repo = "-"
    elif any(norm(f)[1] is None for f in flags):
        repo = "?"
    else:
        fh, fn = norm(flags[-1])
        repo = "%s/%s" % (hostn(fh), fn) if fh else fn
    print("inv=%s\t%s\t%s" % (ref, repo, url))
# a merge the text recognises that no plainly written invocation accounts for
# (quoted, eval'd, commented, in a heredoc body, a commit message, a grep): a
# MENTION, unread by the words. It keeps the bare fallback (`~`): the hook
# blocks it only in a protected checkout or when the command names a protected
# repository; --merge-target never resolves it, so a driver session denies it.
unread = max(0, textual - sum(1 for inv in invs if inv[2]))
for _ in range(unread):
    print("inv=?\t~\t-")
# a merge: recognised in the text, or read as an invocation by the words
print("merge=" + ("yes" if textual or invs else "no"))


def target():
    if not parsed:
        return "the hook payload is not JSON"
    if not textual and not invs:
        return "no merge invocation"
    if textual != 1 or len(invs) != 1 or not invs[0][2]:
        return "%d merge invocations in the text, %d read: exactly one, written plainly and named by URL, resolves" % (textual, len(invs))
    pos, flags, _, why = invs[0]
    if why:
        return why
    if len(pos) != 1:
        return "the merge names %s PR reference" % ("no" if not pos else "more than one")
    m = PR_URL.fullmatch(pos[0][1])
    if not m:
        return "the PR %r is not a literal pull-request URL (a number, a branch, a variable or a substitution)" % pos[0][1]
    host, name = m.group(1).lower(), ("%s/%s" % (m.group(2), m.group(3))).lower()
    for f in flags:
        fh, fn = norm(f)
        if fn != name or (fh is not None and fh != host):
            return "the repository flag %r disagrees with the URL" % f
    print("target=%s %s/%s %s %s" % (host, m.group(2), m.group(3), m.group(4), pos[0][1]))
    return None


why = target()
if why:
    print("unresolvable=" + why)
PY
}

parse_ok=1
reader="$(read_command 2>/dev/null)" || parse_ok=0
[[ "$parse_ok" -eq 1 && "$(sed -n 's/^parse=//p' <<<"$reader")" == ok ]] || parse_ok=0

if [[ "$mode" == "--merge-argv" ]]; then
  # test-facing: the reader's own lines (argv= per merge invocation, `!` when
  # unreadable; inv=; merge=), so a test can hold its words to bash's
  [[ "$parse_ok" -eq 1 ]] && printf '%s\n' "$reader" || echo "parse=fail"
  exit 0
fi

if [[ "$parse_ok" -ne 1 ]]; then
  # Could not parse the payload (or the reader could not run). If it plausibly
  # carries a merge, fail closed; a broken parser must never wave a merge through.
  if grep -qE "$merge_re" <<<"${input//$'\n'/ }"; then
    [[ "$mode" == "--is-merge" ]] && exit 0
    [[ "$mode" == "--merge-target" ]] && { echo "unresolvable=the hook payload could not be parsed"; exit 4; }
    block "hook payload could not be parsed, and it appears to carry a 'gh pr merge'. Merges fail closed — retry, or merge only after a human verifies the PR's base branch."
  fi
  [[ "$mode" == "--is-merge" ]] && exit 3
  [[ "$mode" == "--merge-target" ]] && { echo "unresolvable=no merge invocation"; exit 4; }
  exit 0
fi

if [[ "$mode" == "--merge-target" ]]; then
  t="$(sed -n 's/^target=//p' <<<"$reader")"
  if [[ -z "$t" ]]; then
    grep '^unresolvable=' <<<"$reader"
    exit 4
  fi
  read -r t_host t_repo t_num t_url <<<"$t"
  printf 'host=%s\nrepository=%s\nnumber=%s\nurl=%s\n' "$t_host" "$t_repo" "$t_num" "$t_url"
  exit 0
fi

# Not a PR merge → allow.
if [[ "$(sed -n 's/^merge=//p' <<<"$reader")" != yes ]]; then
  [[ "$mode" == "--is-merge" ]] && exit 3
  exit 0
fi

# A merge command: that is the whole answer in --is-merge mode.
[[ "$mode" == "--is-merge" ]] && exit 0

command="$(HOOK_IN="$input" python3 -c 'import json,os; d=json.loads(os.environ["HOOK_IN"]); ti=d.get("tool_input") or d.get("toolInput") or {}; print(ti.get("command",""))' 2>/dev/null)" || command="<unreadable>"
cwd="$(HOOK_IN="$input" python3 -c 'import json,os; print(json.loads(os.environ["HOOK_IN"]).get("cwd", "."))' 2>/dev/null || echo .)"

# Every repository below is HOST/OWNER/NAME: a bare OWNER/NAME resolves against
# gh's default host, so a lookup that drops the host can read another host's
# same-named repository and pass on its unrelated PR (pre-PR r3). qualify
# names an unqualified repository on github.com and, when GH_HOST names another
# host, on that host too: gh's default host is environment state, so both are
# checked (a PR that does not verify on either blocks — fail closed).
hostn() {  # <host> -> the host as gh names it (as the reader's hostn)
  local h
  h="$(lc "$1")"
  h="${h%.}"
  case "$h" in *.github.com) h=github.com ;; esac
  printf '%s' "$h"
}

qualify() {  # <[host/]owner/name> -> one or two HOST/OWNER/NAME words
  local r="$1" gh_host
  if [[ "$r" == */*/* ]]; then
    printf '%s/%s' "$(hostn "${r%%/*}")" "${r#*/}"
    return
  fi
  printf 'github.com/%s' "$r"
  gh_host="${GH_HOST:+$(hostn "$GH_HOST")}"
  [[ -n "$gh_host" && "$gh_host" != github.com ]] && printf ' %s/%s' "$gh_host" "$r"
  return 0
}

# The bare fallback (unchanged in precedence): the cwd's origin remote, else
# GH_REPO, each keeping its host. gh's own inference is never trusted for
# scoping — under an ambiguous gh account/host it can resolve the ref against
# the wrong repository.
plain_host_re='^[A-Za-z0-9][A-Za-z0-9.-]*$'
fallback_repo() {
  local candidate u rest host resolved src out=""
  for src in origin GH_REPO; do
    if [[ "$src" == origin ]]; then
      candidate="$(git -C "$cwd" remote get-url origin 2>/dev/null || true)"
    else
      candidate="${GH_REPO:-}"
    fi
    [[ -n "$out" || -z "$candidate" ]] && continue
    u="${candidate%/}"
    u="${u%.git}"
    host=""
    case "$u" in
      http://*|https://*|ssh://*)
        rest="${u#*://}"   # [user@]host[:port]/...path
        host="${rest%%/*}"
        host="${host##*@}"
        host="${host%%:*}"
        rest="${rest#*/}"  # ...path
        ;;
      *@*:*)
        rest="${u#*:}"     # scp-style git@host:owner/name
        host="${u%%:*}"
        host="${host##*@}"
        ;;
      *)
        rest="$u"          # bare [HOST/]OWNER/NAME (GH_REPO form)
        if [[ "$src" == GH_REPO && "$rest" == */*/* && "$rest" != */*/*/* ]]; then
          host="${rest%%/*}"
          rest="${rest#*/}"
        fi
        ;;
    esac
    # an SSH host may be a ~/.ssh/config alias, which gh resolves the same way
    # (a host that is not a plain name is never handed to ssh)
    if [[ "$u" == ssh://* || ( "$u" != *://* && "$u" == *@*:* ) ]] && [[ "$host" =~ $plain_host_re ]]; then
      resolved="$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" { print $2; exit }')" || resolved=""
      [[ -n "$resolved" ]] && host="$resolved"
    fi
    if [[ "$rest" == */* && "$rest" != */*/* ]]; then
      if [[ -n "$host" ]]; then
        out="$(hostn "$host")/$rest"
      elif [[ "$src" == GH_REPO ]]; then
        out="$(qualify "$rest")"
      fi
      # an origin with no readable host (a local path) names no GitHub repository
    fi
  done
  printf '%s' "$out"
}

# The Gate-2-protected repositories, read once.
protected_set="$(printf '%s' "${KPR_GATE2_REPOS:-${DODI_GATE2_REPOS:-dodi_v2}}" | tr ',' ' ')"

# in_scope <host/owner/name> : 0 when Gate-2-protected. An entry is `name`,
# `owner/name` or `host/owner/name`, each matched on every host: a host never
# narrows scope (an alias, a port or a spelling gh reads as the same host must
# not move a protected repository out of it). The host binds the lookup, below.
in_scope() {
  local repo_lc path_lc name_lc entry entry_lc hit=1
  repo_lc="$(lc "$1")"
  path_lc="${repo_lc#*/}"
  name_lc="${repo_lc##*/}"
  for entry in $protected_set; do
    entry_lc="$(lc "$entry")"
    [[ "$entry_lc" == */*/* ]] && entry_lc="${entry_lc#*/}"
    if [[ "$entry_lc" == */* ]]; then
      [[ "$path_lc" == "$entry_lc" ]] && hit=0
    else
      [[ "$name_lc" == "$entry_lc" ]] && hit=0
    fi
  done
  return "$hit"
}

# check_base <host/owner/name> <ref> : block unless the PR's base, read pinned
# to the scoped repository on its host, is verified and is neither main/master
# nor the branch the repository's merge_into names.
check_base() {
  local target="$1" pr_ref="$2" host owner_repo view_json base named
  host="${target%%/*}"
  owner_repo="${target#*/}"
  case "$pr_ref" in
    "?") block "could not read a merge's PR reference in '$command' for Gate-2-protected repo '$target'. Merges fail closed — one merge per command, its PR named by its full URL." ;;
    "-") pr_ref="" ;;
  esac

  # Resolve the base branch, pinned to the scoped repository and its host.
  # Accept the answer only if the returned PR URL lives on that host in that
  # repository (and matches a numeric ref) — otherwise treat the base as
  # unknown and fail closed.
  view_json="$(cd "$cwd" 2>/dev/null || true; gh pr view ${pr_ref:+"$pr_ref"} --repo "$target" --json baseRefName,url 2>/dev/null)" || view_json=""

  base=""
  if [[ -n "$view_json" ]]; then
    base="$(VIEW_JSON="$view_json" EXPECT_HOST="$host" EXPECT_REPO="$owner_repo" PR_REF="$pr_ref" python3 - <<'PY' 2>/dev/null
import json, os, re
from urllib.parse import urlparse
try:
    d = json.loads(os.environ["VIEW_JSON"])
    # The exact shape asked for: an object whose url and baseRefName are
    # non-empty strings. Anything else (null, a number, a missing field)
    # prints nothing, so the base is unverified and the merge blocks — a
    # null base must never print as "None" and pass as a non-main branch.
    if not isinstance(d, dict) or not isinstance(d.get("url"), str) \
            or not isinstance(d.get("baseRefName"), str) or not d["baseRefName"].strip():
        raise SystemExit(0)
    u = urlparse(d["url"])
    host = (u.hostname or "").lower().rstrip(".")
except Exception:
    raise SystemExit(0)
host = "github.com" if host.endswith(".github.com") else host
if host != os.environ["EXPECT_HOST"].lower():
    raise SystemExit(0)  # resolved on a different host — reject
m = re.match(r"^/([^/]+/[^/]+)/pull/(\d+)$", u.path or "")
if not m or m.group(1).lower() != os.environ["EXPECT_REPO"].lower():
    raise SystemExit(0)  # resolved against a different repository — reject
ref = os.environ.get("PR_REF", "")
if ref.isdigit() and m.group(2) != ref:
    raise SystemExit(0)  # resolved a different PR than the one being merged
print(d["baseRefName"].strip())
PY
)" || base=""
  fi

  if [[ "$base" == "main" || "$base" == "master" ]]; then
    echo "BLOCKED by dodi-dev Gate 2 guard: this PR targets '$base' in Gate-2-protected repo '$target' — the epic PR into main/master is merged only by a human (Gate 2). No automation may merge it." >&2
    exit 2
  fi

  if [[ -z "$base" ]]; then
    block "could not verify the PR's base branch for '$command' in Gate-2-protected repo '$target' (gh failed, or resolved a different host/repo/PR — check the active gh account with 'gh auth status'). Merges fail closed — verify the PR targets an epic branch (not main/master or the repository's merge_into branch) with 'gh pr view <pr> --repo $target --json baseRefName', then retry."
  fi

  [[ "$base" == epic/* ]] && return 0
  # `ok:<branch>` (empty when the repository names none), or nothing when the
  # file could not be read. Only gh's plain 404 means there is no file: with a
  # hint about missing scopes behind it, the file may exist.
  named="$(HOST="$host" REPO="$owner_repo" python3 - <<'PY' 2>/dev/null
import json, os, re, subprocess
p = subprocess.run(["gh", "api", "--hostname", os.environ["HOST"], "-H", "Accept: application/vnd.github.raw+json",
                    "repos/%s/contents/.dodi-dev.json" % os.environ["REPO"]],
                   stdin=subprocess.DEVNULL, capture_output=True, text=True)
if p.returncode:
    if re.fullmatch(r"gh: .*\(HTTP 404\)", p.stderr.strip()):
        print("ok:")
    raise SystemExit(0)
d = json.loads(p.stdout)
if isinstance(d, dict):
    into = d.get("merge_into", "")
    if "merge_into" not in d or (isinstance(into, str) and into.strip()):
        print("ok:" + into.strip())
PY
)" || named=""
  if [[ "$named" != ok:* ]]; then
    block "could not read merge_into from .dodi-dev.json on the default branch of Gate-2-protected repo '$target', so '$base' may be the branch only a human merges into. Merges fail closed — check the active gh account with 'gh auth status' and that the file is valid, then retry."
  fi
  if [[ "$base" == "${named#ok:}" ]]; then
    block "this PR targets '$base' in Gate-2-protected repo '$target', the branch its .dodi-dev.json names in merge_into. Only a human merges into it (Gate 2). No automation may merge it."
  fi
  return 0
}

# Every invocation is checked; the first that blocks ends the hook. The
# target's precedence is KPR-796 spec § 2's: a PR URL alone names the target
# (gh resolves it ahead of every override), then the repository flag, and the
# bare fallback (cwd origin, then GH_REPO) only when neither resolves it. A
# flag the reader cannot read is `?` and blocks above, so it never falls back.
# A flag binds only a readable PR reference (a literal number or branch): an
# empty or blank one (`?`) is checked beside the fallback, never in place of
# it (fail-closed). An unreadable invocation (`!`) blocks before any scope.
gh_env_re='GH_(HOST|REPO)='
# the name checks read the command as the shell joins its words: quotes and
# backslashes removed (a backslash-newline first), so `prot''ected`,
# `prot"e"cted` or `prot\<newline>ected` still names it
command_joined="$(lc "${command//$'\\\n'/}" | tr -d "'\"\\\\")"
while IFS=$'\t' read -r pr_ref flag_repo url_repo; do
  if [[ "$pr_ref" == "!" ]]; then
    block "a merge in '$command' carries a word that is no static literal (a shell expansion, a flag value included), words fed or rewritten before gh (xargs, ssh, bash -c's runner, an expanding or unmodelled command word, an alias or a function), an unreadable URL or more than one PR, so its target cannot be read. Merges fail closed — name the PR by its full URL."
  fi
  if [[ "$flag_repo" == "?" ]]; then
    block "could not read the repository flag of a merge in '$command'. Merges fail closed — name the PR by its full URL."
  fi
  mention=0
  if [[ "$flag_repo" == "~" ]]; then
    # A mention, a merge the words do not read (quoted, eval'd, commented, a
    # heredoc body, a commit message): the pre-KPR-796 fallback — fail closed
    # when the text names a protected repo, else the bare fallback below.
    flag_repo="-" mention=1
    for entry in $protected_set; do
      [[ "$command_joined" == *"$(lc "${entry##*/}")"* ]] && \
        block "a merge in '$command' cannot be read, and the command names Gate-2-protected repo '$entry'. Merges fail closed — one merge per command, its PR named by its full URL."
    done
  fi
  if [[ "$url_repo" != "-" ]]; then
    candidates="$url_repo"
  elif [[ "$flag_repo" != "-" && "$pr_ref" != "?" ]]; then
    candidates="$(qualify "$flag_repo")"
  elif [[ "$flag_repo" != "-" ]]; then
    fb="$(fallback_repo)"
    candidates="$(qualify "$flag_repo")${fb:+ $fb}"
  else
    candidates="$(fallback_repo)"
  fi

  # A GH_HOST or GH_REPO the command itself sets moves a target no URL binds,
  # and the hook cannot read the value gh will see: fail closed in scope.
  if [[ "$mention" -eq 0 && "$url_repo" == "-" && "$command" =~ $gh_env_re ]]; then
    # a value set through an expansion is no static literal: blocked in every session
    [[ "$command" == *'$'* || "$command" == *'`'* ]] && \
      block "a merge in '$command' sets GH_HOST or GH_REPO itself beside a shell expansion, so its target cannot be read. Merges fail closed — name the PR by its full URL."
    for target in $candidates; do
      in_scope "$target" && block "a merge in '$command' sets GH_HOST or GH_REPO itself, so its target cannot be read. Merges fail closed — name the PR by its full URL."
    done
    for entry in $protected_set; do
      [[ "$command_joined" == *"$(lc "${entry##*/}")"* ]] && \
        block "a merge in '$command' sets GH_HOST or GH_REPO itself and names Gate-2-protected repo '$entry'. Merges fail closed — name the PR by its full URL."
    done
  fi

  if [[ -z "$candidates" ]]; then
    block "could not determine the target repository for '$command' (no PR URL or repository flag in the command, no usable 'origin' remote in '$cwd', no GH_REPO). Merges fail closed — run the merge from the repository checkout or pass the full PR URL."
  fi

  # Only Gate-2-protected repos are guarded: a candidate out of scope is allowed.
  for target in $candidates; do
    in_scope "$target" && check_base "$target" "$pr_ref"
  done
done < <(sed -n 's/^inv=//p' <<<"$reader")

exit 0
