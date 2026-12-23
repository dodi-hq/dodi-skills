// Script-backed tools (KPR-791 spec § 2.3) — pure data and argv builders, no
// `$`. v1 exposes phase.sh and the drive-epic scripts that already exist and
// are already safe for a model to call; every later script gets a tool when
// its ticket lands. Each tool is a typed front for one script: its argv is
// built from the input, the script runs under the plugin root, and the tool's
// result is the script's own output (exit code, stdout, stderr), unjudged.
// The model calls each as `mcp__dodi-dev__<name>`.

const str = (v) => (v === undefined || v === null ? "" : String(v))

export const TOOLS = [
  {
    name: "phase",
    script: "phase.sh",
    description:
      "Runs dodi-dev's phase.sh on this session's phase record: get (prints skill=, phase=, file=, epic=/run=; exit 3 = no record), set, clear, or phases <skill>. key defaults to this session's id.",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["get", "set", "clear", "phases"] },
        key: { type: "string", description: "Session key; defaults to this session's id." },
        skill: { type: "string", description: "set, phases: the phased skill (drive-epic)." },
        phase: { type: "string", description: "set: the phase entered." },
        epic: { type: "string", description: "set: the epic id, once known." },
        run: { type: "string", description: "set: the driver run id, once known." },
      },
      required: ["action"],
    },
    argv(input, sessionKey) {
      const key = str(input.key) || sessionKey
      switch (input.action) {
        case "get":
          return { args: ["get", key] }
        case "clear":
          return { args: ["clear", key] }
        case "phases":
          return { args: ["phases", str(input.skill)] }
        case "set": {
          const args = ["set", key, str(input.skill), str(input.phase)]
          if (input.epic !== undefined) args.push("--epic", str(input.epic))
          if (input.run !== undefined) args.push("--run", str(input.run))
          return { args }
        }
        default:
          return { args: [str(input.action)] }
      }
    },
  },
  {
    name: "driver_claim",
    script: "driver-claim.sh",
    description:
      "Runs dodi-dev's driver-claim.sh status <epic>, verify <epic> <run> (the fence's claim-state conjuncts) or claims <epic> (the claim history: every claim, open, stale or closed, with its createdAt and its origin — guard, operator or ruling; an unknown origin is a read error). Exit 0 = fresh claim / fence ok / history printed; 1 = none / ownership lost; 2 = read error.",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["status", "verify", "claims"] },
        epic: { type: "string" },
        run: { type: "string", description: "verify: the driver run id." },
      },
      required: ["action", "epic"],
    },
    argv(input) {
      if (input.action === "verify") return { args: ["verify", str(input.epic), str(input.run)] }
      if (input.action === "status") return { args: ["status", str(input.epic)] }
      if (input.action === "claims") return { args: ["claims", str(input.epic)] }
      return { args: [str(input.action)] }
    },
  },
  {
    name: "successor",
    script: "successor.sh",
    description:
      "Runs dodi-dev's successor.sh (session-start and break facts; KPR-869 retired the successor hand-off, so no exit registers a successor): clear <actor> <run> --origin operator|ruling (fenced removal of successor-chain-broken; on a dormant epic it also posts the resumption record), dormant <actor> (the dormancy predicate: an Epic PR Ready with no newer trusted resumption), broken <actor> (the one break predicate, KPR-869: loop with its basis when three guard-launched claims ended after the newest reset — a newer acquired non-guard claim or recognized advance comment, never mirror-label removal or clear alone —, held for successor-chain-broken, else no; exit 0 broken, 1 not), step0 <actor> --origin (guard Step 0's answer: active, resumable, dormant or release-no-op), origin (how this session started, from its invocation text: ruling, malformed reason= for a rule-coherence instruction that does not parse — stop, writing nothing — guard for any Launched by: line, or operator), context-park <actor> (the epic's park threshold) or trigger (the park-trigger decision at a seam; with actor in place of context_park it reads the threshold itself and falls back to the seam count when that read fails; with run and seam in place of seams it keeps the run's seam count durably; with actor, run and tree_seam, a completed tree step's row/step/subject after its durable effects are confirmed, it counts that step on the same record, the same row, step and subject once, admitting work - there alone; ordinary park still wins with no dispatchable work; posts nothing). Exit 0 ok; 1 not broken or not dormant; 2 error; 5 refused.",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["broken", "clear", "dormant", "step0", "origin", "context-park", "trigger"] },
        actor: { type: "string", description: "The epic (every action but origin; trigger takes it in place of context_park)." },
        run: { type: "string", description: "clear: this driver run id; trigger with seam or tree_seam: the run whose seam record counts." },
        origin: { type: "string", enum: ["guard", "operator", "ruling"], description: "clear, step0: how this session started (the origin action's answer, or ruling)." },
        prompt: { type: "string", description: "origin: this session's invocation text." },
        context: { type: "string", description: "trigger: the context_size reading, or unavailable." },
        context_park: { type: "number", description: "trigger: the epic's Context-park (from context-park); omit it and give actor to have trigger read it." },
        seams: { type: "number", description: "trigger: completion-anchored seams this session has crossed (omit it and give run and seam to have trigger keep the count durably)." },
        seam: { type: "string", description: "trigger: the seam just crossed, <ticket>:<seam> (KPR-797): recorded once in the run's seam record, whose count of distinct countable keys is used as seams; a record failure exits 2 with no decision." },
        tree_seam: { type: "string", description: "trigger: a completed tree step, <row>/<step>/<subject> of the tree_step eval answer just acted on (KPR-998): with actor and run, in place of seam, seams and context_park. Recorded once in the run's seam record." },
        active_lanes: { type: "number", description: "trigger: lanes active now." },
        work: { type: "string", enum: ["dispatchable", "capacity-only", "pending-human", "none", "-"], description: "trigger: what remains besides the active lanes; - (row 27's work=) is admitted with tree_seam alone." },
        seam_budget: { type: "number", description: "trigger: the seam-count fallback's budget (default 12)." },
      },
      required: ["action"],
    },
    argv(input) {
      const actor = str(input.actor)
      switch (input.action) {
        case "clear":
          return { args: ["clear", actor, str(input.run), "--origin", str(input.origin)] }
        case "step0":
          return { args: ["step0", actor, "--origin", str(input.origin)] }
        case "origin":
          return { args: ["origin", "--prompt", str(input.prompt)] }
        case "broken":
        case "dormant":
        case "context-park":
          return { args: [input.action, actor] }
        case "trigger":
          return {
            args: ["trigger", "--context", str(input.context),
              ...(input.context_park !== undefined ? ["--context-park", str(input.context_park)] : ["--epic", actor]),
              // The tree input's own branch: any seam or seams given alongside is forwarded so the script refuses it.
              ...(input.tree_seam !== undefined
                ? ["--run", str(input.run), "--tree-seam", str(input.tree_seam),
                    ...(input.seam !== undefined ? ["--seam", str(input.seam)] : []),
                    ...(input.seams !== undefined ? ["--seams", str(input.seams)] : [])]
                : input.seam !== undefined ? ["--run", str(input.run), "--seam", str(input.seam)] : ["--seams", str(input.seams)]),
              "--active-lanes", str(input.active_lanes), "--work", str(input.work),
              ...(input.seam_budget !== undefined ? ["--seam-budget", str(input.seam_budget)] : [])],
          }
        default:
          return { args: [str(input.action)] }
      }
    },
  },
  {
    name: "context_size",
    script: "context-size.sh",
    description:
      "Runs dodi-dev's context-size.sh: this session's current context size in tokens (the latest assistant usage). Exit 0 = one integer; 3 = `unavailable: <reason>` (fall back to the seam count); 2 = error. key defaults to this session's id.",
    inputSchema: {
      type: "object",
      properties: { key: { type: "string", description: "Session id; defaults to this session's id." } },
    },
    argv(input, sessionKey) {
      return { args: [str(input.key) || sessionKey] }
    },
  },
  {
    name: "claim",
    script: "claim.sh",
    description:
      "Runs dodi-dev's claim.sh <ticket> <action> <run> [lease_hours] [--ceiling n]: posts a ticket claim before acting on it. A mature-ticket or deliver-ticket claim is an attempt (KPR-797): the claim writes its real `Consecutive attempt: <n> of <ceiling>`, and at the retry ceiling it posts nothing and exits 4 (mark the ticket blocked and escalate). With attempts: true it only reads the streak (claim.sh attempts <ticket>); with liveness: true and run it only reads the newest claim's liveness as an acquire would judge it (claim.sh liveness <ticket> <run>: liveness=none|closed|own|alive|claimable claim=<id>). Exit 0 claimed (prints claim_id=) or streak printed; 3 live foreign claim; 4 retry ceiling (prints retry-ceiling streak= ceiling=); 2 error, a refusal (an off-vocabulary action, a lane claim over this session's open claim of another action) or a failed read.",
    inputSchema: {
      type: "object",
      properties: {
        ticket: { type: "string" },
        action: { type: "string", enum: ["mature-ticket", "deliver-ticket", "merge-child", "submit-epic-pr", "coherence-review"], description: "The claim's action (not with attempts)." },
        run: { type: "string", description: "The session run id (not with attempts)." },
        lease_hours: { type: "number" },
        attempts: { type: "boolean", description: "Read the retry streak only (streak=, next=, ceiling=, at-ceiling=, the attempt rows); posts nothing." },
        liveness: { type: "boolean", description: "Read the newest claim's liveness only (with run, and lease_hours); posts nothing." },
        ceiling: { type: "number", description: "The retry ceiling (default 3)." },
      },
      required: ["ticket"],
    },
    argv(input) {
      const ceiling = input.ceiling !== undefined ? ["--ceiling", str(input.ceiling)] : []
      if (input.attempts) return { args: ["attempts", str(input.ticket), ...ceiling] }
      if (input.liveness) {
        const args = ["liveness", str(input.ticket), str(input.run)]
        if (input.lease_hours !== undefined) args.push(str(input.lease_hours))
        return { args }
      }
      const args = [str(input.ticket), str(input.action), str(input.run)]
      if (input.lease_hours !== undefined) args.push(str(input.lease_hours))
      return { args: [...args, ...ceiling] }
    },
  },
  {
    name: "watchdog_scan",
    script: "watchdog-scan.sh",
    description:
      "Runs dodi-dev's watchdog-scan.sh <epic> --epic-only: the epic's species-aware progress digest (the drive loop's per-iteration probe). With since and exclude_run (KPR-796), the re-scan probe adds external=yes|no and reason= (the first event that counts: a foreign run's progress write, a human comment or an issue-history event; own-run and bookkeeping writes do not). Exit 0 digest printed, 2 error (read it as external=yes).",
    inputSchema: {
      type: "object",
      properties: {
        epic: { type: "string" },
        since: { type: "string", description: "The probe's ISO time: events after it count (with exclude_run)." },
        exclude_run: { type: "string", description: "This session's run id: an automation comment carrying it is the session's own (with since)." },
      },
      required: ["epic"],
    },
    argv(input) {
      const args = [str(input.epic), "--epic-only"]
      if (input.since !== undefined) args.push("--since", str(input.since))
      if (input.exclude_run !== undefined) args.push("--exclude-run", str(input.exclude_run))
      return { args }
    },
  },
  {
    name: "epic_tree",
    script: "epic-tree.sh",
    description:
      "Runs dodi-dev's epic-tree.sh (KPR-774 nested sub-epics; read-only, paged): kind <issue> (flat-epic|root|sub-epic|ticket), epic-of <issue>, root-of <issue>, subepics <epic> (dependency order), dependents <sub-epic>, descendants <issue>, holds <epic> (unresolved tree holds: key, scope), labels <issue> (every label on the issue, paged, sorted, one per line; empty = none; no shape check), revalidation-gap <epic> (open revalidation pairs), ready-records <sub-epic> (the current landing cycle's `# Ready To Land` records, oldest first: createdAt, head sha; exit 1 when not a sub-epic), trees <epic>... (one active tree), key <text> (the tree-hold key grammar), route <key> (whether a tree-hold key's held route has landed; prints its type) or outcome <key> (the ruling outcome's class in the one outcome grammar: approve, reject or redirect). Exit 0 answer; 1 negative answer (more than one active tree, an epic was required, not a tree-hold key, or route/outcome: the held route has not landed, or the outcome is outside the key type's set — approve, reject or redirect:<scope>; no reject for rootpr: — so no ruling may resolve the hold); 2 read error, unreadable record, or route/outcome: not a key; 3 shape error (escalate).",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["kind", "epic-of", "root-of", "subepics", "dependents", "descendants", "holds", "labels", "revalidation-gap", "ready-records", "trees", "key", "route", "outcome"] },
        issue: { type: "string", description: "Every action but trees, key, route and outcome: the issue id." },
        key: { type: "string", description: "key: the text to check against the tree-hold key grammar; route, outcome: the tree-hold key." },
        outcome: { type: "string", description: "route, outcome: the ruling's outcome; outside the key type's set (approve, reject or redirect:<scope>; a rootpr: hold takes no reject) is exit 1." },
        epics: { type: "array", items: { type: "string" }, description: "trees: the signed-off epics in scope." },
        all: { type: "boolean", description: "holds: every hold record, resolved or not, with its createdAt and its ruling's outcome." },
        labels: { type: "boolean", description: "descendants: add each descendant's labels." },
      },
      required: ["action"],
    },
    argv(input) {
      if (input.action === "trees") return { args: ["trees", ...(Array.isArray(input.epics) ? input.epics.map(str) : [])] }
      if ((input.action === "route" && input.outcome !== undefined) || input.action === "outcome")
        return { args: [input.action, str(input.key), str(input.outcome)] }
      if (input.action === "key" || input.action === "route") return { args: [str(input.action), str(input.key)] }
      if (input.action === "holds" && input.all === true) return { args: ["holds", str(input.issue), "--all"] }
      if (input.action === "descendants" && input.labels === true) return { args: ["descendants", str(input.issue), "--labels"] }
      return { args: [str(input.action), str(input.issue)] }
    },
  },
  {
    name: "tree_step",
    script: "tree-step.sh",
    description:
      "Runs dodi-dev's tree-step.sh (KPR-774 nested sub-epics; read-only, posts nothing): eval <epic> (the § Paths row for a root, sub-epic or flat epic: row=, action=, step= — the sequence's first missing step —, subject=, work= — the successor trigger --work value —, kind=, then fact.<name>= lines), backstop-due <root> (due or not-due) or root-pr <root> (§ 9's preconditions for submit-epic-pr's root mode: ready or refused, a reason= line per false precondition, then fact.<name>= lines — delta-range, landings, cancelled, makeup-open, rootpr-ruled; head: the frozen head, default the pushed root head), lifecycle <root> (reconcile once the root epic PR merged: issue lines, the root and every descendant never under a cancelled sub-epic, then branch lines, each landed sub-epic's retained branch, base and landing merge SHA) or digest <root> (the root's human-parked tree items for the Waiting-On-You digest: class, subject, key, since, ask; tree-hold, ruling-stuck, no-cancel-event, coherence-blocked, no-landing), coherence <epic> (KPR-796: the one coherence audit and clear predicate for any epic: clean or unclean, then fact.repository, branch, label, unregistered — the review queue, oldest merge first —, unresolved and merged; with merge and pr, the merge gate's question about that PR: armed, or refused with reason= unarmed, unclean or target-mismatch; KPR-797: with sha, also fact.registered=yes|no and fact.entry= that merge SHA's newest coherence-verdict entry, as the audit reads it), actionable <epic> (guard Step 0's one answer, with origin and run: actionable=, step= — acquire, exit, escalate, stop, probe, judge, release-no-op, release-error, escalate-release, clear, boot, or for a ruling register, release, escalate —, reason=, then the facts judged; KPR-797: step 5 is epic-step.sh select --guard's answer, with fact.select=, fact.escalate= its hotfix children, and a probe's fact.probe-gate=review-final|none) or ruling <root> (KPR-796: a tree-hold ruling's next write, with key, outcome, run and, for a sync: redirect, corrective: step=<the writer action> — cancel-subepic, cancelled-event, corrective-subepic, landing-handback, landing-corrective, strip-ready-to-land, clear-coherence-pending —, step=ruling (only the RULING remains), step=resolved, or refused with reason=; then fact.key, type, class, subepic, dependent, attempt, evidence, canonization, route). repo is any checkout of the repository (pushed refs are read after a fetch; coherence and actionable bind the audit to its origin; coherence fetches nothing, actionable fetches only for a root or sub-epic's tree row). Exit 0 answer; 1 not an epic, or refused (coherence with merge, ruling); 2 usage, read error or unreadable record.",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["eval", "backstop-due", "root-pr", "lifecycle", "digest", "coherence", "actionable", "ruling"] },
        epic: { type: "string" },
        repo: { type: "string", description: "An absolute path to a checkout of the repository." },
        main: { type: "string", description: "The main branch (default: origin's HEAD, else main, else master)." },
        head: { type: "string", description: "root-pr only: the frozen head the submission would push (it may carry the root worktree's unpushed fix commits)." },
        merge: { type: "boolean", description: "coherence only: ask the merge gate's question (needs pr)." },
        pr: { type: "string", description: "coherence with merge: the pull-request URL about to merge." },
        sha: { type: "string", description: "coherence only: a merge SHA (7-40 hex) whose registration to read (fact.registered, fact.entry)." },
        origin: { type: "string", enum: ["guard", "operator", "ruling"], description: "actionable only: successor.sh origin's answer." },
        run: { type: "string", description: "actionable, ruling: this session's run id." },
        key: { type: "string", description: "ruling only: the tree-hold key ruled on." },
        outcome: { type: "string", description: "ruling only: the ruling's outcome (approve, reject or redirect:<scope>)." },
        corrective: { type: "string", enum: ["yes", "no"], description: "ruling only: whether a sync: redirect directs a corrective sub-epic (the session's reading of the scope)." },
      },
      required: ["action", "epic", "repo"],
    },
    argv(input) {
      const args = [str(input.action), str(input.epic), "--repo", str(input.repo)]
      if (input.main !== undefined) args.push("--main", str(input.main))
      if (input.head !== undefined) args.push("--head", str(input.head))
      if (input.merge === true) args.push("--merge")
      if (input.pr !== undefined) args.push("--pr", str(input.pr))
      if (input.sha !== undefined) args.push("--sha", str(input.sha))
      if (input.origin !== undefined) args.push("--origin", str(input.origin))
      if (input.run !== undefined) args.push("--run", str(input.run))
      if (input.key !== undefined) args.push("--key", str(input.key))
      if (input.outcome !== undefined) args.push("--outcome", str(input.outcome))
      if (input.corrective !== undefined) args.push("--corrective", str(input.corrective))
      return { args }
    },
  },
  {
    name: "tree_write",
    script: "tree-write.sh",
    description:
      "Runs dodi-dev's tree-write.sh (KPR-774 nested sub-epics): the one fenced, order-refusing writer of the tree's records and record-dependent labels; each parameter's description names the actions that take it. Start (epic = the sub-epic's root): draft (package_file), outline-check (draft_sha, verdict, misses, executor), self-signed (draft_sha, root_signoff, outline), signoff-request (draft_sha, body_file), label-signed-off, label-awaiting-signoff. Ready to land (epic = the sub-epic): ready-to-land (head, root_head, evidence), label-ready-to-land (head). Main sync (issue = epic = the root; repo, main): discard (row 8, or a sub-epic's own row 23: issue's worktree back to its pushed head), sync-merge (target: the main SHA; prints merged, up-to-date, conflict, or applied reviewed resolution (a crash-dropped resolution whose review closed clean); refused unless tree-step.sh names this sync; resolution for an approved hold: the whole reviewed head, merge and review fix commits), sync-review (target, head, verdict: one conflict-review round of the current hold epoch, each sync: hold on the target opening one; prints cap-exhausted at the third findings round), sync-push (target, head, evidence: the regression on that head; a resolution needs a recorded clean sync-review of that exact head, or is the approved ruling's applied resolution; a push finishing a pushed, unrecorded sync (row 9) proceeds under another tree hold, never its own sync: hold), main-sync (main_sha, head, evidence; the last write), sync-hold (target, cause, evidence, classified_by, resolution: aborts, pushes nothing, posts the minted sync: tree hold; row 9's pushed sync takes only judgment), corrective-subepic (key, title, outline_file: a ruling's directed corrective sub-epic, before its RULING). A ruled sync: hold on the branch is carried out before any newer target. A sub-epic's merge of the root head (issue = epic = the sub-epic, target = the root head) uses discard, sync-merge, sync-review, sync-push and sync-hold, held by its own sync: holds (Branch: its branch, whatever root head they hold). Root-sync hand-back (epic = the root): strip-ready-to-land (row 15: the strip alone, no mark; also row 3). Landing gate A (epic = the root; issue = its sub-epic, or the root for the coherence-pending writes; repo), each only at the step tree-step.sh names: landing-attempt, apply-coherence-pending, landing-gate, landing-fix-push, landing-checkout, landing-abandon, clear-coherence-pending, landing-handback, landing-corrective, landing-hold, landing-verdict (publishes what the coherence pass staged, from records alone; verdict, executor are optional cross-checks), landing-event (both recheck the merge postcondition, verify-merge.sh), label-landed, remove-worktree. Revalidation (epic = the root; issue = the dependent sub-epic; repo), only for the pair tree-step.sh row 7 names (fact.pair): revalidation-strip (STALE's readiness-label strip, before the record), revalidation-hold (OUTSIDE_OUTLINE's tree hold, before the record), revalidation (the pair's last write; refused while a named child keeps a readiness label, or before an OUTSIDE_OUTLINE's hold). Cancellation (a ruling's reject of a reval: hold; epic = the root; issue = the dependent the key names), in order: cancel-subepic, then cancelled-event (refused before the cancelled state). Tree-hold ruling (issue = epic = the root; repo, key, outcome): ruling, the TREE_HOLD_RULING, refused until tree-step.sh ruling names it. Root epic PR (issue = epic = the root; repo, head), only while tree-step.sh root-pr refuses on nothing but makeup-open: rootpr-hold (evidence: a judgment finding of root mode's review posts the minted rootpr: tree hold, never a child ticket), rootpr-makeup (consumed, evidence: # Root PR Make-up, the descendant-wide make-up round). Each write passes driver-claim.sh verify for epic and run, refuses a step whose predecessor is missing, is idempotent by key (prints exists) and counts only a Linear-confirmed mutation. Exit 0 written or exists; 2 usage, read error or an unconfirmed write; 5 refused.",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["draft", "outline-check", "self-signed", "signoff-request", "label-signed-off", "label-awaiting-signoff", "ready-to-land", "label-ready-to-land", "discard", "sync-merge", "sync-review", "sync-push", "main-sync", "sync-hold", "corrective-subepic", "strip-ready-to-land", "landing-attempt", "apply-coherence-pending", "landing-gate", "landing-fix-push", "landing-checkout", "landing-abandon", "clear-coherence-pending", "landing-handback", "landing-corrective", "landing-hold", "landing-verdict", "landing-event", "label-landed", "remove-worktree", "revalidation-strip", "revalidation-hold", "revalidation", "cancel-subepic", "cancelled-event", "rootpr-hold", "rootpr-makeup", "ruling"] },
        issue: { type: "string", description: "The issue written to: the sub-epic, or the root for the main sync." },
        epic: { type: "string", description: "The caller's epic, whose driver claim fences the write." },
        run: { type: "string", description: "This driver run id." },
        package_file: { type: "string" },
        outline: { type: "string" },
        revalidation: { type: "string" },
        draft_sha: { type: "string" },
        verdict: { type: "string", enum: ["SELF_SIGN", "ESCALATE", "clean", "findings", "ALIGNED", "MINOR_DRIFT", "LEGITIMATE_DIVERGENCE", "HOLDS", "STALE", "OUTSIDE_OUTLINE"], description: "outline-check: SELF_SIGN|ESCALATE; sync-review: clean|findings; landing-gate coherence pass, landing-verdict: ALIGNED|MINOR_DRIFT|LEGITIMATE_DIVERGENCE; revalidation: HOLDS|STALE|OUTSIDE_OUTLINE." },
        misses: { type: "string" },
        executor: { type: "string" },
        root_signoff: { type: "string" },
        body_file: { type: "string" },
        head: { type: "string" },
        root_head: { type: "string" },
        evidence: { type: "string" },
        repo: { type: "string", description: "An absolute path to a checkout of the repository." },
        main: { type: "string", description: "The main branch (default: origin's HEAD, else main, else master)." },
        target: { type: "string" },
        review: { type: "string", description: "sync-push: the clean sync-review it rests on (review attests only fix commits above the resolution)." },
        main_sha: { type: "string" },
        cause: { type: "string", enum: ["canon-conflict", "cap-exhausted", "judgment"], description: "sync-hold: why the sync holds." },
        classified_by: { type: "string", enum: ["resolver", "reviewer"] },
        resolution: { type: "string" },
        key: { type: "string", description: "The tree-hold key; each action takes one family (another is refused, exit 5). corrective-subepic: the sync: or rootpr: hold the ruling redirects. landing-handback, for a ruling: the landing: hold. cancel-subepic (sets the tracker's cancelled state on a sub-epic that has not started) and cancelled-event (posts # Sub-Epic Cancelled on the root, listing its dependents): the reval: hold the ruling rejects. ruling: the hold ruled on." },
        title: { type: "string" },
        outline_file: { type: "string", description: "corrective-subepic: the ruling's outline. ruling: the outline the ruling amends (its ## Outline (amended by the ruling))." },
        makeup: { type: "string", description: "landing-attempt: the sub-epic's open FABLE_MAKEUP obligations (tree-step.sh fact.makeup-open), comma-separated, or none." },
        attempt: { type: "string", description: "The landing attempt id (tree-step.sh fact.attempt). landing-checkout recreates the sub-epic worktree at its candidate." },
        step: { type: "string", enum: ["regression", "review", "docs-sync", "make-up", "coherence"], description: "landing-gate (with attempt, outcome, evidence, consumed; a coherence pass also verdict, context, report_file, transcript_file, run_id, canon_delta, executor): the gate step." },
        outcome: { type: "string", description: "landing-gate: pass|mechanical|judgment|cap-exhausted (review), pass|MATERIAL_DRIFT|GATE1_AMENDMENT|GATE1_REFRESH (coherence; a pass never names a Gate 1 flag). ruling: the ruling's outcome (approve, reject or redirect:<scope>)." },
        consumed: { type: "string", description: "landing-gate make-up pass: the obligations consumed (fact.makeup-listed), or none. rootpr-makeup: exactly tree-step.sh root-pr's fact.makeup-open." },
        reason: { type: "string", description: "landing-abandon: why (a pushed fix, a moved sub-epic head, or the candidate fence)." },
        findings: { type: "string", description: "landing-handback (with corrective; outcome, or key for a ruling): the findings, one line with links." },
        corrective: { type: "string", description: "landing-handback: the planned corrective. ruling: yes|no, whether a sync: redirect directs a corrective sub-epic." },
        description_file: { type: "string", description: "landing-corrective (with title): the corrective's description (its Landing attempt line is added)." },
        proposal_file: { type: "string", description: "landing-hold, for a GATE1_AMENDMENT or GATE1_REFRESH coherence outcome: the proposed root-canon canonization an approve executes." },
        canon_delta: { type: "string", description: "landing-gate coherence pass, landing-verdict audit, landing-event, ruling (a landing: approve): the root-canon additions, one line." },
        context: { type: "string", description: "landing-gate coherence pass, landing-verdict audit: the reviewed decision context's sha256." },
        report_file: { type: "string", description: "landing-gate coherence pass (it stages the landing transfer before the PR opens, refusing a report the register reader would misread): the staged proposal and review report, full text, published verbatim after the merge." },
        transcript_file: { type: "string", description: "landing-gate coherence pass, landing-verdict audit: the reviewer's output file; its sha256 and length are published, never the transcript." },
        run_id: { type: "string", description: "landing-gate coherence pass, landing-verdict audit: the round's ai-dispatch run id (its `ai-dispatch: routed … run_id=<id>` line); the entry's locator run:<id>." },
        audit_report_file: { type: "string", description: "landing-verdict: the hard Frontier audit's report of the actual merged result, published in place of an unproven transfer; with verdict, executor, context, transcript_file, run_id, canon_delta." },
        event: { type: "string", description: "revalidation-strip, revalidation-hold, revalidation: the pair's event, landed:<landing merge SHA> or cancelled:<sub-epic> (tree-step.sh fact.event)." },
        upstream: { type: "string", description: "revalidation-strip, revalidation-hold, revalidation: the landed or cancelled sub-epic (tree-step.sh fact.upstream)." },
        reasons: { type: "string", description: "revalidation, revalidation-hold: the worker's reasons, one line. revalidation-hold posts the dependent:<sub-epic> tree hold keyed reval:<landing merge SHA | cancelled sub-epic>:<sub-epic>." },
        children: { type: "string", description: "revalidation-strip, revalidation: the dependent's affected children, comma-separated, or none." },
      },
      required: ["action", "issue", "epic", "run"],
    },
    argv(input) {
      const args = [str(input.action), str(input.issue), "--epic", str(input.epic), "--run", str(input.run)]
      const flags = [["package_file", "--package-file"], ["outline", "--outline"], ["revalidation", "--revalidation"],
        ["draft_sha", "--draft-sha"], ["verdict", "--verdict"], ["misses", "--misses"], ["executor", "--executor"],
        ["root_signoff", "--root-signoff"], ["body_file", "--body-file"], ["head", "--head"], ["root_head", "--root-head"],
        ["evidence", "--evidence"], ["repo", "--repo"], ["main", "--main"], ["target", "--target"], ["review", "--review"],
        ["main_sha", "--main-sha"], ["cause", "--cause"], ["classified_by", "--classified-by"], ["resolution", "--resolution"],
        ["key", "--key"], ["title", "--title"], ["outline_file", "--outline-file"], ["makeup", "--makeup"],
        ["attempt", "--attempt"], ["step", "--step"], ["outcome", "--outcome"], ["consumed", "--consumed"], ["reason", "--reason"],
        ["findings", "--findings"], ["corrective", "--corrective"], ["description_file", "--description-file"], ["proposal_file", "--proposal-file"],
        ["audit_report_file", "--audit-report-file"], ["canon_delta", "--canon-delta"], ["context", "--context"], ["report_file", "--report-file"],
        ["transcript_file", "--transcript-file"], ["run_id", "--run-id"], ["event", "--event"], ["upstream", "--upstream"],
        ["reasons", "--reasons"], ["children", "--children"]]
      for (const [key, flag] of flags) if (input[key] !== undefined) args.push(flag, str(input[key]))
      return { args }
    },
  },
  {
    name: "comment_species",
    script: "comment-species.sh",
    description:
      "Runs dodi-dev's comment-species.sh on a ticket comment body: prints its species (progress or bookkeeping).",
    inputSchema: {
      type: "object",
      properties: { body: { type: "string", description: "The comment body (or its first line)." } },
      required: ["body"],
    },
    argv(input) {
      return { args: [], stdin: str(input.body) }
    },
  },
  {
    name: "epic_step",
    script: "epic-step.sh",
    description:
      "Runs dodi-dev's epic-step.sh (KPR-797), the epic-orchestrator core's read-only decisions. select <epic> with run and repo: the priority table's answer, next=clear-label|block|coherence-review|merge|epic-pr|tree|resume|deliver|mature|judge|escalate|none, ticket=, scope=, fill= (the greedy lane set), excess= (lanes to park after a lowering), hold=, stop=gate1|blocked|dormant|terminal|-, escalate= (hotfix children), then the facts judged (mode, concurrency, active, unregistered, faults, judge= the residue, refused=, ceiling, capacity-parked, classes); with guard, eligible=yes|no|judge|escalate first. Each named candidate is confirmed through dispatch-eligible.sh; a refusal is residue. adopt <ticket> with lane and run: the evidence-checker adoption test for that lane's trail (adopt=own|adopted, reason= lines, window-start=, trail=); the window start is window_start, else this session's transcript (its newest compaction boundary); adopted whenever in doubt. merge <ticket> with repo (the epic worktree), pr (the URL) and run: the merge close-out's next step, step=coherence|sync|context|renew|label|merge (pre-merge, re-evaluated each ask) or publish|route|cleanup|record|done (post-merge, the phase decided by verify-merge.sh), then facts; context is the live decision-context hash (child-review-gate.py context; without it the answer is context), routed the register entry whose routing this session replayed. widen <ticket> with run, repo (the epic worktree) and branch (the lane's child branch), plus select's park_incomplete, surface and ceiling (KPR-799): the widening check over select's gather and git, widen= (changed paths outside the lane's recorded surface), globs= (the lane's next surface operand), surface= (the brief's Predicted surface, never a surface operand), fault=none|overlap:<path>~<t>|reserved:<path>~<t>|unknown:<t>. Exit 0 answer; 1 not an epic (select), not a ticket (adopt), a ticket or PR outside the worktree's epic (merge), or no active deliver lane of the run (widen); 2 usage or a failed or partial read (never an answer, never own).",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["select", "adopt", "merge", "widen"] },
        epic: { type: "string", description: "select: the epic." },
        ticket: { type: "string", description: "adopt: the ticket whose lane work is about to advance; merge: the child; widen: the active deliver lane." },
        branch: { type: "string", description: "widen: the lane's child branch (its changed paths are read at both of its tips)." },
        lane: { type: "string", enum: ["deliver", "mature"], description: "adopt: the lane whose work it is (a merge: deliver)." },
        window_start: { type: "string", description: "adopt: the context window's start (ISO-8601); defaults to this session's transcript." },
        pr: { type: "string", description: "merge: the child PR's URL." },
        context: { type: "string", description: "merge: the live decision-context hash (sha256), the caller's attestation for this ask." },
        routed: { type: "string", description: "merge: the merge SHA's newest register entry id, once this session replayed its routing writes." },
        run: { type: "string", description: "This session's run id." },
        repo: { type: "string", description: "select, merge, widen: an absolute path to the epic worktree." },
        park_incomplete: { type: "string", description: "select, widen: this run's park-incomplete lanes, comma-separated tickets." },
        surface: { type: "array", items: { type: "string" }, description: "select, widen: widened lane surfaces, each <ticket>=<globs>." },
        ceiling: { type: "number", description: "select, widen: the retry ceiling (default 3)." },
        guard: { type: "boolean", description: "select: answer eligible=yes|no|judge|escalate first (guard Step 0's step 5)." },
      },
      required: ["action", "run"],
    },
    argv(input, sessionKey) {
      if (input.action === "adopt") {
        const args = ["adopt", str(input.ticket), "--lane", str(input.lane), "--run", str(input.run)]
        if (input.window_start !== undefined) args.push("--window-start", str(input.window_start))
        else if (sessionKey) args.push("--session", str(sessionKey))
        return { args }
      }
      if (input.action === "merge") {
        const args = ["merge", str(input.ticket), "--repo", str(input.repo), "--pr", str(input.pr), "--run", str(input.run)]
        if (input.context !== undefined) args.push("--context", str(input.context))
        if (input.routed !== undefined) args.push("--routed", str(input.routed))
        return { args }
      }
      const args = input.action === "widen"
        ? ["widen", str(input.ticket), "--run", str(input.run), "--repo", str(input.repo), "--branch", str(input.branch)]
        : [str(input.action), str(input.epic), "--run", str(input.run), "--repo", str(input.repo)]
      if (input.park_incomplete !== undefined) args.push("--park-incomplete", str(input.park_incomplete))
      for (const s of Array.isArray(input.surface) ? input.surface : []) args.push("--surface", str(s))
      if (input.ceiling !== undefined) args.push("--ceiling", str(input.ceiling))
      if (input.guard === true && input.action !== "widen") args.push("--guard")
      return { args }
    },
  },
  {
    name: "register_kind",
    script: "register-kind.sh",
    description:
      "Runs dodi-dev's register-kind.sh (KPR-797), the one reader of the decision register's MODE family on the register's one Kind rule: mode <issue> (mode=, mode-from=, concurrency=, context-park=, faults=, window-faults=, next-fault=, held=, order=), capacity <issue> (one park= row per readable CAPACITY_PARK entry, oldest first, then newest-gate=), override <issue> with an optional request (KPR-1092: the epic's live SEAT_OVERRIDE, override= from= and its rule= lines, or with request <tier>/<policy>/<gate|-> its match=) or makeup <issue> with gate and key (the FABLE_MAKEUP once-per-key check: exists <comment-id> or absent). Warnings (an entry with two Kind tokens, an unreadable Kind shape or field) go to stderr. Read-only. Exit 0 answer; 1 mode, capacity or override on an issue that is not an epic; 2 usage, a failed or partial read, or a newest SEAT_OVERRIDE entry that does not read (never an answer).",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["mode", "capacity", "override", "makeup"] },
        issue: { type: "string", description: "The epic (mode, capacity, override) or the issue whose register is read (makeup)." },
        request: { type: "string", description: "override: the routing request <tier>/<policy>/<gate|-> to match (optional)." },
        gate: { type: "string", description: "makeup: the gate id of the downgraded dispatch." },
        key: { type: "string", description: "makeup: the merge SHA, or the ticket id before the merge." },
      },
      required: ["action", "issue"],
    },
    argv(input) {
      if (input.action === "makeup") return { args: ["makeup", str(input.issue), "--gate", str(input.gate), "--key", str(input.key)] }
      if (input.action === "override" && input.request !== undefined) return { args: ["override", str(input.issue), "--request", str(input.request)] }
      return { args: [str(input.action), str(input.issue)] }
    },
  },
]

export const TOOL_PREFIX = "mcp__dodi-dev__"
export const TOOL_NAMES = TOOLS.map((t) => `${TOOL_PREFIX}${t.name}`)

export function toolByCall(toolName) {
  return TOOLS.find((t) => `${TOOL_PREFIX}${t.name}` === toolName)
}

/** The tool's input: the call's own arguments, without the engine's envelope keys. */
export function toolInput(e) {
  const { tool, tool_use_id, agentId, consent, ...input } = e
  return input
}

/** The script's output, as the tool's result: exit code, stdout, stderr. */
export function formatToolResult(script, run) {
  const parts = [`${script} exited ${run.exitCode}`]
  if (run.stdout) parts.push(run.stdout.replace(/\n$/, ""))
  if (run.stderr) parts.push(`[stderr]\n${run.stderr.replace(/\n$/, "")}`)
  return parts.join("\n")
}
