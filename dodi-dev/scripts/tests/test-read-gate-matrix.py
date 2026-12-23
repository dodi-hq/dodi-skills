#!/usr/bin/env python3
"""KPR-797 pre-PR r17 - the read-gate injection matrix (read inventory rows 110, 111).

Rounds 13 to 17 each found a read the previous hand-picked sweep had not
reached, so this test generates the cases instead. For every branch-touched
entry point that reads JSON or text facts, a representative fixture is run
clean, and every document the entry point reads is recorded: its Linear
answers (through fixtures/fake-linear-tree.py), its owning scripts' answers
(stubbed), its files, its stdin and its arguments. Then, for every string
field of every document (every key, every string, every non-blank line of a
multi-line string), each fault is injected in turn:

  ff    a raw 0xFF byte (no UTF-8; not representable in an APFS file name)
  esc   a JSON-escaped lone surrogate, \\udcff (JSON documents only)
  fffd  a raw U+FFFD

(r17's fourth fault, a lookalike letter, is dropped at pre-PR r19: Driver
Ruling 9, Linear comment ead9f865 on KPR-797, puts homoglyph spellings
outside the read gate's contract; read inventory row 112.)

Pre-PR r18 added two more dimensions (read inventory row 111), each
classified by the position it injects into (a target's role: a comment's
header line, a `Field:` line, a JSON key, an id, a prose line or string, a
token), and r19 widened the first to every string position (row 112):

  controls  valid Unicode, at every string position, each beside its ASCII
            twin (twin, the word `Zqx` in the same place): a Turkish (tr),
            Greek (el), German (de, `Stra\u00dfe`), mathematical alphanumeric
            (math) and ligature (lig) word, each one at a prose line or
            string (appended), a label (an extra label beside the label: a
            Linear label node, an owning script's label line, a `--labels`
            list), a JSON object (an extra key holding the word), an id's
            neighbour (a note after the id on its field line) and the paths
            (the run directory itself named `A <word> Project`, so every
            path argument, file and environment path holds the word and a
            space); and the five joined (mix) appended to every other
            string, a token (a header line, a `Field:` line, an id, a label,
            a state), and joined into every JSON key (one word, no space)
  own       malformed ownership, id positions only (ticket, run, claim,
            worker, agent, session ids and the id fields of a comment): a
            trailing (sp_tail) or leading (sp_head) space, a trailing `?`
            (qmark), lower case (lower), a non-ASCII digit (digit). A
            tracker identifier's grammar ([A-Z][A-Z0-9]*-[0-9]+, ASCII)
            admits none of the five, so a ticket position takes all five; a
            run, session, worker, agent or comment id's grammar (one token)
            admits `?`, case and any digit, which spell another id, so those
            positions take the two whitespace spellings only. An answer that
            differs from the clean one only by echoing the id as injected
            is the clean answer.

Pre-PR r20 added three more (read inventory row 113), each the class of
one round-20 finding:

  keys      U+FFFD at a key position: in every `Key:` occurrence a reader
            recognizes (a line's start or a ` \u00b7 ` segment's, each key the
            readers decide on: the comment fields, the done comment's
            `Merge SHA:` and `PR:`, a naming line's `Spec:` and `Plan:`),
            U+FFFD in place of the key's middle character (k_mid) and of its
            colon (k_colon)
  notes     a prose note after every deciding field's value, ` (operator
            note <w>)` before the segment's end, <w> U+FFFD (n_fffd), each
            control word (n_tr, n_el, n_de, n_math, n_lig) or the ASCII twin
            (n_twin); a path field takes no note (every word of its value is
            a path)
  rel       (the own dimension at every tracker identifier) a relation's,
            a child's, a parent's and the issue's own `identifier` in a
            Linear answer, and an owning script's answer that relays one
            (`tid` in its stub: epic-tree.sh epic-of and root-of)

Pre-PR r21 added four more (read inventory row 114), each the class of one
round-21 finding:

  words     an invocation text a script decides on (an argument after
            `--prompt`: successor.sh origin), word by word: a
            U+FFFD inserted at a word's middle (w_fffd), replacing its middle
            character (w_sub), a raw 0xFF byte there (w_ff); and each
            whitespace between two words that separates them replaced by an
            NBSP, U+2009 or U+3000 (w_nbsp, w_thin, w_ideo)
  near      a near-miss Authorized-by label (`Authorized---by:`, the
            register fixture's skipped entry): U+FFFD inserted in its
            separator run (nm_sep) or replacing its middle character (nm_sub)
  seps      Unicode whitespace around an id: the separator after an id
            field's colon (s_out_*), the spaces around a line's ` · `
            (s_dot_*), each replaced by an NBSP, U+2009 or U+3000; and the
            same character inside an id's code span (s_in_*)
  plain     an unparenthesized note after every field whose reader decides
            on a part of its value (a word, a count, an id, a source phrase,
            a pair, a lane): ` operator note <w>` before the segment's end,
            <w> U+FFFD (p_fffd), `Straße` (p_de) or the ASCII twin (p_twin)

Pre-PR r22 added three more (read inventory row 115), each the class of
one round-22 finding:

  breaks    the line break before a comment's key line (every key position
            a reader decides on, keys' keypos) replaced by a CR (b_cr), a
            CRLF (b_crlf), a U+2028 (b_ls) or a NEL (b_nel), the key spelled
            with U+FFFD (its middle character); and each break alone (bc_cr,
            bc_crlf, bc_ls, bc_nel), once per line
  jsep      a raw U+2028 (j_ls), U+2029 (j_ps) or NEL (j_nel) inside a JSON
            string under a prose key (a manifest row's result, a transcript
            row's content, an issue's description): raw in the document's
            bytes, never escaped
  envpath   a path environment input the entry is given (KPR_ROUTER_HOME,
            KPR_ROUTING_TABLE, KPR_TELEMETRY_HOME, CLAUDE_CONFIG_DIR,
            KPR_CLEAN_PARK_HOME) ending in a raw 0xFF byte (e_ff), a U+FFFD
            (e_fffd) or a cut character (e_cut, 0xC3)

Pre-PR r23 added two more (read inventory row 116), each the class of one
round-23 finding:

  dup       every JSON object member (each distinct key of every JSON
            document, its first occurrence) written twice, the earlier copy
            (the one json.loads drops) holding the value with a `\\udcff`
            escape (d_esc) or a U+FFFD (d_fffd) mid-string (the whole value,
            for one that is no string), or the same value (d_same, a clean
            duplicate)
  delim     a valid label holding a transport's delimiter, one more label
            beside each label (a Linear label node, an owning script's label
            answer line, a `--labels` list): `Stra\u00dfe, API` (x_comma),
            `API` + TAB + `v2` (x_tab), ` padded ` (x_pad), `cr` + CR +
            `label` (x_cr)

Pre-PR r24 added one more (read inventory row 117), the class of round
24's finding 2 (finding 1, the old runner's _jflag, was two new entries,
retired with the runner's launcher by KPR-869):

  gpath     a path git answers holding a line separator that is no LF, in
            an entry that builds its own repository (setup "git"): the run
            directory itself named `A` + <sep> + `Project`, so every path
            (the epic worktree, the child's registered worktree, every
            argument and file) holds it (gp_nel, gp_ls, gp_ps, gp_cr: NEL,
            U+2028, U+2029, CR); and an unrelated registered worktree whose
            path holds one, a LF included (gw_nel, gw_ls, gw_ps, gw_cr,
            gw_lf)

Pre-PR r25 added two more (read inventory row 118), each the class of one
round-25 finding:

  nul       a raw NUL byte inside a token: at every string position r17's
            faults reach except a prose one (a JSON key or string, a comment's
            header line, a `Field:` line, an id field's line, an owning
            script's answer line), in every document the entry reads through
            any transport: a Linear answer, an owning script's answer, a file,
            stdin (an argument, an environment value and a file name hold no
            NUL); finding 1: a shell capture's $(...) dropped the NUL, so
            `srid-m` NUL `e`, which the gate refuses, read as `srid-me`;
            pre-PR r26 adds jnul, the same NUL spelled with the JSON escape
            `\\u0000`, at the same positions of every JSON document (no
            JSON parser reads the raw byte, so r25's nul never reached a
            reader of one; finding 1: the short-cut's inline gate missed an
            escaped NUL in a nested key)
  glock     a lock reason (prose) in the worktree list git answers, in an
            entry that builds its own repository (setup "git"): an unrelated
            worktree locked with `operator note` + U+FFFD (gl_fffd),
            `Stra\u00dfe` (gl_de), the ASCII twin (gl_twin) or a LF inside it
            (gl_lf); the child's own worktree locked with U+FFFD (gc_fffd) or
            the twin (gc_twin); finding 2: the whole list was gated as one
            path, so the U+FFFD reason failed the merge read

Pre-PR r27 added two more (read inventory row 120), each the class of one
round-27 finding:

  ident     a record's identity damaged whole: every id position (a JSON
            `id` and every other id key, a tracker identifier, an id field
            of a comment, an id argument) replaced by the empty string
            (i_empty), a space (i_sp) or a tab (i_tab); finding 1: a
            matching make-up entry whose comment id was empty answered
            `absent`, a malformed identity read as evidence of absence
  ggram     a git answer outside git's grammar, in an entry that runs git on
            a repository of its own (setup "git" or "repo"): each git
            subcommand's answer (GIT_CMDS), at exit 0, with its final record
            terminator dropped (g_unterm), its last record cut in half and
            unterminated (g_cut), or an empty record before its final
            terminator (g_blank); finding 2: `?? .keepur/receipt.json`
            without its NUL read as a clean worktree

Pre-PR r28 extended ggram (read inventory row 121), the class of round
28's three findings: a git answer whose records each pass but whose whole
is not a valid answer of that command. Each is applied at one call at a
time (the clean run counts each subcommand's calls; a run per call), so a
re-read is reached apart from the first read:

  ggram     (r28) an answer at exit 0 emptied where the invocation requires
            a value (g_empty: a one-value answer, the worktree list, an
            `ls-remote --exit-code` match, a ref list a verifying read
            prints; never where empty is a valid answer of the command: a
            status, a diff, a plain ref list or ls-remote); a record set
            missing a required member (g_part: each worktree stanza without
            its `branch` or `detached`, each ls-remote row without its
            object id); each ref name the answer holds made a name git
            cannot hold (check-ref-format): `.lock` appended (g_rlock), a
            trailing `.` (g_rdot), `..` inside its last component
            (g_rdots), its last `/` doubled (g_rslash); finding 1: the
            local tip's re-read before the delete, empty at exit 0, passed
            the movement guard and the branch was deleted; finding 2: an
            incomplete stanza read as no worktree, step=done; finding 3: an
            ls-remote row naming `child.lock` read as "child gone"

Pre-PR r29 extended ggram again (read inventory row 122), the class of
round 29's two findings: the machine-token gate's faults inside git's
stdout, as bytes, each at one call at a time and judged fail closed:

  ggram     (r29) U+FFFD (g_rfffd) or a byte that does not decode (g_rff)
            inside every ref name the answer holds; U+FFFD (g_pfffd) or a
            byte that does not decode (g_pff) inside every path of a
            NUL-framed answer (worktree, status, diff, diff-tree); a raw NUL
            inside the first value of an answer that is not NUL-framed
            (g_nul); finding 1: a ref holding U+FFFD passed both r28 ref
            validators and the probe answered fact.branch=gone,
            fact.worktree=gone, step=done; finding 2: a tip answered `20
            hex` NUL `20 hex` passed after bash's $(...) dropped the NUL and
            the branch was deleted (cleaned, exit 0)

Pre-PR r30 added one more (read inventory row 123), the class of round 30's
finding:

  tdup      a text answer naming a singleton key twice, at every singleton
            key position of every text document an entry reads (an owning
            script's answer, a text file, stdin): each `key=value` line's key
            and each `key=value` pair inside a line, written again right
            after it (t_same), or a copy holding `none` before (t_first) or
            after (t_last) it; a key its reader declares repeatable
            (TEXT_REPEATABLE) is no singleton position; finding 1: a MODE
            answer holding an active fault pair and a later `faults=none`
            read as no fault in force, and select filled both lanes of the
            pair (the `epic-step.sh select (fault)` entry drives it)

Pre-PR r31 added two (read inventory row 124), the classes of round 31's
two findings:

  gtree     a path git answers outside git's tree-path grammar, at every
            path of every NUL-framed answer (worktree, status, diff,
            diff-tree), one call at a time: `../` before it (g_tdotdot), a
            leading `/` (g_tabs), `./` before it (g_tdot), its last `/`
            doubled (g_tdslash); finding 1: a second diff-tree read
            answering `../file` matched no path of the first and an
            unmerged addition read as contained (the `cleanup-branch.sh
            (squash, unmerged)` entry drives it: refused, exit 1, became
            cleaned, exit 0)
  tident    a `fact.*` identity of a text answer (FACT_ID_KEYS) replaced
            whole: empty (t_empty), a space (t_sp), a tab (t_tab), a space
            inside it (t_in); finding 2: `fact.entry=   ` and `fact.entry=e
            9` read as an entry by a truthiness check, and a matching
            --routed answered step=done

Pre-PR r32 added one (read inventory row 125), the class of round 32's
findings 2 and 5, and the valid-output controls finding 4 lacked:

  gomit     a git answer missing one well-formed record, at every
            diff-tree, status and ls-files answer: its first record
            (g_omit) or its last (g_omitl, two or more), one call at a time,
            or its last at every call (g_omitall, so a re-read sees the same
            omission); finding 2: a diff-tree answer without the unmerged
            addition's record read as contained and cleanup-branch.sh
            deleted the work; finding 5: a status answer without the dirty
            record read clean (the `(untracked dir)` and `epic-step.sh merge
            (nested repo)` entries drive it). ggram also reaches ls-files,
            the second read's untracked list.
  controls  (entries, not a fault) git's own answers for untracked content
            must still read, as themselves (an entry's expect_rc and
            expect_in on the clean run): `cleanup-branch.sh (nested repo)`
            (`?? nested/`, refused, exit 1), `(untracked dir)` (refused),
            `(receipt-cache repo)` (`?? .keepur/x/`, cleaned) and
            `epic-step.sh merge (nested repo)` (fact.worktree-clean=no);
            finding 4: r31 answered exit 2 for each

and the rule each run is held to:

  - ff and esc (not text) must fail closed in every document, at every
    position: the gate refuses them document-wide; the clean answer is a
    violation (r18 finding 1: a receipt the gate refused was checked anyway),
    except in a document the entry never reads (UNREAD, by name and reason);
  - at a prose position, fffd must answer exactly as the clean fixture does
    (the injected text removed from the answer where the entry echoes it): a
    failure is a violation (r18 finding 3);
  - every control must answer exactly as its ASCII twin does (r19 finding
    3: a `Stra\u00dfe` label, a `stra\u00dfe` key and a path holding the word
    were refused where their ASCII twins read), and at a prose, label or path
    position the twin itself as the clean fixture does (the injection is
    neutral there by construction); a twin elsewhere that departs from the
    clean answer (a reader strict about a note or an unknown key, in any
    script) is counted as shape-strict, never a violation by itself;
  - a whitespace own injection inside the code span of an id field every
    template fills with one id (Session run id, Run id, Launch id, Ticket,
    Child branch, Merge SHA) in a comment of a known species must fail
    closed, wherever it sits (r19 finding 1: `` `srid-me ` `` in a checkpoint
    and a brief read as the own run, adopt answered as the clean fixture did;
    the gate reads those ids by the one id rule);
  - (r20) every own injection at a tracker identifier (a Linear answer's
    `identifier`, a `tid` stub answer) must fail closed (finding 1: a
    blocker `KPR-2?` matched no child and fell out of the dependency
    graph); U+FFFD at a key position a known species' readers decide on, or
    at the done comment's keys in any comment, must fail closed, and at a
    naming key fail closed or answer as the clean fixture does, whose newer
    naming line holds the pair (finding 2: `Sp` + U+FFFD + `c:` was prose,
    the newer spec omitted, both lanes filled); every note answers exactly
    as its ASCII twin note does (finding 3: a note's U+FFFD failed the
    register read where the ASCII note read);
  - (r21) w_ff anywhere in an invocation text fails closed; w_fffd and
    w_sub fail closed at a word the entry decides on (its `words`: the
    rule-coherence token, its key and outcome, the runner's line) and answer
    as the clean fixture at every other word (prose); a separator replaced
    by Unicode whitespace answers as the clean fixture; U+FFFD in a near-miss
    label fails closed in an entry that reads the MODE family (`near`); an
    id's separators of any whitespace kind (s_out, s_dot) answer as the clean
    fixture, and whitespace inside an id span (s_in) fails closed where an
    own whitespace injection must; every plain note answers exactly as its
    ASCII twin plain note does;
  - (r22) a key spelled with U+FFFD after any line break fails closed, and
    every line break alone answers as the clean fixture (the readers and the
    gate frame lines alike); a raw line separator inside a JSON prose string
    answers as the clean fixture (a JSONL row ends at LF alone); a path
    environment input that does not read fails closed where the entry
    decides on that path (ENV_DECIDED), and fails closed or answers as the
    clean fixture where it only writes there;
  - (r25) a raw NUL inside a token fails closed in every document, whatever
    transport carries it (finding 1), except in a document the entry never
    reads (UNREAD) and in a transcript's final row (an entry's `torn_final`:
    context-size.sh reads a final row that does not parse as a torn write,
    decided by its complete fields alone, r13), where the clean answer is
    also right; a lock reason holding any valid Unicode (glock) answers as
    the clean fixture (finding 2: each attribute of git's answer by its kind);
  - (r26) an escaped NUL (jnul) is judged by position, as U+FFFD is: fail
    closed at a deciding position (an entry's `decides`; the short-cut's
    observation store, every member of it), else fail closed or the clean
    answer; the short-cut is driven over a spaced store too (one observation
    two minutes old), so a damaged member that decides changes its answer;
  - (r24) a path git answers holding any line separator (gpath) answers
    as the clean fixture: git's porcelain answers are read NUL-delimited, each
    path verbatim (finding 2: worktree_of framed `worktree list --porcelain`
    with str.splitlines, so a NEL or U+2028 in any registered worktree's path
    failed the merge read, exit 2);
  - (r23) a JSON member written twice fails closed in every document, the
    clean duplicate included (no writer of a document read here writes a
    name twice; a value picked from the two is no read), except in a document
    the entry never reads (UNREAD); a label holding a transport's delimiter
    answers as the clean fixture (an unrelated valid label);
  - (r27) an ident injection fails closed at a record's identity: a JSON
    `id`, a tracker identifier in a Linear or an owning script's answer, an
    id field of a known species' comment, a deciding position; elsewhere (an
    id key nothing selects by, a local record's ticket reference, a prose
    comment's id-like field, an argument) fail closed or the clean answer.
    (r30) a tdup injection fails closed, the clean duplicate included,
    except in a document the entry never reads (UNREAD); (r31) so does a
    tident injection; a gtree fault is one of ggram's (below);
    (r28) g_empty, g_part and each malformed ref name, (r29) each
    gate fault inside git's stdout (g_rfffd, g_rff, g_pfffd, g_pff,
    g_nul) and (r31) each tree-path fault (gtree), fail closed wherever they apply, except at an answer the entry never reads
    (git_unread), where the clean answer is also right. (r32) A gomit
    injection fails closed or answers as the clean fixture (an omitted
    record that changes nothing, or one an independent read sees).
    A ggram fault fails closed at every record-framed answer (status,
    worktree list, for-each-ref, diff, diff-tree, ls-remote, show-ref); at a
    one-value answer (rev-parse, merge-base, config, remote) g_cut (a torn
    value) fails closed and the others fail closed or answer as the clean
    fixture (a shell capture drops the final LF; the value is whole);
  - at a deciding position (an entry's `decides`: a field whose value the
    answer turns on, an ownership id that excludes a worker), fffd and every
    own injection must fail closed (r18 finding 2: `KPR-12 ` read as a
    sibling's ticket answered as the clean fixture did);
  - anywhere else: fail closed (the entry point's documented failure exit, or
    its unknown / unavailable answer) or answer exactly as the clean fixture.

Any other answer is a violation. Pinned readers are the expected exceptions,
listed by name in EXPECTED: an entry or document they own may answer
otherwise, and the count is reported (the owed fail-open), never a failure.

  python3 test-read-gate-matrix.py [--src <scripts dir>] [--only <entry,...> [--exact]] [--jobs <n>] [--list] [--show <n>]
                                   [--dims r17,controls,own,keys,notes,words,near,seps,plain,breaks,jsep,envpath,dup,delim,
                                           gpath,nul,glock,ident,ggram,tdup,gtree,tident,gomit]

--src runs the matrix over another copy of the scripts: the r17 proof ran it
over a scratch copy of the scripts at a2f68a74, the r18 proof over one at
e6d27213, the r19 proof over one at a1dd1e01, the r20 proof over one at
aa156c94, the r21 proof over one at 259a36ba, the r22 proof over one at
e10ed0aa, the r23 proof over one at 4e1459dc, the r24 proof over one at
3d5956a5, the r25 proof over one at f8c6b733, the r26 proof over one at
bbc43c1e, the r27 proof over one at d60075ee, the r28 proof over one at
b67609fa, the r29 proof over one at 8add96dd, the r30 proof over one at
6f033afc, the r31 proof over one at 22794d09, the r32 proof over one at
751cf3c5, where it must fail on each round's findings. The file is also its
own injector (--inject linear|stub|git <run dir> ...): the shims call it, through the
launcher read-gate-matrix-inject.py beside it (KPR-939: a bytecode-cached import of this file, without
the interpreter's site hook), for linear_gql, for each stubbed owning script and for git.
"""
import copy
import datetime
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
FAKE = os.path.join(HERE, "fixtures", "fake-linear-tree.py")
SENT = ""
R17 = ("ff", "esc", "fffd")  # r19: r17's lookalike fault dropped (Driver Ruling 9)
NONTEXT = ("ff", "esc")
RAW = {"ff": b"\xff", "esc": b"\\udcff", "fffd": "\ufffd".encode("utf-8")}
# Pre-PR r18 (c), widened r19: valid Unicode at every string position, each
# word beside its ASCII twin; `mix` (the five joined) at a token position.
WORDS = {"tr": "\u00e7al\u0131\u015ft\u0131r", "el": "\u03b1x", "de": "Stra\u00dfe", "math": "\U0001d44e\U0001d465",
         "lig": "\ufb02ag"}
TWIN = "Zqx"
CONTROLS = dict(WORDS, mix=" ".join(WORDS.values()), twin=TWIN)
# The roles a word (or the twin) is injected at; at NEUTRAL ones the
# injection cannot change the answer (the twin must answer as the clean
# fixture); every other string takes `mix` and the twin, compared.
NEUTRAL = ("prose", "label", "labels", "path")
WORD_ROLES = NEUTRAL + ("addkey", "idfield", "tidfield", "gidfield")
# Pre-PR r18 (b): malformed ownership, injected into id positions only.
OWN = ("sp_tail", "sp_head", "qmark", "lower", "digit")
# Pre-PR r20: U+FFFD at a key position (finding 2), a note after a deciding
# value (finding 3).
FFFD_CH = chr(0xFFFD)
KEY_FAULTS = ("k_mid", "k_colon")
NOTES = dict({"n_fffd": FFFD_CH}, **{"n_" + k: v for k, v in WORDS.items()}, n_twin=TWIN)
# Pre-PR r21: an invocation text word by word (finding 1), a near-miss label
# (finding 2), Unicode whitespace around an id (finding 3), a plain note
# (finding 4).
UWS = {"nbsp": "\u00a0", "thin": "\u2009", "ideo": "\u3000"}
WORD_FAULTS = ("w_fffd", "w_sub", "w_ff")
WSEP_FAULTS = tuple("w_" + k for k in UWS)
NEAR_FAULTS = ("nm_sep", "nm_sub")
S_OUT, S_IN, S_DOT = (tuple(p + k for k in UWS) for p in ("s_out_", "s_in_", "s_dot_"))
PLAIN = {"p_fffd": FFFD_CH, "p_de": WORDS["de"], "p_twin": TWIN}
RAW["w_ff"] = b"\xff"
FAULTS = R17 + tuple(CONTROLS) + OWN + KEY_FAULTS + tuple(NOTES) + WORD_FAULTS + WSEP_FAULTS + NEAR_FAULTS + S_OUT + S_IN \
    + S_DOT + tuple(PLAIN)
R21_FAULTS = WORD_FAULTS + WSEP_FAULTS + NEAR_FAULTS + S_OUT + S_IN + S_DOT + tuple(PLAIN)
# Pre-PR r22: a line break before a damaged key (finding 1), a raw line
# separator inside a JSON prose string (finding 3), a path environment input
# that does not read (finding 2).
BREAK_CH = {"cr": "\r", "crlf": "\r\n", "ls": "\u2028", "nel": "\x85"}
BREAK_FAULTS = tuple("b_" + k for k in BREAK_CH)
BREAK_CONTROLS = tuple("bc_" + k for k in BREAK_CH)
JSEP = {"j_ls": "\u2028", "j_ps": "\u2029", "j_nel": "\x85"}
RAW.update((k, v.encode("utf-8")) for k, v in JSEP.items())
ENV_RAW = {"e_ff": b"\xff", "e_fffd": "\ufffd".encode("utf-8"), "e_cut": b"\xc3"}
ENV_FAULTS = tuple(ENV_RAW)
# The path environment inputs an entry decides on (an existence or a read);
# KPR_TELEMETRY_HOME is written only (a row appended, never read back).
ENV_DECIDED = ("KPR_ROUTER_HOME", "KPR_ROUTING_TABLE", "CLAUDE_CONFIG_DIR", "KPR_CLEAN_PARK_HOME")
R22_FAULTS = BREAK_FAULTS + BREAK_CONTROLS + tuple(JSEP) + ENV_FAULTS
FAULTS += R22_FAULTS
# Pre-PR r23: a JSON member written twice, its earlier (overwritten) value
# damaged or the same (finding 1); a valid label holding a transport's
# delimiter (finding 2).
DUP_FAULTS = ("d_esc", "d_fffd", "d_same")
DUPK = "\ue001"  # the placeholder name of the earlier member, renamed to the member's own name in the bytes
RAW.update(d_esc=b"\\udcff", d_fffd="\ufffd".encode("utf-8"))
DELIM = {"x_comma": "Stra\u00dfe, API", "x_tab": "API\tv2", "x_pad": " padded ", "x_cr": "cr\rlabel"}
R23_FAULTS = DUP_FAULTS + tuple(DELIM)
FAULTS += R23_FAULTS
# Pre-PR r24: a path git answers holding a line separator (finding 2): the
# run directory holding it (every path), or an unrelated registered worktree.
GSEP = {"nel": "\x85", "ls": "\u2028", "ps": "\u2029", "cr": "\r"}
GP_FAULTS = tuple("gp_" + k for k in GSEP)
GW_SEP = dict(GSEP, lf="\n")
GW_FAULTS = tuple("gw_" + k for k in GW_SEP)
R24_FAULTS = GP_FAULTS + GW_FAULTS
FAULTS += R24_FAULTS
# Pre-PR r25: a raw NUL inside a token (finding 1: a shell transport dropped
# it), and a lock reason, prose, in the worktree list git answers (finding 2).
# Pre-PR r26: the NUL a JSON document spells with the escape `\u0000` (jnul),
# beside r25's raw byte (nul, which no JSON parser reads, so it never reached
# a reader of a JSON document): json.loads hands the reader a NUL in that key
# or string, and the short-cut's inline copy of the gate, which validated a
# json.dumps re-encoding, missed it in a nested key (finding 1). An escape
# means nothing in text, an argument or a file name: JSON documents only.
NUL_FAULTS = ("nul", "jnul")
RAW["nul"] = b"\x00"
RAW["jnul"] = b"\\u0000"
GLOCK = {"gl_fffd": ("other", "operator note \ufffd"), "gl_de": ("other", "operator note Stra\u00dfe"),
         "gl_twin": ("other", "operator note " + TWIN), "gl_lf": ("other", "operator\nnote"),
         "gc_fffd": ("child", "operator note \ufffd"), "gc_twin": ("child", "operator note " + TWIN)}
GL_FAULTS = tuple(GLOCK)
FAULTS += NUL_FAULTS + GL_FAULTS
# Pre-PR r27: a record identity damaged whole (finding 1), a git answer
# outside git's grammar (finding 2).
IDENT = {"i_empty": "", "i_sp": " ", "i_tab": "\t"}
ID_FAULTS = tuple(IDENT)
GG_FAULTS = ("g_unterm", "g_cut", "g_blank")
# Pre-PR r28: applied one call at a time (GG_NTH), each judged fail closed.
GG_REFS = {"g_rlock": lambda r: r + b".lock", "g_rdot": lambda r: r + b".",
           "g_rdots": lambda r: r[:r.rfind(b"/") + 2] + b".." + r[r.rfind(b"/") + 2:],
           "g_rslash": lambda r: r[:r.rfind(b"/")] + b"/" + r[r.rfind(b"/"):]}
# Pre-PR r29: the machine-token gate's faults inside git's stdout, as bytes,
# one call at a time: U+FFFD or a byte that does not decode inside a ref name
# (beside its last character), or inside a path (a worktree, status, diff or
# diff-tree path); a raw NUL inside the first value of an answer that is not
# NUL-framed (no `-z`: there a NUL is a record boundary, never inside a value).
GG_REFS.update({"g_rfffd": lambda r: r[:-1] + "\ufffd".encode("utf-8") + r[-1:],
                "g_rff": lambda r: r[:-1] + b"\xff" + r[-1:]})
GG_PATHS = {"g_pfffd": "\ufffd".encode("utf-8"), "g_pff": b"\xff"}
GG_NTH = ("g_empty", "g_part") + tuple(GG_REFS) + tuple(GG_PATHS) + ("g_nul",)
GG_FAULTS += GG_NTH
GIT_CMDS = ("status", "worktree", "for-each-ref", "diff", "diff-tree", "ls-remote", "show-ref", "rev-parse",
            "merge-base", "config", "remote")
GIT_ONE_VALUE = ("rev-parse", "merge-base", "config", "remote")
FAULTS += ID_FAULTS + GG_FAULTS
DIMS = {"r17": R17, "controls": tuple(CONTROLS), "own": OWN, "keys": KEY_FAULTS, "notes": tuple(NOTES),
        "words": WORD_FAULTS + WSEP_FAULTS, "near": NEAR_FAULTS, "seps": S_OUT + S_IN + S_DOT, "plain": tuple(PLAIN),
        "breaks": BREAK_FAULTS + BREAK_CONTROLS, "jsep": tuple(JSEP), "envpath": ENV_FAULTS,
        "dup": DUP_FAULTS, "delim": tuple(DELIM), "gpath": R24_FAULTS, "nul": NUL_FAULTS, "glock": GL_FAULTS,
        "ident": ID_FAULTS, "ggram": GG_FAULTS}
# Pre-PR r30 (finding 1): a text answer naming a singleton key twice, at
# every `key=value` position of every text document an entry reads: each
# line's own key (KV_LINE) and each `key=value` pair inside a line
# (KV_PAIR: dormant's `actor=`, a capacity row's `gate=`), written again
# right after it (t_same), or a copy holding `none` before (t_first) or after
# (t_last) it. A key a reader declares repeatable (TEXT_REPEATABLE: the merge
# gate's `reason=`, a capacity `park=` row, an attempts `attempt=` row) is no
# singleton position.
TDUP_FAULTS = ("t_same", "t_first", "t_last")
TEXT_REPEATABLE = ("reason", "park", "attempt")
KV_LINE = re.compile(r"([a-z][a-z0-9.-]*)=(.*)")
KV_PAIR = re.compile(r"(?:(?<=\s)|^)([a-z][a-z0-9.-]*)=(\S*)")
FAULTS += TDUP_FAULTS
DIMS["tdup"] = TDUP_FAULTS
# Pre-PR r31 (finding 1): a path git answers outside git's tree-path grammar,
# at every path of every NUL-framed answer (worktree, status, diff,
# diff-tree), one call at a time (GG_NTH), each judged fail closed: `../`
# before it (g_tdotdot), a leading `/` (g_tabs), `./` before it (g_tdot), its
# last `/` doubled, or `bad//` before a one-component path (g_tdslash). A
# worktree's absolute path takes the same faults (`../` or `./` makes it
# relative, a leading or doubled `/` an empty component).
GG_TREE = {"g_tdotdot": lambda p: b"../" + p, "g_tabs": lambda p: b"/" + p, "g_tdot": lambda p: b"./" + p,
           "g_tdslash": lambda p: (p[:p.rfind(b"/")] + b"/" + p[p.rfind(b"/"):]) if b"/" in p else b"bad//" + p}
GT_FAULTS = tuple(GG_TREE)
GG_NTH += GT_FAULTS
GG_FAULTS += GT_FAULTS
FAULTS += GT_FAULTS
DIMS["gtree"] = GT_FAULTS
# Pre-PR r31 (finding 2): an identity damaged at every `fact.*` id position of
# a text answer (FACT_ID_KEYS: each `key=value` line whose value is an id, a
# SHA list or an owner/name), its value replaced whole: empty (t_empty), a
# space (t_sp), a tab (t_tab), or a space inside it (t_in: `e9` read `e 9`);
# each judged fail closed (a truthiness check read `fact.entry=   ` and
# `fact.entry=e 9`, beside a matching --routed, as an entry: step=done).
TID = {"t_empty": lambda v: "", "t_sp": lambda v: " ", "t_tab": lambda v: "\t",
       "t_in": lambda v: v[:1] + " " + v[1:] if len(v) >= 2 else None}
TID_FAULTS = tuple(TID)
FACT_ID_KEYS = ("fact.entry", "fact.repository", "fact.unregistered", "fact.unresolved", "fact.merge-sha", "fact.pr-head",
                "fact.epic-head", "fact.child-head", "fact.child-ref", "fact.pr", "fact.pr-url", "fact.epic", "fact.base",
                "fact.root-head", "fact.subepic-head", "fact.sync-merge-base")
FAULTS += TID_FAULTS
DIMS["tident"] = TID_FAULTS
# Pre-PR r32 (findings 2 and 5): a git answer missing one well-formed record,
# at every diff-tree, status and ls-files answer, one call at a time
# (GG_NTH): its first record (g_omit) or its last (g_omitl, an answer of two
# or more) dropped whole (a rename's or copy's source with it), or the last
# record dropped at every call of the subcommand (g_omitall: a re-read made
# to catch a change, cleanup-branch.sh's status before the forced removal,
# sees the same omission); judged fail
# closed or the clean answer (an omission no other read can see is the clean
# answer only where the omitted record changes nothing): r32's repro, a
# diff-tree answer without the unmerged addition's record, deleted the
# unmerged work; a status answer without the dirty record force-removed it.
OMIT_FAULTS = ("g_omit", "g_omitl", "g_omitall")
OMIT_CMDS = ("diff-tree", "status", "ls-files")
GG_NTH += OMIT_FAULTS[:2]
GG_FAULTS += OMIT_FAULTS
FAULTS += OMIT_FAULTS
DIMS["gomit"] = OMIT_FAULTS
# Pre-PR r32 (finding 5): the second read's untracked list is a git answer
# every ggram fault reaches.
GIT_CMDS += ("ls-files",)
# The keys the readers decide on (the matrix's own list, pre-PR r20): a known
# species' fields, the done comment's (any comment), a naming line's; the
# path fields take no note.
FIELD_KEYS = ("Exit state", "Action", "Cause", "Last completed seam", "Mode", "Authorized-by", "Ticket / lane",
              "Exited at", "Claimed at", "Acquired at", "Refreshed at", "Released at", "Lease window", "Host",
              "Boundary", "Kind", "Concurrency", "Context-park", "Fault", "Gate", "PR", "Session run id", "Run id",
              "Launch id", "Ticket", "Child", "Child branch", "Merge SHA", "Predicted surface", "Predicted Surface",
              "Shared files", "Coverage record")
ANY_KEYS = ("Merge SHA", "PR")
NAMING_KEYS = ("Spec", "Plan")
PATH_FIELD_KEYS = ("Predicted surface", "Predicted Surface", "Shared files", "Coverage record")
# Pre-PR r21 (class 4): the fields whose reader decides on a part of the value
# (a word, a count, an id, a source phrase, a pair, a lane); a plain note
# after that part is prose. The done comment's PR (no species) is its first word.
PLAIN_KEYS = ("Cause", "Last completed seam", "Mode", "Gate", "Concurrency", "Context-park", "Authorized-by", "Fault",
              "Ticket / lane", "Session run id", "Run id", "Launch id", "Ticket", "Child", "Child branch", "Merge SHA", "PR")
# The near-miss Authorized-by label (pre-PR r21, finding 2), the matrix's own reading.
NEAR_AT = re.compile(r"(?i)authori[sz]ed[\s_-]*by")
# (a key, then its colon; or, the Ready To Implement surface line's form, a
# parenthesized note before it)
KEY_AT = re.compile(r"(?:^|(?<=\u00b7))\s*(?:[-*+]\s+)?(?:\*\*)?(%s)(?:\*\*)?(?: \([^)\n]*\))?:"
                    % "|".join(re.escape(k) for k in sorted(set(FIELD_KEYS + NAMING_KEYS), key=len, reverse=True)))
# The spellings an answer may echo an injected value in: as written, and as
# JSON escapes it (ASCII-escaped or not).
ECHO_FORMS = (lambda s: s, lambda s: json.dumps(s)[1:-1], lambda s: json.dumps(s, ensure_ascii=False)[1:-1])
FIELD = re.compile(r"\s*(?:[-*+]\s+)?(?:\*\*)?([A-Za-z][A-Za-z0-9 /_-]*?)(?:\*\*)?:")
# A target's role (pre-PR r18), the matrix's own reading, independent of the
# gate's: a JSON string under PROSE_KEYS is prose; under ID_KEYS an id; a
# `body` string is a comment, by line (its header line, a `Field:` line, an
# id field's line, or prose); a text document opening `#` is a comment body.
PROSE_KEYS = frozenset(("brief", "brief_body", "evidence", "result", "error", "content", "text", "description",
                        "title"))
TICKET_KEYS = frozenset(("ticket", "ticket_id", "epic_id", "identifier"))
ID_KEYS = frozenset(("worker_id", "worker", "agent_id", "session_id", "native_session_id", "claim_id", "ticket_claim_id",
                     "id", "run")) | TICKET_KEYS
TICKET_FIELDS = ("Ticket", "Child", "Ticket / lane")
ID_FIELDS = ("Session run id", "Run id", "Launch id", "Child branch", "Merge SHA") + TICKET_FIELDS
# Pre-PR r19 (finding 1): the id fields every template fills with one id, in a
# comment of a known species (the matrix's own list of the fixtures' headers):
# whitespace inside such an id's code span must fail closed wherever it sits.
GATE_ID_FIELDS = ("Session run id", "Run id", "Launch id", "Ticket", "Child branch", "Merge SHA")
SPECIES = ("# Ticket Claim", "# Continuation Brief", "# Lane Checkpoint", "# Decision Register Entry", "# Driver Claim",
           "# Ready To Implement", "# Child PR Ready", "# Spec Ready", "# Spec Reviewing")  # r20: the naming gates
TICKET_FLAGS = ("--ticket",)
ID_FLAGS = ("--run", "--session", "--worker-id", "--agent-id", "--foreign") + TICKET_FLAGS
SPACE_OPS = ("sp_tail", "sp_head")
PROSE_FLAGS = ("--result",)
PROMPT_FLAGS = ("--prompt",)  # pre-PR r21: an invocation text, injected word by word
LABEL_FLAGS = ("--labels",)  # pre-PR r19: a label list, a control is one more label
TICKET_ARG = re.compile(r"[A-Z][A-Z0-9]*-[0-9]+")

# The expected exceptions: pinned readers whose fail-open is owed (read
# inventory rows 109a and 110). An entry or a document names its pin by key.
EXPECTED = {
    "DECISION 8": "driver-claim.sh status/acquire/verify/release: their claim reads take RESP through os.environ "
                  "and json.loads (ruling 0c1756bb item 6, row 73)",
    "DECISION 9": "the Regression Surface's readers: epic-tree.sh, the plain pager linear_issue_comments (q31), "
                  "tree-step.sh, tree-write.sh and D99",
    "DECISION 3": "context-size.sh's size reading (KPR-773, ruling 0c1756bb item 5): glob discovery and a decode "
                  "with replacement",
    "q38": "reap-workers.sh's output-file tail: the verdict reads only ASCII substrings, and a live worker's torn "
           "final write must never be a failed read",
    "capacity-signature": "ai-dispatch.sh's capacity-signature line, byte-identical (Regression Surface): it reads a "
                          "provider CLI's stderr; not driven here",
    "route-lines": "ai-dispatch.sh --print-route's route lines, unchanged (Regression Surface): an echo of the table; "
                   "only the short-cut line is compared",
    "unread": "a document the entry never reads (an Entry's `unread`, each with its reason): ff and esc there may "
              "answer as the clean fixture does",
}


# --- documents, targets and faults (shared by the matrix and the injector) ------
# A target is (path, sub, line, reg, role): sub `key` (a JSON key), `str` (a
# whole string), `line` (one line of a multi-line string), or, for the
# controls only (pre-PR r19), `addkey` (an extra key in the object at path),
# `addlabel` (an extra label node beside the list item at path) and `addline`
# (an extra line in a label answer). reg is unused since r19 (it held r17's
# lookalike span).

def line_role(l, first, species=False):
    """A comment body line's role: its header line, an id field's line
    (gidfield: one of GATE_ID_FIELDS in a comment of a known species, pre-PR
    r19; tidfield a ticket field; idfield any other id field), any other
    `Field:` line, or prose."""
    if first and l.lstrip().startswith("#"):
        return "header"
    m = FIELD.match(l)
    if m:
        name = m.group(1)
        if name not in ID_FIELDS:
            return "field"
        if species and name in GATE_ID_FIELDS:
            return "gidfield"
        return "tidfield" if name in TICKET_FIELDS else "idfield"
    return "prose"


def key_spots(l, species):
    """Pre-PR r20: the key occurrences on a comment line the readers decide
    on, (index, role): `keypos` a known species' field or the done comment's
    key in any comment (U+FFFD there must fail closed), `namekey` a naming
    key in a known species (closed or the clean answer)."""
    out = []
    for j, m in enumerate(KEY_AT.finditer(l)):
        k = m.group(1)
        if species and k in NAMING_KEYS:
            out.append((j, "namekey"))
        elif (species and k in FIELD_KEYS) or (not species and k in ANY_KEYS):
            out.append((j, "keypos"))
    return out


def str_targets(s, label=False, role="token"):
    """(sub, line, region, role) for a string of <role> (token, id, prose, or
    body: a comment body, each line by line_role; pre-PR r20, and each key
    occurrence on it, region ("key", <index>))."""
    lines = s.split("\n")
    first = next((i for i, l in enumerate(lines) if l.strip()), None)
    species = role == "body" and first is not None and lines[first].lstrip().startswith(SPECIES)
    if len(lines) == 1:
        out = [("str", None, None, line_role(s, True, species) if role == "body" else role)]
        if role == "body":
            out += [("str", None, ("key", j), r) for j, r in key_spots(s, species)]
            out += [("str", None, reg, r) for reg, r in r21_spots(s, True, species)]
    else:
        out = [("line", i, None, line_role(l, i == first, species) if role == "body" else role)
               for i, l in enumerate(lines) if l.strip()]
        if role == "body":
            out += [("line", i, ("key", j), r) for i, l in enumerate(lines) if l.strip() for j, r in key_spots(l, species)]
            out += [("line", i, reg, r) for i, l in enumerate(lines) if l.strip()
                    for reg, r in r21_spots(l, i == first, species)]
    if label:
        out.append(("addline", None, None, "label"))  # an owning script's label answer: one more label
    return out


def r21_spots(l, first, species):
    """Pre-PR r21: a comment line's near-miss labels (region ("near", j), role
    nearkey: not the exact `Authorized-by:` key, which keys covers), its id
    separators (("sp",), the line's id role) and its ` \u00b7 ` (("dot",),
    the line's role)."""
    out = [(("near", j), "nearkey") for j, m in enumerate(NEAR_AT.finditer(l))
           if l[m.start():m.end() + 1] != "Authorized-by:"]
    r = line_role(l, first, species)
    if r in ("idfield", "tidfield", "gidfield"):
        out.append((("sp",), r))
    if " \u00b7 " in l and r != "header":
        out.append((("dot",), r))
    return out


def key_role(key):
    return ("body" if key == "body" else "prose" if key in PROSE_KEYS else "tid" if key in TICKET_KEYS
            else "id" if key in ID_KEYS else "token")


def json_targets(value):
    """(path, sub, line, region, role): each distinct key once (its first
    occurrence), each string, each non-blank line of a multi-line string;
    and for the controls (pre-PR r19) one extra key per distinct object
    shape, and one extra label beside each label node (a `name` string in an
    object that is a list item)."""
    out, keys, shapes = [], set(), set()

    def walk(v, path, key):
        if isinstance(v, dict):
            shape = tuple(sorted(v))
            if shape not in shapes:
                shapes.add(shape)
                out.append((path, "addkey", None, None, "addkey"))
            if isinstance(v.get("name"), str) and path and isinstance(path[-1], int):
                out.append((path, "addlabel", None, None, "label"))
            for k, x in v.items():
                if k not in keys:
                    keys.add(k)
                    out.append((path + (k,), "key", None, None, "key"))
                walk(x, path + (k,), k)
        elif isinstance(v, list):
            for i, x in enumerate(v):
                walk(x, path + (i,), key)
        elif isinstance(v, str):
            out.extend((path, sub, line, reg, role) for sub, line, reg, role
                       in str_targets(v, False, key_role(key)))
    walk(value, (), None)
    return out


def text_targets(s, label=False, role=None):
    # pre-PR r20: a stub flagged `tid` answers one tracker identifier (role tid)
    role = role or ("body" if s.lstrip().startswith("#") else "tid" if label == "tid" else "token")
    out = [((), sub, line, reg, r) for sub, line, reg, r in str_targets(s, label is True, role)]
    if role == "token":
        out += kv_spots(s)  # pre-PR r30: each singleton key of a `key=value` answer
        out += kvid_spots(s)  # pre-PR r31: each `fact.*` id position
    return out


def kvid_spots(s):
    """Pre-PR r31: a text answer's `fact.*` id positions, ((), sub, line,
    ("kvid",), "kvid"): each line that is one `key=value` whose key is in
    FACT_ID_KEYS."""
    multi = "\n" in s
    return [((), *(("line", i) if multi else ("str", None)), ("kvid",), "kvid")
            for i, l in enumerate(s.split("\n")) if (KV_LINE.fullmatch(l) or [None, None])[1] in FACT_ID_KEYS]


def kv_spots(s):
    """Pre-PR r30: a text answer's singleton key positions, ((), sub, line,
    ("kv", "line" | <pair index>), "kvkey"): each line that is one
    `key=value` (its key outside TEXT_REPEATABLE), and each `key=value` pair
    inside a line other than the line's own key."""
    out = []
    multi = "\n" in s
    for i, l in enumerate(s.split("\n")):
        sub, line = ("line", i) if multi else ("str", None)
        m = KV_LINE.fullmatch(l)
        if m and m.group(1) not in TEXT_REPEATABLE:
            out.append(((), sub, line, ("kv", "line"), "kvkey"))
        for j, p in enumerate(KV_PAIR.finditer(l)):
            if not (j == 0 and m) and p.group(1) not in TEXT_REPEATABLE:
                out.append(((), sub, line, ("kv", j), "kvkey"))
    return out


def kv_dup(t, reg, fault):
    """Pre-PR r30: <t> (one line of a text answer) with the singleton key at
    <reg> named twice: the line again after it (or the pair again beside
    it), or a copy holding `none` before or after it."""
    if reg[1] == "line":
        other = KV_LINE.fullmatch(t).group(1) + "=none"
        return {"t_same": t + "\n" + t, "t_first": other + "\n" + t, "t_last": t + "\n" + other}[fault]
    p = list(KV_PAIR.finditer(t))[reg[1]]
    tok, other = p.group(0), p.group(1) + "=none"
    return t[:p.start()] + {"t_same": tok + " " + tok, "t_first": other + " " + tok,
                            "t_last": tok + " " + other}[fault] + t[p.end():]


def id_span(line):
    """An id field line's id: its first code span, else its value's first word."""
    return re.search(r"`([^`]+)`", line) or re.search(r":\s*(\S+)", line)


def in_span(line):
    """The id field line's id is written in a code span (pre-PR r19: only
    there is whitespace the id's own; a plain value is delimited by it)."""
    m = id_span(line)
    return bool(m) and m.start(1) > 0 and line[m.start(1) - 1] == "`"


def neighbour(t, w):
    """<t> (an id field line) with a note holding <w> right after its id."""
    m = re.search(r"`[^`]+`", t) or re.search(r":\s*\S+", t)
    return None if m is None else t[:m.end()] + " (" + w + ")" + t[m.end():]


def own(v, op):
    """A malformed spelling of the id <v> (pre-PR r18, b), or None."""
    if op == "sp_tail":
        return v + " "
    if op == "sp_head":
        return " " + v
    if op == "qmark":
        return v + "?"
    if op == "lower":
        return v.lower() if v.lower() != v else None
    i = max((i for i, c in enumerate(v) if c in "0123456789"), default=None)
    return None if i is None else v[:i] + "٢" + v[i + 1:]


def key_mutate(t, reg, fault, role):
    """Pre-PR r20: <t> with the key occurrence reg[1] spelled with U+FFFD (its
    middle character, or its colon), or a note after its value (before its
    segment's end); None where the fault does not apply."""
    m = list(KEY_AT.finditer(t))[reg[1]]
    k0, k1 = m.span(1)
    if fault == "k_mid":
        i = k0 + (k1 - k0) // 2
        return t[:i] + FFFD_CH + t[i + 1:]
    if fault == "k_colon":
        c = t.index(":", k1)
        return t[:c] + FFFD_CH + t[c + 1:]
    if fault in NOTES and role == "keypos" and m.group(1) not in PATH_FIELD_KEYS:
        nxt = t.find("\u00b7", m.end())
        end = len(t.rstrip()) if nxt < 0 else len(t[:nxt].rstrip())
        return t[:end] + " (operator note %s)" % NOTES[fault] + t[end:]
    if fault in PLAIN and role == "keypos" and m.group(1) in PLAIN_KEYS:
        nxt = t.find("\u00b7", m.end())
        end = len(t.rstrip()) if nxt < 0 else len(t[:nxt].rstrip())
        return t[:end] + " operator note %s" % PLAIN[fault] + t[end:]
    return None


def r21_mutate(t, reg, fault, role):
    """Pre-PR r21: <t> with one r21 fault at <reg>; None where it does not
    apply. A word or a separator of an invocation text (("word", j), ("sep",
    j)); a near-miss label (("near", j)); an id field's separator or span
    (("sp",)); a line's ` \u00b7 ` (("dot",))."""
    kind = reg[0] if reg else None
    if kind == "word" and fault in WORD_FAULTS:
        w = list(re.finditer(r"\S+", t))[reg[1]]
        mid = w.start() + (w.end() - w.start()) // 2
        if fault == "w_sub":
            return t[:mid] + FFFD_CH + t[mid + 1:]
        return t[:mid] + (FFFD_CH if fault == "w_fffd" else SENT) + t[mid:]
    if kind == "sep" and fault in WSEP_FAULTS:
        g = list(re.finditer(r"\s+", t.strip()))[reg[1]]
        lead = len(t) - len(t.lstrip())
        return t[:lead + g.start()] + UWS[fault[2:]] + t[lead + g.end():]
    if kind == "near" and fault in NEAR_FAULTS:
        m = list(NEAR_AT.finditer(t))[reg[1]]
        if fault == "nm_sub":
            i = m.start() + len(m.group()) // 2
            return t[:i] + FFFD_CH + t[i + 1:]
        a, b = m.start() + 10, m.end() - 2  # the separator run between `authori[sz]ed` and `by`
        i = a + (b - a) // 2
        return t[:i] + FFFD_CH + t[i:]
    if kind == "sp" and fault in S_OUT:
        f = FIELD.match(t)
        sp = re.match(r"\s+", t[f.end():]) if f else None
        return None if sp is None else t[:f.end()] + UWS[fault[6:]] + t[f.end() + sp.end():]
    if kind == "sp" and fault in S_IN:
        if not in_span(t):
            return None
        m = id_span(t)
        return t[:m.end(1)] + UWS[fault[5:]] + t[m.end(1):]
    if kind == "dot" and fault in S_DOT:
        i = t.index(" \u00b7 ")
        c = UWS[fault[6:]]
        return t[:i] + c + "\u00b7" + c + t[i + 3:]
    return None


def mutate(t, reg, fault, role="token"):
    if fault in TID_FAULTS or (reg and reg[0] == "kvid"):
        # Pre-PR r31: an identity damaged whole, at a kvid spot only.
        if not (fault in TID_FAULTS and reg and reg[0] == "kvid"):
            return None
        k, v = t.split("=", 1)
        w = TID[fault](v)
        return None if w is None else k + "=" + w
    if fault in TDUP_FAULTS or (reg and reg[0] == "kv"):
        # Pre-PR r30: a key named twice, at a kv spot only (and nothing else there).
        return kv_dup(t, reg, fault) if fault in TDUP_FAULTS and reg and reg[0] == "kv" else None
    if fault in DUP_FAULTS:
        return None  # a JSON member's own applier (apply_json)
    if fault in DELIM:
        return t + "," + DELIM[fault] if role == "labels" else None  # one more label in a --labels list
    if fault in R22_FAULTS:
        if fault in JSEP:  # apply_json admits a prose JSON string only
            mid = len(t) // 2
            return t[:mid] + SENT + t[mid:]
        return None  # a break: break_mutate; an environment input: the runner
    if fault in PLAIN:
        return key_mutate(t, reg, fault, role) if role == "keypos" else None
    if fault in R21_FAULTS or (reg and reg[0] in ("word", "sep", "near", "sp", "dot")):
        return r21_mutate(t, reg, fault, role) if fault in R21_FAULTS else None
    if role in ("keypos", "namekey") or fault in KEY_FAULTS or fault in NOTES:
        if role not in ("keypos", "namekey") or not (fault in KEY_FAULTS or fault in NOTES):
            return None
        return key_mutate(t, reg, fault, role)
    if fault in ID_FAULTS:
        # Pre-PR r27 (finding 1): the identity replaced whole.
        if role in ("tid", "id"):
            return IDENT[fault]
        if role not in ("tidfield", "idfield", "gidfield"):
            return None
        m = id_span(t)
        return None if m is None else t[:m.start(1)] + IDENT[fault] + t[m.end(1):]
    if fault in CONTROLS:
        w = CONTROLS[fault]
        if role in WORD_ROLES:
            if fault == "mix":
                return None
            if role == "prose":
                return t + " " + w
            if role == "labels":
                return t + "," + w
            if role in ("idfield", "tidfield", "gidfield"):
                return neighbour(t, w)
            return None  # an added key, label or line, or the path: their own appliers
        if fault not in ("mix", "twin"):
            return None  # a token position takes the five joined and the twin
        if role == "key":
            return t + w.replace(" ", "")  # a key renamed, one word (beside the added key)
        return t + " " + w
    if fault in NUL_FAULTS and role == "prose":
        return None  # pre-PR r25: a NUL inside a token (prose is r17's fffd)
    if fault in OWN:
        if role not in ("tid", "id", "tidfield", "idfield", "gidfield"):
            return None
        m = FIELD.match(t) if role.endswith("field") else None
        five = role in ("tid", "tidfield") or (role == "gidfield" and m is not None and m.group(1) == "Ticket")
        if not five and fault not in SPACE_OPS:
            return None
        if role in ("tid", "id"):
            return own(t, fault)
        m = id_span(t)
        v = own(m.group(1), fault) if m else None
        return None if v is None else t[:m.start(1)] + v + t[m.end(1):]
    mid = len(t) // 2
    return t[:mid] + SENT + t[mid:]


def break_mutate(s, sub, line, reg, fault, role):
    """Pre-PR r22: <s> (a comment body) with the line break before its line
    <line> (a key line, reg a key occurrence on it) replaced; for a b_ fault
    that key also spelled with U+FFFD (its middle character). A bc_ control
    applies once per line (the first key occurrence). None where it does not
    apply: a single-line string, the first line, a position no key holds."""
    if sub != "line" or not line or role != "keypos" or not reg or reg[0] != "key":
        return None
    if fault in BREAK_CONTROLS and reg[1] != 0:
        return None
    lines = s.split("\n")
    if fault in BREAK_FAULTS:
        m = key_mutate(lines[line], reg, "k_mid", role)
        if m is None:
            return None
        lines[line] = m
    return "\n".join(lines[:line]) + BREAK_CH[fault.split("_", 1)[1]] + "\n".join(lines[line:])


def mutate_str(s, sub, line, reg, fault, role="token"):
    if fault in BREAK_FAULTS or fault in BREAK_CONTROLS:
        return break_mutate(s, sub, line, reg, fault, role)
    if sub == "addline":
        w = DELIM.get(fault) or (CONTROLS[fault] if fault in CONTROLS and fault != "mix" else None)
        if w is None:
            return None
        lines = [l for l in s.split("\n") if l]
        return "\n".join(sorted(lines + [w])) + ("\n" if s.endswith("\n") else "")
    if sub == "line":
        lines = s.split("\n")
        m = mutate(lines[line], reg, fault, role)
        if m is None:
            return None
        lines[line] = m
        return "\n".join(lines)
    return mutate(s, reg, fault, role)


def apply_json(value, target, fault):
    path, sub, line, reg, role = target
    v = copy.deepcopy(value)
    if fault in DUP_FAULTS:
        # Pre-PR r23 (finding 1): the member at <path> written twice, the
        # earlier one (the one json.loads drops) holding the damaged value
        # (d_esc: a `\udcff` escape, d_fffd: a U+FFFD, mid-string, or the
        # whole value for one that is no string) or the same value (d_same).
        if sub != "key":
            return None
        parent = v
        for p in path[:-1]:
            parent = parent[p]
        k = path[-1]
        x = parent[k]
        if fault == "d_same":
            earlier = copy.deepcopy(x)
        else:
            earlier = x[:len(x) // 2] + SENT + x[len(x) // 2:] if isinstance(x, str) else SENT
        items = list(parent.items())
        parent.clear()
        for kk, xx in items:
            if kk == k:
                parent[DUPK + kk] = earlier
            parent[kk] = xx
        return v
    if sub in ("addkey", "addlabel"):
        if sub == "addlabel" and fault in DELIM:
            w = DELIM[fault]
        elif fault not in CONTROLS or fault == "mix":
            return None
        else:
            w = CONTROLS[fault]
        node = v
        for p in (path if sub == "addkey" else path[:-1]):
            node = node[p]
        if sub == "addkey":
            if not isinstance(node, dict) or w in node:
                return None
            node[w] = w
        else:
            item = copy.deepcopy(node[path[-1]])
            item["name"] = w
            node.insert(path[-1] + 1, item)
        return v
    if fault in JSEP:
        # Pre-PR r22: a raw line separator inside a JSON string under a prose
        # key only (a comment body's line breaks are the breaks dimension's).
        key = next((p for p in reversed(path) if not isinstance(p, int)), None)
        if sub not in ("str", "line") or key not in PROSE_KEYS:
            return None
    if not path and sub != "key":
        return mutate_str(v, sub, line, reg, fault, role)
    parent = v
    for p in path[:-1]:
        parent = parent[p]
    k = path[-1]
    if sub == "key":
        nk = mutate(k, reg, fault, "key")
        if nk is None:
            return None
        items = list(parent.items())
        parent.clear()
        for kk, xx in items:
            parent[nk if kk == k else kk] = xx
        return v
    m = mutate_str(parent[k], sub, line, reg, fault, role)
    if m is None:
        return None
    parent[k] = m
    return v


def raw_of(text_bytes, fault):
    return text_bytes.replace(SENT.encode("utf-8"), RAW[fault]) if fault in RAW else text_bytes


def render_json(value, target=None, fault=None):
    """The JSON document's bytes, the fault applied at <target>; None when the
    fault does not apply there."""
    if target is not None:
        value = apply_json(value, target, fault)
        if value is None:
            return None
    b = json.dumps(value).encode("ascii")
    if fault in DUP_FAULTS:
        b = b.replace(b'"' + json.dumps(DUPK)[1:-1].encode("ascii"), b'"')  # the earlier member takes the name
    return b.replace(b"\\ue000", RAW[fault]) if fault in RAW else b


def render_text(s, target=None, fault=None):
    if target is not None:
        if fault in ("esc", "jnul") or fault in JSEP or fault in DUP_FAULTS:
            return None  # a JSON escape means nothing in text; a JSON string's separator neither; nor a member
        _, sub, line, reg, role = target
        s = mutate_str(s, sub, line, reg, fault, role)
        if s is None:
            return None
    return raw_of(s.encode("utf-8"), fault)


def targets_of(kind, value, label=False):
    if kind == "json":
        return json_targets(value)
    if kind == "jsonl":
        return [((i,) + p,) + tuple(rest) for i, row in enumerate(value) for p, *rest in json_targets(row)]
    if kind == "name":
        # pre-PR r19: and one more file beside it, named with the control
        # (`notes-<word>.md`), which is no manifest name
        return text_targets(value, label) + [((), "addname", None, None, "label")]
    return text_targets(value, label)


def render(kind, value, target=None, fault=None, label=False):
    if kind == "json":
        return render_json(value, target, fault)
    if kind == "jsonl":
        if target is None:
            return b"".join(render_json(r) + b"\n" for r in value)
        i = target[0][0]
        row = render_json(value[i], (target[0][1:],) + tuple(target[1:]), fault)
        if row is None:
            return None
        return b"".join((row if j == i else render_json(r)) + b"\n" for j, r in enumerate(value))
    if kind == "name" and fault in ("ff", "nul"):
        return None  # APFS refuses a file name that is no UTF-8; no file name holds a NUL
    return render_text(value, target, fault)


# --- the injector (the shims' linear_gql and stubbed owning scripts) -------------

def fake_linear(argv):
    """KPR-939: fake-linear-tree.py's main, run in this process (it is loaded by path, so the bytecode
    cache holds it): (exit status, stdout bytes, stderr bytes) as the command gave them. The file itself
    stays a command for the tree harness."""
    import importlib.util
    import io
    spec = importlib.util.spec_from_file_location("fake_linear_tree", argv[0])
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    raw_out, raw_err = io.BytesIO(), io.BytesIO()
    out = io.TextIOWrapper(raw_out, encoding="utf-8", write_through=True)
    err = io.TextIOWrapper(raw_err, encoding="utf-8", errors="backslashreplace", write_through=True)
    saved = sys.argv, sys.stdout, sys.stderr
    snap = {}
    for f in (argv[1], argv[1] + ".log"):
        snap[f] = open(f, "rb").read() if os.path.exists(f) else None
    sys.argv, sys.stdout, sys.stderr = list(argv), out, err
    rc = 0
    try:
        mod.main()
    except SystemExit as x:
        if x.code is None:
            rc = 0
        elif isinstance(x.code, int):
            rc = x.code
        else:
            print(x.code, file=err)
            rc = 1
    except BaseException:
        # pre-PR r1: an unexpected failure is the rare path; its traceback names the fixture's own
        # frames, so the command itself gives the bytes (side files put back first, then run once)
        sys.argv, sys.stdout, sys.stderr = saved
        for f, was in snap.items():
            if was is None:
                if os.path.exists(f):
                    os.remove(f)
            else:
                with open(f, "wb") as h:
                    h.write(was)
        import subprocess
        r = subprocess.run([sys.executable] + list(argv), capture_output=True)
        return r.returncode, r.stdout, r.stderr
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    out.flush()
    err.flush()
    return rc, raw_out.getvalue(), raw_err.getvalue()


def inject_main(argv):
    mode, run = argv[0], argv[1]
    plan = json.load(open(os.path.join(run, "plan.json")))

    def emit(doc, kind, value, label=False):
        if plan.get("record"):
            with open(os.path.join(run, "record.jsonl"), "a") as f:
                f.write(json.dumps({"doc": doc, "kind": kind, "value": value, "label": label}) + "\n")
        if plan.get("doc") == doc:
            t = targets_of(kind, value, label)[plan["target"]]
            t = (tuple(t[0]),) + tuple(t[1:])
            out = render(kind, value, t, plan["fault"], label)
            if out is not None:
                return out
            # The fault does not apply there (an escape in text, a control
            # outside prose): the run is no case (pre-PR r18: it once
            # counted as an answer equal to the clean fixture's).
            open(os.path.join(run, "not-applied"), "w").close()
        return render(kind, value, label=label)

    if mode == "git":
        return git_main(run, plan, argv[2:])
    if mode == "linear":
        rc, stdout, stderr = fake_linear([FAKE, os.path.join(run, "state.json")] + argv[2:4])
        if rc != 0:
            sys.stderr.buffer.write(stderr)
            return rc
        cpath = os.path.join(run, "calls")
        n = int(open(cpath).read()) + 1 if os.path.exists(cpath) else 1
        with open(cpath, "w") as f:
            f.write(str(n))
        sys.stdout.buffer.write(emit("linear:%d" % n, "json", json.loads(stdout)) + b"\n")
        return 0
    name, args = argv[2], [a.replace(run, "{RUN}") for a in argv[3:]]
    key = " ".join([name] + args)
    answers = json.load(open(os.path.join(run, "answers.json")))
    if key not in answers:
        with open(os.path.join(run, "missing.log"), "a") as f:
            f.write(key + "\n")
        print("matrix stub: no answer for %r" % key, file=sys.stderr)
        return 97
    a = answers[key]
    kind = "json" if a.get("json") else "text"
    value = json.loads(a["out"]) if a.get("json") else a["out"]
    sys.stdout.buffer.write(emit("stub:" + key, kind, value, a.get("labels", False) or ("tid" if a.get("tid") else False)))
    if a.get("err"):  # the owning script's own stderr line, never a matrix document (KPR-800 pre-PR r3)
        sys.stderr.write(a["err"])
    return a.get("rc", 0)


def _sub_args(args):
    i = 0
    while i < len(args) and args[i] in ("-C", "-c"):
        i += 2
    return (args[i], args[i + 1:]) if i < len(args) else ("", [])


def empty_valid(sub, rest):
    """Pre-PR r28: an empty answer at exit 0 is a valid answer of this
    invocation (no change, no match, nothing listed): g_empty does not
    apply there, no reader can tell it from git's own."""
    if sub in ("status", "diff", "diff-tree", "for-each-ref", "log", "rev-list", "ls-files", "branch"):
        return True
    if sub == "ls-remote":
        return "--exit-code" not in rest
    if sub == "show-ref":
        return "--verify" not in rest
    return False


def tear_r28(out, fault, args):
    """Pre-PR r28 (ggram): git's answer <out> (bytes, at exit 0) whose
    records each read but whose whole is no answer of the command, or None
    when the fault does not apply to this answer."""
    sub, rest = _sub_args(args)
    if fault in OMIT_FAULTS:
        if sub not in OMIT_CMDS or "-z" not in rest or not out.endswith(b"\0"):
            return None
        recs, groups, i = out[:-1].split(b"\0"), [], 0
        while i < len(recs):
            n = 2 if sub == "diff-tree" or (sub == "status" and (b"R" in recs[i][:2] or b"C" in recs[i][:2])) else 1
            groups.append(recs[i:i + n])
            i += n
        if fault in ("g_omitl", "g_omitall") and len(groups) < 2:
            return None
        del groups[0 if fault == "g_omit" else -1]
        return b"".join(b"".join(r + b"\0" for r in g) for g in groups)
    if fault == "g_empty":
        return b"" if out and not empty_valid(sub, rest) else None
    if fault == "g_part":
        if sub == "worktree" and out.endswith(b"\0\0"):
            recs = out.split(b"\0")
            got = b"\0".join(r for r in recs if not (r.startswith(b"branch ") or r == b"detached"))
            return got if got != out else None
        if sub == "ls-remote" and out.endswith(b"\n"):
            return b"".join(l.split(b"\t", 1)[1] + b"\n" for l in out[:-1].split(b"\n") if b"\t" in l) or None
        return None
    if fault == "g_nul":
        # Pre-PR r29: a NUL inside the answer's first value (bash's $(...)
        # drops it: `20 hex` NUL `20 hex` read as a whole tip).
        if "-z" in rest or not out:
            return None
        first = out.split(b"\n", 1)[0]
        return out[:len(first) // 2] + b"\0" + out[len(first) // 2:] if len(first) >= 2 else None
    if fault in GG_PATHS or fault in GG_TREE:
        if fault in GG_TREE:
            hurt = GG_TREE[fault]
        else:
            x = GG_PATHS[fault]

            def hurt(p):
                return p[:-1] + x + p[-1:] if p else p
        if "-z" not in rest or not out.endswith(b"\0"):
            return None
        recs = out[:-1].split(b"\0")
        if sub == "worktree":
            got = [b"worktree " + hurt(r[9:]) if r.startswith(b"worktree ") else r for r in recs]
        elif sub == "status":
            got = [r[:3] + hurt(r[3:]) if len(r) > 3 and r[2:3] == b" " else r for r in recs]
        elif sub in ("diff", "ls-files"):
            got = [hurt(r) for r in recs]
        elif sub == "diff-tree":
            got = [hurt(r) if i % 2 else r for i, r in enumerate(recs)]
        else:
            return None
        torn = b"\0".join(got) + b"\0"
        return torn if torn != out else None
    bad = GG_REFS[fault]

    def ref(r):
        return bad(r) if b"/" in r else None
    if sub == "worktree" and out.endswith(b"\0\0"):
        recs = out.split(b"\0")
        got = b"\0".join(b"branch " + ref(r[7:]) if r.startswith(b"branch ") and ref(r[7:]) else r for r in recs)
        return got if got != out else None
    if sub in ("ls-remote", "show-ref", "for-each-ref", "symbolic-ref") or (
            sub == "rev-parse" and ("--abbrev-ref" in rest or "--symbolic-full-name" in rest)):
        if not out.endswith(b"\n"):
            return None
        lines = []
        for l in out[:-1].split(b"\n"):
            if sub == "ls-remote" and b"\t" in l:
                o, r = l.split(b"\t", 1)
                lines.append(o + b"\t" + (ref(r) or r))
            elif sub == "show-ref" and b" " in l:
                o, r = l.split(b" ", 1)
                lines.append(o + b" " + (ref(r) or r))
            elif sub == "for-each-ref":
                r, _, rest_ = l.partition(b" ")
                lines.append((ref(r) or r) + (b" " + rest_ if _ else b""))
            else:
                lines.append(ref(l) or l)
        got = b"\n".join(lines) + b"\n"
        return got if got != out else None
    return None


def tear(out, fault):
    """Pre-PR r27 (ggram): git's answer <out> (bytes) outside its grammar, or
    None when the fault does not apply (an empty or unterminated answer)."""
    sep = b"\0" if b"\0" in out else b"\n"
    if not out.endswith(sep):
        return None
    if fault == "g_unterm":
        return out[:-1]
    if fault == "g_blank":
        return out[:-1] + sep + sep
    body = out.rstrip(sep)
    i = body.rfind(sep) + 1
    rec = body[i:]
    return None if len(rec) < 2 else body[:i] + rec[:len(rec) // 2]


def git_main(run, plan, args):
    """Pre-PR r27 (ggram): the entry's git, the plan's subcommand answering
    torn at exit 0 (a `git-applied` mark when it did)."""
    import subprocess
    real = os.environ["MATRIX_REAL_GIT"]
    sub = _sub_args(args)[0]
    if plan.get("count_git"):
        # Pre-PR r28: the clean run counts each subcommand's calls, so a
        # GG_NTH fault is placed at each call apart.
        with open(os.path.join(run, "git-calls"), "a") as f:
            f.write(sub + "\n")
    if plan.get("count_git"):
        # KPR-939 (lever 1): the clean run also records each call's answer, so the generator emits a
        # git-answer case only where its tear would apply (git_tears). The answer reaches the caller
        # as git gave it.
        import subprocess
        r = subprocess.run([real] + args, stdout=subprocess.PIPE)
        with open(os.path.join(run, "git-record.jsonl"), "a") as f:
            f.write(json.dumps({"sub": sub, "args": args, "rc": r.returncode, "out": r.stdout.decode("latin-1")}) + "\n")
        sys.stdout.buffer.write(r.stdout)
        return r.returncode
    if sub != plan.get("gitcmd"):
        os.execv(real, [real] + args)
    nth = plan.get("nth")
    if nth is not None:
        cpath = os.path.join(run, "git-n-" + sub)
        n = int(open(cpath).read()) + 1 if os.path.exists(cpath) else 1
        with open(cpath, "w") as f:
            f.write(str(n))
        if n != nth:
            os.execv(real, [real] + args)
    r = subprocess.run([real] + args, stdout=subprocess.PIPE)
    out = r.stdout
    if plan["fault"] in GG_NTH or plan["fault"] in OMIT_FAULTS:
        torn = tear_r28(out, plan["fault"], args) if r.returncode == 0 else None
    else:
        torn = tear(out, plan["fault"]) if r.returncode == 0 and out else None
    if torn is not None:
        out = torn
        with open(os.path.join(run, "git-applied"), "a") as f:
            f.write(sub + "\n")
    sys.stdout.buffer.write(out)
    return r.returncode


if len(sys.argv) > 1 and sys.argv[1] == "--inject":
    sys.exit(inject_main(sys.argv[2:]))


# --- fixtures ----------------------------------------------------------------------

sys.path.insert(0, os.path.join(HERE, "fixtures"))

def now():
    """The clock, read when an entry's fixture is built (main rebuilds each
    entry just before its runs, so a time-relative fixture stays fresh)."""
    return datetime.datetime.now(datetime.timezone.utc)


def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%S.000Z")


def ago(hours):
    return iso(now() - datetime.timedelta(hours=hours))


def T(day, hour=0):
    return "2026-10-%02dT%02d:00:00.000Z" % (day, hour)


OLD = lambda h=0: "2020-01-01T%02d:00:00.000Z" % h  # noqa: E731


def claim_body(ticket, run, action="deliver-ticket", state="<open>", exited="<pending>", claimed="2020-01-01T00:00:00Z"):
    return ("# Ticket Claim\n\nTicket: `%s`\n\n## Claim\n\n- Session run id: `%s`\n- Host: `h1`\n- Claimed at: `%s`\n"
            "- Action: `%s`\n- Lease window: `2h`\n\n## Exit\n\n- Exit state: `%s`\n- Evidence: `<pending>`\n"
            "- Exited at: `%s`" % (ticket, run, claimed, action, state, exited))


def brief_body(ticket, run, cause="stalled", seam="implementing", surface="src/a/**"):
    return ("# Continuation Brief\n\n- Session run id: `%s`\n- Cause: `%s`\n- Ticket / lane: `%s / deliver`\n"
            "- Predicted surface: `%s`\n- Last completed seam: `%s`\n\nNext: continue.\n\nThe lane resumes at its seam."
            % (run, cause, ticket, surface, seam))


def checkpoint_body(ticket, run):
    return "# Lane Checkpoint\n\nTicket: `%s` · Boundary: `testing`\n\n## Session\n\n- Run id: `%s`" % (ticket, run)


def reg(body):
    return "# Decision Register Entry\n\n" + body


# KPR-919: the decided MODE entry carries a bold-label transition Mode line
# (it reads its target, sprint; its first word, waterfall, would not) and an
# open-bold count line, so every dimension reaching it reaches both shapes;
# the plain-label spellings keep their focused cases in test-register-kind.sh.
REG_MODE = reg("- Kind: MODE\n- **Mode:** waterfall \u2192 sprint\n- **Concurrency: 2**\n"
               "- Authorized-by: May via in-session direction")
REG_DOWN = reg("- Kind: MODE\n- Authorized-by: auto-downgrade\n- Fault: KPR-11 + KPR-12")
REG_CAP = reg("- Kind: CAPACITY_PARK\n- Gate: spec-review\n- Child: KPR-11\n- Run id: srid-1")
REG_MAKEUP = reg("- Kind: FABLE_MAKEUP\n- Gate: spec-review\n- Merge SHA: abcdef1")
REG_VERDICT = reg("Verdict: coherent.\n\nThe lanes agree with the canon.")
# A MODE entry whose Authorized-by label is a near-miss (pre-PR r21, finding
# 2): skipped with a warning, every value copied forward; its label spelled
# with U+FFFD could be the field, so the MODE read fails.
REG_NEAR = reg("- Kind: MODE\n- Concurrency: 1\n- Context-park: 120000\n- Authorized---by: May via in-session direction")
# A mature lane's gate comments (pre-PR r20, finding 2): both artifacts named
# outside the deliver lane's surface, then a newer spec inside it.
MAT12 = ("# Spec Ready\n\nTicket: `KPR-12`\n\n## Artifacts\n\n- Spec: `docs/specs/kpr-12.md`\n"
         "- Plan: `docs/plans/kpr-12.md`")
MAT12_NEWER = "# Spec Reviewing\n\nTicket: `KPR-12`\n\n## Artifacts\n\n- Spec: `src/kpr-11/notes.md`"
# An unrelated comment (pre-PR r18, finding 3: its prose once failed every read).
PROSE = "Thanks, the release run worked.\n\nSee the notes for the details."


def cnode(cid, at, body):
    return {"id": cid, "createdAt": at, "body": body}


def register_nodes(cap_at=T(1, 2)):
    return [cnode("e1", T(1, 0), REG_MODE), cnode("e2", T(1, 1), REG_DOWN), cnode("e3", cap_at, REG_CAP),
            cnode("e4", T(1, 3), REG_MAKEUP), cnode("e5", T(1, 4), REG_VERDICT), cnode("e6", T(1, 5), PROSE),
            cnode("e7", T(1, 6), REG_NEAR)]


def issue(ident, comments=(), labels=(), **kw):
    d = {"identifier": ident, "labels": list(labels), "comments": list(comments)}
    d.update(kw)
    return d


def state(*issues):
    return {"issues": list(issues)}


class Entry:
    """One entry point's fixture. Pre-PR r18: <decides> names the deciding
    positions, (document, path) pairs (path None: every machine position of
    the document), where fffd and every own injection must fail
    closed; <unread> names the documents the entry never reads, each with its
    reason, where ff and esc may answer as the clean fixture does; <setup>
    "git" builds each run its own repository (an origin, the epic branch
    checked out, the child branch in its worktree at {RUN}/wt; deterministic
    commits, {EPIC_HEAD} and {CHILD_HEAD} substituted everywhere)."""
    def __init__(self, name, argv, script=None, linear=None, answers=None, files=None, stdin=None, env=None,
                 closed=None, normalize=None, pinned=None, compare=None, cwd=None, setup=None, expect_rc=0,
                 inject_argv=True, decides=(), unread=None, words=None, near=False, torn_final=(), git_unread=None,
                 lock_refuses=False, squash=None, wt_extra=(), expect_in=None, decides_prose=(), measured=None,
                 argv_probe=False, gh_origin=False):
        self.name, self.argv, self.script = name, argv, script
        # Pre-PR r21: <words> {argv index: (the word indexes the answer turns
        # on, the separator indexes that separate)} for an invocation text;
        # <near> the entry reads the MODE family (a near-miss label decides).
        self.words, self.near = dict(words or {}), near
        # Pre-PR r25: <torn_final> the JSONL documents whose final row the
        # entry reads by the torn-final-line rule (context-size.sh, r13): a
        # final row that does not parse is a write in progress, decided by
        # its complete top-level fields alone.
        self.torn_final = tuple(torn_final)
        # Pre-PR r27: <git_unread> {git subcommand: reason} whose stdout the
        # entry never reads (an exit code alone decides): ggram there may
        # answer as the clean fixture does.
        self.git_unread = dict(git_unread or {})
        # <lock_refuses>: the entry force-removes the child's worktree, which
        # git refuses while it is locked (`worktree remove --force` keeps a
        # locked worktree): a lock on it, whatever its reason, may fail closed.
        self.lock_refuses = lock_refuses
        # Pre-PR r31 (finding 1): <squash> "held" or "lacking": the child adds
        # sub/r31.txt, and a squash commit on the epic branch holds it (or
        # does not); {SQUASH} names that commit, so cleanup-branch.sh's
        # containment proof (two diff-tree reads) is reached.
        self.squash = squash
        # Pre-PR r32 (finding 4's valid-output controls): <wt_extra> untracked
        # content placed in the child's worktree, each ("repo", rel) a nested
        # repository or ("file", rel) a file (KPR-798 pre-PR r2: or
        # ("epic-edit", rel) a tracked change in the epic worktree); <expect_in> a text the clean
        # answer must hold (valid git output must still read, as itself).
        self.wt_extra, self.expect_in = tuple(wt_extra), expect_in
        self.decides, self.unread = tuple(decides), dict(unread or {})
        # KPR-798: <decides_prose> the (text document, line index) prose
        # positions a reader decides on (a markdown heading that is, or could
        # be, a Testing Contract heading: plan-size's section rule), where
        # U+FFFD must fail closed; at every other prose line U+FFFD reads as
        # the clean answer (pre-PR r1 fix 4: a false refusal is detected).
        self.decides_prose = tuple(decides_prose)
        # KPR-798 pre-PR r1: <measured> fn(clean answer, document, line
        # index, words added) -> the answer expected once a control adds
        # that many words at that line (an answer that counts words: each
        # control and its ASCII twin judged against that expected answer).
        self.measured = measured
        # KPR-798 pre-PR r1 (CI time): <argv_probe> the entry reads its
        # arguments as text alone before its first git call (no file read),
        # so an argument fault first runs with no repository and a git that
        # records any call: a refusal reached with no git call is the answer
        # (the repository could not have changed it); anything else runs
        # again on the full repository.
        self.argv_probe = argv_probe
        # KPR-801 pre-PR r1 (finding 5): <gh_origin> the repository's origin
        # is the GitHub repository keepur/fixture (tree-step.sh's audited
        # binding reads it, so the entry's gh reads name HOST/OWNER/NAME): the
        # "repo" setup's origin is GH_ORIGIN; the "git" setup's is
        # GH_SSH_ORIGIN, its transport the run's local bare origin (a fake ssh,
        # the binding's `ssh -G` answered by a stub naming github.com).
        self.gh_origin = gh_origin
        self.expect_rc, self.inject_argv = expect_rc, inject_argv
        self.linear, self.answers, self.files = linear, answers or {}, files or {}
        self.stdin, self.env, self.pinned, self.cwd, self.setup = stdin, env or {}, pinned, cwd, setup
        self.closed = closed or (lambda rc, out: rc == 2)
        self.normalize = normalize or (lambda out: out)
        self.compare = compare or (lambda out: out)


def plan_size_measured(out, doc, line, n):
    """The plan-size entry's answer once a control adds <n> words at <line>
    of <doc>: spec.md's words (and the capable ceiling, a half) or, outside
    plan.md's Testing Contract sections (its lines 2-5 and 10 on), the body's."""
    a = dict(l.split("=", 1) for l in out.splitlines() if "=" in l)
    spec, body = int(a["spec-words"]), int(a["body-words"])
    if doc == "file:spec.md":
        spec += n
    elif doc == "file:plan.md" and not (2 <= line <= 5 or line >= 10):
        body += n
    a.update({"spec-words": str(spec), "ceiling": str(spec // 2), "body-words": str(body),
              "over": "yes" if body > spec // 2 else "no"})
    return "\n".join("%s=%s" % kv for kv in a.items()) + "\n"


def norm_claim(out):
    return re.sub(r"age_h=[0-9.]+", "age_h=N", re.sub(r"host=\S+", "host=H", out))


def norm_park(out):
    try:
        d = json.loads(out)
    except ValueError:
        return out
    for k in ("created_at", "updated_at"):
        d.pop(k, None)
    return json.dumps(d, sort_keys=True)


TEXT = "text"


def entries():
    from epic_step_facts import SURF  # KPR-939: the injector's import of this file never loads the fixtures
    E = []
    # --- the pure CLIs -----------------------------------------------------------
    att_nodes = [cnode("a1", T(1, 0), claim_body("KPR-9", "srid-old", state="RESUMABLE", exited=T(1, 2))),
                 cnode("a2", T(1, 1), brief_body("KPR-9", "srid-old")),
                 cnode("a3", T(2, 0), claim_body("KPR-9", "srid-two", state="blocked", exited=T(2, 1))),
                 cnode("a4", T(2, 2), PROSE)]
    # Pre-PR r18 (the fixture-reach audit): a blocked-label removal, so the
    # cutoff's time is read (r17's fixture held none).
    E.append(Entry("lane_records attempts-of", ["attempts-of", "--ceiling", "3"], "lane_records.py",
                   stdin=("json", {"nodes": att_nodes, "blocked_removals": ["2026-09-30T00:00:00Z"],
                                   "now": "2026-10-16T00:00:00Z"})))
    E.append(Entry("lane_records countable", ["countable", "implementation-reviewing"], "lane_records.py"))
    E.append(Entry("register_kind kind-of", ["kind-of"], "register_kind.py", stdin=(TEXT, REG_MODE)))
    for sub, extra in (("mode-of", ["--labels", "epic,mode-sprint"]), ("capacity-of", []),
                       ("makeup-of", ["--gate", "spec-review", "--key", "abcdef1"])):
        E.append(Entry("register_kind " + sub, [sub] + extra, "register_kind.py", stdin=("json", register_nodes()),
                       near=sub == "mode-of"))
    pair = {"a": {"ticket": "KPR-A", "kind": "deliver", "surface": {"patterns": ["src/a/**"], "shared": False}},
            "b": {"ticket": "KPR-B", "kind": "deliver", "surface": {"patterns": ["src/b/**"], "shared": False}}}
    E.append(Entry("epic_step pair-of", ["pair-of"], "epic_step.py", stdin=("json", pair)))
    # KPR-798: the mature lane's answers, every fact an argument.
    E.append(Entry("review-loop.sh", ["plan-review", "--round", "seat=early,issues=1", "--round", "seat=final,issues=0",
                                      "--directed", "c-1", "--cap", "3"], "review-loop.sh"))
    # KPR-800 § 5: the code gates' ledger over a reopened child-pr sequence (--reopen, the round record's
    # ledger-tier= field): every fact an argument.
    E.append(Entry("review-loop.sh ledger", ["ledger", "child-pr", "--round", "seat=final,issues=1,ledger-tier=fable@high",
                                             "--round", "seat=final,issues=0,ledger-tier=fable@high", "--reopen",
                                             "--round", "seat=final,issues=0,ledger-tier=opus@high"], "review-loop.sh"))
    E.append(Entry("mature-step.sh seat", ["seat", "plan-review", "--role", "final", "--epic-tier", "standard"],
                   "mature-step.sh"))
    E.append(Entry("mature-step.sh entry", ["entry", "--seam", "plan-reviewing", "--labels", "spec-ready,epic",
                                            "--record", "spec", "--record-at", T(1, 1), "--record-sha", "ab" * 20,
                                            "--brief-at", T(1, 3), "--verdict-at", "none", "--claim-at", T(1, 0),
                                            "--claim-exit", "RESUMABLE", "--claim-exited-at", T(1, 2),
                                            "--held-at", T(1, 4), "--window-start", T(1, 5)], "mature-step.sh"))
    E.append(Entry("mature-step.sh transition", ["transition", "plan-clean", "--chunk-tier", "standard", "--chunk-tier",
                                                 "capable"], "mature-step.sh"))
    E.append(Entry("mature-step.sh surface", ["surface", "--chunk", "**Predicted Surface:** `src/a/**` \u00b7 Shared files: none",
                                              "--chunk", "`src/b/**`. Shared files: package.json"], "mature-step.sh",
                   closed=lambda rc, out: rc == 2 or "surface=unknown" in out))
    E.append(Entry("mature-step.sh plan-size", ["plan-size", "--spec", "{RUN}/spec.md", "--plan", "{RUN}/plan.md",
                                                "--planner-tier", "capable"], "mature-step.sh",
                   files={"spec.md": (TEXT, "# Spec\n\nThe spec says what the plan does, in some words.\n"),
                          "plan.md": (TEXT, "# Plan\n\n## Testing Contract\n\nrun x.sh:12\n\n## Tasks\n\n- one\n\n"
                                              "## Testing Contract (the second child's own contract, KPR-2)\n\nc two\n")},
                   # Every line of the answer is compared, the counts and over= included: a word a control
                   # adds is one word, as its ASCII twin's is, so each control answers as its twin does. The
                   # contract heading (plan.md's line 2: U+FFFD lands inside the phrase) decides the section
                   # rule: U+FFFD there fails closed (decides_prose); in every other prose line, line 10's
                   # contract heading suffix prose included, it reads as the clean answer.
                   decides_prose=(("file:plan.md", 2),), measured=plan_size_measured))
    E.append(Entry("epic-push.sh", ["--worktree", "{RUN}/repo", "--remote", "origin", "--branch", "epic/kpr-10",
                                    "--artifact", "sub/r31.txt"], "epic-push.sh", setup="git", squash="held", argv_probe=True,
                   git_unread={"merge-base": "--is-ancestor: its exit code alone decides"}))
    # KPR-798 pre-PR r2 (finding 1): the lane at the tip with a tracked change: refused (exit 2). A status
    # answer missing that one record (gomit) read clean and the already-at-tip path answered success.
    E.append(Entry("epic-push.sh (dirty)", ["--worktree", "{RUN}/repo", "--remote", "origin", "--branch", "epic/kpr-10"],
                   "epic-push.sh", setup="git", squash="held", wt_extra=(("epic-edit", "sub/r31.txt"),), expect_rc=2))
    # KPR-799: the deliver lane's answers, every fact an argument.
    E.append(Entry("deliver-step.sh seat", ["seat", "implementer", "--delivery-tier", "capable"], "deliver-step.sh"))
    E.append(Entry("deliver-step.sh next", ["next", "--checkpoint", "ready-for-child-pr", "--checkpoint-at", T(1, 2),
                                            "--armed-at", T(1, 1), "--pr", "open", "--hold", "no"], "deliver-step.sh"))
    # A group line or sub-heading that does not read counts its group required (unread=): fail toward running it.
    E.append(Entry("deliver-step.sh groups", ["groups", "{RUN}/plan.md#2"], "deliver-step.sh",
                   files={"plan.md": (TEXT, "# Plan\n\n## Child 1\n\n### Testing Contract\n\n- Unit: `required`\n\n"
                                            "## Child 2\n\n### Testing Contract\n\n#### Required Test Groups\n\n"
                                            "- Unit: `required`\n  - Scope: the answers\n- Integration: `not-required`\n"
                                            "- E2E: `not-required`\n\n#### Commands\n\n- run x.sh\n")},
                   # The two contract headings (plan-size's rule) and the Required Test Groups heading decide.
                   decides_prose=(("file:plan.md", 4), ("file:plan.md", 10), ("file:plan.md", 12)),
                   closed=lambda rc, out: rc == 2 or ("unread=" in out and "unread=-\n" not in out)))
    E.append(Entry("deliver-step.sh verified", ["verified", "--worktree", "{RUN}/wt", "--plan", "{RUN}/plan.md",
                                                "--digest", "unit={CHILD_HEAD}:0", "--local-ci", "{CHILD_HEAD}:0"],
                   "deliver-step.sh", setup="git",
                   files={"plan.md": (TEXT, "# Plan\n\n## Testing Contract\n\n### Required Test Groups\n\n"
                                            "- Unit: `required`\n- Integration: `not-required`\n- E2E: `not-required`\n")},
                   decides_prose=(("file:plan.md", 2), ("file:plan.md", 4)),
                   closed=lambda rc, out: rc == 2 or "verified=no" in out))
    E.append(Entry("pickup-child.sh", ["KPR-12", "--repo", "{RUN}/repo", "--epic-branch", "epic/kpr-10", "--branch",
                                       "mokie/kpr-12-the-child", "--run", "srid-me"], "pickup-child.sh", setup="git",
                   answers={"dispatch-eligible.sh KPR-12": {"out": "eligible: KPR-12\n"}}))
    E.append(Entry("deliver-step.sh boundary", ["boundary", "ready-for-child-pr", "--executor", "driver", "--commits", "yes"],
                   "deliver-step.sh"))
    E.append(Entry("mature-step.sh transition arm", ["transition", "arm", "--labels", "spec-ready,epic", "--by", "janitor",
                                                     "--record", "plan", "--record-at", T(1, 1), "--record-sha", "ab" * 20,
                                                     "--brief-at", T(1, 3), "--verdict-at", "none", "--claim-at", "none",
                                                     "--held-at", "none"], "mature-step.sh"))

    # --- register-kind.sh ----------------------------------------------------------
    tree10 = {"epic-tree.sh kind KPR-10": {"out": "flat-epic\n"},
              "epic-tree.sh labels KPR-10": {"out": "epic\nepic-signed-off\nmode-sprint\n", "labels": True}}
    lin10 = state(issue("KPR-10", register_nodes(), ["epic", "epic-signed-off", "mode-sprint"]))
    for argv in (["mode", "KPR-10"], ["capacity", "KPR-10"], ["makeup", "KPR-10", "--gate", "spec-review", "--key", "abcdef1"]):
        E.append(Entry("register-kind.sh " + argv[0], argv, "register-kind.sh", linear=lin10, answers=tree10,
                       near=argv[0] == "mode"))

    # --- claim.sh ------------------------------------------------------------------
    k11 = [cnode("c1", OLD(0), claim_body("KPR-11", "srid-old", state="RESUMABLE", exited=OLD(2))),
           cnode("c2", OLD(1), brief_body("KPR-11", "srid-old")),
           cnode("c3", "2020-01-02T00:00:00.000Z", claim_body("KPR-11", "srid-foreign")),
           cnode("c4", "2020-01-02T01:00:00.000Z", checkpoint_body("KPR-11", "srid-foreign")),
           cnode("c5", "2020-01-02T02:00:00.000Z", PROSE)]
    hist = [{"createdAt": "2019-12-01T00:00:00.000Z", "removedLabels": [{"name": "blocked"}]}]
    lin11 = state(issue("KPR-10", labels=["epic"]), issue("KPR-11", k11, ["spec-ready"], parent="KPR-10", history=hist))
    of11 = {"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True}}
    alive = dict(of11, **{"driver-claim.sh status KPR-10": {
        "out": "fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsrid-foreign\t3.0\n"}})
    gone = dict(of11, **{"driver-claim.sh status KPR-10": {"rc": 1, "out": "no fresh open driver claim\n"}})
    E.append(Entry("claim.sh acquire (alive)", ["KPR-11", "deliver-ticket", "srid-me", "2"], "claim.sh", linear=lin11,
                   answers=alive, normalize=norm_claim, expect_rc=3))
    E.append(Entry("claim.sh acquire (posts)", ["KPR-11", "deliver-ticket", "srid-me", "2"], "claim.sh", linear=lin11,
                   answers=gone, normalize=norm_claim))
    E.append(Entry("claim.sh attempts", ["attempts", "KPR-11"], "claim.sh", linear=lin11))

    # --- release-claim.sh ------------------------------------------------------------
    rel = state(issue("KPR-11", [cnode("r1", OLD(0), claim_body("KPR-11", "srid-old", state="completed", exited=OLD(1))),
                                 cnode("r2", OLD(2), claim_body("KPR-11", "srid-me"))]))
    E.append(Entry("release-claim.sh", ["KPR-11", "completed", "evidence-x", "--session", "srid-me"], "release-claim.sh",
                   linear=rel, unread={"linear:2": "the commentUpdate answer, discarded unread (>/dev/null, as at "
                                                   "5b03214d): a write's answer, never a fact"}))

    # --- capacity-park-scan.sh ---------------------------------------------------------
    cap = state(issue("KPR-10", [cnode("e3", ago(2), REG_CAP), cnode("e5", ago(1), REG_VERDICT)],
                      ["epic", "pending-capacity"]))
    cpark = state(issue("KPR-10", [cnode("e1", T(1, 0), REG_MODE.replace("- **Concurrency: 2**", "- **Concurrency: 2**\n- Context-park: 250000")),
                                   cnode("e7", T(1, 6), REG_NEAR)], ["epic"]))
    E.append(Entry("successor.sh context-park", ["context-park", "KPR-10"], "successor.sh", linear=cpark, near=True))
    # Pre-PR r21 (finding 1): the invocation text origin decides
    # on, word by word: (the deciding words, the separators that separate).
    # A ruling: the token, its key and its outcome decide, the rest is prose,
    # every whitespace separates. A guard launch (KPR-869 § 4 Step 0a): its
    # `Launched by:` token decides, the rest of the line and the prose before
    # it do not; the token's own space is its own (Ruling 9), the prose's
    # separate. A legacy successor-runner line reads the same. An operator start.
    guard = "Invoke dodi-dev:drive-epic for KPR-1. Launched by: keepur guard (run g-1)."
    legacy = "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (guard, chain none)."
    for label, sub, prompt, words in (
            ("ruling", "origin", "rule-coherence abc1234 approve as May asked", ({0, 1, 2}, {0, 1, 2, 3, 4})),
            ("guard", "origin", guard, ({4, 5}, {0, 1, 2, 3, 5, 6, 7, 8})),
            ("legacy runner", "origin", legacy, ({4, 5}, {0, 1, 2, 3, 5, 6, 7, 8})),
            ("operator", "origin", "drive-epic KPR-1 for the release", (set(), {0, 1, 2, 3}))):
        E.append(Entry("successor.sh %s (%s)" % (sub, label), [sub, "--prompt", prompt], "successor.sh",
                       words={2: words}, expect_rc=0))
    # KPR-869 pre-PR r2: driver-claim.sh claims (the claim history the guard
    # and successor.sh broken read) through the one read gate: a damaged
    # Origin key or value, or any other field the gate reads, is a failed
    # read (exit 2), never an absent origin (operator, a reset).
    dhist = ("# Driver Claim\n\n- Session run id: `srid-h`\n- Refreshed at: `%s`\n- Lease window: `20m`\n"
             "- Origin: `guard`\n- Exit state: `no-op`\n- Released at: `%s`" % (ago(2), ago(1)))
    E.append(Entry("driver-claim.sh claims", ["claims", "KPR-10"], "driver-claim.sh",
                   linear=state(issue("KPR-10", [cnode("dh1", ago(3), dhist)], ["epic"])),
                   decides=[("linear:0", None)],
                   normalize=lambda o: re.sub(r"\t[0-9.]+\t", "\tN\t", o.strip())))
    # KPR-869 pre-PR r3: successor.sh broken consumes its owners' answers (the
    # labels, the claim rows) through the one read gate: a damaged label or
    # claim field is a failed read (exit 2), never `no`.
    E.append(Entry("successor.sh broken", ["broken", "KPR-10"], "successor.sh",
                   linear=state(issue("KPR-10", labels=["epic"])), expect_rc=1,
                   answers={"epic-tree.sh labels KPR-10": {"out": "epic\n", "labels": True},
                            "driver-claim.sh claims KPR-10": {"out": "c1\t%s\tsrid-g\tno-op\t-\tguard\n" % ago(3)}}))
    E.append(Entry("capacity-park-scan.sh", ["KPR-10"], "capacity-park-scan.sh", linear=cap,
                   normalize=lambda o: re.sub(r"age_h=[0-9.]+", "age_h=N", o),
                   closed=lambda rc, out: rc != 0 and "CAPACITY_PARK" not in out))

    # --- dispatch-eligible.sh -----------------------------------------------------------
    de_tree = {"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True},
               "epic-tree.sh root-of KPR-11": {"out": "KPR-10\n", "tid": True},
               "epic-tree.sh labels KPR-10": {"out": "epic\nepic-signed-off\n", "labels": True}}
    for label, blocker_state in (("eligible", "completed"), ("refused", "started")):
        de = state(issue("KPR-10", labels=["epic", "epic-signed-off"]),
                   issue("KPR-11", labels=["ready-to-implement", "spec-ready"], parent="KPR-10"),
                   issue("KPR-12", blocks=["KPR-11"], state=blocker_state))
        E.append(Entry("dispatch-eligible.sh (%s)" % label, ["KPR-11"], "dispatch-eligible.sh", linear=de, answers=de_tree,
                       expect_rc=0 if label == "eligible" else 1))

    # --- clean-park.py begin ----------------------------------------------------------------
    def park_request(exit_state, manifest="{RUN}/manifest.jsonl"):
        return {"session_id": "srid-me", "native_session_id": "native-x", "worktree": "{RUN}", "branch": "mokie/kpr-11",
                "remote": "origin", "manifest": manifest, "ticket_id": "KPR-11", "ticket_claim_id": "c1",
                "seam": "implementing", "cause": "stalled", "lane": "deliver", "surface": "src/a/**",
                "brief": "Next: continue the lane.", "mode": "driver",
                "driver": {"epic_id": "KPR-10", "claim_id": "dc1", "refresher_pid": 4242, "exit_state": exit_state}}

    def row(worker, ticket, reaped=False):
        r = {"schema_version": 1, "ts": "2026-10-01T00:00:00Z", "session_id": "srid-me", "worker_id": worker,
             "agent_id": worker, "output_file": None, "ticket": ticket, "gate": None, "phase": "implementing",
             "round": None, "dispatch_kind": "native-agent",
             "executor": {"runtime": "claude-code", "pool": "p", "model": "m", "effort": "high", "policy": "none"},
             "status": "completed" if reaped else "dispatched", "result": None, "commit": None}
        if reaped:
            r.update(reaped=True, verdict="terminal", result="the worker finished its task")
        return r
    park_env = {"KPR_CLEAN_PARK_HOME": "{RUN}/park-home"}
    refused = [row("w1", "KPR-11"), row("w2", "KPR-12")]
    armed = [row("w1", "KPR-11"), row("w2", "KPR-12"), row("w1", "KPR-11", reaped=True)]
    # Pre-PR r18 (finding 2): the armed fixture's live sibling row is excluded
    # by its ticket alone, so that ticket decides: any other spelling of it
    # must refuse.
    for label, rows, want, decides in (("lane-only, refused", refused, 2, ()),
                                       ("lane-only, armed", armed, 0, [("file:manifest.jsonl", (1, "ticket"))])):
        E.append(Entry("clean-park.py begin (%s)" % label, ["begin", "{RUN}/request.json"], "clean-park.py",
                       files={"request.json": ("json", park_request("lane-only")), "manifest.jsonl": ("jsonl", rows)},
                       env=park_env, normalize=norm_park, expect_rc=want, decides=decides))
    rel_lin = state(issue("KPR-10", labels=["epic"]), issue("KPR-11", parent="KPR-10"),
                    issue("KPR-12", [cnode("k1", OLD(0), claim_body("KPR-12", "srid-me"))], parent="KPR-10"))
    E.append(Entry("clean-park.py begin (releasing)", ["begin", "{RUN}/request.json"], "clean-park.py", linear=rel_lin,
                   files={"request.json": ("json", park_request("refresh-park")), "manifest.jsonl": ("jsonl", [])},
                   env=park_env, normalize=norm_park, expect_rc=2))

    # --- manifest-append.sh ---------------------------------------------------------------
    slot_rows = [dict(row("w1", "KPR-11"), slot="verification"), row("w2", "KPR-12"), row("w2", "KPR-12", reaped=True)]
    MA = "manifest-append.sh"
    E.append(Entry("manifest-append.sh slot", ["slot", "--manifest", "{RUN}/m.jsonl"], MA,
                   files={"m.jsonl": ("jsonl", slot_rows)}, decides=[("file:m.jsonl", (0, "ticket"))]))
    E.append(Entry("manifest-append.sh dispatch", ["dispatch", "--manifest", "{RUN}/m.jsonl", "--session", "srid-me",
                                                   "--ticket", "KPR-11", "--phase", "implementing", "--kind", "native-agent",
                                                   "--runtime", "claude-code", "--pool", "p", "--model", "m",
                                                   "--effort", "high", "--agent-id", "w9"], MA,
                   files={"m.jsonl": ("jsonl", slot_rows)}))
    E.append(Entry("manifest-append.sh result", ["result", "--manifest", "{RUN}/m.jsonl", "--worker-id", "w1",
                                                 "--status", "completed", "--result", "done: the run passed"], MA,
                   files={"m.jsonl": ("jsonl", slot_rows)}))
    loc_files = {".keepur/": ("name", "dispatch-manifest-r1.jsonl"), ".dodi/": ("name", "dispatch-manifest-r0.jsonl")}
    E.append(Entry("manifest-append.sh locate --all", ["locate", "--worktree", "{RUN}/wt", "--all"], MA,
                   files={"wt/" + d: doc for d, doc in loc_files.items()}))
    E.append(Entry("manifest-append.sh locate --run", ["locate", "--worktree", "{RUN}/wt", "--run", "r1"], MA,
                   files={"wt/" + d: doc for d, doc in loc_files.items()}))

    # --- reap-workers.sh ----------------------------------------------------------------------
    reap_rows = [dict(row("w1", "KPR-11"), output_file="{RUN}/f1.jsonl"), row("w2", "KPR-12"),
                 dict(row("w3", "KPR-11")), row("w3", "KPR-11", reaped=True)]
    tail = ("text", '{"type": "assistant", "message": {"stop_reason": "end_turn"}}\n', "q38")
    for argv in (["{RUN}/m.jsonl", "--ticket", "KPR-11"], ["{RUN}/m.jsonl"]):
        # Pre-PR r18 (finding 2): under --ticket, an unreaped row's ticket
        # attributes it (this lane's w1, the sibling's w2).
        dec = [("file:m.jsonl", (0, "ticket")), ("file:m.jsonl", (1, "ticket"))] if len(argv) > 1 else ()
        E.append(Entry("reap-workers.sh" + (" --ticket" if len(argv) > 1 else ""), argv, "reap-workers.sh",
                       files={"m.jsonl": ("jsonl", reap_rows), "f1.jsonl": tail}, decides=dec))

    # --- context-size.sh ----------------------------------------------------------------------
    tx = [{"type": "user", "timestamp": T(1, 0), "isSidechain": False, "message": {"content": "hello"}},
          {"type": "assistant", "timestamp": T(1, 1), "message": {"usage": {"input_tokens": 5, "cache_read_input_tokens": 7,
                                                                         "cache_creation_input_tokens": 0}}},
          {"type": "system", "subtype": "compact_boundary", "timestamp": T(1, 2)},
          {"type": "user", "timestamp": T(1, 3), "message": {"content": "again"}}]
    cfg = {"CLAUDE_CONFIG_DIR": "{RUN}/cfg"}
    tx_files = {"cfg/projects/p1/sess-1.jsonl": ("jsonl", tx)}
    E.append(Entry("context-size.sh --window-start", ["--window-start", "sess-1"], "context-size.sh", files=tx_files,
                   env=cfg, torn_final=("file:cfg/projects/p1/sess-1.jsonl",), closed=lambda rc, out: rc == 2 or (rc == 3 and out.startswith("unavailable:"))))
    E.append(Entry("context-size.sh (size)", ["sess-1"], "context-size.sh", files=tx_files, env=cfg, pinned="DECISION 3",
                   closed=lambda rc, out: rc == 2 or (rc == 3 and out.startswith("unavailable:"))))

    # --- epic-step.sh select / adopt / merge ---------------------------------------------------
    rti = "# Ready To Implement\n\nTicket: `KPR-11`\n\n## Review Evidence\n\n" + SURF % ("src/kpr-11/**", "none")
    sel_lin = state(issue("KPR-10", labels=["epic", "epic-signed-off"]),
                    # Pre-PR r18 (the fixture-reach audit): a closed attempt and its
                    # brief, so the streak, the claim's exit and run and the brief's
                    # cause, seam and surface are read (r17's held none).
                    issue("KPR-11", [cnode("s1", T(1), rti), cnode("s2", T(1, 1), PROSE),
                                     cnode("s3", T(1, 2), claim_body("KPR-11", "srid-old", state="RESUMABLE",
                                                                     exited=T(1, 4), claimed="2026-10-01T02:00:00Z")),
                                     cnode("s4", T(1, 3), brief_body("KPR-11", "srid-old", seam="testing",
                                                                     surface="src/kpr-11/** · Shared files: none"))],
                          ["ready-to-implement", "spec-ready"], parent="KPR-10"),
                    # Pre-PR r20 (finding 2): a mature candidate whose older spec and
                    # plan lie outside KPR-11's surface and whose newer naming line
                    # names a file inside it: held (the clean answer); its naming
                    # keys decide. (finding 1): KPR-13 blocks it, so a relation's
                    # identifier is read.
                    issue("KPR-12", [cnode("m1", T(1, 5), MAT12), cnode("m2", T(1, 6), MAT12_NEWER)], [], parent="KPR-10"),
                    issue("KPR-13", [], [], parent="KPR-10", state="completed", blocks=["KPR-12"]))
    coherence = ("clean\nfact.audit=clean\nfact.label=no\nfact.repository=keepur/fixture\nfact.branch=published\n"
                 "fact.merged=0\nfact.unregistered=none\nfact.unresolved=none\n")
    sel_ans = {"epic-tree.sh kind KPR-10": {"out": "flat-epic\n"},
               "epic-tree.sh labels KPR-10": {"out": "epic\nepic-signed-off\n", "labels": True},
               "tree-step.sh coherence KPR-10 --repo {RUN}/repo": {"out": coherence},
               "register-kind.sh mode KPR-10": {"out": "mode=sprint\nmode-from=entry\nconcurrency=2\ncontext-park=400000\n"
                                                       "faults=none\nwindow-faults=0\nnext-fault=fault-record\n"
                                                       "held=none\norder=none\n"},
               "register-kind.sh capacity KPR-10": {"out": "newest-gate=-\n"},
               "successor.sh dormant KPR-10": {"rc": 1, "out": "active actor=KPR-10 readiness=none resumption=none\n"},
               "dispatch-eligible.sh KPR-11": {"out": "eligible: KPR-11\n"},
               "dispatch-eligible.sh KPR-12 --lane mature": {"out": "eligible: KPR-12\n"}}
    E.append(Entry("epic-step.sh select", ["select", "KPR-10", "--run", "srid-me", "--repo", "{RUN}/repo"], "epic-step.sh",
                   linear=sel_lin, answers=sel_ans))
    # KPR-799 § 6: widen over select's gather, KPR-11 the run's active deliver lane, its branch adding
    # sub/r31.txt outside its recorded surface (the widened path).
    wid_lin = state(issue("KPR-10", labels=["epic", "epic-signed-off"]),
                    issue("KPR-11", [cnode("w1", T(1), rti), cnode("w2", T(1, 1), PROSE),
                                     cnode("w3", T(1, 2), claim_body("KPR-11", "srid-me"))],
                          ["ready-to-implement", "spec-ready"], parent="KPR-10"))
    wid_ans = {k: v for k, v in sel_ans.items() if not k.startswith(("dispatch-eligible.sh", "successor.sh"))}
    wid_ans["epic-tree.sh epic-of KPR-11"] = {"out": "KPR-10\n", "tid": True}
    E.append(Entry("epic-step.sh widen", ["widen", "KPR-11", "--run", "srid-me", "--repo", "{RUN}/repo", "--branch",
                                          "mokie/kpr-11"], "epic-step.sh", linear=wid_lin, answers=wid_ans, setup="git",
                   squash="lacking", closed=lambda rc, out: rc == 2 or "surface=unknown" in out or "fault=unknown" in out))
    # Pre-PR r30 (finding 1): two deliver-ready children whose pair a fault in
    # force holds back (the clean answer fills one), so a MODE answer whose
    # later `faults=none` line (t_last) overwrote the pair changes the fill.
    rti_of = lambda t: ("# Ready To Implement\n\nTicket: `%s`\n\n## Review Evidence\n\n" % t  # noqa: E731
                        + SURF % ("src/%s/**" % t.lower(), "none"))
    flt_lin = state(issue("KPR-10", labels=["epic", "epic-signed-off"]),
                    issue("KPR-20", [cnode("f1", T(1), rti_of("KPR-20"))], ["ready-to-implement", "spec-ready"],
                          parent="KPR-10"),
                    issue("KPR-21", [cnode("f2", T(1, 1), rti_of("KPR-21"))], ["ready-to-implement", "spec-ready"],
                          parent="KPR-10"))
    flt_ans = dict(sel_ans)
    flt_ans["register-kind.sh mode KPR-10"] = {"out": "mode=sprint\nmode-from=entry\nconcurrency=2\ncontext-park=400000\n"
                                                      "faults=e7:KPR-20+KPR-21@2026-10-01T00:00:00Z\nwindow-faults=1\n"
                                                      "next-fault=auto-downgrade\nheld=none\norder=none\n"}
    for k in ("dispatch-eligible.sh KPR-11", "dispatch-eligible.sh KPR-12 --lane mature"):
        flt_ans.pop(k)
    flt_ans.update({"dispatch-eligible.sh KPR-20": {"out": "eligible: KPR-20\n"},
                    "dispatch-eligible.sh KPR-21": {"out": "eligible: KPR-21\n"}})
    E.append(Entry("epic-step.sh select (fault)", ["select", "KPR-10", "--run", "srid-me", "--repo", "{RUN}/repo"],
                   "epic-step.sh", linear=flt_lin, answers=flt_ans))
    # KPR-801 § 1: epic-pr over a flat epic with one completed child, a clean
    # pushed worktree and no epic PR: `docs-sync` (no attestation). Minimal by
    # the matrix budget (spec § Testing contract: <= 60 s for the four new
    # entries; KPR-939's heavy-tier margin); test-epic-step-epic-pr-git.py
    # holds the make-up record, the PR rows and the attestations. --main names
    # the fixture's one pushed branch (the git setup pushes no main). Pre-PR
    # r1: its origin is GitHub's keepur/fixture (gh_origin), so the epic-PR
    # read names the audited HOST/OWNER/NAME; argv_probe answers an argument
    # refused before git with no repository built.
    epr_lin = state(issue("KPR-10", labels=["epic", "epic-signed-off"]),
                    issue("KPR-11", [], [], parent="KPR-10", state="completed"))
    epr_gh = ("gh pr list --repo github.com/keepur/fixture --head epic/kpr-10 --base epic/kpr-10 --state all --limit 50 --json "
              "url,state,headRefName,baseRefName,headRefOid,createdAt,closedAt,mergeable")
    epr_ans = {"epic-tree.sh kind KPR-10": {"out": "flat-epic\n"},
               "epic-tree.sh labels KPR-10": {"out": "epic\nepic-signed-off\n", "labels": True},
               "tree-step.sh coherence KPR-10 --repo {RUN}/repo": {"out": coherence},
               "successor.sh dormant KPR-10": {"rc": 1, "out": "active actor=KPR-10 readiness=none resumption=none\n"},
               epr_gh: {"json": True, "out": "[]"}}
    E.append(Entry("epic-step.sh epic-pr", ["epic-pr", "KPR-10", "--repo", "{RUN}/repo", "--run", "srid-me", "--main",
                                            "epic/kpr-10"], "epic-step.sh", linear=epr_lin, answers=epr_ans, setup="git",
                   gh_origin=True, argv_probe=True, expect_in="step=docs-sync\n"))
    # KPR-801 § 6: graph over the children page alone: KPR-11 and KPR-12 block
    # each other (a cycle).
    gr_lin = state(issue("KPR-10", labels=["epic", "epic-signed-off"]),
                   issue("KPR-11", [], [], parent="KPR-10", blocks=["KPR-12"]),
                   issue("KPR-12", [], [], parent="KPR-10", blocks=["KPR-11"]))
    E.append(Entry("epic-step.sh graph", ["graph", "KPR-10", "--repo", "{RUN}"], "epic-step.sh", linear=gr_lin,
                   expect_in="graph=cycle\ncycle=KPR-11,KPR-12\n"))
    # KPR-801 §§ 4, 5: reconcile-step.sh epic over an unsigned flat epic with no
    # children (its gate1 row is a human wait, so no watchdog or select read):
    # the fewest sub-reads the per-epic gather makes (the matrix budget); a
    # faulted sub-read is its one script-failure row (closed), the epic's own
    # reads exit 2. test-reconcile-step.py holds every class. Pre-PR r1: the
    # shared "repo" checkout with a GitHub origin (gh_origin), which the PR
    # reads' audited binding reads.
    rc_lin = state(issue("KPR-10", labels=["epic", "awaiting-epic-signoff"]))
    rc_gh = ("gh pr list --repo github.com/keepur/fixture --head epic/kpr-10 --base main --state all --limit 50 --json "
             "url,state,headRefName,baseRefName,headRefOid,createdAt,closedAt,mergeable")
    rc_ans = {"epic-tree.sh kind KPR-10": {"out": "flat-epic\n"},
              "epic-tree.sh labels KPR-10": {"out": "awaiting-epic-signoff\nepic\n", "labels": True},
              "tree-step.sh coherence KPR-10 --repo {REPO}": {"out": coherence},
              "register-kind.sh mode KPR-10": {"out": "mode=sprint\nmode-from=default\nconcurrency=2\n"},
              "successor.sh dormant KPR-10": {"rc": 1, "out": "active actor=KPR-10 readiness=none resumption=none\n"},
              "successor.sh broken KPR-10": {"rc": 1, "out": "no actor=KPR-10 guard-ended=0\n"},
              "driver-claim.sh claims KPR-10": {"out": ""},
              rc_gh: {"json": True, "out": "[]"}}
    E.append(Entry("reconcile-step.sh epic", ["epic", "KPR-10", "--repo", "{REPO}", "--run", "srid-me", "--env", "production"],
                   "reconcile-step.sh", linear=rc_lin, answers=rc_ans, setup="repo", gh_origin=True, expect_in="digest\tgate1\tKPR-10\tawaiting-epic-signoff\t-\t",
                   closed=lambda rc, out: rc == 2 or "\tscript-failure\t" in out))
    # KPR-801 § 5 render: pure over stdin rows (one ask row, one warning row).
    rr_in = ("digest\tgate1\tKPR-10\ts1\t2026-11-01T00:00:00Z\tsign Gate 1 for KPR-10\n"
             "digest\twarning\tKPR-10\tregister-kind.sh\t-\tfix the record\n")
    E.append(Entry("reconcile-step.sh render", ["render", "--run", "srid-me", "--now", "2026-11-02T00:00:00Z"], "reconcile-step.sh",
                   stdin=(TEXT, rr_in), expect_in="waiting on you (1):\n"))
    # Pre-PR r19 (finding 1): an own brief of the lane too, so every record
    # shape whose run the trail reads (claim, checkpoint, brief) is driven.
    ad_lin = state(issue("KPR-11", [cnode("d1", T(1, 1), claim_body("KPR-11", "srid-me", claimed="2026-10-01T01:00:00Z")),
                                    cnode("d3", T(1, 2), brief_body("KPR-11", "srid-me")),
                                    cnode("d2", T(1, 3), checkpoint_body("KPR-11", "srid-me"))]))
    # Pre-PR r19 (finding 1): the window opens before the claim, so the clean
    # answer is `own` (r18's fixture answered adopted, its claim pre-window,
    # so a run read as the own one in another spelling answered as clean);
    # `adopted` is the fail-safe answer (the evidence checker runs).
    ad_tx = [dict(tx[2], timestamp="2026-10-01T00:30:00.000Z"), tx[3]]
    E.append(Entry("epic-step.sh adopt", ["adopt", "KPR-11", "--lane", "deliver", "--run", "srid-me", "--session", "sess-1"],
                   "epic-step.sh", linear=ad_lin, answers={"epic-tree.sh kind KPR-11": {"out": "ticket\n"}},
                   files={"cfg/projects/p1/sess-1.jsonl": ("jsonl", ad_tx)}, env=cfg,
                   torn_final=("file:cfg/projects/p1/sess-1.jsonl",),
                   closed=lambda rc, out: rc == 2 or (rc == 0 and "adopt=adopted" in out)))
    pr = "https://github.com/keepur/fixture/pull/7"
    merge_ans = {"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True},
                 "tree-step.sh coherence KPR-10 --repo {REPO} --merge --pr " + pr: {
                     "out": "armed\nfact.audit=unclean\nfact.label=no\nfact.repository=keepur/fixture\n"
                            "fact.branch=published\nfact.merged=1\nfact.unregistered=abc1234\nfact.unresolved=none\n"},
                 "gh pr view %s --json state,headRefName,headRefOid,baseRefName,number" % pr: {
                     "json": True, "out": json.dumps({"state": "OPEN", "headRefName": "mokie/kpr-11", "headRefOid": "a" * 40,
                                                      "baseRefName": "epic/kpr-10", "number": 7})},
                 "verify-merge.sh %s epic/kpr-10 {REPO}" % pr: {"rc": 1, "out": ""}}
    vm_unread = ("verify-merge.sh's exit 1 (not merged) beside an OPEN PR: its stdout is never read (pre-PR r25: a NUL there, which "
                           "the gather's text decode reads as any other character, answered as the clean fixture does)")
    E.append(Entry("epic-step.sh merge", ["merge", "KPR-11", "--repo", "{REPO}", "--pr", pr, "--run", "srid-me"],
                   "epic-step.sh", answers=merge_ans, setup="repo",
                   unread={"stub:verify-merge.sh %s epic/kpr-10 {SHIM}/repo" % pr: vm_unread}))

    # --- verify-merge.sh, ai-dispatch.sh's short-cut ----------------------------------------------
    E.append(Entry("verify-merge.sh", [pr, "main", "{RUN}"], "verify-merge.sh",
                   answers={"gh pr view %s --json state,mergeCommit" % pr: {
                       "json": True, "out": json.dumps({"state": "OPEN", "mergeCommit": None})}}, expect_rc=1))

    # --- epic-step.sh merge past coherence (pre-PR r18, the fixture-reach audit) ---------------
    # (a) The receipt path: an audit clean, the child current and clean in its
    # worktree, a `# Child PR Ready` locator, the receipt, and the real
    # child-review-gate.py check: step=merge. The receipt decides the step:
    # every machine position of it must fail closed (renew) under fffd; ff
    # and esc anywhere in it too (r18 finding 1: an escaped lone surrogate in
    # executor.model answered merge).
    ctx = "c" * 64
    gh_open = {"json": True, "out": json.dumps({"state": "OPEN", "headRefName": "mokie/kpr-11", "headRefOid": "{CHILD_HEAD}",
                                                 "baseRefName": "epic/kpr-10", "number": 7})}
    audit = ("armed\nfact.audit=clean\nfact.label=yes\nfact.repository=keepur/fixture\nfact.branch=published\n"
             "fact.merged=1\nfact.unregistered=none\nfact.unresolved=none\n")
    ready = ("# Child PR Ready\n\nTicket: `KPR-11`\n\n## Branches\n\n- Child branch: `mokie/kpr-11`\n\n## Evidence\n\n"
             "- Coverage record: `.keepur/review.json`\n\nThe review is recorded beside the branch.")
    ident = {"repo": "keepur/fixture", "child_ref": "mokie/kpr-11", "child_head": "{CHILD_HEAD}", "epic_ref": "epic/kpr-10",
             "epic_head": "{EPIC_HEAD}", "context_sha256": ctx}
    receipt = {"schema": 1, "identity": ident, "correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []},
               "executor": {"tier": "Frontier", "policy": "hard", "qualified": True, "model": "opus", "effort": "high",
                            "evidence": "the review report, round 3"},
               "verification": {"head": "{CHILD_HEAD}", "status": "passed", "local_ci_head": "{CHILD_HEAD}",
                                "evidence": "local CI passed on the child head"}}
    rc_ans = {"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True},
              "tree-step.sh coherence KPR-10 --repo {RUN}/repo --merge --pr " + pr: {"out": audit},
              "gh pr view %s --json state,headRefName,headRefOid,baseRefName,number" % pr: gh_open,
              "verify-merge.sh %s epic/kpr-10 {RUN}/repo" % pr: {"rc": 1, "out": ""}}
    E.append(Entry("epic-step.sh merge (receipt)", ["merge", "KPR-11", "--repo", "{RUN}/repo", "--pr", pr, "--run", "srid-me",
                                                    "--context", ctx], "epic-step.sh", setup="git",
                   linear=state(issue("KPR-11", [cnode("p1", T(1, 0), ready), cnode("p2", T(1, 1), PROSE)])),
                   answers=rc_ans, files={"wt/.keepur/review.json": ("json", receipt)},
                   decides=[("file:wt/.keepur/review.json", None)],
                   unread={"stub:verify-merge.sh %s epic/kpr-10 {RUN}/repo" % pr: vm_unread},
                   closed=lambda rc, out: rc == 2 or (rc == 0 and "step=renew" in out.split("\n")[:1])))
    # The post-merge path: verify-merge.sh's SHA, the registration answer, the
    # origin's and the local branch, the worktree, the child's state and the
    # done comment (a comment of no species: its Merge SHA and PR decide).
    gh_merged = {"json": True, "out": json.dumps({"state": "MERGED", "headRefName": "mokie/kpr-11",
                                                   "headRefOid": "{CHILD_HEAD}", "baseRefName": "epic/kpr-10", "number": 7})}
    registered = ("clean\nfact.label=no\nfact.repository=keepur/fixture\nfact.branch=published\nfact.merged=1\n"
                  "fact.unregistered=none\nfact.unresolved=none\nfact.registered=yes\nfact.entry=e9\n")
    done = "Merged into the epic.\n\nMerge SHA: `{EPIC_HEAD}` · PR: %s\n\nThe lane is closed." % pr
    pm_ans = {"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True},
              "tree-step.sh coherence KPR-10 --repo {RUN}/repo --merge --pr " + pr: {"out": audit},
              "gh pr view %s --json state,headRefName,headRefOid,baseRefName,number" % pr: gh_merged,
              "verify-merge.sh %s epic/kpr-10 {RUN}/repo" % pr: {"out": "{EPIC_HEAD}\n"},
              "tree-step.sh coherence KPR-10 --repo {RUN}/repo --sha {EPIC_HEAD}": {"out": registered}}
    E.append(Entry("epic-step.sh merge (merged)", ["merge", "KPR-11", "--repo", "{RUN}/repo", "--pr", pr, "--run", "srid-me",
                                                   "--routed", "e9"], "epic-step.sh", setup="git",
                   linear=state(issue("KPR-11", [cnode("p1", T(1, 0), ready), cnode("p3", T(1, 2), done)], state="completed")),
                   answers=pm_ans))
    # verify-merge.sh's merged path: the merge commit, fetched and read on the
    # target (r17's fixture stopped at the OPEN state).
    E.append(Entry("verify-merge.sh (merged)", [pr, "epic/kpr-10", "{RUN}/repo"], "verify-merge.sh", setup="git",
                   answers={"gh pr view %s --json state,mergeCommit" % pr: {
                       "json": True, "out": json.dumps({"state": "MERGED", "mergeCommit": {"oid": "{EPIC_HEAD}"}})}}))
    # Pre-PR r27 (finding 2's class): cleanup-branch.sh reads git's answers
    # (the tips, the status of the worktree it force-removes) before it
    # deletes anything: the child branch, merged by construction (its base is
    # itself), in its worktree holding only the receipt cache, cleaned.
    E.append(Entry("cleanup-branch.sh", ["mokie/kpr-11", "mokie/kpr-11", "{RUN}/wt", "{RUN}/repo"], "cleanup-branch.sh",
                   setup="git", files={"wt/.keepur/review.json": ("json", {"schema": 1})},
                   unread={"file:wt/.keepur/review.json": "cleanup-branch.sh never reads the receipt cache's content: "
                                                         "an untracked `.keepur/` path is skipped by name"},
                   git_unread={"ls-remote": "cleanup-branch.sh reads `ls-remote --exit-code` by its exit code alone "
                                            "(stdout discarded)"},
                   lock_refuses=True,
                   normalize=lambda out: re.sub(r"[0-9a-f]{40}", "<sha>", out)))
    # Pre-PR r31 (finding 1): the squash containment proof, reached: the
    # child adds sub/r31.txt and a squash commit on the epic branch holds it
    # (cleaned, by content containment) or does not (refused, exit 1). Every
    # path of both diff-tree reads is git's own; one read answering it
    # outside the tree-path grammar (gtree) must fail closed (r31: `../` in
    # the second read turned the refusal into "cleaned").
    for label, sq, want in (("squash", "held", 0), ("squash, unmerged", "lacking", 1)):
        E.append(Entry("cleanup-branch.sh (%s)" % label, ["mokie/kpr-11", "epic/kpr-10", "{RUN}/wt", "{RUN}/repo", "{SQUASH}"],
                       "cleanup-branch.sh", setup="git", squash=sq, expect_rc=want,
                       files={"wt/.keepur/review.json": ("json", {"schema": 1})},
                       unread={"file:wt/.keepur/review.json": "cleanup-branch.sh never reads the receipt cache's content: "
                                                             "an untracked `.keepur/` path is skipped by name"},
                       git_unread={"ls-remote": "cleanup-branch.sh reads `ls-remote --exit-code` by its exit code alone "
                                                "(stdout discarded)"},
                       lock_refuses=True,
                       normalize=lambda out: re.sub(r"[0-9a-f]{40}", "<sha>", out)))
    # Pre-PR r32 (finding 4's valid-output controls, finding 5): git's own
    # answers for untracked content must still read, as themselves: a nested
    # repository (`?? nested/`) and an untracked directory's file are dirt
    # (refused, exit 1; r31 answered exit 2 for the first), a nested
    # repository under the receipt cache (`?? .keepur/x/`) is skipped
    # (cleaned; r31: exit 2). The dirty worktrees are also where a status
    # answer missing the dirty record (gomit) read clean and the worktree was
    # force-removed with it.
    for label, extra, want in (("nested repo", (("repo", "nested"),), 1), ("untracked dir", (("file", "d/e/f"),), 1),
                               ("receipt-cache repo", (("repo", ".keepur/x"),), 0)):
        E.append(Entry("cleanup-branch.sh (%s)" % label, ["mokie/kpr-11", "mokie/kpr-11", "{RUN}/wt", "{RUN}/repo"],
                       "cleanup-branch.sh", setup="git", wt_extra=extra, expect_rc=want,
                       files={"wt/.keepur/review.json": ("json", {"schema": 1})},
                       unread={"file:wt/.keepur/review.json": "cleanup-branch.sh never reads the receipt cache's content: "
                                                             "an untracked `.keepur/` path is skipped by name"},
                       git_unread={"ls-remote": "cleanup-branch.sh reads `ls-remote --exit-code` by its exit code alone "
                                                "(stdout discarded)"},
                       lock_refuses=True,
                       normalize=lambda out: re.sub(r"[0-9a-f]{40}", "<sha>", out)))
    E.append(Entry("epic-step.sh merge (nested repo)", ["merge", "KPR-11", "--repo", "{RUN}/repo", "--pr", pr, "--run",
                                                        "srid-me", "--context", ctx], "epic-step.sh", setup="git",
                   linear=state(issue("KPR-11", [cnode("p1", T(1, 0), ready), cnode("p2", T(1, 1), PROSE)])),
                   answers=rc_ans, files={"wt/.keepur/review.json": ("json", receipt)}, wt_extra=(("repo", "nested"),),
                   expect_in="fact.worktree-clean=no",
                   unread={"stub:verify-merge.sh %s epic/kpr-10 {RUN}/repo" % pr: vm_unread,
                           "file:wt/.keepur/review.json": "a dirty worktree answers sync before the receipt is read"}))
    # KPR-800 § 1: review-step.sh coverage, one minimal fixture (the matrix budget, spec § Testing contract;
    # KPR-939): pre-open over the git setup, the audit unclean, so the answer is `hold` (V2) once the target
    # reads (V1: epic-of, the child worktree's branch, the worktree list). Fail toward hold: exit 2 or hold.
    # The receipt read past V2 is the shared evaluation's (child_coverage), driven by `merge (receipt)`.
    # Pre-PR r4: tree-step.sh coherence's own lines, in its print order (the new consumers read it whole).
    cov_unclean = ("unclean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\n"
                   "fact.unregistered=abc1234\nfact.unresolved=none\nfact.merged=1\n")
    E.append(Entry("review-step.sh coverage", ["coverage", "KPR-11", "--stage", "pre-open", "--repo", "{RUN}/repo",
                                               "--worktree", "{RUN}/wt", "--receipt", ".keepur/review.json", "--context",
                                               ctx], "review-step.sh", setup="git",
                   answers={"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True},
                            "tree-step.sh coherence KPR-10 --repo {RUN}/repo": {"out": cov_unclean}},
                   # KPR-800 pre-PR r1 (CI time): no receipt file (an unclean audit answers hold at V2 before the
                   # receipt is read, so the matrix injected into a document no run reads), and the argument
                   # probe (the arguments read as text before the first git call).
                   argv_probe=True,
                   closed=lambda rc, out: rc == 2 or (rc == 0 and out.split("\n")[:1] == ["answer=hold"])))
    # KPR-800 § 1: review-step.sh coverage-of, the pure form over its stdin facts (read_facts: the one read gate),
    # one minimal fixture: pre-open, the target reading, the audit unclean, so the answer is `hold` (V2). Fail
    # closed: exit 2.
    cov_facts = {"stage": "pre-open", "ticket": "KPR-11", "epic": "KPR-10", "under_epic": True,
                 "child_ref": "mokie/kpr-11", "worktree_listed": True, "carries_ticket": True,
                 "epic_ref": "epic/kpr-10", "audit_clean": False, "pending_epic": False}
    E.append(Entry("review-step.sh coverage-of", ["coverage-of"], "review-step.sh", stdin=("json", cov_facts)))
    # KPR-800 § 2: review-step.sh context over a sub-epic child's snapshot (the root canon checked). The hash is
    # the unchanged helper's over the gated bytes, so the answer is compared with it normalized; fail closed is
    # no hash (exit 1 or 2). epic_id decides.
    snap = {"epic_id": "KPR-10", "approved_intent": "ship the sweep", "gate1_signoff": "signed",
            "canon": {"KPR-10": "D1: the sub-epic canon", "KPR-9": "D0: the root canon"},
            "register_entries": {"KPR-10": ["e1"], "KPR-9": ["e0"]},
            # A sibling is content (spec § 2: the content members are prose, at any depth): its fields carry no
            # `id` key, which the matrix holds to the one id rule as a record's identity.
            "siblings": [{"ref": "KPR-12", "text": "a sibling"}], "spec": "the spec", "plan": "the plan"}
    E.append(Entry("review-step.sh context", ["context", "KPR-11", "{RUN}/snap.json"], "review-step.sh",
                   answers={"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n", "tid": True},
                            "epic-tree.sh kind KPR-10": {"out": "sub-epic\n"},
                            "epic-tree.sh root-of KPR-10": {"out": "KPR-9\n", "tid": True}},
                   files={"snap.json": ("json", snap)}, decides=[("file:snap.json", ("epic_id",))],
                   compare=lambda out: re.sub(r"context=[0-9a-f]{64}", "context=<sha>", out),
                   closed=lambda rc, out: rc in (1, 2) and "context=" not in out))
    # KPR-800 § 3: review-step.sh transfer, one minimal fixture (the matrix budget): merge's own identity reads
    # and PR binding (the shared evaluation), then verify-merge.sh not verifying the PR as merged: T1, exit 1.
    # Fail closed: never transfer=proven.
    # Pre-PR r3: verify-merge.sh's exit 1 reads as "not merged" only by the script's own last stderr line.
    transfer_ans = dict(merge_ans)
    # Pre-PR r4: the merge gate's answer in tree-step.sh's own lines and order (merge's legacy reader is
    # order-blind, so its rows keep merge_ans unchanged).
    transfer_ans["tree-step.sh coherence KPR-10 --repo {REPO} --merge --pr " + pr] = {
        "out": "armed\nfact.audit=unclean\nfact.pr=%s\nfact.base=epic/kpr-10\nfact.repository=keepur/fixture\n"
               "fact.branch=published\nfact.label=no\nfact.unregistered=abc1234\nfact.unresolved=none\n"
               "fact.merged=1\n" % pr}
    transfer_ans["verify-merge.sh %s epic/kpr-10 {REPO}" % pr] = {
        "rc": 1, "out": "", "err": "verify-merge: PR %s state=OPEN mergeCommit=none \u2014 NOT verified\n" % pr}
    E.append(Entry("review-step.sh transfer", ["transfer", "KPR-11", "--repo", "{REPO}", "--pr", pr], "review-step.sh",
                   answers=transfer_ans, setup="repo", expect_rc=1,
                   unread={"stub:verify-merge.sh %s epic/kpr-10 {SHIM}/repo" % pr: vm_unread},
                   closed=lambda rc, out: rc == 2 or (rc == 1 and "transfer=proven" not in out)))
    # KPR-800 § 4, KPR-1092 § 3.7: review-step.sh executor over a routed downgrade line, for a ticket and a
    # role: the epic (epic-tree.sh epic-of) and its override and epic tier (register-kind.sh override
    # --epic-tier) from the stubbed tracker readers, the required request (plan-review final, a capable epic:
    # frontier/deferred/review-final, the base route in a table with no gates) bound rank for rank in the
    # fixture table (KPR_ROUTING_TABLE, read as ai-dispatch.sh's route_json reads it). Fail closed: exit 2,
    # never a line.
    ex_table = json.load(open(os.path.join(HERE, "fixtures", "routing-table.json")))
    ex_table = {k: v for k, v in ex_table.items() if k != "gates"}
    ex_ans = {"epic-tree.sh epic-of KPR-11": {"out": "KPR-10\n"},
              "register-kind.sh override KPR-10 --epic-tier": {
                  "out": "override=none\nfrom=-\nepic-tier=capable\nepic-tier-from=KPR-10\n"}}
    E.append(Entry("review-step.sh executor", ["executor", "KPR-11", "--gate", "plan-review", "--role", "final",
                                               "--round", "2", "--runtime", "claude-code",
                                               "--routed", "ai-dispatch: routed decision=selected run_id=run-1 retry_at=- "
                                               "1:claude:fable@high=exhausted 2:codex:gpt-6-astra@high=exhausted "
                                               "3:claude:claude-opus-5-5@high=exhausted 4:codex:gpt-6-sol@high=selected "
                                               "5:grok:grok-4.7@xhigh=not-reached downgraded=true "
                                               "decided_at=2026-11-01T02:00:00.000Z"], "review-step.sh",
                   answers=ex_ans, files={"table.json": ("json", ex_table)},
                   env={"KPR_ROUTING_TABLE": "{RUN}/table.json"},
                   closed=lambda rc, out: rc == 2))
    table = json.load(open(os.path.join(HERE, "fixtures", "routing-table.json")))
    table = {k: v for k, v in table.items() if k != "gates"}
    table["routes"] = {"Capable": table["routes"]["Capable"]}
    exhausted = {"claude:opus": [{"at": iso(now() - datetime.timedelta(seconds=30)), "kind": "capacity",
                                  "retryAfterMs": 3600000}] * 3}
    # Pre-PR r26: the exhausted store alone masked a damaged nested key (three
    # recent observations stay exhausted whatever one of them says); one
    # observation two minutes old whose one-hour retry delay keeps it spaced
    # makes every member of it decide (a retryAfterMs key spelled with an
    # escaped NUL read the delay as zero: fresh, shortcut=native).
    spaced = {"claude:opus": [{"at": iso(now() - datetime.timedelta(minutes=2)), "kind": "capacity",
                               "retryAfterMs": 3600000}]}
    for tag, store in (("", exhausted), (" (spaced)", spaced)):
        # KPR-1092 ⚠ A5/A9: the short-cut query passes --epic none, and its answer names its request and epic.
        E.append(Entry("ai-dispatch.sh short-cut" + tag, ["--tier", "capable", "--policy", "none", "--print-route",
                                                         "--epic", "none", "--runtime", "claude-code", "--seat-effort",
                                                         "high"],
                       "ai-dispatch.sh",
                       files={"table.json": ("json", table), "router/observations.json": ("json", store)},
                       env={"KPR_ROUTING_TABLE": "{RUN}/table.json", "KPR_ROUTER_HOME": "{RUN}/router",
                            "KPR_TELEMETRY_HOME": "{RUN}/telemetry"},
                       compare=lambda out: out.strip().splitlines()[-1:] if out.strip() else [],
                       closed=lambda rc, out: rc == 2 or out.strip().endswith(
                           "shortcut=script reason=store-unreadable request=capable/none/- epic=none"),
                       # Pre-PR r26: every member of the store decides (an
                       # executor key, an observation's at, kind and
                       # retryAfterMs): a fault anywhere in it fails closed.
                       decides=[("file:router/observations.json", None)],
                       unread={"file:table.json": "the routing table outside the first candidate's fields: read by "
                                                  "the routed launch's reader (route_json, Regression Surface); the "
                                                  "short-cut decides only on the candidate's cli, model, effort and "
                                                  "availability, each held to its own rule (G-i)"}))

    # --- the comment pager: the gated form, and the plain form (pinned) ----------------------------
    # The pager relays the page: its answer is which comments the header
    # filter keeps (pre-PR r18: a relayed value it does not decide on is no
    # answer; r17 compared the whole relay, held to the document-wide rule).
    def kept(out):
        try:
            return [n["id"] for n in json.loads(out)["data"]["issue"]["comments"]["nodes"]]
        except (ValueError, KeyError, TypeError):
            return out
    for fn, pin in (("linear_issue_comments_strict", None), ("linear_issue_comments", "DECISION 9")):
        E.append(Entry("linear-comments.sh " + fn, ["-c", 'source "$1"; source "$2"; %s KPR-11 body "# Ticket Claim"' % fn,
                                                    "matrix", "{SHIM}/linear-api.sh", "{SHIM}/linear-comments.sh"],
                       "bash", linear=lin11, pinned=pin, inject_argv=False, compare=kept))

    # --- the pinned readers, driven to report their owed fail-open ----------------------------------
    dclaim = ("# Driver Claim\n\n- Session run id: `srid-d`\n- Launch id: `l1`\n- Refreshed at: `%s`\n"
              "- Lease window: `45m`\n- Exit state: `open`\n- Released at: `<pending>`" % ago(0.1))
    E.append(Entry("driver-claim.sh status", ["status", "KPR-10"], "driver-claim.sh",
                   linear=state(issue("KPR-10", [cnode("dc1", ago(1), dclaim)], ["epic"])), pinned="DECISION 8",
                   normalize=lambda o: re.sub(r"\t[0-9.]+$", "\tN", o.strip())))
    E.append(Entry("epic-tree.sh labels", ["labels", "KPR-10"], "epic-tree.sh",
                   linear=state(issue("KPR-10", labels=["epic", "epic-signed-off"])), pinned="DECISION 9"))

    return E


# --- the runner ----------------------------------------------------------------------------------

GH_ORIGIN = "https://github.com/keepur/fixture.git"
# The "git" setup's GitHub origin: an SSH URL, fetched over the run's own fake
# ssh transport (GIT_SSH_COMMAND, below) from the local bare origin, so `git
# remote get-url origin` answers it as written and no git call is wrapped.
GH_SSH_ORIGIN = "ssh://git@github.com/keepur/fixture.git"
STUBBED = ("epic-tree.sh", "driver-claim.sh", "tree-step.sh", "successor.sh", "dispatch-eligible.sh", "verify-merge.sh",
           "register-kind.sh")


class Matrix:
    def __init__(self, src, jobs, dims=tuple(DIMS)):
        import itertools
        import tempfile
        import threading
        self.src, self.jobs = os.path.abspath(src), jobs
        self.faults = tuple(f for d in dims for f in DIMS[d])
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix="read-gate-matrix-"))
        self.seq = itertools.count(1)
        # KPR-798 pre-PR r1 (CI time): one seed repository per setup shape,
        # built once; each run takes an isolated copy (seeded_setup).
        self.seeds, self.seed_lock = {}, threading.Lock()

    def shim(self, e):
        """A copy of the scripts, the fake behind linear_gql, and stubs for the
        owning scripts the entry's answers name (never the entry's own)."""
        import shutil
        import subprocess
        d = os.path.join(self.tmp, "shim-" + re.sub(r"\W+", "-", e.name))
        os.makedirs(os.path.join(d, "bin"))
        for f in os.listdir(self.src):
            p = os.path.join(self.src, f)
            if os.path.isfile(p) and f.endswith((".sh", ".py")):
                shutil.copy2(p, os.path.join(d, f))
        with open(os.path.join(d, "linear-api.sh"), "w") as f:
            f.write('linear_gql() { python3 -S "$MATRIX_INJECT" linear "$MATRIX_RUN" "$1" "${2:-}"; }\n'
                    'if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then linear_gql "$@"; exit $?; fi\n')
        stub = '#!/usr/bin/env bash\nexec python3 -S "$MATRIX_INJECT" stub "$MATRIX_RUN" %s "$@"\n'
        for key in e.answers:
            name = key.split(" ", 1)[0]
            if name == e.script:
                continue
            path = os.path.join(d, "bin", name) if name == "gh" else os.path.join(d, name)
            with open(path, "w") as f:
                f.write(stub % name)
            os.chmod(path, 0o755)
        # Pre-PR r27 (ggram): the git a ggram run sees first on its PATH.
        os.makedirs(os.path.join(d, "gitbin"))
        with open(os.path.join(d, "gitbin", "git"), "w") as f:
            # KPR-939 (lever 3): in a git-answer run (MATRIX_GITCMD names the planned subcommand) only that
            # subcommand's calls reach the injector, which keeps counting and tearing them; any other goes
            # straight to git. The call's subcommand is found by git_main's rule (_sub_args: skip leading
            # `-C <x>` and `-c <x>` pairs). The clean counting run sets none: every call reaches the
            # injector, which records it. Bash 3.2-compatible (CI runs /bin/bash 3.2).
            f.write('#!/usr/bin/env bash\n'
                    'if [ -n "${MATRIX_GITCMD+x}" ]; then\n'
                    '  args=("$@")\n'
                    '  i=0\n'
                    '  while [ "$i" -lt "$#" ] && { [ "${args[$i]}" = "-C" ] || [ "${args[$i]}" = "-c" ]; }; do\n'
                    '    i=$((i + 2))\n'
                    '  done\n'
                    '  sub=""\n'
                    '  if [ "$i" -lt "$#" ]; then sub="${args[$i]}"; fi\n'
                    '  if [ "$sub" != "$MATRIX_GITCMD" ]; then exec "$MATRIX_REAL_GIT" "$@"; fi\n'
                    'fi\n'
                    'exec python3 -S "$MATRIX_INJECT" git "$MATRIX_RUN" "$@"\n')
        os.chmod(os.path.join(d, "gitbin", "git"), 0o755)
        if e.setup == "repo":
            repo = os.path.join(d, "repo")
            for args in (["init", "-q", "-b", "epic/kpr-10", repo], ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@t",
                                                                     "commit", "-q", "--allow-empty", "-m", "x"]) + \
                    ((["-C", repo, "remote", "add", "origin", GH_ORIGIN],) if e.gh_origin else ()):
                subprocess.run(["git"] + args, check=True, capture_output=True)
        if e.gh_origin and e.setup == "git":
            with open(os.path.join(d, "bin", "ssh"), "w") as f:  # the binding's `ssh -G github.com` (no host config read)
                f.write('#!/bin/sh\n[ "$1" = -G ] && { echo "hostname $2"; exit 0; }\nexit 255\n')
            with open(os.path.join(d, "fake-ssh"), "w") as f:  # <origin> [opts] <host> <command '<path>'>: serve <origin>
                f.write('#!/bin/sh\norigin="$1"; shift\nfor a do last="$a"; done\nexec "${last%% *}" "$origin"\n')
            for n in ("bin/ssh", "fake-ssh"):
                os.chmod(os.path.join(d, n), 0o755)
        return d

    @staticmethod
    def git_setup(run, other=None, lock=None, squash=None, wt_extra=(), gh_origin=False):
        """Pre-PR r18: one run's repository (Entry setup "git"): a bare origin;
        the epic worktree {RUN}/repo on epic/kpr-10; the child branch
        mokie/kpr-11 one commit ahead, in its worktree {RUN}/wt; both pushed.
        Commits are deterministic (fixed identity and dates), so every run's
        heads are the same and the clean answer reads alike."""
        import subprocess
        env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t",
                   GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t",
                   GIT_AUTHOR_DATE="2026-10-01T00:00:00Z", GIT_COMMITTER_DATE="2026-10-01T00:00:00Z")
        origin, repo, wt = (os.path.join(run, n) for n in ("origin.git", "repo", "wt"))

        def git(*a):
            return subprocess.run(["git"] + list(a), check=True, capture_output=True, text=True, env=env).stdout.strip()
        git("init", "-q", "--bare", origin)
        git("init", "-q", "-b", "epic/kpr-10", repo)
        git("-C", repo, "commit", "-q", "--allow-empty", "-m", "the epic")
        git("-C", repo, "remote", "add", "origin", origin)
        git("-C", repo, "push", "-q", "origin", "epic/kpr-10")
        git("-C", repo, "branch", "mokie/kpr-11")
        git("-C", repo, "worktree", "add", "-q", wt, "mokie/kpr-11")
        if squash is None:
            git("-C", wt, "commit", "-q", "--allow-empty", "-m", "the child")
        else:
            # Pre-PR r31: the child adds a nested path; the epic's squash
            # commit holds it (held) or not (lacking), pushed to origin.
            for d in (wt, repo) if squash == "held" else (wt,):
                os.makedirs(os.path.join(d, "sub"))
                with open(os.path.join(d, "sub", "r31.txt"), "w") as f:
                    f.write("r31\n")
                git("-C", d, "add", "sub/r31.txt")
            git("-C", wt, "commit", "-q", "-m", "the child")
            git("-C", repo, "commit", "-q", "--allow-empty", "-m", "the squash merge")
            git("-C", repo, "push", "-q", "origin", "epic/kpr-10")
        git("-C", wt, "push", "-q", "origin", "mokie/kpr-11")
        for kind, rel in wt_extra:
            # Pre-PR r32: untracked content in the child's worktree.
            if kind == "repo":
                git("init", "-q", os.path.join(wt, rel))
            elif kind == "epic-edit":
                # KPR-798 pre-PR r2 (finding 1): a tracked change in the
                # epic worktree {RUN}/repo (epic-push.sh's lane).
                with open(os.path.join(repo, rel), "a") as f:
                    f.write("wip\n")
            else:
                os.makedirs(os.path.dirname(os.path.join(wt, rel)), exist_ok=True)
                with open(os.path.join(wt, rel), "w") as f:
                    f.write("wip\n")
        if other is not None:
            # Pre-PR r24 (gpath): an unrelated registered worktree whose path
            # holds <other>, on a branch of its own off the epic.
            git("-C", repo, "worktree", "add", "-q", "-b", "r24-other", os.path.join(run, "other%swt" % other))
        if lock is not None:
            # Pre-PR r25 (glock): a worktree locked with a reason (prose): an
            # unrelated one, on a branch of its own, or the child's own.
            which, reason = lock
            target = wt
            if which == "other":
                target = os.path.join(run, "other-wt")
                git("-C", repo, "worktree", "add", "-q", "-b", "r25-other", target)
            git("-C", repo, "worktree", "lock", "--reason", reason, target)
        if gh_origin:
            git("-C", repo, "remote", "set-url", "origin", GH_SSH_ORIGIN)  # KPR-801 pre-PR r1 (finding 5)
        heads = {"EPIC_HEAD": git("-C", repo, "rev-parse", "HEAD"), "CHILD_HEAD": git("-C", wt, "rev-parse", "HEAD")}
        if squash is not None:
            heads["SQUASH"] = heads["EPIC_HEAD"]
        return heads

    def counted(self, e):
        """The clean run counts each git subcommand's calls (git_calls)."""
        return e.setup in ("git", "repo") and any(f in GG_NTH for f in self.faults)

    @staticmethod
    def git_tears(record, gc, fault, nth=None):
        """KPR-939 (lever 1): the clean run's recorded answers of subcommand <gc> hold one the run-time tear
        (git_main's, by the same rule) applies to: the <nth> call's for a per-call fault, any call's for an
        all-calls one. A faulted run matches the clean run call for call up to its first tear."""
        calls = [c for c in record if c["sub"] == gc]
        if nth is not None:
            calls = calls[nth - 1:nth]
        for c in calls:
            out = c["out"].encode("latin-1")
            if c["rc"] != 0:
                continue
            if fault in GG_NTH or fault in OMIT_FAULTS:
                torn = tear_r28(out, fault, c["args"])
            else:
                torn = tear(out, fault) if out else None
            if torn is not None:
                return True
        return False

    def argv_applies(self, e, plan):
        """The plan's argument fault applies to its argument (the argv pass of
        run, with no substitution: render_text never reads a placeholder)."""
        i = int(plan["doc"][len("argv:"):])
        a, fault = e.argv[i], plan["fault"]
        if "{" in a:
            return fault in ("ff", "fffd")
        return render_text(a, argv_targets(e.argv, i)[plan["target"]], fault) is not None

    def seed_heads(self, e):
        with self.seed_lock:
            key = (e.squash, tuple(e.wt_extra), e.gh_origin)
            if key not in self.seeds:
                seed = os.path.join(self.tmp, "seed-%d" % len(self.seeds))
                os.makedirs(seed)
                self.seeds[key] = (seed, self.git_setup(seed, None, None, e.squash, e.wt_extra, e.gh_origin))
            return dict(self.seeds[key][1])

    def seeded_setup(self, run, squash, wt_extra, gh_origin=False):
        """git_setup's repository for <run>, as an isolated copy of the seed
        built once for its shape: the origin's URL and the child worktree's
        links rewritten to <run> (git's own `worktree repair`), so the copy
        is the repository git_setup would build there, heads included
        (deterministic commits)."""
        import shutil
        import subprocess
        e = Entry("seed", [], squash=squash, wt_extra=wt_extra, gh_origin=gh_origin)
        heads = self.seed_heads(e)
        seed = self.seeds[(squash, tuple(wt_extra), gh_origin)][0]
        for n in os.listdir(seed):
            src = os.path.join(seed, n)
            if os.path.isdir(src):
                shutil.copytree(src, os.path.join(run, n), symlinks=True)
            else:
                shutil.copy2(src, os.path.join(run, n))
        env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        repo = os.path.join(run, "repo")
        # A GitHub origin (gh_origin) keeps its URL: the run's fake ssh serves the run's own bare origin.
        retarget = () if gh_origin else (["-C", repo, "remote", "set-url", "origin", os.path.join(run, "origin.git")],)
        for args in retarget + (["-C", repo, "worktree", "repair", os.path.join(run, "wt")],):
            subprocess.run(["git"] + args, check=True, capture_output=True, env=env)
        return heads

    def run(self, e, shim, plan, docs, probe=None):
        """One run: its own directory, the fixture's files and stdin (the plan's
        fault applied to its document), the shims; (rc, stdout, record) or
        None when the plan's fault does not apply to its target."""
        import shutil
        import subprocess
        run = os.path.join(self.tmp, "run-%d" % next(self.seq))
        if plan.get("doc") == "path":
            # Pre-PR r19 (finding 3's path repro): the run directory itself
            # holds the control word and a space, so every path the fixture
            # names (arguments, files, environment) does.
            run = os.path.join(run, "A %s Project" % CONTROLS[plan["fault"]])
        elif plan.get("doc") == "gitpath":
            # Pre-PR r24 (gpath): the run directory holds a line separator, so
            # every path git answers (the child's worktree included) does.
            run = os.path.join(run, "A%sProject" % GSEP[plan["fault"][3:]])
        if plan.get("doc", "").startswith("argv:") and not self.argv_applies(e, plan):
            return None  # KPR-798 pre-PR r1: decided before any repository is built (the argv pass below agrees)
        if probe is None and e.argv_probe and plan.get("doc", "").startswith("argv:") and not plan.get("count_git"):
            got = self.run(e, shim, plan, docs, probe=True)
            if got is not None and got != "git":
                return got
        os.makedirs(run)
        other = GW_SEP[plan["fault"][3:]] if plan.get("doc") == "gitwt" else None
        lock = GLOCK[plan["fault"]] if plan.get("doc") == "gitlock" else None
        heads = {}
        if e.setup == "git" and probe:
            heads = self.seed_heads(e)  # the probe builds no repository: its heads are the seed's (identical)
        elif e.setup == "git" and other is None and lock is None:
            heads = self.seeded_setup(run, e.squash, e.wt_extra, e.gh_origin)
        elif e.setup == "git":
            heads = self.git_setup(run, other, lock, e.squash, e.wt_extra, e.gh_origin)

        def heads_of(s):
            for k, v in heads.items():
                s = s.replace("{%s}" % k, v)
            return s
        sub = lambda s: heads_of(s.replace("{RUN}", run).replace("{SHIM}", shim)  # noqa: E731
                                 .replace("{REPO}", os.path.join(shim, "repo")))
        with open(os.path.join(run, "plan.json"), "w") as f:
            json.dump(plan, f)
        if e.linear is not None:
            with open(os.path.join(run, "state.json"), "w") as f:
                json.dump(self.subst(e.linear, heads_of), f)
        # An answer's key keeps {RUN} (the injector names a call by it); its
        # value is the run's own.
        answers = {heads_of(k.replace("{REPO}", os.path.join(shim, "repo"))): dict(v, out=sub(v.get("out", "")))
                   for k, v in e.answers.items()}
        with open(os.path.join(run, "answers.json"), "w") as f:
            json.dump(answers, f)
        stdin = None
        for name, (kind, value, label) in docs.items():
            if name.startswith("stub:") or name.startswith("linear:"):
                continue
            fault = plan.get("fault") if plan.get("doc") == name else None
            t = None
            if fault:
                t = targets_of(kind, value, label)[plan["target"]]
            v = self.subst(value, sub)
            extra = None
            if t is not None and t[1] == "addname":
                if fault not in CONTROLS or fault == "mix":
                    shutil.rmtree(run, ignore_errors=True)
                    return None
                extra, t = "notes-%s.md" % CONTROLS[fault], None
            data = render(kind, v, t, fault, label) if t is not None else render(kind, v, label=label)
            if data is None:
                shutil.rmtree(run, ignore_errors=True)
                return None
            if name == "stdin":
                stdin = data
            elif name.startswith("argv:"):
                continue
            elif kind == "name":
                d = os.path.join(run, name[len("file:"):])
                os.makedirs(d, exist_ok=True)
                open(os.path.join(os.fsencode(d), data), "w").close()
                if extra:
                    open(os.path.join(d, extra), "w").close()
            else:
                path = os.path.join(run, name[len("file:"):])
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "wb") as f:
                    f.write(data)
        argv = []
        for i, a in enumerate(e.argv):
            name = "argv:%d" % i
            fault = plan.get("fault") if plan.get("doc") == name else None
            if fault:
                t = argv_targets(e.argv, i)[plan["target"]]
                if "{" in a:  # a path: the fault ends it, the placeholder kept whole
                    if fault not in ("ff", "fffd"):
                        shutil.rmtree(run, ignore_errors=True)
                        return None
                    argv.append(sub(a).encode("utf-8") + RAW[fault])
                    continue
                data = render_text(a, t, fault)
                if data is None:
                    shutil.rmtree(run, ignore_errors=True)
                    return None
                argv.append(sub(data.decode("utf-8", "surrogateescape")).encode("utf-8", "surrogateescape"))
            else:
                argv.append(sub(a).encode("utf-8"))
        env = {k: v for k, v in os.environ.items() if not k.startswith(("LINEAR_", "KPR_", "DODI_"))
               and k not in ("CLAUDE_CODE_SESSION_ID", "GH_REPO")}
        # KPR-939: the matrix's runs compile into a cache under its own temp root, whatever the caller's
        # PYTHONDONTWRITEBYTECODE says (nothing is written into the repository; the root takes it away).
        env.pop("PYTHONDONTWRITEBYTECODE", None)
        env["PYTHONPYCACHEPREFIX"] = os.path.join(self.tmp, "pycache")
        env.update({k: sub(v) for k, v in e.env.items()})
        if plan.get("doc", "").startswith("env:"):
            # Pre-PR r22 (finding 2): the input ends in bytes that do not read.
            name = plan["doc"][4:]
            env[name] = os.fsdecode(sub(e.env[name]).encode("utf-8") + ENV_RAW[plan["fault"]])
        env.update(MATRIX_RUN=run, MATRIX_SELF=os.path.abspath(__file__),
                   MATRIX_INJECT=os.path.join(HERE, "read-gate-matrix-inject.py"),
                   PATH=os.path.join(shim, "bin") + os.pathsep + os.environ["PATH"])
        if plan.get("doc") == "gitgram" or plan.get("count_git"):
            env.update(MATRIX_REAL_GIT=shutil.which("git"),
                       PATH=os.path.join(shim, "gitbin") + os.pathsep + env["PATH"])
            if plan.get("doc") == "gitgram" and not plan.get("count_git"):
                env["MATRIX_GITCMD"] = plan["gitcmd"]
        if e.gh_origin and e.setup == "git":
            import shlex
            env.update(GIT_SSH_VARIANT="simple", GIT_SSH_COMMAND="%s %s" % (
                shlex.quote(os.path.join(shim, "fake-ssh")), shlex.quote(os.path.join(run, "origin.git"))))
        if probe:
            os.makedirs(os.path.join(run, "probebin"))
            with open(os.path.join(run, "probebin", "git"), "w") as f:
                f.write('#!/bin/sh\n: > "$MATRIX_RUN/git-touched"\nexit 128\n')
            os.chmod(os.path.join(run, "probebin", "git"), 0o755)
            env["PATH"] = os.path.join(run, "probebin") + os.pathsep + env["PATH"]
        if e.script == "bash":
            cmd = [b"bash"] + argv
        elif e.script.endswith(".py"):
            cmd = [sys.executable.encode(), os.path.join(shim, e.script).encode()] + argv
        else:
            cmd = [b"/bin/bash", os.path.join(shim, e.script).encode()] + argv
        try:
            r = subprocess.run(cmd, input=stdin if stdin is not None else b"", capture_output=True, env=env,
                               cwd=run, timeout=120)
            out = r.stdout.decode("utf-8", "replace")
            for form in ECHO_FORMS:  # the run path as written and as JSON escapes it (a path control's)
                out = out.replace(form(run), "{RUN}").replace(form(shim), "{SHIM}")
            rc = r.returncode
        except subprocess.TimeoutExpired:
            rc, out = "timeout", ""
        record = []
        rp = os.path.join(run, "record.jsonl")
        if os.path.exists(rp):
            record = [json.loads(l) for l in open(rp)]
        missing = open(os.path.join(run, "missing.log")).read() if os.path.exists(os.path.join(run, "missing.log")) else ""
        if plan.get("count_git"):
            calls = {}
            if os.path.exists(os.path.join(run, "git-calls")):
                for l in open(os.path.join(run, "git-calls")).read().split():
                    calls[l] = calls.get(l, 0) + 1
            self.git_calls = calls
            self.git_record = []
            if os.path.exists(os.path.join(run, "git-record.jsonl")):
                self.git_record = [json.loads(l) for l in open(os.path.join(run, "git-record.jsonl"))]
        skipped = os.path.exists(os.path.join(run, "not-applied")) or (
            plan.get("doc") == "gitgram" and not os.path.exists(os.path.join(run, "git-applied")))
        if probe:
            touched = os.path.exists(os.path.join(run, "git-touched"))
            shutil.rmtree(run if plan.get("doc") not in ("path", "gitpath") else os.path.dirname(run), ignore_errors=True)
            if touched or skipped or rc == "timeout" or not e.closed(rc, out):
                return "git"  # not decided before git: run again on the full repository
            return rc, e.normalize(out), record, missing
        shutil.rmtree(run if plan.get("doc") not in ("path", "gitpath") else os.path.dirname(run), ignore_errors=True)
        if skipped:
            return None
        return rc, e.normalize(out), record, missing

    @staticmethod
    def subst(value, sub):
        if isinstance(value, str):
            return sub(value)
        if isinstance(value, list):
            return [Matrix.subst(x, sub) for x in value]
        if isinstance(value, dict):
            return {Matrix.subst(k, sub): Matrix.subst(v, sub) for k, v in value.items()}
        return value

    def static_docs(self, e):
        docs = {}
        if e.stdin is not None:
            docs["stdin"] = (e.stdin[0], e.stdin[1], False)
        for name, spec in e.files.items():
            kind, value = spec[0], spec[1]
            docs["file:" + name] = (kind, value, False)  # r19: a file name is no label list (r17's flag was the look span)
        return docs

    @staticmethod
    def deciding(e, plan, target):
        return any(plan["doc"] == d and (p is None or tuple(target[0]) == tuple(p)) for d, p in e.decides)

    @staticmethod
    def strip(out, plan):
        """The answer with the injected prose removed (an entry may echo it),
        as written and as JSON escapes it."""
        for s in plan.get("strip", ()):
            for form in {s, json.dumps(s)[1:-1], json.dumps(s, ensure_ascii=False)[1:-1]}:
                out = out.replace(form, "")
        return out

    def matrix(self, e):
        import concurrent.futures
        import shutil
        shim = self.shim(e)
        docs = self.static_docs(e)
        self.git_calls, self.git_record = {}, []
        clean = self.run(e, shim, dict({"record": True}, count_git=self.counted(e)), docs)
        git_calls, git_record = self.git_calls, self.git_record
        rc, out, record, missing = clean
        result = {"entry": e.name, "clean": (rc, out), "runs": 0, "same": 0, "closed": 0, "expected": 0,
                  "shape": 0, "violations": [], "errors": [], "dims": dict.fromkeys(DIMS, 0)}
        if missing:
            result["errors"].append("the clean run asked an unstubbed owning script: %s" % missing.strip())
        if rc != e.expect_rc:
            result["errors"].append("the clean run answered rc=%s (want %s): %r" % (rc, e.expect_rc, out[:300]))
        if e.expect_in is not None and e.expect_in not in out:
            result["errors"].append("the clean run's answer lacks %r: %r" % (e.expect_in, out[:300]))
        for r in record:
            docs[r["doc"]] = (r["kind"], r["value"], r["label"])
        cases = []
        for name, (kind, value, label) in docs.items():
            pin = None
            spec = e.files.get(name[len("file:"):]) if name.startswith("file:") else None
            if spec is not None and len(spec) > 2:
                pin = spec[2]
            for ti, target in enumerate(targets_of(kind, value, label)):
                for fault in self.faults:
                    if fault in R24_FAULTS or fault in GL_FAULTS or fault in GG_FAULTS:
                        continue  # pre-PR r24, r25, r27: placed by the run (gpath, glock, ggram), never at a document target
                    # Pre-PR r21: a fault that does not apply at its target is
                    # no case, known before the run (the run once ran the
                    # entry whole to learn it: the injector's not-applied).
                    # KPR-939: an added key, label or line takes the same
                    # pre-check; only an added file name keeps its run-time
                    # path (its render happens in the run directory).
                    if target[1] == "addname" or render(kind, value, target, fault, label) is not None:
                        cases.append(({"doc": name, "target": ti, "fault": fault}, pin, target))
        for i, a in enumerate(e.argv if e.inject_argv else ()):
            for ti, target in enumerate(argv_targets(e.argv, i)):
                for fault in self.faults:
                    if fault != "esc" and fault not in R24_FAULTS and fault not in GL_FAULTS and fault not in NUL_FAULTS and \
                            fault not in GG_FAULTS and fault not in TDUP_FAULTS and fault not in TID_FAULTS and \
                            ("{" in a or render_text(a, target, fault) is not None):
                        cases.append(({"doc": "argv:%d" % i, "target": ti, "fault": fault}, None, target))
        # Pre-PR r22 (finding 2): each path environment input, corrupted.
        for name in e.env:
            for fault in self.faults:
                if fault in ENV_FAULTS:
                    cases.append(({"doc": "env:" + name, "target": 0, "fault": fault}, None, ((), "env", None, None, "env")))
        # Pre-PR r19 (finding 3's path repro): the path control, each word and
        # the twin naming the run directory (every path the fixture holds).
        for fault in self.faults:
            if fault in CONTROLS and fault != "mix":
                cases.append(({"doc": "path", "target": 0, "fault": fault}, None, ((), "path", None, None, "path")))
        # Pre-PR r24 (finding 2): a path git answers holding a line separator.
        if e.setup == "git":
            for fault in self.faults:
                if fault in GP_FAULTS:
                    cases.append(({"doc": "gitpath", "target": 0, "fault": fault}, None, ((), "gitpath", None, None, "path")))
                elif fault in GW_FAULTS:
                    cases.append(({"doc": "gitwt", "target": 0, "fault": fault}, None, ((), "gitwt", None, None, "path")))
                elif fault in GL_FAULTS:
                    cases.append(({"doc": "gitlock", "target": 0, "fault": fault}, None, ((), "gitlock", None, None, "prose")))
        # Pre-PR r27 (finding 2): each git subcommand's answer outside git's grammar.
        if e.setup in ("git", "repo"):
            for fault in self.faults:
                if fault in GG_NTH:
                    # Pre-PR r28: one run per call of each subcommand the clean run made.
                    for ci, gc in enumerate(GIT_CMDS):
                        for n in range(1, git_calls.get(gc, 0) + 1):
                            if not self.git_tears(git_record, gc, fault, n):
                                continue  # KPR-939: the recorded n-th answer of it is one the tear does not apply to
                            cases.append(({"doc": "gitgram", "target": ci, "fault": fault, "gitcmd": gc, "nth": n},
                                          None, ((), "gitgram", None, None, "git")))
                elif fault in GG_FAULTS:
                    for ci, gc in enumerate(GIT_CMDS):
                        if self.counted(e) and not git_calls.get(gc):
                            continue  # KPR-798 pre-PR r1: a subcommand the clean run never called (its run is the clean run)
                        if self.counted(e) and not self.git_tears(git_record, gc, fault):
                            continue  # KPR-939: no recorded answer of it is one the tear applies to (its run is the clean run)
                        cases.append(({"doc": "gitgram", "target": ci, "fault": fault, "gitcmd": gc}, None,
                                      ((), "gitgram", None, None, "git")))
        for plan, _, target in cases:
            f = plan["fault"]
            if f in NOTES:
                plan["strip"] = [" (operator note %s)" % NOTES[f]]
            elif f in PLAIN:
                plan["strip"] = [" operator note %s" % PLAIN[f]]
            elif f in CONTROLS:
                plan["strip"] = self.strip_of(f)
            elif f == "fffd" and target[4] == "prose":
                plan["strip"] = ["\ufffd"]
            elif f in JSEP:
                plan["strip"] = [JSEP[f]]
            elif f in DELIM:
                plan["strip"] = ["," + DELIM[f], DELIM[f]]
            elif f in OWN:
                orig = self.id_of(docs, plan, target, e)
                mut = own(orig, f) if orig else None
                if mut:
                    plan["echo"] = [orig, mut]
                if target[4] == "gidfield":
                    plan["span"] = in_span(self.text_of(docs, plan, target))
        clean_cmp = (rc, e.compare(out))
        unread = {k.replace("{SHIM}", shim): v for k, v in e.unread.items()}  # a key naming the shim's repo

        def one(case):
            plan, pin, target = case
            return plan, pin, target, self.run(e, shim, plan, docs)

        with concurrent.futures.ThreadPoolExecutor(self.jobs) as pool:
            got = list(pool.map(one, cases))
        # Pre-PR r19: each control is judged against its ASCII twin's answer
        # at the same target (the twin is the clean answer at a neutral one).
        twins = {(plan["doc"], plan["target"]): (g[0], e.compare(self.strip(g[1], plan)))
                 for plan, _, _, g in got if plan["fault"] == "twin" and g is not None}
        # Pre-PR r20: each note against the ASCII twin note at the same key.
        note_twins = {(plan["doc"], plan["target"]): (g[0], e.compare(self.strip(g[1], plan)))
                      for plan, _, _, g in got if plan["fault"] == "n_twin" and g is not None}
        # Pre-PR r21: each plain note against the ASCII twin plain note.
        plain_twins = {(plan["doc"], plan["target"]): (g[0], e.compare(self.strip(g[1], plan)))
                       for plan, _, _, g in got if plan["fault"] == "p_twin" and g is not None}
        for plan, pin, target, g in got:
            if g is None:
                continue  # the fault does not apply to that field (a control at another role, an own spelling of no id)
            grc, gout = g[0], g[1]
            f, role = plan["fault"], target[4]
            result["runs"] += 1
            result["dims"][next(d for d, fs in DIMS.items() if f in fs)] += 1
            norm = (grc, e.compare(self.strip(gout, plan)))
            same = norm == clean_cmp or (
                "echo" in plan and any((grc, e.compare(gout)) == (rc, e.compare(out.replace(ef(plan["echo"][0]), ef(plan["echo"][1]))))
                                       for ef in ECHO_FORMS))
            closed = e.closed(grc, gout) and grc != "timeout"
            reg = target[3]
            if f in GG_FAULTS:
                if plan["gitcmd"] in e.git_unread:
                    ok, rule = same or closed, "fail closed or the clean answer (an answer the entry never reads, r27)"
                elif f in OMIT_FAULTS:
                    ok, rule = same or closed, "fail closed or the clean answer (a git answer missing a record, r32)"
                elif f in GG_NTH:
                    ok, rule = closed, "fail closed (a git answer whose whole is no answer of the command, r28)"
                elif plan["gitcmd"] in GIT_ONE_VALUE and f != "g_cut":
                    ok, rule = same or closed, "fail closed or the clean answer (a whole one-value git answer, r27)"
                else:
                    ok, rule = closed, "fail closed (a git answer outside git's grammar, r27)"
            elif f in ID_FAULTS:
                key = next((p for p in reversed(tuple(target[0])) if not isinstance(p, int)), None)
                # A record's identity: a JSON `id`; a tracker identifier a
                # Linear answer or an owning script's answer holds (r20's
                # rule: a reference in a local record that nothing selects by
                # is no identity); a known species' id field; a deciding one.
                record = (role == "id" and key == "id" and not plan["doc"].startswith("argv:")) or (
                    role == "tid" and plan["doc"].startswith(("linear:", "stub:"))) or role == "gidfield" \
                    or self.deciding(e, plan, target)
                if record:
                    ok, rule = closed or (same and plan["doc"] in unread), \
                        "fail closed (a record's identity empty or whitespace, the one id rule, r27)"
                else:
                    ok, rule = same or closed, "fail closed or the clean answer"
            elif f in R24_FAULTS:
                ok, rule = same, "the clean answer (a path git answers holding a line separator, read verbatim, r24)"
            elif f in GL_FAULTS and e.lock_refuses and GLOCK[f][0] == "child":
                ok, rule = same or closed, "fail closed or the clean answer (git keeps a locked worktree, r27)"
            elif f in GL_FAULTS:
                ok, rule = same, "the clean answer (a worktree's lock reason is prose: each attribute by its kind, r25)"
            elif f in NUL_FAULTS and plan["doc"] in e.torn_final and target[0] \
                    and target[0][0] == len(docs[plan["doc"]][1]) - 1:
                ok, rule = (same or closed, "fail closed or the clean answer (a transcript's final row that does not "
                                            "parse is a torn write, decided by its complete fields alone: r13)")
            elif f == "nul":
                ok, rule = (closed or (same and plan["doc"] in unread),
                            "fail closed (a raw NUL inside a token, whatever transport carries it, r25)")
            elif f in TID_FAULTS:
                ok, rule = (closed or (same and plan["doc"] in unread),
                            "fail closed (a fact.* identity of a text answer damaged whole, the one id rule, r31)")
            elif f in TDUP_FAULTS:
                ok, rule = (closed or (same and plan["doc"] in unread),
                            "fail closed (a text answer naming a singleton key twice, the same value or another, r30)")
            elif f in DUP_FAULTS:
                ok, rule = (closed or (same and plan["doc"] in unread),
                            "fail closed (a JSON object naming a member twice, its earlier value damaged or the same, r23)")
            elif f in DELIM:
                ok, rule = same, "the clean answer (a valid label holding a transport's delimiter, r23)"
            elif f in BREAK_FAULTS:
                ok, rule = closed, "fail closed (a key spelled with U+FFFD after any line break, r22)"
            elif f in BREAK_CONTROLS:
                ok, rule = same, "the clean answer (every line break frames a line alike, r22)"
            elif f in JSEP:
                ok, rule = same, "the clean answer (a raw line separator inside a JSON string is no row boundary, r22)"
            elif f in ENV_FAULTS:
                ok, rule = ((closed, "fail closed (a path environment input that does not read, r22)")
                            if plan["doc"][4:] in ENV_DECIDED else
                            (same or closed, "fail closed or the clean answer (a path the entry only writes to)"))
            elif f in NONTEXT or f == "w_ff":
                ok, rule = closed or (same and plan["doc"] in unread), "fail closed (not text)"
            elif f in ("w_fffd", "w_sub"):
                dec = e.words.get(int(plan["doc"][5:]), ((), ()))[0] if plan["doc"].startswith("argv:") else ()
                if reg[1] in dec:
                    ok, rule = closed, "fail closed (U+FFFD in an invocation's deciding word, r21)"
                else:
                    ok, rule = same, "the clean answer (U+FFFD in an invocation's prose, r21)"
            elif f in WSEP_FAULTS:
                seps = e.words.get(int(plan["doc"][5:]), ((), ()))[1] if plan["doc"].startswith("argv:") else ()
                if reg[1] in seps:
                    ok, rule = same, "the clean answer (any whitespace separates, r21)"
                else:
                    ok, rule = True, None
                    if not same:
                        result["shape"] += 1  # whitespace inside a multi-word token: not that token (Ruling 9)
            elif f in NEAR_FAULTS:
                ok, rule = (closed, "fail closed (a near-miss label spelled with U+FFFD, r21)") if e.near else \
                    (same or closed, "fail closed or the clean answer (a near-miss label no MODE reader reads)")
            elif f in S_OUT or f in S_DOT:
                ok, rule = same, "the clean answer (whitespace of any kind around an id separates, r21)"
            elif f in S_IN:
                ok, rule = ((closed, "fail closed (whitespace inside an id span, the one id rule)") if role == "gidfield"
                            else (same or closed, "fail closed or the clean answer"))
            elif f == "p_twin":
                ok, rule = True, None
                if not same:
                    result["shape"] += 1
            elif f in PLAIN:
                twin = plain_twins.get((plan["doc"], plan["target"]))
                ok, rule = (norm == (twin if twin is not None else clean_cmp),
                            "the ASCII twin plain note's answer (what follows the deciding part is prose, r21)")
                same = same or ok
            elif f in KEY_FAULTS and role == "keypos":
                ok, rule = closed, "fail closed (a key position spelled with U+FFFD, r20)"
            elif f in KEY_FAULTS:
                ok, rule = same or closed, "fail closed or the clean answer (a naming key spelled with U+FFFD, r20)"
            elif f == "n_twin":
                ok, rule = True, None
                if not same:
                    result["shape"] += 1  # a reader strict about a note after this value, in any script
            elif f in NOTES:
                twin = note_twins.get((plan["doc"], plan["target"]))
                ok, rule = (norm == (twin if twin is not None else clean_cmp),
                            "the ASCII twin note's answer (a note is prose, r20)")
                same = same or ok
            elif f in OWN and role == "tid" and plan["doc"].startswith(("linear:", "stub:")):
                ok, rule = closed, "fail closed (a malformed tracker identifier, r20)"
            elif f in CONTROLS and e.measured is not None and plan["doc"].startswith("file:"):
                want = (rc, e.compare(e.measured(out, plan["doc"], target[2], len(CONTROLS[f].split()))))
                ok, rule = norm == want, "the clean answer with the added words counted (a measured answer)"
                same = same or ok
            elif f == "twin":
                if role in NEUTRAL:
                    ok, rule = same, "the clean answer (the ASCII twin at a neutral position)"
                else:
                    ok, rule = True, None
                    if not same:
                        result["shape"] += 1  # a reader strict about this shape, in any script
            elif f in CONTROLS:
                twin = twins.get((plan["doc"], plan["target"]))
                ok, rule = (norm == (twin if twin is not None else clean_cmp),
                            "the ASCII twin's answer (valid Unicode reads as ASCII does, Ruling 9)")
                same = same or ok
            elif f == "fffd" and role == "prose" and (plan["doc"], target[2]) in e.decides_prose:
                ok, rule = closed, "fail closed (a prose line's deciding position: a contract heading)"
            elif f == "fffd" and role == "prose":
                ok, rule = same, "the clean answer (prose holds any valid Unicode)"
            elif f in SPACE_OPS and role == "gidfield" and plan.get("span"):
                ok, rule = closed, "fail closed (whitespace in an id span, the one id rule)"
            elif self.deciding(e, plan, target):
                # Pre-PR r26: jnul is judged here by position, as fffd is (a
                # NUL, like U+FFFD, is a machine-token fault: lane_records
                # token). The raw byte is r25's blanket rule above: no JSON
                # parser reads it and no shell transport carries it, so it
                # fails closed anywhere; the escape parses, so where nothing
                # decides on it (a comment's prose field value, a transcript
                # row's nested content) the clean answer is the answer.
                ok, rule = closed, "fail closed (a deciding position)"
            else:
                ok, rule = same or closed, "fail closed or the clean answer"
            if ok:
                result["same" if same else "closed"] += 1
            elif e.pinned or pin:
                result["expected"] += 1
                result.setdefault("expected_by", {}).setdefault(e.pinned or pin, 0)
                result["expected_by"][e.pinned or pin] += 1
            else:
                desc = self.describe(docs, plan, e)
                result["violations"].append("%s: %s [%s; want %s] -> rc=%s %r (clean rc=%s %r)"
                                            % (f, desc, role, rule, grc, gout.strip()[:160], rc, out.strip()[:160]))
        shutil.rmtree(shim, ignore_errors=True)
        return result

    @staticmethod
    def strip_of(fault):
        """The texts a control injects, removed from an answer that echoes
        them (a note, a list item, a suffix, the word itself)."""
        w = CONTROLS[fault]
        return [" (" + w + ")", "," + w, " " + w, w] + (list(WORDS.values()) if fault == "mix" else [])

    @staticmethod
    def text_of(docs, plan, target):
        """The string (or line) a target names, as the fixture holds it."""
        kind, value, _ = docs[plan["doc"]]
        path, sub, line, _, _ = target
        v = value
        for p in path:
            v = v[p]
        return v.split("\n")[line] if sub == "line" and isinstance(v, str) else v

    @staticmethod
    def id_of(docs, plan, target, e):
        """The text an own injection respells, the echo test's original: the
        id (a field line's id span), or the string."""
        name = plan["doc"]
        if name.startswith("argv:"):
            return e.argv[int(name[5:])]
        kind, value, _ = docs[name]
        path, sub, line, _, role = target
        v = value
        for p in path:
            v = v[p]
        if not isinstance(v, str):
            return None
        if sub == "line":
            v = v.split("\n")[line]
        if role.endswith("field") and plan["fault"] in OWN:
            m = id_span(v)
            return m.group(1) if m else None
        return v

    @staticmethod
    def describe(docs, plan, e):
        name = plan["doc"]
        if name == "path":
            return "the run directory (every path)"
        if name == "gitpath":
            return "the run directory holding a line separator (every path git answers)"
        if name == "gitwt":
            return "an unrelated registered worktree's path holding a line separator"
        if name == "gitgram":
            return "git %s's answer%s, torn" % (plan["gitcmd"], " (call %d)" % plan["nth"] if plan.get("nth") else "")
        if name == "gitlock":
            which, reason = GLOCK[plan["fault"]]
            return "%s worktree locked with the reason %r" % ("an unrelated" if which == "other" else "the child's", reason)
        if name.startswith("env:"):
            return "the environment's %s" % name[4:]
        if name.startswith("argv:"):
            return "%s %r" % (name, e.argv[int(name[5:])])
        kind, value, label = docs[name]
        path, sub, line, _, _ = targets_of(kind, value, label)[plan["target"]]
        where = "/".join(str(p) for p in path) or "-"
        if sub == "line":
            v = value
            for p in path:
                v = v[p]
            where += " line %d %r" % (line, v.split("\n")[line][:60])
        elif sub in ("key", "addkey", "addlabel", "addline"):
            where += " (%s)" % sub
        return "%s %s" % (name, where)


def argv_targets(argv, i):
    """An argument's targets (pre-PR r18 roles): the value after a prose flag
    is prose; after an id flag, or a tracker identifier, an id; any other a
    token."""
    a = argv[i]
    prev = argv[i - 1] if i else None
    if prev in PROMPT_FLAGS:
        # Pre-PR r21: an invocation text, as a token (r17's faults, the
        # controls) and word by word (each word, each separator between two).
        n = len(re.findall(r"\S+", a))
        return (text_targets(a, role="prompt") + [((), "str", None, ("word", j), "prompt") for j in range(n)]
                + [((), "str", None, ("sep", j), "prompt") for j in range(n - 1)])
    role = ("prose" if prev in PROSE_FLAGS else "tid" if prev in TICKET_FLAGS or TICKET_ARG.fullmatch(a)
            else "id" if prev in ID_FLAGS else "labels" if prev in LABEL_FLAGS else "token")
    return text_targets(a, role=role)


def main(argv):
    import argparse
    import shutil
    import time
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default=os.path.dirname(HERE))
    ap.add_argument("--only", default="")
    # Pre-PR r32: --exact reads --only's `|`-separated names whole (an entry whose name
    # prefixes another's runs alone), so a long run splits into bounded parts.
    ap.add_argument("--exact", action="store_true")
    ap.add_argument("--jobs", type=int, default=6)
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--show", type=int, default=12)
    ap.add_argument("--dims", default=",".join(DIMS))
    o = ap.parse_args(argv)
    es = entries()
    if o.list:
        print("\n".join(e.name for e in es))
        print("\nExpected exceptions (pinned readers):")
        print("\n".join("  %s: %s" % kv for kv in EXPECTED.items()))
        return 0
    if o.only:
        want = [w.strip() for w in o.only.split("|" if o.exact else ",") if w.strip()]  # --exact: names split at `|`
        es = [e for e in es if any(e.name == w if o.exact else e.name.startswith(w) for w in want)]
    dims = tuple(d.strip() for d in o.dims.split(",") if d.strip())
    m = Matrix(o.src, o.jobs, dims)
    failed = 0
    totals = {"runs": 0, "same": 0, "closed": 0, "expected": 0, "shape": 0, "violations": 0}
    dim_totals = dict.fromkeys(DIMS, 0)
    try:
        for name in [e.name for e in es]:
            e = next(x for x in entries() if x.name == name)  # built now: its clock-relative times fresh
            began = time.monotonic()
            r = m.matrix(e)
            took = time.monotonic() - began
            for k in ("runs", "same", "closed", "expected", "shape"):
                totals[k] += r[k]
            for k, v in r["dims"].items():
                dim_totals[k] += v
            totals["violations"] += len(r["violations"])
            tag = "PINNED %s" % e.pinned if e.pinned else ("FAIL" if r["violations"] or r["errors"] else "ok")
            # KPR-939: the entry's wall seconds close its line, after any `by {...}` (` secs=<n>`), so a comparison
            # strips that one field and nothing else.
            print("%-40s %-18s runs=%d same=%d closed=%d expected=%d shape-strict=%d violations=%d (%s)%s secs=%.1f"
                  % (e.name, tag, r["runs"], r["same"], r["closed"], r["expected"], r["shape"], len(r["violations"]),
                     " ".join("%s=%d" % kv for kv in r["dims"].items() if kv[0] in dims),
                     (" by " + json.dumps(r["expected_by"])) if r.get("expected_by") else "", took))
            for err in r["errors"]:
                print("    ERROR " + err)
            for v in r["violations"][:o.show]:
                print("    VIOLATION " + v)
            if len(r["violations"]) > o.show:
                print("    ... %d more" % (len(r["violations"]) - o.show))
            failed += bool(r["violations"] or r["errors"])
    finally:
        shutil.rmtree(m.tmp, ignore_errors=True)
    print("totals: entries=%d runs=%d same=%d closed=%d expected=%d shape-strict=%d violations=%d (%s)"
          % (len(es), totals["runs"], totals["same"], totals["closed"], totals["expected"], totals["shape"],
             totals["violations"],
             " ".join("%s=%d" % kv for kv in dim_totals.items() if kv[0] in dims)))
    print("expected exceptions, by name:")
    for k, v in EXPECTED.items():
        print("  %s: %s" % (k, v))
    if failed:
        print("FAIL test-read-gate-matrix (%d entries)" % failed)
        return 1
    print("PASS test-read-gate-matrix")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
