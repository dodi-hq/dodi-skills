# Driver Claim

Epic: `<epic-ticket-id>`

## Claim

- Session run id: `<session-run-id>`
- Host: `<hostname>`
- Acquired at: `<ISO-8601 timestamp>`
- Refreshed at: `<ISO-8601 timestamp>`
- Lease window: `<minutes>m` (normative: every reader judges this claim by its own window, capped at 45m; 20m for a driver, 45m for a ruling; an absent or malformed window reads as 45m)
- Origin: `<guard | operator | ruling>` (required: the origin Step 0a answered; a claim without the line, written before KPR-869, reads as operator)

## Exit

- Exit state: `<open | parked | bloat-handoff | refresh-park | no-op | ruled | taken-over | error>` (a historical `stranded`, written by the retired successor runner, reads as closed)
- Released at: `<pending>`
