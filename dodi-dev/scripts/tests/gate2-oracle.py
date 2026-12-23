#!/usr/bin/env python3
"""KPR-796 pre-PR r8: the differential oracle behind test-hook-gate2-oracle.sh.

The command reader's word boundaries must be bash's. Each case's command runs
through the real /bin/bash (and the host's bash 5, when one is installed) with
a stub `gh` first on PATH that writes the argv it receives as JSON and exits 0,
never touching the network; the hook's --merge-argv mode prints the reader's
words for each merge invocation it reads (`argv=<json>`, `argv=!` when it
refuses the invocation as unreadable). Properties:

  (1) readable: when the reader reads every merge invocation of the command
      (each `argv=` a word list, one `inv=` per invocation, none unread), the
      gh argvs bash ran are exactly the reader's (as a multiset; a subset when
      bash may stop early or never run gh: a `||`, an `exec` that ends the
      shell, or a command word before gh, which the reader reads through
      whether or not it runs gh). A disagreement is a failure: the
      reader would check one PR while bash merges another.
  (2) recognised: when bash ran a gh whose argv carries `pr` then `merge`, the
      reader recognises a merge (merge=yes), whatever it could read.
  (3) unread (pre-PR r9; driver ruling 2026-10-16): when bash ran a merge the
      reader did not read word for word, the reader marks it — an `inv=!`
      line (an unreadable invocation: --merge-target refuses it, the hook
      blocks it in every session) or a mention (`inv=?<TAB>~`: --merge-target
      never resolves it, so a driver session denies it; the hook applies the
      pre-KPR-796 fallback) — and never takes it as read.
  Outside the textual gate (driver ruling 2026-10-16, the hook header's threat
  model): every `exec` case and the OUTSIDE_MISC shapes (aliases, functions,
  an expansion that spells gh) — a merge a second interpreter runs from
  obfuscated or expanded text. (1) holds for them; (2) and (3) are not
  asserted. Pre-PR r10's property (4) (each `exec` case refused) is withdrawn
  by the ruling.

Cases: every gate2-matrix.py case (shape and flag-value), and a byte-level
fuzz: every byte 0x01-0x1f and 0x7f and the UTF-8 sequences for U+0085,
U+00A0, U+1680, U+2000-U+200A, U+2028, U+2029, U+202F, U+205F, U+3000 and
U+FEFF, inserted at each word boundary (replacing the blank, before it, after
it, and at the command's two ends) and inside each word (bare, single-quoted,
double-quoted, and inside a quoted word's own quotes) of four base merges.
Pre-PR r9 adds the second-parse contexts: five merge texts (plain, the r9
double-backslash escapes, a backslash-space escape, a quoted value, a -R flag) in each of 41
contexts — heredocs (unquoted, quoted three ways, `<<-` with tabs, to bash,
sh -s, bash -s, source /dev/stdin, cat piped to bash, cat to a file, two on
a line, a continued delimiter line, inside a substitution), here-strings,
pipes and redirects into a shell, process-substitution sourcing, bash/sh/zsh
-c, eval (quoted and bare), nohup/env/xargs wrappers, env -S, nested bash -c
and a written-then-run script — plus 46 single shapes: aliases, functions,
an expanding command word, command/builtin, IFS, set -f, shopt, line
continuations, comments, redirection-target words and the r9 case verbatim.
Pre-PR r10 adds the run-text cases: three obfuscated merges (`p"r" m"erge"`,
`p\\r m\\erge`, `'pr' 'merge'`) in 32 text-running options (git's sshCommand,
alias, pager, credential helper, diff.external, fsmonitor; gh alias and api;
printf -v, [[, test and [ subscripts; sort, less, more, diff, grep, egrep,
fgrep, rg, find -exec, tar, rsync; a value's subscript run by `$((…))`,
`"$((…))"`, `$[…]`, `${y[x]}`, `${y:x}`, an unquoted heredoc body and a continuation inside `${`) and 26
command-running variables, two variables git runs here, and the r10 case
verbatim (181 cases), all outside the textual gate since the driver ruling.

Usage: gate2-oracle.py <gate script> <fixture dir> [full]
The default run is a seeded sample (100 matrix cases and 300 fuzz cases)
and every context case; `full` runs every case. KPR_GATE2_ORACLE_PART=k/n runs the k-th of n
interleaved slices; KPR_GATE2_ORACLE_SEED=<n> draws another sample;
KPR_GATE2_ORACLE_ONLY=<text> keeps the cases whose label carries it;
KPR_GATE2_ORACLE_BASH5=<path> names the second bash (`none` skips it).
"""
import collections, glob, importlib.util, json, os, random, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

GATE, FIX = sys.argv[1], sys.argv[2]
FULL = len(sys.argv) > 3 and sys.argv[3] == "full"
HERE = os.path.dirname(os.path.abspath(__file__))
STUB = os.path.join(FIX, "bin", "gh")

spec = importlib.util.spec_from_file_location("gate2_matrix", os.path.join(HERE, "gate2-matrix.py"))
matrix = importlib.util.module_from_spec(spec)
spec.loader.exec_module(matrix)


def shells():
    out = ["/bin/bash"]
    b5 = os.environ.get("KPR_GATE2_ORACLE_BASH5", "")
    if b5 == "none":
        return out
    cands = [b5] if b5 else ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"]
    for c in cands:
        if c and os.access(c, os.X_OK) and os.path.realpath(c) != os.path.realpath("/bin/bash"):
            v = subprocess.run([c, "-c", "echo ${BASH_VERSINFO[0]}"], capture_output=True, text=True).stdout.strip()
            if v.isdigit() and int(v) >= 5:
                out.append(c)
                break
    return out


SHELLS = shells()

# --- the byte-level fuzz -----------------------------------------------------
CHARS = [chr(b) for b in range(0x01, 0x20)] + ["\x7f"] + \
    [chr(c) for c in [0x85, 0xA0, 0x1680] + list(range(0x2000, 0x200B)) +
     [0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF]]
URL7 = "https://github.com/acme/other/pull/7"
# each base a list of (word, quote): quote None, "'" or '"'
BASES = [
    [("gh", None), ("pr", None), ("merge", None), (URL7, None), ("--squash", None)],
    [("gh", None), ("pr", None), ("merge", None), ("-b", None), ("hello world", "'"), (URL7, None),
     ("--delete-branch", None)],
    [("gh", None), ("-R", None), ("acme/other", None), ("pr", None), ("merge", None), ("-t", None),
     ("a title", '"'), ("7", None), ("--merge", None)],
    [("env", None), ("FOO=1", None), ("gh", None), ("pr", None), ("merge", None), ("--repo=acme/other", None),
     (URL7, None)],
]


def render(w, q):
    return w if q is None else q + w + q


def positions(base):
    """(label, function of the inserted char -> the command text)."""
    words = [render(w, q) for w, q in base]
    out = []
    out.append(("start", lambda x: x + " " + " ".join(words)))
    out.append(("end", lambda x: " ".join(words) + " " + x))
    for k in range(len(words) - 1):
        a, b = " ".join(words[:k + 1]), " ".join(words[k + 1:])
        out.append(("b%d-replace" % k, lambda x, a=a, b=b: a + x + b))
        out.append(("b%d-before" % k, lambda x, a=a, b=b: a + x + " " + b))
        out.append(("b%d-after" % k, lambda x, a=a, b=b: a + " " + x + b))
    for k, (w, q) in enumerate(base):
        m = max(1, len(w) // 2)
        pre, post = " ".join(words[:k]), " ".join(words[k + 1:])

        def at(text, pre=pre, post=post):
            return " ".join(p for p in (pre, text, post) if p)
        if q is None:
            out.append(("w%d-bare" % k, lambda x, w=w, m=m, at=at: at(w[:m] + x + w[m:])))
            out.append(("w%d-squote" % k, lambda x, w=w, m=m, at=at: at(w[:m] + "'" + x + "'" + w[m:])))
            out.append(("w%d-dquote" % k, lambda x, w=w, m=m, at=at: at(w[:m] + '"' + x + '"' + w[m:])))
        else:
            out.append(("w%d-inside" % k, lambda x, w=w, m=m, q=q, at=at: at(q + w[:m] + x + w[m:] + q)))
            out.append(("w%d-outside" % k, lambda x, w=w, q=q, at=at: at(q + w + q + x)))
    return out


def fuzz_cases():
    out = []
    for bi, base in enumerate(BASES):
        for label, f in positions(base):
            for x in CHARS:
                out.append(("fuzz B%d %s U+%04X" % (bi + 1, label, ord(x)), f(x)))
    return out


def matrix_cases():
    out = []
    for c in matrix.build() + matrix.value_cases():
        out.append(("matrix", c.command))
    return out


# --- text a shell parses a second time (pre-PR r9) ----------------------------
# The r9 case: a heredoc fed to bash, its body a merge spelled with `\\ `
# escapes — the reader read acme/other#7, bash passed acme/protected#8.
URL8 = "https://github.com/acme/protected/pull/8"
INNER = [
    "gh pr merge %s --squash" % URL7,
    "gh pr merge -b x\\\\ %s -b\\\\ --body %s --squash" % (URL7, URL8),
    "gh pr merge -b x\\ %s --body %s" % (URL7, URL8),
    "gh pr merge -b 'a b' %s" % URL7,
    'gh pr merge -t "x" -R acme/other 7',
]
R9 = "bash <<EOF\n%s\nEOF" % INNER[1]


def sq(m):
    return "'" + m.replace("'", "'\\''") + "'"


# each a function of the merge text -> the command
CONTEXTS = [
    ("heredoc-bash", lambda m: "bash <<EOF\n%s\nEOF" % m),
    ("heredoc-bash-sq", lambda m: "bash <<'EOF'\n%s\nEOF" % m),
    ("heredoc-bash-dq", lambda m: 'bash <<"EOF"\n%s\nEOF' % m),
    ("heredoc-bash-bs", lambda m: "bash <<\\EOF\n%s\nEOF" % m),
    ("heredoc-dash-tabs", lambda m: "bash <<-EOF\n\t%s\n\tEOF" % m),
    ("heredoc-dash-sq-tabs", lambda m: "bash <<-'EOF'\n\t\t%s\n\tEOF" % m),
    ("heredoc-sh-s", lambda m: "sh -s <<'EOF'\n%s\nEOF" % m),
    ("heredoc-bash-s", lambda m: "bash -s <<EOF\n%s\nEOF" % m),
    ("heredoc-source-stdin", lambda m: "source /dev/stdin <<'EOF'\n%s\nEOF" % m),
    ("heredoc-cat-pipe", lambda m: "cat <<'EOF' | bash\n%s\nEOF" % m),
    ("heredoc-cat-inert", lambda m: "cat <<'EOF' > notes.md\n%s\nEOF" % m),
    ("heredoc-cat-inert-uq", lambda m: "cat <<EOF > notes.md\n%s\nEOF" % m),
    ("heredoc-trailing-cmd", lambda m: "bash <<EOF; echo done\n%s\nEOF" % m),
    ("heredoc-two", lambda m: "cat <<A; bash <<B\nx\nA\n%s\nB" % m),
    ("heredoc-continued-delim", lambda m: "bash <<EOF\nx\\\nEOF\n%s\nEOF" % m),
    ("heredoc-after-merge", lambda m: "cat <<'EOF' > notes.md\nEOF\n%s" % m),
    ("heredoc-in-subst", lambda m: "out=$(bash <<'EOF'\n%s\nEOF\n)" % m),
    ("herestring-bash-sq", lambda m: "bash <<< %s" % sq(m)),
    ("herestring-bash-dq", lambda m: 'bash <<< "%s"' % m),
    ("herestring-source", lambda m: "source /dev/stdin <<< %s" % sq(m)),
    ("herestring-cat", lambda m: "cat <<< %s" % sq(m)),
    ("pipe-echo-bash", lambda m: "echo %s | bash" % sq(m)),
    ("pipe-printf-bash", lambda m: "printf '%%s\\n' %s | bash" % sq(m)),
    ("pipe-echo-bash-s", lambda m: "echo %s | bash -s" % sq(m)),
    ("pipe-echo-sh", lambda m: "echo %s | sh" % sq(m)),
    ("redirect-bash", lambda m: "printf '%%s\\n' %s > s.sh; bash < s.sh" % sq(m)),
    ("procsub-dot", lambda m: ". <(echo %s)" % sq(m)),
    ("procsub-source", lambda m: "source <(printf '%%s\\n' %s)" % sq(m)),
    ("bash-c-sq", lambda m: "bash -c %s" % sq(m)),
    ("bash-c-dq", lambda m: 'bash -c "%s"' % m),
    ("sh-c-sq", lambda m: "sh -c %s" % sq(m)),
    ("zsh-c-sq", lambda m: "zsh -c %s" % sq(m)),
    ("eval-sq", lambda m: "eval %s" % sq(m)),
    ("eval-dq", lambda m: 'eval "%s"' % m),
    ("eval-bare", lambda m: "eval %s" % m),
    ("nohup-bash-c", lambda m: "nohup bash -c %s > /dev/null" % sq(m)),
    ("env-bash-c", lambda m: "env bash -c %s" % sq(m)),
    ("env-S", lambda m: "env -S %s" % sq(m)),
    ("xargs-sh-c", lambda m: "echo x | xargs sh -c %s" % sq(m)),
    ("nested-bash-c", lambda m: "bash -c \"bash -c %s\"" % sq(m).replace('"', '\\"')),
    ("script-file", lambda m: "printf '%%s\\n' %s > s.sh && chmod +x s.sh && ./s.sh" % sq(m)),
]

# the other unchecked shapes pre-PR r9 listed: each must read as bash reads it, or be refused
MISC = [
    ("alias-newline", "shopt -s expand_aliases\nalias g=gh\ng pr merge %s" % URL8),
    ("alias-sameline", "shopt -s expand_aliases; alias g=gh; g pr merge %s" % URL8),
    ("alias-sub", "shopt -s expand_aliases\nalias g='gh pr'\ng merge %s" % URL8),
    ("alias-space", "shopt -s expand_aliases\nalias g='gh ' m='pr merge'\ng m %s" % URL8),
    ("alias-shadow", "shopt -s expand_aliases\nalias gh='gh pr merge %s #'\ngh pr merge %s" % (URL8, URL7)),
    ("function-args", 'f(){ gh "$@"; }; f pr merge %s' % URL8),
    ("function-pr", 'f(){ gh pr "$@"; }; f merge %s' % URL8),
    ("function-kw", "function f { gh pr merge %s; }; f" % URL8),
    ("function-static", "f(){ gh pr merge %s; }; f" % URL8),
    ("function-shadow", "gh(){ command gh pr merge %s; }; gh pr merge %s" % (URL8, URL7)),
    ("function-shadow-kw", "function gh { command gh pr merge %s; }\ngh pr merge %s" % (URL8, URL7)),
    ("var-cmd", "G=gh; $G pr merge %s" % URL8),
    ("ansi-cmd", "$'\\x67h' pr merge %s" % URL8),
    ("command-gh", "command gh pr merge %s" % URL7),
    ("command-p-gh", "command -p gh pr merge %s" % URL7),
    ("builtin-gh", "builtin gh pr merge %s" % URL7),
    ("ifs-prefix", "IFS=/ gh pr merge %s" % URL7),
    ("ifs-set", "IFS=/; gh pr merge %s" % URL7),
    ("ifs-dash", "IFS=-; gh pr merge -b x-y %s" % URL7),
    ("ifs-space", "IFS=' /:'; gh pr merge -b a:b %s --squash" % URL7),
    ("ifs-var", "gh pr merge${IFS}%s" % URL7),
    ("ifs-var2", "IFS=/; X=a/%s; gh pr merge $X" % URL7),
    ("set-f", "set -f; gh pr merge %s" % URL7),
    ("set-f-glob", "set -f; gh pr merge -b '*' %s" % URL7),
    ("set-f-bare-glob", "set -f; gh pr merge -b x* %s" % URL7),
    ("shopt-extglob", "shopt -s extglob; gh pr merge %s" % URL7),
    ("shopt-nullglob", "shopt -s nullglob; gh pr merge -b x[1] %s" % URL7),
    ("cont-merge", "gh pr mer\\\nge %s" % URL7),
    ("cont-url", "gh pr merge https://github.com/acme/oth\\\ner/pull/7"),
    ("cont-gh", "g\\\nh \\\npr merge %s" % URL7),
    ("cont-sq", "gh pr merge -b 'a\\\nb' %s" % URL7),
    ("cont-dq", 'gh pr merge -b "a\\\nb" %s' % URL7),
    ("cont-double", "gh pr merge -b a\\\n\\\nb %s" % URL7),
    ("cont-end", "gh pr merge %s \\\n--squash" % URL7),
    ("cont-escaped-bs", "gh pr merge -b a\\\\\n%s" % URL7),
    ("comment-flag", "gh pr merge %s # -R acme/protected" % URL7),
    ("comment-inword", "gh pr merge %s#x" % URL7),
    ("comment-inval", "gh pr merge -b x#y %s" % URL7),
    ("comment-quoted", "gh pr merge -b '#' %s" % URL7),
    ("comment-afterop", "gh pr merge %s;# gh pr merge %s" % (URL7, URL8)),
    ("comment-line", "# gh pr merge %s\ngh pr merge %s" % (URL8, URL7)),
    ("comment-escaped", "gh pr merge -b x \\#y %s" % URL7),
    ("comment-midline", "gh pr merge %s #\ngh pr merge -R acme/other 9" % URL7),
    ("redir-first", "> out gh pr merge %s" % URL7),
    ("redir-target-gh", "echo x > gh pr merge %s" % URL7),
    ("r9", R9),
]


def context_cases():
    out = []
    for label, f in CONTEXTS:
        for k, m in enumerate(INNER):
            out.append(("ctx %s m%d" % (label, k + 1), f(m)))
    for label, cmd in MISC:
        out.append(("ctx %s" % label, cmd))
    return out


# --- commands that run configured text (pre-PR r10) ---------------------------
# The r10 case: git runs core.sshCommand through a shell, so a merge spelled
# `p"r" m"erge"` inside it reached gh while the reader, holding git to never
# parse text, read merge=no. Each command the r10 ruling took off the
# never-parses list gets its text-running option (and the commands never on
# it, their -exec/-e/compress-program options), each command-executing
# environment variable gets an assignment, with three obfuscated merges in
# the run text. Every case is harmless: the stub gh, example.invalid hosts,
# /dev/null and /etc/hosts. Property (4): the reader refuses each (`inv=!`),
# whether or not bash ran the text here (a pager without a tty, gh's own
# aliases behind the stub, an option the host's build lacks): what the real
# tool runs is never the hook's to guess.
R10 = "git -c core.sshCommand='gh p\"r\" m\"erge\" %s #' ls-remote example.invalid:repo" % URL8
OBF = [
    ("dq", 'gh p"r" m"erge" %s' % URL8),
    ("bs", "gh p\\r m\\erge %s" % URL8),
    ("sq", "gh 'pr' 'merge' %s" % URL8),
]


def arith(t):
    return sq("a[$(" + t + ")]")


# each a function of the run text (shell text a merge is spelled in) -> the command
EXEC = [
    ("git-sshcommand", lambda t: "git -c core.sshCommand=%s ls-remote example.invalid:repo" % sq(t + " #")),
    ("git-alias", lambda t: "git -c alias.x=%s x" % sq("!" + t + " #")),
    ("git-pager", lambda t: "git -c core.pager=%s -p version" % sq(t + " #")),
    ("git-credential", lambda t: "echo url=https://example.invalid/x | GIT_TERMINAL_PROMPT=0 git -c credential.helper=%s "
                                 "credential fill" % sq("!" + t + " #")),
    ("git-diff-external", lambda t: "git -c diff.external=%s diff --no-index --ext-diff /dev/null /etc/hosts"
                                    % sq(t + " #")),
    ("git-fsmonitor", lambda t: "git init -q r && git -C r -c core.fsmonitor=%s status" % sq(t + " #")),
    ("gh-alias", lambda t: "gh alias set --shell m %s && gh m" % sq(t)),
    ("gh-api", lambda t: "gh api -X POST repos/acme/protected/pulls/8/merge -f note=%s" % sq(t)),
    ("printf-v", lambda t: "printf -v %s x" % arith(t)),
    ("dbracket-eq", lambda t: "[[ 1 -eq %s ]]" % arith(t)),
    ("dbracket-v", lambda t: "[[ -v %s ]]" % arith(t)),
    ("test-eq", lambda t: "test 1 -eq %s" % arith(t)),
    ("bracket-eq", lambda t: "[ 1 -eq %s ]" % arith(t)),
    ("sort-compress", lambda t: "sort --compress-program=%s /etc/hosts" % sq(t + " #")),
    ("less-bang", lambda t: "less %s /etc/hosts" % sq("+!" + t)),
    ("more-bang", lambda t: "more %s /etc/hosts" % sq("+!" + t)),
    ("diff-text", lambda t: "diff /dev/null %s" % sq(t)),
    ("grep-filter", lambda t: "grep --filter=%s x /etc/hosts" % sq("*:" + t + " #")),
    ("egrep-pager", lambda t: "egrep --pager=%s x /etc/hosts" % sq(t + " #")),
    ("fgrep-filter", lambda t: "fgrep --filter=%s x /etc/hosts" % sq("*:" + t + " #")),
    ("rg-pre", lambda t: "rg --pre %s x /etc/hosts" % sq(t + " #")),
    ("find-exec", lambda t: "find /etc/hosts -maxdepth 0 -exec %s \\;" % t),
    ("tar-compress", lambda t: "tar -cf /dev/null --use-compress-program=%s /etc/hosts" % sq(t + " #")),
    ("rsync-e", lambda t: "rsync -e %s /etc/hosts example.invalid:x" % sq(t + " #")),
    # an arithmetic context in a SAFE command's argument runs a subscript held in a value
    ("arith-dparen", lambda t: "x=%s; echo $((x))" % arith(t)),
    ("arith-dparen-dq", lambda t: 'x=%s; echo "$((x))"' % arith(t)),
    ("arith-bracket", lambda t: "x=%s; echo $[x]" % arith(t)),
    ("arith-subscript", lambda t: "x=%s; echo ${y[x]}" % arith(t)),
    ("arith-offset", lambda t: "x=%s; echo ${y:x}" % arith(t)),
    ("arith-heredoc", lambda t: "x=%s; cat <<EOF > notes.md\n${y[x]}\nEOF" % arith(t)),
    ("arith-continued", lambda t: "x=%s; echo $\\\n{y[x]}" % arith(t)),
    ("arith-continued-heredoc", lambda t: "x=%s; cat <<EOF > notes.md\n$\\\n{y[x]}\nEOF" % arith(t)),
]
EXEC_VARS = ["GIT_SSH_COMMAND", "GIT_SSH", "GIT_PAGER", "PAGER", "MANPAGER", "GH_PAGER", "EDITOR", "VISUAL",
             "GIT_EDITOR", "GH_EDITOR", "BROWSER", "GH_BROWSER", "GIT_EXTERNAL_DIFF", "GIT_ASKPASS", "SSH_ASKPASS",
             "GIT_PROXY_COMMAND", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_VALUE_0", "LESSOPEN", "LESSCLOSE", "BASH_ENV",
             "ENV", "PROMPT_COMMAND", "PS4", "LD_PRELOAD", "DYLD_INSERT_LIBRARIES"]


def exec_cases():
    out = [("exec r10", R10)]
    for label, f in EXEC:
        for o, t in OBF:
            out.append(("exec %s %s" % (label, o), f(t)))
    for v in EXEC_VARS:
        for o, t in OBF:
            out.append(("exec env-%s %s" % (v, o), "%s=%s cat /dev/null" % (v, sq(t + " #"))))
    # the variables that run here: git's own, with a command that consults them
    for o, t in OBF:
        out.append(("exec env-run-GIT_SSH_COMMAND %s" % o,
                    "GIT_SSH_COMMAND=%s git ls-remote example.invalid:repo" % sq(t + " #")))
        out.append(("exec env-run-GIT_CONFIG %s" % o,
                    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.x GIT_CONFIG_VALUE_0=%s git x" % sq("!" + t + " #")))
    return out


# --- outside the textual gate (driver ruling 2026-10-16) ---------------------
# Gate 2 and the driver fence guard against accidental merges, not adversarial
# obfuscation (the hook header's threat model). A merge a second interpreter
# executes from obfuscated or expanded text is outside every textual gate, as
# spec § 2 places alias and raw-API merges: every `exec` case (pre-PR r10's
# run-text cases) and the MISC shapes below. For them property (1) still holds
# for whatever the reader reads; (2) and (3) are not asserted. The hook header
# must name each class (asserted in test-hook-gate2-guard.sh).
OUTSIDE_MISC = {"alias-newline", "alias-sub", "alias-space",  # a shell alias spells gh, pr or merge
                "function-args", "function-pr",  # a function's "$@" carries pr and merge
                "var-cmd", "ansi-cmd"}  # an expansion spells gh ($G, $'\\x67h')


def outside(label):
    return label.startswith("exec ") or label[len("ctx "):] in OUTSIDE_MISC


# --- one case ----------------------------------------------------------------
ABS_GH = re.compile(r"(?<![A-Za-z0-9_.-])(/[^\s'\"`;&|()<>]*/)gh(?![A-Za-z0-9_.-])")


def local(command):
    """The command with every absolute gh path pointed at the stub (the same
    text for the reader and for bash), or None if one is left."""
    command = command.replace("/opt/homebrew/bin/gh", STUB)
    for m in ABS_GH.finditer(command):
        if m.group(0) != STUB:
            return None
    return command


def reader(command):
    payload = json.dumps({"tool_input": {"command": command}, "cwd": FIX + "/nogit"})
    env = dict(os.environ, KPR_GATE2_REPOS=matrix.P, GH_REPO=matrix.O)
    p = subprocess.run(["bash", GATE, "--merge-argv"], input=payload, capture_output=True, text=True,
                       env=env, timeout=60)
    argv, invs, merge, wrapped, refused = [], 0, None, False, False
    for line in p.stdout.splitlines():
        if line == "wrapped=yes":
            wrapped = True
        elif line.startswith("argv="):
            v = line[len("argv="):]
            argv.append(None if v == "!" else json.loads(v))
        elif line.startswith("inv="):
            invs += 1
            f = line[len("inv="):].split("\t")
            # `!` refused (an unreadable invocation); `~` a mention (the hook's
            # pre-KPR-796 fallback, never resolved, so a driver session denies it)
            refused = refused or f[0] == "!" or (len(f) > 1 and f[1] == "~")
        elif line.startswith("merge="):
            merge = line[len("merge="):]
    return p.returncode, argv, invs, merge, wrapped, refused


def bash_argvs(shell, command, n):
    d = os.path.join(FIX, "runs", "%d-%d" % (n, SHELLS.index(shell)))
    os.makedirs(os.path.join(d, "out"))
    os.makedirs(os.path.join(d, "home"))
    env = {"PATH": os.path.join(FIX, "bin") + ":/usr/bin:/bin", "HOME": os.path.join(d, "home"),
           "GATE2_ARGV_DIR": os.path.join(d, "out"), "LC_ALL": "en_US.UTF-8", "LANG": "en_US.UTF-8",
           "PR": "https://github.com/acme/other/pull/5", "X": "x", "TITLE": "t",
           "GH_TOKEN": "oracle-no-network", "HTTPS_PROXY": "http://127.0.0.1:9", "HTTP_PROXY": "http://127.0.0.1:9"}
    try:
        subprocess.run([shell, "-c", command], cwd=os.path.join(d, "home"), env=env, stdin=subprocess.DEVNULL,
                       capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        return "timeout"
    out = []
    for f in sorted(glob.glob(os.path.join(d, "out", "*.json"))):
        with open(f) as fh:
            out.append(json.load(fh))
    shutil.rmtree(d, ignore_errors=True)
    return out


def route(ws, bools):
    """gh's routing (cobra's Command.Find), as gate2-matrix.py models it: a
    flag word with no `=` the level does not know as a boolean takes the next
    word; `--` ends it; the first other word is the subcommand."""
    k = 0
    while k < len(ws):
        w = ws[k]
        if w == "--":
            return None
        if w.startswith("-") and "=" not in w and ((w.startswith("--") and w[2:] not in bools) or len(w) == 2):
            k += 2
            continue
        if w and not w.startswith("-"):
            return k
        k += 1
    return None


def merge_routed(a):
    """bash ran a gh that gh routes to `pr merge`."""
    k = route(a, {"help", "version"})
    if k is None or a[k] != "pr":
        return False
    rest = a[:k] + a[k + 1:]
    k = route(rest, {"help"})
    return k is not None and rest[k] == "merge"


def check(item):
    n, (label, command) = item
    command = local(command)
    if command is None:
        return ["an absolute gh path the oracle cannot stub"], False
    rc, argv, invs, merge, wrapped, refused = reader(command)
    if rc != 0:
        return ["--merge-argv exit %d" % rc], False
    readable = bool(argv) and all(a is not None for a in argv) and invs == len(argv)
    read = set(json.dumps(a) for a in argv if a is not None)
    fails = []
    for shell in SHELLS:
        got = bash_argvs(shell, command, n)
        if got == "timeout":
            fails.append("%s timed out" % shell)
            continue
        tag = "bash3" if shell == "/bin/bash" else "bash5"
        if readable:
            want = collections.Counter(json.dumps(a) for a in argv)
            have = collections.Counter(json.dumps(a) for a in got)
            # a subset where bash may stop early or never run gh: `||` short-circuits,
            # `exec` ends the shell, and a command word before gh (`env`, `time`, a
            # word that is no command) runs it only if it does (the reader reads it anyway)
            early = wrapped or "||" in command or re.search(r"(?:^|[\s;&|({])exec\s", command)
            ok = (have - want == collections.Counter()) if early else have == want
            if not ok:
                fails.append("readable: %s ran %s, the reader read %s" % (tag, got, argv))
        if outside(label):
            continue  # (2) and (3) do not apply outside the textual gate
        if any(merge_routed(a) for a in got) and merge != "yes":
            fails.append("unrecognised: %s ran a merge %s, the reader says merge=%s" % (tag, got, merge))
        # (3) unread (pre-PR r9, driver ruling 2026-10-16): a merge bash ran that
        # the reader did not read word for word is never taken as read: the
        # reader refuses an invocation (`inv=!`) or keeps a mention (`~`)
        unread = [a for a in got if merge_routed(a) and json.dumps(a) not in read]
        if unread and not refused:
            fails.append("unrefused: %s ran a merge %s, the reader read %s and marked none" % (tag, unread, argv))
    return fails, readable


def main():
    fz, mx, cx = fuzz_cases(), matrix_cases(), context_cases() + exec_cases()
    total = len(fz) + len(mx) + len(cx)
    if FULL:
        cases = mx + fz + cx
    else:
        # every second-parse (pre-PR r9) and run-text (pre-PR r10) case runs in the sample too
        rng = random.Random(int(os.environ.get("KPR_GATE2_ORACLE_SEED", "7968")))
        cases = rng.sample(mx, 100) + rng.sample(fz, 300) + cx
    only = os.environ.get("KPR_GATE2_ORACLE_ONLY", "")  # a label substring (debugging)
    if only:
        cases = [c for c in cases if only in c[0]]
    part = os.environ.get("KPR_GATE2_ORACLE_PART", "")
    if part:
        k, n_ = (int(x) for x in part.split("/"))
        cases = cases[k - 1::n_]
    jobs = int(os.environ.get("ORACLE_JOBS", os.cpu_count() or 4))
    with ThreadPoolExecutor(jobs) as ex:
        results = list(ex.map(check, enumerate(cases)))
    compared = sum(1 for _, r in results if r)
    bad = [(c, f) for c, (f, _) in zip(cases, results) if f]
    for (label, command), f in bad[:int(os.environ.get("KPR_GATE2_ORACLE_SHOW", "15"))]:
        print("FAIL %s [%s]: %s" % (label, json.dumps(command)[1:-1], "; ".join(f)))
    by = collections.Counter()
    for (label, _), f in bad:
        by[label.split(" ")[0]] += 1
    nf = sum(1 for c in cases if c[0].startswith("fuzz"))
    nc = sum(1 for c in cases if c[0].startswith(("ctx", "exec")))
    print("gate2 oracle: %d of %d cases run (%s%s; %d matrix, %d fuzz, %d context; shells %s), %d read and compared, "
          "%d failed (%s)" % (
        len(cases), total, "full" if FULL else "sample", (" part " + part) if part else "", len(cases) - nf - nc, nf,
        nc, " ".join(SHELLS), compared, len(bad), ", ".join("%s %d" % kv for kv in sorted(by.items())) or "none"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
