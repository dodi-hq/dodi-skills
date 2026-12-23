# Backstop Duties: Who Owns Each

The runtime copy of the duty table (KPR-1079). It holds from the janitor task's first scheduled run; until that run every janitor row is a person's: May's, or a PM session's that she names. "Janitor" is this skill's daily scheduled run; "a person" is May, or a PM session acting for her. No scheduler starts or resumes a driver.

| Duty | KPR (no deploy environment) | DOD (`production`) | When |
| --- | --- | --- | --- |
| Ticket-claim and driver-claim expiry | janitor (`dead-claim`, `stale-driver-claim`) | janitor | daily |
| Wedged-driver probe; stalled-epic watchdog | janitor (escalation lines) | janitor | daily (about a day of latency) |
| Merge transitions (epic, children) | Linear's GitHub integration where configured; janitor as backstop | same while the epic is in scope (`reconcile-step.sh scope`); a person after that (14 days past completion) | daily |
| Deploy transitions and deploy-failed detection | none: merge is terminal (`merge-final`) | a person, until the environment records deployments; then the janitor | — / by hand |
| Epic branch and worktree cleanup | janitor at merge (`merge-final`), in scope until it is done; a branch it cannot prove, or a refused cleanup, is named for a person every run (a child branch no `# Child PR Ready` record names: next row) | a person, until deployments are recorded | daily / by hand |
| A child branch no `# Child PR Ready` record names (KPR-1111) | a person decides on it; the janitor names it (`unprovable-branch`) every run while the epic is in scope. Beside the epic's own branch it holds `merge-final`, so the epic's cleanup and confirmation wait on that decision and the epic's branch keeps the epic in scope: past its 14 days the row repeats while the epic's own branch is present. Once the epic has left scope (its own branch already gone when the child branch is seen, and its 14 days passed: ⚠ A1), such a branch is a person's, with no row | — (the `deployed` cleanup lists every present branch named for a child) | daily / by hand |
| A merge confirmation that failed to post | janitor retries while the epic is in scope; past that, a person posts it from the run's comment that names it | — | daily / by hand |
| Child branch cleanup | `submit-ticket-pr` at child merge | same | at merge |
| Over-lease worker reaping; phase-record prune | janitor | janitor | daily |
| Waiting-on-you digest and 3-day re-escalation | janitor, one comment on the escalation issue | janitor | daily |
| Retry-ceiling unblock, dependency arming, MODE relabel, PR health, closed child PR, capacity-park bands | janitor | janitor | daily |
| Dispatch telemetry extraction | janitor's closing step | — | daily |
| Driver start and resume (park, refresh-park, bloat, dormancy, takeover of a crashed driver's claim, after a ruling, a tree hand-back) | a person; the janitor's stale-epic and stale-driver-claim findings are the backstop | same | by hand |
| Pending-capacity re-probe | the next hand start's Step 0; the digest lists every capacity park as waiting on a person | same | by hand |
| Daily heartbeat | driver sessions only; the janitor's daily comment is the host's liveness signal | same | per driver run |
| A root's backstop main-sync (tree row 18) | the root's driver when started by hand; the stalled-epic watchdog flags an idle root | same | by hand |
| Loop-break escalation | none needed: no scheduled driver launches remain | same | — |
