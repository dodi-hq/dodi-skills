// Task 4.4 — script-backed tools (spec § 2.3): each tool returns its script's output.
import { test, expect, describe } from "claude-code/testing"
import { world, exit, record, SESSION, type Run } from "./harness.ts"
import { TOOLS } from "../../hooks/adapter/tools.js"

const START = { cwd: "/work/repo", surface: null, isInteractive: false }
const T = (name: string) => `mcp__dodi-dev__${name}`

// Every script answers with its argv and stdin echoed, so a case can read the
// exact invocation off the result.
function echo(code = 0) {
  return (args: readonly string[], run: Run) =>
    exit(code, `argv=${JSON.stringify(args)} stdin=${JSON.stringify(run.init?.stdin ?? null)}\nsecond line\n`, code ? "some error\n" : "")
}
const SCRIPTS = {
  "phase.sh": echo(0),
  "driver-claim.sh": echo(1),
  "claim.sh": echo(0),
  "watchdog-scan.sh": echo(0),
  "comment-species.sh": echo(0),
  "successor.sh": echo(0),
  "context-size.sh": echo(0),
  "epic-tree.sh": echo(0),
  "tree-step.sh": echo(0),
  "tree-write.sh": echo(0),
  "register-kind.sh": echo(0),
  "epic-step.sh": echo(0),
}

describe("script-backed tools", () => {
  test("the tools are registered when the session starts", async ($, on) => {
    const w = world(on, { scripts: SCRIPTS })
    await $.session.start(START as any)
    expect(w.tools).toEqual(["phase", "driver_claim", "successor", "context_size", "claim", "watchdog_scan", "epic_tree", "tree_step", "tree_write", "comment_species", "epic_step", "register_kind"])
  })

  // The host refuses tool.register for a description over 4096 characters and
  // skips the whole session.start hook (KPR-788); fail here by name instead.
  test("every tool's description fits the host's 4096-character limit", () => {
    for (const t of TOOLS) expect({ tool: t.name, over: t.description.length > 4096 }).toEqual({ tool: t.name, over: false })
  })

  // KPR-869 § 8 Adapter: the retired hand-off and guard routes have no action
  // left to call, and `broken` is the one new successor action.
  test("the adapter's action vocabularies lose the retired hand-off routes and gain broken", () => {
    const actions = (name: string): string[] => (TOOLS.find((t) => t.name === name) as any).inputSchema.properties.action.enum
    for (const a of ["mark", "enqueue", "markers", "consumed", "break"]) expect(actions("successor")).not.toContain(a)
    expect(actions("successor")).toContain("broken")
    expect(actions("tree_step")).not.toContain("guard")
    for (const a of ["strand", "launch-claims"]) expect(actions("driver_claim")).not.toContain(a)
    expect(actions("tree_write").filter((a) => /mark/.test(a))).toEqual([])
    const origin = (TOOLS.find((t) => t.name === "successor") as any).inputSchema.properties.origin.enum
    expect(origin).toEqual(["guard", "operator", "ruling"])
  })

  const cases: [string, Record<string, unknown>, string, unknown[], string | null][] = [
    ["phase", { action: "get" }, "phase.sh", ["get", SESSION], null],
    ["phase", { action: "get", key: "other-key" }, "phase.sh", ["get", "other-key"], null],
    ["phase", { action: "set", skill: "drive-epic", phase: "boot", epic: "KPR-1", run: "r1" }, "phase.sh",
      ["set", SESSION, "drive-epic", "boot", "--epic", "KPR-1", "--run", "r1"], null],
    ["phase", { action: "set", skill: "drive-epic", phase: "loop" }, "phase.sh", ["set", SESSION, "drive-epic", "loop"], null],
    ["phase", { action: "clear" }, "phase.sh", ["clear", SESSION], null],
    ["phase", { action: "phases", skill: "drive-epic" }, "phase.sh", ["phases", "drive-epic"], null],
    ["driver_claim", { action: "verify", epic: "KPR-1", run: "r1" }, "driver-claim.sh", ["verify", "KPR-1", "r1"], null],
    ["driver_claim", { action: "status", epic: "KPR-1" }, "driver-claim.sh", ["status", "KPR-1"], null],
    // KPR-773: the all-claims read, the successor hand-off and the context reading.
    ["driver_claim", { action: "claims", epic: "KPR-1" }, "driver-claim.sh", ["claims", "KPR-1"], null],
    ["successor", { action: "clear", actor: "KPR-1", run: "r1", origin: "operator" }, "successor.sh", ["clear", "KPR-1", "r1", "--origin", "operator"], null],
    // KPR-835: the dormancy predicate and the Step 0 answer.
    ["successor", { action: "dormant", actor: "KPR-1" }, "successor.sh", ["dormant", "KPR-1"], null],
    ["successor", { action: "broken", actor: "KPR-1" }, "successor.sh", ["broken", "KPR-1"], null],
    ["successor", { action: "step0", actor: "KPR-1", origin: "ruling" }, "successor.sh", ["step0", "KPR-1", "--origin", "ruling"], null],
    ["successor", { action: "origin", prompt: "drive-epic KPR-1" }, "successor.sh", ["origin", "--prompt", "drive-epic KPR-1"], null],
    ["successor", { action: "context-park", actor: "KPR-1" }, "successor.sh", ["context-park", "KPR-1"], null],
    ["successor", { action: "trigger", context: "250000", context_park: 400000, seams: 4, active_lanes: 0, work: "dispatchable" },
      "successor.sh", ["trigger", "--context", "250000", "--context-park", "400000", "--seams", "4", "--active-lanes", "0", "--work", "dispatchable"], null],
    // KPR-796 § 4: trigger reads its own threshold from the actor.
    ["successor", { action: "trigger", actor: "KPR-9", context: "unavailable", seams: 4, active_lanes: 1, work: "dispatchable" },
      "successor.sh", ["trigger", "--context", "unavailable", "--epic", "KPR-9", "--seams", "4", "--active-lanes", "1", "--work", "dispatchable"], null],
    // KPR-797 § 3: the durable seam count.
    ["successor", { action: "trigger", actor: "KPR-9", context: "unavailable", run: "r1", seam: "KPR-2:testing", active_lanes: 1, work: "dispatchable" },
      "successor.sh", ["trigger", "--context", "unavailable", "--epic", "KPR-9", "--run", "r1", "--seam", "KPR-2:testing", "--active-lanes", "1", "--work", "dispatchable"], null],
    // KPR-998: the tree input, its `-` work, and a passthrough the script refuses.
    ["successor", { action: "trigger", actor: "KPR-9", context: "unavailable", run: "r1", tree_seam: "4/gate:review/KPR-2", active_lanes: 0, work: "dispatchable" },
      "successor.sh", ["trigger", "--context", "unavailable", "--epic", "KPR-9", "--run", "r1", "--tree-seam", "4/gate:review/KPR-2", "--active-lanes", "0", "--work", "dispatchable"], null],
    ["successor", { action: "trigger", actor: "KPR-9", context: "unavailable", run: "r1", tree_seam: "4/merge/KPR-2", active_lanes: 0, work: "-", seam_budget: 5 },
      "successor.sh", ["trigger", "--context", "unavailable", "--epic", "KPR-9", "--run", "r1", "--tree-seam", "4/merge/KPR-2", "--active-lanes", "0", "--work", "-", "--seam-budget", "5"], null],
    ["successor", { action: "trigger", actor: "KPR-9", context: "unavailable", run: "r1", tree_seam: "4/merge/KPR-2", seam: "KPR-2:testing", seams: 3, active_lanes: 0, work: "dispatchable" },
      "successor.sh", ["trigger", "--context", "unavailable", "--epic", "KPR-9", "--run", "r1", "--tree-seam", "4/merge/KPR-2", "--seam", "KPR-2:testing", "--seams", "3", "--active-lanes", "0", "--work", "dispatchable"], null],
    ["context_size", {}, "context-size.sh", [SESSION], null],
    ["context_size", { key: "other-session" }, "context-size.sh", ["other-session"], null],
    ["claim", { ticket: "KPR-2", action: "deliver-ticket", run: "r1" }, "claim.sh", ["KPR-2", "deliver-ticket", "r1"], null],
    ["claim", { ticket: "KPR-2", action: "merge-child", run: "r1", lease_hours: 3 }, "claim.sh", ["KPR-2", "merge-child", "r1", "3"], null],
    // KPR-797 § 2: the retry ceiling.
    ["claim", { ticket: "KPR-2", action: "deliver-ticket", run: "r1", ceiling: 4 }, "claim.sh", ["KPR-2", "deliver-ticket", "r1", "--ceiling", "4"], null],
    ["claim", { ticket: "KPR-2", attempts: true }, "claim.sh", ["attempts", "KPR-2"], null],
    ["claim", { ticket: "KPR-2", attempts: true, ceiling: 2 }, "claim.sh", ["attempts", "KPR-2", "--ceiling", "2"], null],
    ["claim", { ticket: "KPR-2", liveness: true, run: "r1" }, "claim.sh", ["liveness", "KPR-2", "r1"], null],
    // KPR-797 § 5: selection.
    ["epic_step", { action: "select", epic: "KPR-1", run: "r1", repo: "/w" }, "epic-step.sh",
      ["select", "KPR-1", "--run", "r1", "--repo", "/w"], null],
    ["epic_step", { action: "select", epic: "KPR-1", run: "r1", repo: "/w", park_incomplete: "KPR-3", surface: ["KPR-2=src/a/**"], ceiling: 4, guard: true },
      "epic-step.sh", ["select", "KPR-1", "--run", "r1", "--repo", "/w", "--park-incomplete", "KPR-3", "--surface", "KPR-2=src/a/**", "--ceiling", "4", "--guard"], null],
    // KPR-797 § 8: adoption.
    ["epic_step", { action: "adopt", ticket: "KPR-2", lane: "deliver", run: "r1", window_start: "2026-10-16T00:00:00Z" }, "epic-step.sh",
      ["adopt", "KPR-2", "--lane", "deliver", "--run", "r1", "--window-start", "2026-10-16T00:00:00Z"], null],
    ["epic_step", { action: "adopt", ticket: "KPR-2", lane: "mature", run: "r1" }, "epic-step.sh",
      ["adopt", "KPR-2", "--lane", "mature", "--run", "r1", "--session", SESSION], null],
    // KPR-797 § 8: the merge close-out (no manual parameter: drive-epic never declares --manual).
    ["epic_step", { action: "merge", ticket: "KPR-2", repo: "/w", pr: "https://github.com/o/r/pull/7", run: "r1" }, "epic-step.sh",
      ["merge", "KPR-2", "--repo", "/w", "--pr", "https://github.com/o/r/pull/7", "--run", "r1"], null],
    ["epic_step", { action: "merge", ticket: "KPR-2", repo: "/w", pr: "https://github.com/o/r/pull/7", run: "r1", context: "c".repeat(64), routed: "e9", manual: true },
      "epic-step.sh", ["merge", "KPR-2", "--repo", "/w", "--pr", "https://github.com/o/r/pull/7", "--run", "r1", "--context", "c".repeat(64), "--routed", "e9"], null],
    // KPR-799 § 6: the widening check, select's parameters plus branch.
    ["epic_step", { action: "widen", ticket: "KPR-2", run: "r1", repo: "/w", branch: "mokie/kpr-2-x" }, "epic-step.sh",
      ["widen", "KPR-2", "--run", "r1", "--repo", "/w", "--branch", "mokie/kpr-2-x"], null],
    ["epic_step", { action: "widen", ticket: "KPR-2", run: "r1", repo: "/w", branch: "mokie/kpr-2-x", park_incomplete: "KPR-3", surface: ["KPR-2=src/a/**"], ceiling: 4, guard: true },
      "epic-step.sh", ["widen", "KPR-2", "--run", "r1", "--repo", "/w", "--branch", "mokie/kpr-2-x", "--park-incomplete", "KPR-3", "--surface", "KPR-2=src/a/**", "--ceiling", "4"], null],
    ["watchdog_scan", { epic: "KPR-1" }, "watchdog-scan.sh", ["KPR-1", "--epic-only"], null],
    // KPR-796 § 12: the re-scan probe's own-writes filter.
    ["watchdog_scan", { epic: "KPR-1", since: "2026-10-05T00:00:00Z", exclude_run: "r1" }, "watchdog-scan.sh",
      ["KPR-1", "--epic-only", "--since", "2026-10-05T00:00:00Z", "--exclude-run", "r1"], null],
    ["comment_species", { body: "# Lane Checkpoint\nbody" }, "comment-species.sh", [], "# Lane Checkpoint\nbody"],
    // KPR-797 § 1: the MODE family's one reader.
    ["register_kind", { action: "mode", issue: "KPR-1" }, "register-kind.sh", ["mode", "KPR-1"], null],
    ["register_kind", { action: "capacity", issue: "KPR-1" }, "register-kind.sh", ["capacity", "KPR-1"], null],
    // KPR-1092: the epic's live SEAT_OVERRIDE, bare or matched against a routing request.
    ["register_kind", { action: "override", issue: "KPR-1" }, "register-kind.sh", ["override", "KPR-1"], null],
    ["register_kind", { action: "override", issue: "KPR-1", request: "frontier/hard/review-final" }, "register-kind.sh",
      ["override", "KPR-1", "--request", "frontier/hard/review-final"], null],
    ["register_kind", { action: "override", issue: "KPR-1", request: "capable/none/-" }, "register-kind.sh",
      ["override", "KPR-1", "--request", "capable/none/-"], null],
    ["register_kind", { action: "makeup", issue: "KPR-2", gate: "spec-review", key: "abc1234" }, "register-kind.sh",
      ["makeup", "KPR-2", "--gate", "spec-review", "--key", "abc1234"], null],
    // KPR-784: the issue-tree resolver.
    ["epic_tree", { action: "kind", issue: "KPR-2" }, "epic-tree.sh", ["kind", "KPR-2"], null],
    ["epic_tree", { action: "epic-of", issue: "KPR-2" }, "epic-tree.sh", ["epic-of", "KPR-2"], null],
    ["epic_tree", { action: "root-of", issue: "KPR-2" }, "epic-tree.sh", ["root-of", "KPR-2"], null],
    ["epic_tree", { action: "subepics", issue: "KPR-1" }, "epic-tree.sh", ["subepics", "KPR-1"], null],
    ["epic_tree", { action: "dependents", issue: "KPR-3" }, "epic-tree.sh", ["dependents", "KPR-3"], null],
    ["epic_tree", { action: "descendants", issue: "KPR-1" }, "epic-tree.sh", ["descendants", "KPR-1"], null],
    ["epic_tree", { action: "revalidation-gap", issue: "KPR-1" }, "epic-tree.sh", ["revalidation-gap", "KPR-1"], null],
    ["epic_tree", { action: "trees", epics: ["KPR-1", "KPR-9"] }, "epic-tree.sh", ["trees", "KPR-1", "KPR-9"], null],
    ["epic_tree", { action: "holds", issue: "KPR-1" }, "epic-tree.sh", ["holds", "KPR-1"], null],
    ["epic_tree", { action: "labels", issue: "KPR-2" }, "epic-tree.sh", ["labels", "KPR-2"], null],
    ["epic_tree", { action: "key", key: "sync:abc1234" }, "epic-tree.sh", ["key", "sync:abc1234"], null],
    ["epic_tree", { action: "route", key: "sync:2222222" }, "epic-tree.sh", ["route", "sync:2222222"], null],
    // KPR-789: a ruling's outcome (a rootpr: reject is refused).
    ["epic_tree", { action: "route", key: "rootpr:abcdef012345", outcome: "reject" }, "epic-tree.sh", ["route", "rootpr:abcdef012345", "reject"], null],
    // KPR-796 § 9: the one outcome grammar's class.
    ["epic_tree", { action: "outcome", key: "reval:abc1234:KPR-9", outcome: "redirect:x" }, "epic-tree.sh", ["outcome", "reval:abc1234:KPR-9", "redirect:x"], null],
    // KPR-785: the record read and labelled walk, and the evaluator.
    ["epic_tree", { action: "holds", issue: "KPR-1", all: true }, "epic-tree.sh", ["holds", "KPR-1", "--all"], null],
    ["epic_tree", { action: "descendants", issue: "KPR-1", labels: true }, "epic-tree.sh", ["descendants", "KPR-1", "--labels"], null],
    ["epic_tree", { action: "ready-records", issue: "KPR-11" }, "epic-tree.sh", ["ready-records", "KPR-11"], null],
    ["tree_step", { action: "eval", epic: "KPR-10", repo: "/w/repo" }, "tree-step.sh", ["eval", "KPR-10", "--repo", "/w/repo"], null],
    ["tree_step", { action: "backstop-due", epic: "KPR-10", repo: "/w/repo", main: "master" }, "tree-step.sh",
      ["backstop-due", "KPR-10", "--repo", "/w/repo", "--main", "master"], null],
    ["tree_step", { action: "backstop-due", epic: "KPR-10", repo: "/w/repo" }, "tree-step.sh", ["backstop-due", "KPR-10", "--repo", "/w/repo"], null],
    ["tree_step", { action: "root-pr", epic: "KPR-10", repo: "/w/repo", head: "abc1234" }, "tree-step.sh",
      ["root-pr", "KPR-10", "--repo", "/w/repo", "--head", "abc1234"], null],
    ["tree_step", { action: "lifecycle", epic: "KPR-10", repo: "/w/repo" }, "tree-step.sh", ["lifecycle", "KPR-10", "--repo", "/w/repo"], null],
    ["tree_step", { action: "digest", epic: "KPR-10", repo: "/w/repo" }, "tree-step.sh", ["digest", "KPR-10", "--repo", "/w/repo"], null],
    ["tree_step", { action: "coherence", epic: "KPR-10", repo: "/w/repo" }, "tree-step.sh", ["coherence", "KPR-10", "--repo", "/w/repo"], null],
    ["tree_step", { action: "coherence", epic: "KPR-10", repo: "/w/repo", merge: true, pr: "https://github.com/a/b/pull/3" }, "tree-step.sh",
      ["coherence", "KPR-10", "--repo", "/w/repo", "--merge", "--pr", "https://github.com/a/b/pull/3"], null],
    // KPR-797 pre-PR r2: a merge SHA's registration facts (epic-step.sh merge's reader).
    ["tree_step", { action: "coherence", epic: "KPR-10", repo: "/w/repo", sha: "abc1234" }, "tree-step.sh",
      ["coherence", "KPR-10", "--repo", "/w/repo", "--sha", "abc1234"], null],
    ["tree_step", { action: "actionable", epic: "KPR-10", repo: "/w/repo", origin: "guard", run: "r1" }, "tree-step.sh",
      ["actionable", "KPR-10", "--repo", "/w/repo", "--origin", "guard", "--run", "r1"], null],
    // KPR-796 § 10: a tree-hold ruling's next write.
    ["tree_step", { action: "ruling", epic: "KPR-10", repo: "/w/repo", run: "r1", key: "sync:abc1234", outcome: "redirect:x", corrective: "yes" }, "tree-step.sh",
      ["ruling", "KPR-10", "--repo", "/w/repo", "--run", "r1", "--key", "sync:abc1234", "--outcome", "redirect:x", "--corrective", "yes"], null],
    // KPR-785: the fenced writer.
    ["tree_write", { action: "draft", issue: "KPR-11", epic: "KPR-10", run: "r1", package_file: "/tmp/pkg.md", outline: "scope in" }, "tree-write.sh",
      ["draft", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--package-file", "/tmp/pkg.md", "--outline", "scope in"], null],
    ["tree_write", { action: "outline-check", issue: "KPR-11", epic: "KPR-10", run: "r1", draft_sha: "abc1234", verdict: "ESCALATE", misses: "m1" }, "tree-write.sh",
      ["outline-check", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--draft-sha", "abc1234", "--verdict", "ESCALATE", "--misses", "m1"], null],
    ["tree_write", { action: "draft", issue: "KPR-11", epic: "KPR-10", run: "r1", package_file: "/tmp/pkg.md", revalidation: "STALE notes" }, "tree-write.sh",
      ["draft", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--package-file", "/tmp/pkg.md", "--revalidation", "STALE notes"], null],
    ["tree_write", { action: "outline-check", issue: "KPR-11", epic: "KPR-10", run: "r1", draft_sha: "abc1234", verdict: "SELF_SIGN", executor: "fable@high" }, "tree-write.sh",
      ["outline-check", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--draft-sha", "abc1234", "--verdict", "SELF_SIGN", "--executor", "fable@high"], null],
    ["tree_write", { action: "label-signed-off", issue: "KPR-11", epic: "KPR-10", run: "r1" }, "tree-write.sh",
      ["label-signed-off", "KPR-11", "--epic", "KPR-10", "--run", "r1"], null],
    ["tree_write", { action: "self-signed", issue: "KPR-11", epic: "KPR-10", run: "r1", draft_sha: "abc1234", root_signoff: "https://x/c1", outline: "scope in" }, "tree-write.sh",
      ["self-signed", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--outline", "scope in", "--draft-sha", "abc1234", "--root-signoff", "https://x/c1"], null],
    ["tree_write", { action: "signoff-request", issue: "KPR-11", epic: "KPR-10", run: "r1", draft_sha: "abc1234", body_file: "/tmp/req.md" }, "tree-write.sh",
      ["signoff-request", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--draft-sha", "abc1234", "--body-file", "/tmp/req.md"], null],
    ["tree_write", { action: "label-awaiting-signoff", issue: "KPR-11", epic: "KPR-10", run: "r1" }, "tree-write.sh",
      ["label-awaiting-signoff", "KPR-11", "--epic", "KPR-10", "--run", "r1"], null],
    ["tree_write", { action: "label-ready-to-land", issue: "KPR-11", epic: "KPR-11", run: "r2", head: "abc1234" }, "tree-write.sh",
      ["label-ready-to-land", "KPR-11", "--epic", "KPR-11", "--run", "r2", "--head", "abc1234"], null],
    ["tree_write", { action: "ready-to-land", issue: "KPR-11", epic: "KPR-11", run: "r2", head: "abc1234", root_head: "def5678", evidence: "ci exit 0" }, "tree-write.sh",
      ["ready-to-land", "KPR-11", "--epic", "KPR-11", "--run", "r2", "--head", "abc1234", "--root-head", "def5678", "--evidence", "ci exit 0"], null],
    // KPR-786: the main sync's writes.
    ["tree_write", { action: "discard", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo" }, "tree-write.sh",
      ["discard", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo"], null],
    ["tree_write", { action: "sync-merge", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", main: "master", target: "abc1234" }, "tree-write.sh",
      ["sync-merge", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--main", "master", "--target", "abc1234"], null],
    ["tree_write", { action: "sync-review", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", target: "abc1234", head: "def5678", verdict: "findings" }, "tree-write.sh",
      ["sync-review", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--verdict", "findings", "--head", "def5678", "--repo", "/w/repo", "--target", "abc1234"], null],
    ["tree_write", { action: "sync-push", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", target: "abc1234", head: "def5678", evidence: "ci exit 0", review: "r1 clean" }, "tree-write.sh",
      ["sync-push", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--head", "def5678", "--evidence", "ci exit 0", "--repo", "/w/repo", "--target", "abc1234", "--review", "r1 clean"], null],
    ["tree_write", { action: "main-sync", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", main_sha: "abc1234", head: "def5678", evidence: "ci exit 0" }, "tree-write.sh",
      ["main-sync", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--head", "def5678", "--evidence", "ci exit 0", "--repo", "/w/repo", "--main-sha", "abc1234"], null],
    ["tree_write", { action: "sync-hold", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", target: "abc1234", cause: "canon-conflict", classified_by: "reviewer", resolution: "def5678", evidence: "touches D12" }, "tree-write.sh",
      ["sync-hold", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--evidence", "touches D12", "--repo", "/w/repo", "--target", "abc1234", "--cause", "canon-conflict", "--classified-by", "reviewer", "--resolution", "def5678"], null],
    ["tree_write", { action: "corrective-subepic", issue: "KPR-10", epic: "KPR-10", run: "r1", key: "sync:abc1234abc12", title: "Corrective", outline_file: "/tmp/outline.md" }, "tree-write.sh",
      ["corrective-subepic", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--key", "sync:abc1234abc12", "--title", "Corrective", "--outline-file", "/tmp/outline.md"], null],
    ["tree_write", { action: "strip-ready-to-land", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo" }, "tree-write.sh",
      ["strip-ready-to-land", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo"], null],
    // KPR-787: landing gate A.
    ["tree_write", { action: "landing-attempt", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", makeup: "review-final@abc1234,plan-review@KPR-12" }, "tree-write.sh",
      ["landing-attempt", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--makeup", "review-final@abc1234,plan-review@KPR-12"], null],
    ["tree_write", { action: "apply-coherence-pending", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo" }, "tree-write.sh",
      ["apply-coherence-pending", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo"], null],
    ["tree_write", { action: "landing-gate", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", step: "make-up", outcome: "pass", evidence: "fable round", consumed: "review-final@abc1234" }, "tree-write.sh",
      ["landing-gate", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--evidence", "fable round", "--repo", "/w/repo", "--attempt", "la-1", "--step", "make-up", "--outcome", "pass", "--consumed", "review-final@abc1234"], null],
    ["tree_write", { action: "landing-gate", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", step: "coherence", outcome: "GATE1_REFRESH", evidence: "review-executor: coherence/1" }, "tree-write.sh",
      ["landing-gate", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--evidence", "review-executor: coherence/1", "--repo", "/w/repo", "--attempt", "la-1", "--step", "coherence", "--outcome", "GATE1_REFRESH"], null],
    ["tree_write", { action: "landing-fix-push", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", head: "abc1234", evidence: "typo" }, "tree-write.sh",
      ["landing-fix-push", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--head", "abc1234", "--evidence", "typo", "--repo", "/w/repo", "--attempt", "la-1"], null],
    ["tree_write", { action: "landing-checkout", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1" }, "tree-write.sh",
      ["landing-checkout", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--attempt", "la-1"], null],
    ["tree_write", { action: "landing-abandon", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", reason: "fix pushed" }, "tree-write.sh",
      ["landing-abandon", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--attempt", "la-1", "--reason", "fix pushed"], null],
    ["tree_write", { action: "clear-coherence-pending", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo" }, "tree-write.sh",
      ["clear-coherence-pending", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo"], null],
    ["tree_write", { action: "landing-handback", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", key: "landing:KPR-11:abc1234abc12", findings: "f1", corrective: "fix it" }, "tree-write.sh",
      ["landing-handback", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--key", "landing:KPR-11:abc1234abc12", "--attempt", "la-1", "--findings", "f1", "--corrective", "fix it"], null],
    ["tree_write", { action: "landing-corrective", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", title: "Fix", description_file: "/tmp/d.md" }, "tree-write.sh",
      ["landing-corrective", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--title", "Fix", "--attempt", "la-1", "--description-file", "/tmp/d.md"], null],
    ["tree_write", { action: "landing-hold", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", evidence: "coherence/1", proposal_file: "/tmp/p.md" }, "tree-write.sh",
      ["landing-hold", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--evidence", "coherence/1", "--repo", "/w/repo", "--attempt", "la-1", "--proposal-file", "/tmp/p.md"], null],
    ["tree_write", { action: "landing-gate", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", step: "coherence", outcome: "pass", evidence: "review-executor: coherence/1 source=dispatch", verdict: "ALIGNED", context: "ab12", report_file: "/tmp/r.md", canon_delta: "D7", transcript_file: "/tmp/t.txt", run_id: "20261011T120000Z-42-7" }, "tree-write.sh",
      ["landing-gate", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--verdict", "ALIGNED", "--evidence", "review-executor: coherence/1 source=dispatch", "--repo", "/w/repo", "--attempt", "la-1", "--step", "coherence", "--outcome", "pass", "--canon-delta", "D7", "--context", "ab12", "--report-file", "/tmp/r.md", "--transcript-file", "/tmp/t.txt", "--run-id", "20261011T120000Z-42-7"], null],
    ["tree_write", { action: "landing-verdict", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1" }, "tree-write.sh",
      ["landing-verdict", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--attempt", "la-1"], null],
    ["tree_write", { action: "landing-verdict", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", audit_report_file: "/tmp/a.md", verdict: "MINOR_DRIFT", executor: "review-executor: audit/1 source=dispatch", context: "ab12", transcript_file: "/tmp/t.txt", run_id: "20261011T120000Z-42-8" }, "tree-write.sh",
      ["landing-verdict", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--verdict", "MINOR_DRIFT", "--executor", "review-executor: audit/1 source=dispatch", "--repo", "/w/repo", "--attempt", "la-1", "--audit-report-file", "/tmp/a.md", "--context", "ab12", "--transcript-file", "/tmp/t.txt", "--run-id", "20261011T120000Z-42-8"], null],
    ["tree_write", { action: "landing-event", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo", attempt: "la-1", evidence: "gates", canon_delta: "D7" }, "tree-write.sh",
      ["landing-event", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--evidence", "gates", "--repo", "/w/repo", "--attempt", "la-1", "--canon-delta", "D7"], null],
    ["tree_write", { action: "label-landed", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo" }, "tree-write.sh",
      ["label-landed", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo"], null],
    ["tree_write", { action: "remove-worktree", issue: "KPR-11", epic: "KPR-10", run: "r1", repo: "/w/repo" }, "tree-write.sh",
      ["remove-worktree", "KPR-11", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo"], null],
    // KPR-788: revalidation (row 7), effects before the record.
    ["tree_write", { action: "revalidation-strip", issue: "KPR-12", epic: "KPR-10", run: "r1", repo: "/w/repo", event: "landed:abc1234", upstream: "KPR-11", children: "KPR-21,KPR-22" }, "tree-write.sh",
      ["revalidation-strip", "KPR-12", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--event", "landed:abc1234", "--upstream", "KPR-11", "--children", "KPR-21,KPR-22"], null],
    ["tree_write", { action: "revalidation", issue: "KPR-12", epic: "KPR-10", run: "r1", repo: "/w/repo", event: "cancelled:KPR-11", upstream: "KPR-11", verdict: "STALE", reasons: "plan P1 cites KPR-11", children: "none" }, "tree-write.sh",
      ["revalidation", "KPR-12", "--epic", "KPR-10", "--run", "r1", "--verdict", "STALE", "--repo", "/w/repo", "--event", "cancelled:KPR-11", "--upstream", "KPR-11", "--reasons", "plan P1 cites KPR-11", "--children", "none"], null],
    ["tree_write", { action: "revalidation-hold", issue: "KPR-12", epic: "KPR-10", run: "r1", repo: "/w/repo", event: "landed:abc1234", upstream: "KPR-11", reasons: "edge E2 no longer holds" }, "tree-write.sh",
      ["revalidation-hold", "KPR-12", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--event", "landed:abc1234", "--upstream", "KPR-11", "--reasons", "edge E2 no longer holds"], null],
    ["tree_write", { action: "revalidation", issue: "KPR-12", epic: "KPR-10", run: "r1", repo: "/w/repo", event: "landed:abc1234", upstream: "KPR-11", verdict: "OUTSIDE_OUTLINE", reasons: "edge E2 no longer holds" }, "tree-write.sh",
      ["revalidation", "KPR-12", "--epic", "KPR-10", "--run", "r1", "--verdict", "OUTSIDE_OUTLINE", "--repo", "/w/repo", "--event", "landed:abc1234", "--upstream", "KPR-11", "--reasons", "edge E2 no longer holds"], null],
    // KPR-788: a reval: hold's reject cancels the dependent, before the RULING.
    ["tree_write", { action: "cancel-subepic", issue: "KPR-12", epic: "KPR-10", run: "r1", key: "reval:abc1234:KPR-12" }, "tree-write.sh",
      ["cancel-subepic", "KPR-12", "--epic", "KPR-10", "--run", "r1", "--key", "reval:abc1234:KPR-12"], null],
    ["tree_write", { action: "cancelled-event", issue: "KPR-12", epic: "KPR-10", run: "r1", key: "reval:abc1234:KPR-12" }, "tree-write.sh",
      ["cancelled-event", "KPR-12", "--epic", "KPR-10", "--run", "r1", "--key", "reval:abc1234:KPR-12"], null],
    // KPR-796 § 10: the order-refusing TREE_HOLD_RULING writer.
    ["tree_write", { action: "ruling", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", key: "sync:abc1234", outcome: "redirect:x", corrective: "yes", outline_file: "/tmp/o.md" }, "tree-write.sh",
      ["ruling", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--repo", "/w/repo", "--key", "sync:abc1234", "--outline-file", "/tmp/o.md", "--outcome", "redirect:x", "--corrective", "yes"], null],
    ["tree_write", { action: "rootpr-hold", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", head: "abc1234", evidence: "judgment: f1" }, "tree-write.sh",
      ["rootpr-hold", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--head", "abc1234", "--evidence", "judgment: f1", "--repo", "/w/repo"], null],
    ["tree_write", { action: "rootpr-makeup", issue: "KPR-10", epic: "KPR-10", run: "r1", repo: "/w/repo", head: "abc1234", consumed: "review-final@1111111", evidence: "fable round" }, "tree-write.sh",
      ["rootpr-makeup", "KPR-10", "--epic", "KPR-10", "--run", "r1", "--head", "abc1234", "--evidence", "fable round", "--repo", "/w/repo", "--consumed", "review-final@1111111"], null],
  ]
  for (const [tool, input, script, argv, stdin] of cases) {
    test(`${tool} ${JSON.stringify(input)} returns ${script}'s output`, async ($, on) => {
      const w = world(on, { scripts: SCRIPTS })
      const r: any = await $.tool.call({ tool: T(tool), ...input } as any)
      // The tool's own run comes first; after it the phase brief asks
      // `phase.sh get` for the main loop, as after any main-loop call.
      expect(w.scriptCalls(script)[0]).toEqual(argv)
      expect(w.runs[0].argv[0]).toEndWith(`/scripts/${script}`)
      const code = script === "driver-claim.sh" ? 1 : 0
      const lines = [`${script} exited ${code}`, `argv=${JSON.stringify(argv)} stdin=${JSON.stringify(stdin)}`, "second line"]
      if (code) lines.push("[stderr]", "some error")
      expect(r.result).toBe(lines.join("\n"))
    })
  }

  test("a script that cannot run is reported in the tool's result", async ($, on) => {
    world(on, { scripts: { "watchdog-scan.sh": () => "throw" } })
    const r: any = await $.tool.call({ tool: T("watchdog_scan"), epic: "KPR-1" } as any)
    expect(r.result).toContain("watchdog-scan.sh could not run: ")
  })

  test("a subagent calling a tool gets the same script output", async ($, on) => {
    const w = world(on, { scripts: SCRIPTS })
    const r: any = await $.tool.call({ tool: T("phase"), action: "get", agentId: "a0123456789abcdef" } as any)
    expect(w.scriptCalls("phase.sh")).toEqual([["get", SESSION]])
    expect(r.result).toStartWith("phase.sh exited 0\n")
  })

  // Review r2: a script-backed tool that completed keeps its output when the
  // post-call processing (the phase brief read, the status refresh) fails:
  // skipped and logged, never replaced by an error or a re-run.
  const RECORD = record({ skill: "drive-epic", phase: "loop", file: "skills/drive-epic/phases/absent.md" })
  test("a tool that ran keeps its output when the brief read throws; the failure is logged", async ($, on) => {
    const w = world(on, {
      scripts: { "comment-species.sh": echo(0), "phase.sh": () => RECORD },
    })
    const r: any = await $.tool.call({ tool: T("comment_species"), body: "# Lane Checkpoint\nbody" } as any)
    expect(r.result).toStartWith("comment-species.sh exited 0\n")
    expect(r.context).toBeUndefined()
    expect(w.scriptCalls("comment-species.sh")).toHaveLength(1)
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain(`tool.call (${T("comment_species")}) hook was skipped`)
  })

  // The engine drops a refused `$.ui.status` write itself (never a throw into
  // the hook); the call's output and its brief go on either way.
  test("a tool that ran keeps its output, and gets its brief, when the status line refuses the write", async ($, on) => {
    const w = world(on, {
      scripts: { "comment-species.sh": echo(0), "phase.sh": () => RECORD },
      files: { "/skills/drive-epic/phases/absent.md": "# body\n" },
      failStatus: true,
    })
    const r: any = await $.tool.call({ tool: T("comment_species"), body: "x" } as any)
    expect(r.result).toStartWith("comment-species.sh exited 0\n")
    expect(r.context?.[0]).toStartWith("keepur-phase-brief: drive-epic/loop\n")
    expect(w.scriptCalls("comment-species.sh")).toHaveLength(1)
  })
})
