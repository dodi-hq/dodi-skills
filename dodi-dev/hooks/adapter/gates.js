// The gates' pure parts (KPR-791 spec § 2.4) — no `$`. Each gate runs an
// existing script and denies exactly when that script denies; nothing here
// decides a predicate the script does not already carry. What is here: the
// payload a classic hook script reads, how a script's exit reads as a
// verdict, whether the fence's record facts are present, and the denial text,
// which always names the script, the check and its output.

import { firstLine } from "./record.js"
import { toolInput } from "./tools.js"

/** The PreToolUse payload the classic hook scripts read: `tool_input` and `cwd`. */
export function hookPayload(e, cwd) {
  return JSON.stringify({ tool_name: e.tool, tool_input: toolInput(e), cwd })
}

function output(run) {
  const text = [run.stderr, run.stdout].map((s) => String(s ?? "").trim()).filter(Boolean).join("\n")
  return text || "no output"
}

/**
 * A classic PreToolUse hook script's verdict: exit 0 allows, exit 2 is its
 * own block, anything else is a script error — denied (fail-closed).
 */
export function hookVerdict(gate, script, check, run) {
  if (run.exitCode === 0) return { allow: true }
  const what = run.exitCode === 2 ? "denied" : `failed (exit ${run.exitCode}), so the call is denied`
  return { deny: `dodi-dev adapter, ${gate} gate: ${script} (${check}) ${what}: ${output(run)}` }
}

/**
 * The fence applies only in a driver session: a drive-epic record that
 * carries an epic and a run id (a guard or ruling record carries neither).
 */
export function fenceApplies(rec) {
  return rec.kind === "record" && rec.skill === "drive-epic" && Boolean(rec.epic) && Boolean(rec.run)
}

export function fenceMergeCheckDenial(run) {
  return `dodi-dev adapter, driver fence: hook-gate2-guard.sh --is-merge (merge-command recognition) failed (exit ${run.exitCode}), so the command is denied: ${output(run)}`
}

export function fencePhaseDenial(rec) {
  return (
    `dodi-dev adapter, driver fence: phase.sh get (is this a driver session?) failed: ${rec.message}. ` +
    "Every merge command is denied, in every session, until phase.sh works again; fix phase.sh (the router's instruction still applies)."
  )
}

/** The shell tools whose `command` the Gate 2 layer and the driver fence gate (KPR-796 A4). */
export const SHELL_TOOLS = ["Bash", "Monitor"]

/**
 * The PR URL `hook-gate2-guard.sh --merge-target` resolved (exit 0 and one
 * `url=` line), or undefined: anything else is a resolver failure.
 */
export function mergeTargetUrl(run) {
  if (run.exitCode !== 0) return undefined
  const urls = String(run.stdout ?? "").split("\n").filter((l) => l.startsWith("url=")).map((l) => l.slice(4).trim())
  return urls.length === 1 && /^https:\/\/[^/\s]+\/[^/\s]+\/[^/\s]+\/pull\/[0-9]+\/?$/.test(urls[0]) ? urls[0] : undefined
}

export function fenceTargetDenial(run) {
  return (
    `dodi-dev adapter, driver fence: hook-gate2-guard.sh --merge-target (the merge's target, named by its PR URL) ` +
    `exited ${run.exitCode}, so this merge command is denied in the driver session: ${output(run)}. ` +
    "A driver merges one PR per command, named by its full pull-request URL; a command that only quotes a merge is denied too: rephrase it."
  )
}

/**
 * Whether tree-step.sh coherence --merge answered `armed` for `url`, read
 * strictly (KPR-796 § 1, § 2): exit 0, a first stdout line that is exactly
 * `armed`, no `reason=` line, and exactly one `fact.pr=` line naming `url`.
 * Anything else that exits 0 (`clean`, `refused`, empty output, junk, an
 * answer about another PR) is not the gate's yes, so the merge is denied.
 */
export function coherenceArmed(run, url) {
  if (run.exitCode !== 0) return false
  const lines = String(run.stdout ?? "").split("\n")
  if (lines[0] !== "armed") return false
  if (lines.some((l) => l.startsWith("reason="))) return false
  const prs = lines.filter((l) => l.startsWith("fact.pr="))
  return prs.length === 1 && prs[0] === `fact.pr=${url}`
}

export function fenceCoherenceDenial(rec, url, cwd, run) {
  const what = run.exitCode === 0
    ? "exited 0 without the explicit `armed` answer for this PR"
    : `exited ${run.exitCode}`
  return (
    `dodi-dev adapter, driver fence: tree-step.sh coherence ${rec.epic} --repo ${cwd} --merge --pr ${url} ` +
    `(the coherence gate: coherence-pending armed and the audit clean) ${what}, ` +
    `so this merge command is denied in the driver session: ${output(run)}`
  )
}

export function fenceVerifyDenial(rec, run) {
  return (
    `dodi-dev adapter, driver fence: driver-claim.sh verify ${rec.epic} ${rec.run} (the driver claim's claim-state conjuncts) ` +
    `exited ${run.exitCode}, so this merge command is denied in the driver session: ${output(run)}`
  )
}

/** The `.catch` answer for a gated tool whose call failed before it went beneath the adapter. */
export function failedClosedDenial(tool, error) {
  const why = `${error?.kind ?? "throw"}${error?.message ? `: ${firstLine(error.message)}` : ""}`
  const gates = SHELL_TOOLS.includes(tool)
    ? "Gate 2 and driver fence gates (hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh)"
    : "tier pin gate (hook-require-model-pin.sh)"
  return `dodi-dev adapter: the ${gates} failed closed (${why}), so this ${tool} call is denied. Retry; if it persists, check those scripts.`
}

// Test-only fault injection: KPR_ADAPTER_FAULT=<mode>[:<gate>], mode one of
// throw|invalid|overrun, makes a gate hook throw, return an invalid result, or
// overrun its budget, so the tests can prove each lands on the gate's `.catch`
// and denies. Without `:<gate>` every gate faults; with it (`tier-pin`,
// `gate2`, `fence`, `coherence`) only that gate does, so the fence's own
// faults are reached past an allowing Gate 2, and the coherence link's past
// a passing verify. It can only ever make a gate deny; nothing reads it
// outside the gates (adapter.js `injectedFault`, which reads it by its literal
// name).
/** The fault mode the switch's value asks of `gate`, or undefined. */
export function faultFor(value, gate) {
  const [mode, scope] = String(value ?? "").split(":")
  if (!["throw", "invalid", "overrun"].includes(mode)) return undefined
  if (scope !== undefined && scope !== gate) return undefined
  return mode
}
