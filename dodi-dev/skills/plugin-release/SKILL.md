---
name: plugin-release
description: Use when a person asks for a dodi-dev release, normally right after a change that moves dodi-dev's version has merged into main, or for a re-run after a refusal or hold; only a person, or a session a person tells to, starts it, and it is never a step of another skill, a hook or a schedule
model: haiku
---

# Plugin Release

Runs one dodi-dev release by hand. `${CLAUDE_PLUGIN_ROOT}/scripts/plugin-release.sh` holds every rule; this skill only runs it and relays what it prints.

## While It Runs

No session on this host starts a dispatch until the script prints its last line.

## Process

1. Run `${CLAUDE_PLUGIN_ROOT}/scripts/plugin-release.sh` straight away, with no `--check` first: the run's own preflight is that check. When the person asks only what a release would do, run it with `--check` instead.
2. Relay every line it prints and its exit status, as they are. Drop no line.
3. On the exit status:
   - `0`: report the release done.
   - `3` (refused) or `1` (held or failed): report the lines and stop. Run it again only when the person says the cause is gone.
   - anything else: report the exit status and stop.

## Never

Never work around a refusal or a hold: never edit the release checkout, move or delete a tag, stop a dispatch leg, or run a runtime's plugin command by hand.
