#!/usr/bin/env python3
"""Record bodies in the templates/ticket-comments shapes, for the KPR-785 tree tests.

Usage: tree-records.py <kind> [key=value ...]  prints the body.
Kinds and their keys (defaults in brackets):
  attempt   sub root attempt cand roothead
  gate      sub attempt cand step outcome evidence
  abandoned sub attempt cand
  handback  sub attempt cand outcome
  landed    sub root sha attempt deps
  cancelled sub root key deps
  mainsync  root main head
  draft     sub root sha
  check     sub sha verdict
  selfsigned sub root sha
  request   epic
  rtl       sub root head roothead
  reval     dep up event verdict
  hold      key scope
  ruling    key outcome
  verdict   child sha verdict
  marker    actor at reason chain run workdir
"""
import sys

T = {
    "attempt": "# Landing Attempt\n\nSub-epic: `{sub}` · Root: `{root}`\n\nPosted on the root.\n\n## Attempt\n\n"
               "- Attempt: `{attempt}`\n- Candidate SHA: `{cand}`\n- Root head: `{roothead}`\n- Make-up obligations: `none`\n",
    "gate": "# Landing Gate\n\nSub-epic: `{sub}` · Attempt: `{attempt}`\n\n## Step\n\n- Candidate SHA: `{cand}`\n"
            "- Step: `{step}`\n- Outcome: `{outcome}`\n- Evidence: `{evidence}`\n",
    "abandoned": "# Landing Abandoned\n\nSub-epic: `{sub}` · Attempt: `{attempt}`\n\n## Reason\n\n"
                 "- Candidate SHA: `{cand}`\n- Reason: `mechanical fix pushed`\n",
    "handback": "# Landing Hand-back\n\nSub-epic: `{sub}` · Attempt: `{attempt}`\n\n## Findings\n\n"
                "- Candidate SHA: `{cand}`\n- Outcome: `{outcome}`\n- Findings: `f1`\n\n## Planned Corrective\n\n- `fix it`\n",
    "landed": "# Sub-Epic Landed\n\nSub-epic: `{sub}` · Root: `{root}`\n\n## Event\n\n- Landing merge SHA: `{sha}`\n"
              "- Attempt: `{attempt}`\n- Dependents: `{deps}`\n\n## Gate Evidence\n\n- `x`\n\n## Canon Delta\n\n- `none`\n",
    "cancelled": "# Sub-Epic Cancelled\n\nSub-epic: `{sub}` · Root: `{root}`\n\n## Event\n\n- Ruling key: `{key}`\n"
                 "- Dependents: `{deps}`\n",
    "mainsync": "# Main Sync\n\nRoot: `{root}`\n\n## Sync\n\n- Main SHA: `{main}`\n- Root head: `{head}`\n"
                "- Regression: `bash ci.sh exit 0`\n",
    "draft": "# Sub-Epic Gate 1 Draft\n\nSub-epic: `{sub}` · Root: `{root}`\n\n## Draft\n\n- Draft sha256: `{sha}`\n"
             "- Outline: `outline`\n- Revalidation inputs: `none`\n\n## Package\n\npackage text\n",
    "check": "# Outline Check\n\nSub-epic: `{sub}` · Draft sha256: `{sha}`\n\n## Verdict\n\n- Verdict: `{verdict}`\n"
             "- Misses: `none`\n- Review executor: `review-executor: outline-check/1 runtime=claude-code`\n",
    "selfsigned": "# Gate 1 Self-Signed\n\nSub-epic: `{sub}` · Root: `{root}` · Draft sha256: `{sha}`\n\n## Delegation\n\n"
                  "- Root Gate 1 signoff: `link`\n- Outline: `outline`\n- Outline check: `link`\n",
    "request": "# Epic Signoff Request (Gate 1)\n\nEpic: `{epic}`\n\n## TL;DR\n\nx\n",
    "rtl": "# Ready To Land\n\nSub-epic: `{sub}` · Root: `{root}`\n\n## Head\n\n- Head SHA: `{head}`\n"
           "- Root head contained: `{roothead}`\n\n## Verification\n\n- `bash ci.sh exit 0`\n",
    "reval": "# Revalidation\n\nDependent: `{dep}` · Upstream: `{up}`\n\n## Pair\n\n- Event: `{event}`\n- Verdict: `{verdict}`\n",
    "hold": "# Decision Register Entry\n\nKind: TREE_HOLD · Key: `{key}` · Scope: `{scope}`\n\n## Session\n\n- Run id: `r1`\n",
    "ruling": "# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `{key}` · Outcome: `{outcome}`\n\n"
              "## Session\n\n- Run id: `r1`\n",
    "verdict": "# Decision Register Entry\n\nChild: `{child}` · Merge SHA: `{sha}`\n\n## Session\n\n- Run id: `r1`\n\n"
               "## Verdict\n\n`{verdict}`\n",
    "marker": "# Successor Marker\n\nActor: {actor}\nRequested-at: {at}\nNot-before: {at}\nReason: {reason}\n"
              "Chain: {chain}\nNo-progress: 0\nFrom-run: {run}\nWorkdir: {workdir}",
}
DEFAULTS = {"root": "KPR-500", "roothead": "0000000", "outcome": "pass", "deps": "none", "verdict": "ALIGNED",
            "chain": "chn-test", "run": "runT", "workdir": "/w/tree", "scope": "tree", "attempt": "a1",
            "cand": "0000000", "evidence": "test"}

if __name__ == "__main__":
    kw = dict(DEFAULTS)
    kw.update(a.split("=", 1) for a in sys.argv[2:])
    sys.stdout.write(T[sys.argv[1]].format(**kw))
