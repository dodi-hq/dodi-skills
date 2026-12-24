---
name: file-ticket
description: Use when a person wants one ticket filed for a small change, bug or follow-up that needs no epic
model: sonnet
---

# File Ticket

1. Check Linear for an open ticket that already covers it. If there is one, show it instead.
2. Write a one-issue outline and run `${CLAUDE_PLUGIN_ROOT}/scripts/track.py create OUTLINE.json` (`--help` shows the shape). Add `"parent"` only when the person says it belongs to an epic.
3. Show the ticket id, title and link.

The description says what should be different, why, how to check it is done, and any decision already made. For a bug, add what happens now and how to reproduce it. Rate the complexity with the table in the `assess` skill.

To build it, use `mature` and then `deliver` on the ticket. With no epic it gets its own pull request, which only the person merges.
