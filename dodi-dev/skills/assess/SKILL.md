---
name: assess
description: Use when an approved epic has no child tickets yet, or when a program has to be split into epics. Splits the work, links what blocks what, and rates complexity
---

# Assess

Split approved work into tickets in Linear. The split, the links and the ratings are your judgment; `${CLAUDE_PLUGIN_ROOT}/scripts/track.py` does the filing.

1. Read the epic with `track.py brief EPIC` and the code it touches. Send a subagent for broad searches so you keep the conclusions, not the file dumps.
2. Split it. Each ticket is one coherent change that can be reviewed alone and leaves the epic branch working. Four to eight is usual. Do not split by layer when one ticket could carry a thin slice end to end.
3. Link only real blocks: B needs something A creates, or both would rewrite the same code. Every extra link costs parallel work.
4. Rate each ticket. The rating picks the writer and reviewer models and the number of reviews.
5. Write the outline with `"parent": "EPIC"` and run `track.py create OUTLINE.json`. If it stops halfway, run it again with the same file.
6. Check `track.py ready EPIC`: something must be able to start, with no cycle.

## Complexity

| Rating | When |
| --- | --- |
| `simple` | One area, no data migration, and no change to permissions, money, a contract other code relies on, or how physical goods are made |
| `standard` | Anything between |
| `complex` | Concurrency, ordering or recovery rules, data migration, money or permissions, a shared contract, a design nobody has settled, or anything that affects how physical goods are milled or processed |

Physical goods are always `complex`, however small the change: a mistake is cut into real material. That includes how the BOM builder builds parts and how G-code is generated, and any code whose output feeds them.

When unsure between two, take the higher.

## What a ticket says

The outcome and why the epic needs it, what is in and out, how someone would check it is done, and the decisions that already bind it. Not the implementation: the maturing lane works that out.

## If the scope does not hold

If splitting shows the approved scope is wrong or misses something the person would want to decide, ask them before filing. Small gaps you can settle go on the epic as a decision: `track.py post EPIC decision FILE`.
