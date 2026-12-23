# Ticket Claim

Ticket: `<ticket-id>`

## Claim

- Session run id: `<session-run-id>`
- Host: `<hostname>`
- Claimed at: `<ISO-8601 timestamp>`
- Action: `<mature-ticket | deliver-ticket | merge-child | submit-epic-pr | coherence-review>`
- Lease window: `<duration, default 2h>`

## Attempt

- Consecutive attempt: `<n>` of `<retry ceiling>` (a `mature-ticket` or `deliver-ticket` claim: written by `claim.sh` from the retry streak, which refuses the claim at the ceiling; every other action writes `-`)
- Prior checkpoint: `<link to last checkpoint comment, or none>`

## Exit

- Exit state: `<completed | RESUMABLE | demoted | blocked | released-no-op | awaiting-human | blocked-dependency>`
- Evidence: `<links: checkpoint comments, PR, commits>`
- Exited at: `<ISO-8601 timestamp>`

The writers hold this vocabulary (`claim.sh` for the action, `release-claim.sh` for the exit state): any other value is refused and nothing is written. `release-claim.sh` maps the doctrine's exit words once, case-insensitively (`Advance` and `ready-to-merge-child` → `completed`, `demote-to-spec` → `demoted`, `QUESTIONS_FOR_HUMAN` and `awaiting-epic-signoff` → `awaiting-human`), and refuses `RESUMABLE`: clean park (`clean-park.sh`) is its only writer.
