// dodi-dev Claude Code adapter — the plugin's function-hook entry module
// (KPR-791 spec § 2; DOCTRINE.md § Deterministic Skeleton, Three layers).
//
// The adapter gives dodi-dev's scripts reach inside Claude Code and never
// carries logic a script does not also carry: every gate calls a script and
// denies exactly when it denies, the phase brief is the file `phase.sh get`
// names, the tools return their scripts' output, and the status line shows
// what the scripts report.
//
// Composition: the no-re-entry guard (`hooks.js`) is imported untouched and
// registered first, unchanged and ungated. Every adapter hook asks the version
// gate first and passes through below the minimum Claude Code version
// (`adapter/version.js`). Function hooks load only when
// CLAUDE_CODE_ENABLE_FUNCTION_HOOKS=1 is set; without them every skill still
// works (the absent-mod path, spec § 2.6). Ships to Claude Code only: the
// Codex and Grok manifests do not reference it.
//
// Layout: every function that touches `$` lives in this file (the loader
// follows `$` only into functions declared in the hooks module's own file);
// `adapter/*.js` hold pure functions.

import { register as registerNoReEntryGuard } from "./hooks.js"
import { atLeast } from "./adapter/version.js"
import { phaseRecordFrom, markerFor, briefText, briefAppendArgs, statusText, laneArgs, laneTextFrom, firstLine, errorText } from "./adapter/record.js"
import { TOOLS, toolByCall, toolInput, formatToolResult } from "./adapter/tools.js"
import {
  hookPayload, hookVerdict, fenceApplies, fenceMergeCheckDenial, fencePhaseDenial, fenceVerifyDenial,
  fenceTargetDenial, fenceCoherenceDenial, coherenceArmed, mergeTargetUrl, failedClosedDenial, faultFor, SHELL_TOOLS,
} from "./adapter/gates.js"

// A script that has not answered within this is killed and the call rejects.
// A gate that gets no answer fails closed (its `.catch`); a tool reports it.
const SCRIPT_TIMEOUT_MS = 30_000

/** @type {import('claude-code').Register} */
export const register = (on, options) => {
  registerNoReEntryGuard(on, options)
  registerBrief(on)
  registerPromptSubmit(on)
  registerLifecycle(on)
  registerTools(on)
  registerGates(on)
  registerStatus(on)
  registerSessionStart(on)
}

// ---------------------------------------------------------------------------
// Reaching the engine and the scripts

/** True at or above the minimum version. Never throws: unreadable = absent-mod path. */
async function supported($) {
  try {
    const v = await $.session.version()
    return atLeast(v?.base ?? v?.version)
  } catch {
    return false
  }
}

/**
 * Runs a plugin script (`${CLAUDE_PLUGIN_ROOT}/scripts/<name>`) by argv, never
 * through a shell; resolves `{ exitCode, stdout, stderr }`, rejects when it
 * cannot be started or outlives the timeout.
 */
async function runScript($, name, args, stdin) {
  const init = { timeoutMs: SCRIPT_TIMEOUT_MS }
  if (stdin !== undefined) init.stdin = stdin
  const r = await $.process.run([`${$.plugin.root}/scripts/${name}`, ...args], init)
  return { exitCode: r.exitCode, stdout: r.stdout ?? "", stderr: r.stderr ?? "" }
}

/** The session's phase record (`phase.sh get <key>`); never throws. */
async function phaseGet($, key) {
  try {
    return phaseRecordFrom(await runScript($, "phase.sh", ["get", key]))
  } catch (error) {
    return phaseRecordFrom({ error })
  }
}

/**
 * The `.catch` of a non-gate hook (brief, status, lifecycle) logs that the
 * hook was skipped and goes on as if it were absent: the router's own
 * instruction covers what it would have done (spec failure table).
 */
function logSkipped($, what, error) {
  const why = `${error?.kind ?? "throw"}${error?.message ? `: ${error.message}` : ""}`
  try {
    $.ui.log(`dodi-dev adapter: the ${what} hook was skipped (${why}); the router's own instruction covers it`)
  } catch {
    // nothing else to do: the hook is skipped either way
  }
}

// One `.catch` for every adapter tool.call hook. The engine runs a plugin's
// hooks on one event as one link, and a failure anywhere in it lands on the
// outermost registration's handler, so the policy cannot differ per hook:
//   - a call that already produced its result keeps it: a script-backed tool
//     answered inside the adapter (remembered in `completedResults`, since the
//     link never called beneath it and `next.called` cannot tell), or any call
//     that went beneath the adapter (`next.called`, replayed). A failure after
//     that point (the brief, the status line) is skipped and logged;
//   - a gated tool (Bash, Monitor, Agent, Task) whose call had not yet gone beneath the
//     adapter is denied — a gate failed closed (it threw, returned an invalid
//     result or overran its budget), calling no script inside the catch grace;
//   - anything else (an ungated tool that had not run) is skipped and logged
//     and goes on beneath as if the adapter were absent.
// The brief hook also keeps its own post-call failures from reaching here
// (afterToolCall never throws); this catch covers what it cannot, an overrun.
const GATED_TOOLS = ["Bash", "Monitor", "Agent", "Task"]

// tool_use_id → the result a script-backed tool answered, held until the
// brief hook above it has finished with the call (or this catch took it).
const completedResults = new Map()

function rememberResult(e, r) {
  if (typeof e.tool_use_id === "string") completedResults.set(e.tool_use_id, r)
  return r
}

function takeResult(e) {
  if (typeof e.tool_use_id !== "string" || !completedResults.has(e.tool_use_id)) return undefined
  const r = completedResults.get(e.tool_use_id)
  completedResults.delete(e.tool_use_id)
  return r
}

function toolCallFailed($, e, next) {
  const done = takeResult(e)
  if (done !== undefined) {
    logSkipped($, `tool.call (${e.tool})`, next.error)
    return done
  }
  if (!next.called && GATED_TOOLS.includes(e.tool)) {
    return { deny: failedClosedDenial(e.tool, next.error) }
  }
  logSkipped($, `tool.call (${e.tool})`, next.error)
  return next(e)
}

// ---------------------------------------------------------------------------
// The phase brief (spec § 2.2)
//
// The file `phase.sh get` names for the session, resolved against the plugin
// root, made part of the main loop's conversation with the marker line
// `keepur-phase-brief: <skill>/<phase>` first, so the router skips its read.
//
// Mechanism on this build, five doors, all appending:
//   session start, prompt      a record this process has not attached yet
//   submit, turn start         (a resumed session, a fresh process, a reload,
//                              a phase declared since) is appended to the main
//                              conversation as a user-role row
//                              (`$.session.append`, no `agentId`). Observed
//                              under `claude -p` on 2.1.288: appended at
//                              session start or at prompt submit (before the
//                              prompt enters), the turn's first model request
//                              carries it; appended at turn start, the row is
//                              kept at once but reaches the turn only from its
//                              second request (the first is already built).
//                              So prompt submit is the door for every turn a
//                              prompt starts, and turn start stays as the
//                              fallback for a main-loop turn that starts with
//                              no prompt.submit (the engine's `turn.start` with
//                              "" text, e.g. a continuation): there the brief
//                              rides from the turn's second request, which is
//                              the best this build offers. Where prompt submit
//                              already attached the marker, turn start finds it
//                              remembered and appends nothing, so keeping it
//                              costs no row. prompt.submit is the main
//                              session's event only: a subagent's prompt is
//                              its dispatch, never a submission;
//   tool call                  it rides a main-loop tool call's result as
//                              context the model reads after it — the call that
//                              declared the phase (`phase.sh set`), or the
//                              first main-loop call after it;
//   compaction                 it is re-attached as the last message of a
//                              main-loop compaction's result.
// None rewrites an earlier section, so the prompt cache is re-billed only from
// the injection point and only when the phase changes. A subagent's calls and
// compactions (`agentId` present) never carry it, and a regular subagent starts
// from a fresh conversation the append never reaches: a dispatched worker's
// prompt stays its whole instruction.
//
// The adapter remembers, per session key and in this process only, the marker
// it last attached to the conversation (by any door), and attaches again only
// when the phase changes, the record is cleared and declared again, or a
// compaction drops it. A failed attach is not remembered: the next door tries.
// A record that stays put — a guard no-op exit leaves its `guard` record
// behind — is therefore attached once per conversation and once after each
// compaction, never on every call, prompt or turn. A module reload forgets the
// memory and attaches the current brief once more; that duplicate is harmless.
//
// No record: nothing is attached. phase.sh failing: nothing is attached, and
// the status line shows the error.

// session key → the marker last attached to that conversation
const attachedBrief = new Map()

async function readBrief($, rec) {
  return briefText(rec, await $.fs.read(`${$.plugin.root}/${rec.file}`))
}

/**
 * The session-start, prompt-submit and turn-start doors: append the brief for
 * `rec` to the main conversation unless this process already attached its
 * marker. Never throws:
 * a failure (the file unreadable, the append refused or throwing) is skipped
 * and logged, nothing is remembered, and the next door tries again; the
 * router's own read covers it meanwhile.
 */
async function appendBrief($, key, rec, where) {
  try {
    if (rec.kind === "none") attachedBrief.delete(key)
    if (rec.kind !== "record") return
    const marker = markerFor(rec)
    if (attachedBrief.get(key) === marker) return
    const appended = await $.session.append(briefAppendArgs(await readBrief($, rec)))
    if (typeof appended?.deny === "string") throw new Error(`append refused: ${appended.deny}`)
    attachedBrief.set(key, marker)
  } catch (error) {
    logSkipped($, `phase brief (${where})`, { message: errorText(error) })
  }
}

// Registered above every other adapter tool.call hook, so it sees each call's
// settled result. Everything it does after that (the status refresh, the
// brief) is non-gate processing: a failure there is skipped and logged and the
// call's own result is returned as it settled, never replaced or dropped.
function registerBrief(on) {
  on("tool.call", async ($, e, next) => {
    const r = await next(e)
    const out = await afterToolCall($, e, r)
    takeResult(e)
    return out
  }).catch(toolCallFailed)

  // A `precompute` installs nothing; the compaction that later uses its result
  // passes through here again. A failure after the compaction settled keeps
  // its result as it settled (skipped and logged).
  on("session.compact", async ($, e, next) => {
    const r = await next(e)
    if (e.agentId !== undefined || e.trigger === "precompute") return r
    if (!r || typeof r.skip === "string" || !Array.isArray(r.messages)) return r
    try {
      if (!(await supported($))) return r
      const key = await $.session.id()
      attachedBrief.delete(key)
      const rec = await phaseGet($, key)
      if (rec.kind !== "record") return r
      const brief = await readBrief($, rec)
      attachedBrief.set(key, markerFor(rec))
      return { ...r, messages: [...r.messages, { role: "user", text: brief, toolUses: [] }] }
    } catch (error) {
      logSkipped($, "phase brief (compaction)", { message: errorText(error) })
      return r
    }
  }).catch(compactionBriefSkipped)
}

/**
 * After a tool call settled to `r`: refresh the status line and attach the
 * brief to a main-loop result. Never throws; each failure is skipped and
 * logged, and `r` is returned unchanged. The status refresh failing does not
 * stop the brief.
 */
async function afterToolCall($, e, r) {
  if (e.agentId !== undefined) return r
  try {
    if (!(await supported($))) return r
    const key = await $.session.id()
    const rec = await phaseGet($, key)
    try {
      await refreshStatus($, rec)
    } catch (error) {
      logSkipped($, `tool.call (${e.tool}) status line`, { message: errorText(error) })
    }
    if (!r || typeof r.deny === "string") return r
    if (rec.kind === "none") attachedBrief.delete(key)
    if (rec.kind !== "record") return r
    const marker = markerFor(rec)
    if (attachedBrief.get(key) === marker) return r
    // Claimed before the await, so parallel main-loop calls right after a
    // phase change attach the brief once; given back if the read fails.
    const before = attachedBrief.get(key)
    attachedBrief.set(key, marker)
    let brief
    try {
      brief = await readBrief($, rec)
    } catch (error) {
      if (attachedBrief.get(key) === marker) {
        if (before === undefined) attachedBrief.delete(key)
        else attachedBrief.set(key, before)
      }
      throw error
    }
    return { ...r, context: [...(r.context ?? []), brief] }
  } catch (error) {
    logSkipped($, `tool.call (${e.tool})`, { message: errorText(error) })
    return r
  }
}

// The prompt-submit door: the brief is appended before the prompt enters, so
// the turn's first model request carries it. Not a gate: a failure is logged
// (appendBrief and phaseGet never throw; a failing session id lands in
// promptSubmitSkipped) and the prompt goes on unchanged. phase.sh failing
// attaches nothing here; the turn start's status line shows the error.
function registerPromptSubmit(on) {
  on("prompt.submit", async ($, e, next) => {
    if (await supported($)) {
      const key = await $.session.id()
      await appendBrief($, key, await phaseGet($, key), "prompt submit")
    }
    return next(e)
  }).catch(promptSubmitSkipped)
}

function promptSubmitSkipped($, e, next) {
  logSkipped($, "prompt submit (phase brief)", next.error)
  return next(e)
}

function compactionBriefSkipped($, e, next) {
  logSkipped($, "phase brief (compaction)", next.error)
  return next(e)
}

// ---------------------------------------------------------------------------
// The record follows session.end (spec § 2.1, Record lifecycle)
//
// Nothing is ever rekeyed: session.end does not carry the next session's id.
//   clear (/clear)              the conversation is reset: clear the record; a
//                               fresh driver boots after a reset
//   resume (in-process switch)  the record stays under the old key; the session
//                               switched to has its own key
//   process exit                the record stays (prompt_input_exit, other,
//                               logout): `claude --resume <id>` finds it
// The adapter calls only `phase.sh clear` here (set is the skill's). A clear
// that fails is logged; the router re-declares after a reset either way.

function registerLifecycle(on) {
  on("session.end", async ($, e, next) => {
    if (e.reason === "clear" && (await supported($))) {
      attachedBrief.delete(e.sessionId)
      const r = await runScript($, "phase.sh", ["clear", e.sessionId])
      if (r.exitCode !== 0) {
        $.ui.log(`dodi-dev adapter: phase.sh clear ${e.sessionId} exited ${r.exitCode}: ${firstLine(r.stderr) || "no output"}`)
      }
    }
    return next(e)
  }).catch(sessionEndSkipped)
}

function sessionEndSkipped($, e, next) {
  logSkipped($, "session.end record", next.error)
  return next(e)
}

// ---------------------------------------------------------------------------
// Script-backed tools (spec § 2.3; definitions in adapter/tools.js)
//
// Registered once the session is ready (registerSessionStart), so the model
// sees them from turn one. Each call runs its script and answers the script's
// own output.

function registerTools(on) {
  on(
    "tool.call",
    { tool: ["mcp__dodi-dev__phase", "mcp__dodi-dev__driver_claim", "mcp__dodi-dev__claim", "mcp__dodi-dev__watchdog_scan", "mcp__dodi-dev__comment_species", "mcp__dodi-dev__successor", "mcp__dodi-dev__context_size", "mcp__dodi-dev__epic_tree", "mcp__dodi-dev__tree_step", "mcp__dodi-dev__tree_write", "mcp__dodi-dev__register_kind", "mcp__dodi-dev__epic_step"] },
    async ($, e, next) => {
      const t = toolByCall(e.tool)
      if (!t || !(await supported($))) return next(e)
      // The answer is remembered for the shared .catch: once the script has
      // run, a later failure in the brief hook above must not drop it.
      try {
        const { args, stdin } = t.argv(toolInput(e), await $.session.id())
        return rememberResult(e, { result: formatToolResult(t.script, await runScript($, t.script, args, stdin)) })
      } catch (error) {
        return rememberResult(e, { result: `${t.script} could not run: ${errorText(error)}` })
      }
    },
  ).catch(toolCallFailed)
}


// ---------------------------------------------------------------------------
// Gates in tool.call (spec § 2.4; failure and degrade table)
//
// They apply to the main loop and to subagents alike (`agentId` covers both;
// subagents share the session's key, so the fence also covers lane workers'
// commands in a driver session). Each runs an existing script and inherits its
// scope and escape hatches; none re-implements a predicate:
//   tier pin   hook-require-model-pin.sh on Agent/Task (KPR_ALLOW_UNPINNED,
//              tier-justified:) — denies exactly when the script denies
//   Gate 2     hook-gate2-guard.sh on Bash and Monitor (KPR_GATE2_REPOS, repo
//              resolution); a second layer: the classic hook stays, and covers
//              Grok
//   fence      on Bash and Monitor: a command hook-gate2-guard.sh --is-merge
//              recognises as a merge, in a session whose phase record names
//              drive-epic with an epic and a run id, is denied unless
//              driver-claim.sh verify passes, then (KPR-796 § 2, the coherence
//              link) unless hook-gate2-guard.sh --merge-target resolves the
//              merge to one PR named by URL and tree-step.sh coherence
//              <epic> --repo <session cwd> --merge --pr <url> answers `armed`
//              (coherence-pending set, the audit clean, the PR in the audited
//              repository with base epic/<epic>). Any non-zero exit at either
//              step denies, and so does an exit 0 without the explicit `armed`
//              answer for that URL (coherenceArmed). While phase.sh works,
//              other sessions are unaffected; when phase.sh fails, every merge
//              command is denied in every session. The refresher-alive
//              conjunct stays a prose rule.
//
// Fail-closed: a script error denies and names it; a gate hook that throws,
// returns an invalid result or overruns its budget is answered by the shared
// tool.call `.catch` (toolCallFailed) with a denial, calling no script (inside
// the catch grace: 15 s from Claude Code 2.1.339, 1 s before). A failure after
// the call went beneath the adapter replays what the call resolved to.

async function injectedFault($, gate) {
  const fault = faultFor(await $.env.get("KPR_ADAPTER_FAULT"), gate)
  if (fault === "throw") throw new Error(`KPR_ADAPTER_FAULT=throw (${gate})`)
  if (fault === "overrun") await $.clock.sleep(60_000)
  return fault === "invalid"
}

function registerGates(on) {
  on("tool.call", { tool: ["Agent", "Task"] }, async ($, e, next) => {
    if (!(await supported($))) return next(e)
    if (await injectedFault($, "tier-pin")) return { invalid: true }
    const run = await runScript($, "hook-require-model-pin.sh", [], hookPayload(e, await $.session.cwd()))
    const v = hookVerdict("tier pin", "hook-require-model-pin.sh", "dispatch pin and tier fit", run)
    return v.allow ? next(e) : { deny: v.deny }
  }).catch(toolCallFailed)

  on("tool.call", { tool: SHELL_TOOLS }, async ($, e, next) => {
    if (!(await supported($))) return next(e)
    if (await injectedFault($, "gate2")) return { invalid: true }
    const run = await runScript($, "hook-gate2-guard.sh", [], hookPayload(e, await $.session.cwd()))
    const v = hookVerdict("Gate 2", "hook-gate2-guard.sh", "merge into main/master of a Gate-2-protected repo", run)
    return v.allow ? next(e) : { deny: v.deny }
  }).catch(toolCallFailed)

  on("tool.call", { tool: SHELL_TOOLS }, async ($, e, next) => {
    if (!(await supported($))) return next(e)
    if (await injectedFault($, "fence")) return { invalid: true }
    const cwd = await $.session.cwd()
    const merge = await runScript($, "hook-gate2-guard.sh", ["--is-merge"], hookPayload(e, cwd))
    // 3 = not a merge; 0 = a merge; anything else (1 included: a generic error
    // or a signal-killed run) is a failed recognition and denies.
    if (merge.exitCode === 3) return next(e)
    if (merge.exitCode !== 0) return { deny: fenceMergeCheckDenial(merge) }
    const rec = await phaseGet($, await $.session.id())
    if (rec.kind === "error") return { deny: fencePhaseDenial(rec) }
    if (!fenceApplies(rec)) return next(e)
    const verify = await runScript($, "driver-claim.sh", ["verify", rec.epic, rec.run])
    if (verify.exitCode !== 0) return { deny: fenceVerifyDenial(rec, verify) }
    // The coherence link (KPR-796 § 2): the merge's target, resolved from the
    // command text by the Gate 2 hook's one command reader, then the gate's
    // question about that PR, bound to the session's checkout.
    if (await injectedFault($, "coherence")) return { invalid: true }
    const target = await runScript($, "hook-gate2-guard.sh", ["--merge-target"], hookPayload(e, cwd))
    const url = mergeTargetUrl(target)
    if (!url) return { deny: fenceTargetDenial(target) }
    const gate = await runScript($, "tree-step.sh", ["coherence", rec.epic, "--repo", cwd, "--merge", "--pr", url])
    return coherenceArmed(gate, url) ? next(e) : { deny: fenceCoherenceDenial(rec, url, cwd, gate) }
  }).catch(toolCallFailed)
}

// ---------------------------------------------------------------------------
// The status line (spec § 2.5)
//
// In a session whose record names a phased skill, one line shows what the
// phase record reports (the skill, the epic, the phase and the run id) and,
// for a driver run (a record with an epic and a run), what lane-status.sh
// reports: the run's active lanes, the epic's open holds, how stale that is
// and a failed read, rendered by the script as its `summary=` line. A session
// with no record shows nothing. When phase.sh fails the line shows the error,
// in every session.
//
// When it reads Linear: never inside a hook. Every hook asks
// `lane-status.sh --cached`, which answers from the script's cache alone (the
// session start, every turn start, and every main-loop tool call through the
// brief hook's own phase.sh read), so a phase change shows as soon as it is
// declared and no hook awaits Linear. The uncached read runs detached: the
// session-start and turn-start hooks schedule it on the engine clock
// (`$.clock.after(0, ...)`, the mod API's way to run work outside a dispatch;
// a timer dies with the module, never with a process of its own), and when
// it lands the line is redrawn from its report. lane-status.sh bounds what
// that costs: one Linear request per read, at most once per its TTL (600 s by
// default; a concurrent or killed read backs off for a TTL too), each request
// bounded well inside the 30 s script timeout.

const NOTHING_SHOWN = Symbol("nothing shown yet")
let shownStatus = NOTHING_SHOWN

function showStatus($, text) {
  if (text === shownStatus) return
  shownStatus = text
  $.ui.status(text)
}

/** The cached lanes-and-holds text for a driver run's record, or undefined; never throws. */
async function laneText($, rec) {
  const args = laneArgs(rec)
  if (!args) return undefined
  try {
    return laneTextFrom(await runScript($, "lane-status.sh", [...args, "--cached"]))
  } catch (error) {
    return laneTextFrom({ error })
  }
}

async function refreshStatus($, rec) {
  showStatus($, statusText(rec, await laneText($, rec)))
}

/**
 * Schedules the uncached lanes read for a driver run's record, detached from
 * the hook (see above); never throws. When the read lands, the line is
 * redrawn if the session still names the same epic and run.
 */
function scheduleLaneRefresh($, key, rec) {
  const args = laneArgs(rec)
  if (!args) return
  try {
    $.clock.after(0, () => { void laneRefresh($, key, args) })
  } catch (error) {
    logSkipped($, "status line (lanes read)", { message: errorText(error) })
  }
}

async function laneRefresh($, key, args) {
  try {
    let run
    try {
      run = await runScript($, "lane-status.sh", args)
    } catch (error) {
      run = { error }
    }
    const rec = await phaseGet($, key)
    const now = laneArgs(rec)
    if (!now || now[0] !== args[0] || now[1] !== args[1]) return
    showStatus($, statusText(rec, laneTextFrom(run)))
  } catch (error) {
    logSkipped($, "status line (lanes read)", { message: errorText(error) })
  }
}

function registerStatus(on) {
  on("turn.start", async ($, e, next) => {
    if (await supported($)) {
      const key = await $.session.id()
      const rec = await phaseGet($, key)
      await refreshStatus($, rec)
      scheduleLaneRefresh($, key, rec)
      await appendBrief($, key, rec, "turn start")
    }
    return next(e)
  }).catch(statusSkipped)
}

function statusSkipped($, e, next) {
  logSkipped($, "turn start (status line, phase brief)", next.error)
  return next(e)
}

// ---------------------------------------------------------------------------
// Session start: register the script-backed tools, show the status line, then
// append the phase brief (the session-start door, § The phase brief above).
// (One session.start hook: the loader takes one unmatched hook per event.)

function registerSessionStart(on) {
  on("session.start", async ($, e, next) => {
    if (await supported($)) {
      for (const t of TOOLS) {
        await $.tool.register({ name: t.name, description: t.description, inputSchema: t.inputSchema })
      }
      const key = await $.session.id()
      const rec = await phaseGet($, key)
      await refreshStatus($, rec)
      scheduleLaneRefresh($, key, rec)
      await appendBrief($, key, rec, "session start")
    }
    return next(e)
  }).catch(sessionStartSkipped)
}

function sessionStartSkipped($, e, next) {
  logSkipped($, "session start (tools, status line, phase brief)", next.error)
  return next(e)
}
