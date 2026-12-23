#!/usr/bin/env python3
"""KPR-797 § 8 — the merge close-out's next step (`merge-of`), pure.

Every pre- and post-merge step; the pre-merge precedence coherence → sync →
context → renew → label → merge, each with the condition `check` would also
reject (revert: renew before sync or coherence); every crash prefix of the
post-merge sequence resuming at its first missing step (revert: cleanup before
publish; registration as publication complete); `route` until --routed names
the SHA's newest entry, a wrong entry id included; Rec 2's squash-merged child
whose branch does not contain the epic head answering a post-merge step, never
sync; and the manual check mode chosen by the receipt's shape and --manual.
"""
import itertools
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import epic_step as es  # noqa: E402

FAILS = []


def expect(label, facts, want):
    got = es.merge_of(facts)
    if got != want:
        FAILS.append("%s: got %s want %s (%r)" % (label, got, want, facts))


CTX = "a" * 64
PRE_OK = {"merged": False, "clean": True, "current": True, "worktree_clean": True, "context": CTX, "coverage": True,
          "label": True}
expect("pre: all hold -> merge", PRE_OK, "merge")
expect("pre: label unset -> label", dict(PRE_OK, label=False), "label")
expect("pre: check fails -> renew", dict(PRE_OK, coverage=False, label=None), "renew")
expect("pre: no --context -> context", dict(PRE_OK, context=None, coverage=None, label=None), "context")
expect("pre: a dirty worktree -> sync, before renew", dict(PRE_OK, worktree_clean=False, coverage=False), "sync")
expect("pre: a stale child -> sync, before renew (revert)", dict(PRE_OK, current=False, coverage=False), "sync")
expect("pre: a stale child without --context -> sync, never context", dict(PRE_OK, current=False, context=None), "sync")
expect("pre: canon pending -> coherence, before sync and renew (revert)",
       dict(PRE_OK, clean=False, current=False, coverage=False), "coherence")
# Every subset of failing pre-merge conditions answers its first failing step.
PRE = [("clean", "coherence"), ("current", "sync"), ("worktree_clean", "sync"), ("context", "context"),
       ("coverage", "renew"), ("label", "label")]
for bits in itertools.product([True, False], repeat=len(PRE)):
    f = dict(PRE_OK)
    for (k, _), b in zip(PRE, bits):
        if not b:
            f[k] = None if k == "context" else False
    want = next((step for (k, step), b in zip(PRE, bits) if not b), "merge")
    expect("pre precedence %s" % "".join("1" if b else "0" for b in bits), f, want)

SHA = "1234567abcdef"
POST = [("registered", "publish"), ("routed", "route"), ("cleaned", "cleanup"), ("recorded", "record")]


def post(prefix):
    """The durable state after the first <prefix> post-merge steps."""
    done = {k for k, _ in POST[:prefix]}
    return {"merged": True, "merge_sha": SHA, "registered": "registered" in done, "entry": "e2" if "registered" in done else None,
            "routed": "e2" if "routed" in done else None, "branch_present": "cleaned" not in done,
            "worktree_present": "cleaned" not in done, "child_done": "recorded" in done, "done_comment": "recorded" in done}


for p in range(len(POST) + 1):
    expect("crash prefix %d resumes at its first missing step" % p, post(p), POST[p][1] if p < len(POST) else "done")
expect("cleanup never before publish (revert)", dict(post(0), branch_present=True), "publish")
expect("registration is not publication complete: route (revert)", dict(post(1), routed=None), "route")
expect("route: a wrong entry id", dict(post(1), routed="e1"), "route")
expect("route: the newest entry", dict(post(1), routed="e2"), "cleanup")
expect("cleanup: only the worktree remains", dict(post(2), branch_present=False, worktree_present=True), "cleanup")
expect("cleanup: only the branch remains", dict(post(2), branch_present=True, worktree_present=False), "cleanup")
expect("record: done without its done comment", dict(post(3), child_done=True, done_comment=False), "record")
# Pre-PR r5: record posts the done comment first, then marks the child done;
# the crash prefix between them (the comment posted, the child open) resumes
# at record, never done.
expect("record: the comment posted, the child still open", dict(post(3), child_done=False, done_comment=True), "record")
expect("Rec 2: a squash-merged child not containing the epic head -> publish, never sync",
       dict(post(0), current=False, worktree_clean=False, clean=False), "publish")

# The manual check mode: the receipt's shape and --manual, chosen before the call.
FRONTIER = {"executor": {"tier": "Frontier", "policy": "hard", "qualified": True}}
MANUAL = {"executor": {"tier": "Capable", "policy": "operator-choice", "qualified": False},
          "operator_choice": {"kind": "manual-lane-session"}}
for label, rec, manual, want in (("a Frontier receipt under --manual", FRONTIER, True, False),
                                 ("a Frontier receipt with a stray operator_choice under --manual",
                                  dict(FRONTIER, operator_choice={}), True, False),
                                 ("the attributed exception without --manual (revert)", MANUAL, False, False),
                                 ("the attributed exception under --manual", MANUAL, True, True),
                                 ("an unreadable receipt under --manual", None, True, False)):
    if es.manual_check(rec, manual) is not want:
        FAILS.append("manual_check: %s: want %s" % (label, want))

# Registration is the coherence audit's own reading (tree-step.sh coherence
# --sha, pinned in test-tree-step.sh and the wiring test): no second register
# reader lives here (pre-PR r1).
if hasattr(es, "register_entries_for"):
    FAILS.append("a second register reader is back in epic_step.py (register_entries_for)")

# The done comment (pre-PR r1): completion evidence, never a substring.
FULL = "1234567abcdef0123456789abcdef0123456789"[:40].ljust(40, "0")
URL = "https://github.com/keepur/fixture/pull/7"
for label, body, want in (
        ("a question naming the SHA (revert)", "Please inspect %s before closing." % FULL[:7], False),
        ("the whole SHA in prose", "Merged as %s via %s." % (FULL, URL), False),
        ("both fields", "Done.\n\n- Merge SHA: `%s`\n- PR: %s\n" % (FULL, URL), True),
        ("both fields, a 7-hex prefix, a trailing slash", "- Merge SHA: `%s`\n- PR: %s/\n" % (FULL[:7], URL), True),
        ("another merge's SHA", "- Merge SHA: `7654321`\n- PR: %s\n" % URL, False),
        ("another PR", "- Merge SHA: `%s`\n- PR: https://github.com/keepur/fixture/pull/8\n" % FULL, False),
        ("no PR field", "- Merge SHA: `%s`\n" % FULL, False),
        ("a short non-SHA", "- Merge SHA: `123`\n- PR: %s\n" % URL, False),
        ("a ticket claim carrying both", "# Ticket Claim\n\n- Merge SHA: `%s`\n- PR: %s\n" % (FULL, URL), False),
        ("a register entry carrying both", "# Decision Register Entry\n\nMerge SHA: `%s` · PR: %s\n" % (FULL, URL), False),
        ("a child PR ready record carrying both", "# Child PR Ready\n\n- Merge SHA: `%s`\n- PR: %s\n" % (FULL, URL), False),
        # Pre-PR r19 (the one id rule): the SHA as written; a note after its
        # span is prose; a SHA span holding whitespace in a comment naming
        # this PR may be the done comment garbled: a failed read (revert: the
        # stripped SHA, done); naming another PR, no done comment.
        ("r19 a note after the SHA's span", "- Merge SHA: `%s` (squash)\n- PR: %s\n" % (FULL, URL), True),
        ("r19 a SHA span holding whitespace, this PR", "- Merge SHA: `%s `\n- PR: %s\n" % (FULL, URL), "ValueError"),
        ("r19 a SHA span holding an NBSP, this PR", "- Merge SHA: `\u00a0%s`\n- PR: %s\n" % (FULL, URL), "ValueError"),
        ("r19 a SHA span holding whitespace, another PR",
         "- Merge SHA: `%s `\n- PR: https://github.com/keepur/fixture/pull/8\n" % FULL, False),
        # Pre-PR r27 (the identity sweep): a SHA that is empty or whitespace
        # whole, in a comment naming this PR, is a failed read (revert: no
        # done comment, False: `record` posted a second one); naming another
        # PR, no done comment.
        ("r27 a SHA span holding a space alone, this PR", "- Merge SHA: ` `\n- PR: %s\n" % URL, "ValueError"),
        ("r27 a SHA span holding a tab alone, this PR", "- Merge SHA: `\t`\n- PR: %s\n" % URL, "ValueError"),
        ("r27 an empty Merge SHA field, this PR", "- Merge SHA:\n- PR: %s\n" % URL, "ValueError"),
        ("r27 an empty Merge SHA in a segment, this PR", "Merge SHA:  \u00b7 PR: %s\n" % URL, "ValueError"),
        ("r27 a SHA span holding a space alone, another PR",
         "- Merge SHA: ` `\n- PR: https://github.com/keepur/fixture/pull/8\n", False)):
    try:
        got = es.done_comment_of([{"id": "c1", "createdAt": "2026-10-14T00:00:00Z", "body": body}], FULL, URL)
    except ValueError:
        got = "ValueError"
    if got is not want and got != want:
        FAILS.append("done_comment_of: %s: got %s want %s" % (label, got, want))

if FAILS:
    print("\n".join("FAIL " + f for f in FAILS))
    sys.exit(1)
print("PASS test-epic-step-merge")
