# Continuation Brief

Epic: `<epic-ticket-id>` · Session run id: `<session-run-id>` · Exit: `<RESUMABLE | lane-only | parked | bloat-handoff | refresh-park>`

Cause: `<stalled | capacity | fault | lowered | refresh | park | bloat | operator>` (clean-park.sh writes it, with the lane, the surface and the seam, ahead of this body)

Ticket / lane: `<ticket-id> / <deliver | mature | between-lanes>`

Durable surface: `<remote>/<branch>` · SHA: `<commit-sha>` · Last completed seam: `<checkpoint-or-state-boundary>`

Context reading: `<context-size.sh tokens at exit | context-reading: unavailable>` (driver brief; "n/a" for a lane brief)

Cleanup: `<pending | complete | incomplete>` · Evidence: `<clean-park-receipt-or-close-out-links>`

Predicted surface: `<the lane's current (widened) surface: path globs or module directories; "n/a — between lanes"> · Shared files: <none | the shared files>`

## State Map Reference

- `<link to the latest state-reader map / register canon / relevant checkpoints>`

## Parked Lanes (releasing driver brief only — "n/a" otherwise)

- `<ticket-id>` · seam `<last completed seam>` · anchor `<sha>` · surface `<predicted surface>` (one line per lane parked `lane-only` in this exit, for the successor's fill rule)

## Chosen Next Action

- `<the next action a fresh successor should select, and one line of why>`

## Live Concerns

- `<flaky tests, retried workers, fragile modules — one line each, or "none">`

## In Flight (must not be redone)

- `<open PRs, running lanes, partial close-outs with their resume keys (claim ids, SHA-keyed evidence, manifest reap records), or "none">`
- Park-incomplete lanes (driver brief): `<ticket-id> · open claim <claim-id> · reserved surface <predicted surface> · saved evidence <clean-park record and error>` (or "none")
- Completed review executors beside the running gate-ledger tally (repeat once per completed round, or "none"): `review-executor: <gate>/<round> runtime=<claude-code|codex|grok-build> pool=<claude|openai|xai> model=<native-dispatch-pin> effort=<native-requested-effort|inherited> source=dispatch`
