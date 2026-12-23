// Shared world for the adapter's `claude plugin test` cases: the engine nouns
// the adapter calls, answered from memory beneath the plugin. Scripts are
// answered per basename by the test (`scripts`), so each case states exactly
// what the script printed and how it exited; the real scripts are exercised by
// the offline integration proof (scripts/tests/test-adapter-integration.sh).
//
// `$.session.append` from the plugin: on 2.1.288 the kit rejects a plugin's
// append ("no implementation for session.append") before any test hook sees
// it; from 2.1.295 the kit routes it through the test's hooks to a floor that
// keeps the row. So the world answers it itself and, unless a case asks to
// keep the row (`append: "keep"`), refuses it, so a try fails the same way on
// every kit: the cases prove when the adapter tries the session-start,
// prompt-submit and turn-start brief and what a failed try leaves behind. The
// appended row itself (main conversation, marker first, once per marker) is
// proved by the integration driver, which emulates the append, and, on a kit
// that routes the append, by the "kept" case in brief.test.ts.
import { mock } from "claude-code/testing"

// The refusal the world answers a plugin's append with (see above).
export const APPEND_REFUSED = "the test kit keeps no conversation"
// The log line a refused or unimplemented append leaves, either kit.
export const SKIPPED_APPEND = (where: string) =>
  new RegExp(`phase brief \\(${where}\\) hook was skipped \\(throw: (no implementation for session\\.append|append refused: ${APPEND_REFUSED})\\)`)

export const SESSION = "11111111-2222-4333-8444-555555555555"

export type Run = { argv: readonly string[]; init?: { stdin?: string; env?: Record<string, string>; timeoutMs?: number; cwd?: string } }
export type Answer = { exitCode: number; stdout?: string; stderr?: string } | "throw"
export type ScriptHandler = (args: readonly string[], run: Run) => Answer

export type WorldOptions = {
  version?: string
  scripts?: Record<string, ScriptHandler>
  files?: Record<string, string>
  env?: Record<string, string>
  cwd?: string
  sessionId?: string
  // The session id cannot be read (a hook that needs it throws).
  failSessionId?: boolean
  // The status line refuses every write (`$.ui.status` throws).
  failStatus?: boolean
  // What the engine's compaction answers (default: a one-line summary).
  compact?: (e: any) => any
  // What the kit answers the plugin's `$.session.append` (default: refuse).
  append?: "refuse" | "keep"
}

export type World = {
  runs: Run[]
  status: (string | undefined)[]
  logs: string[]
  tools: string[]
  reads: string[]
  // Each prompt as it entered the session, with how many log lines existed
  // then (so a case can tell a try made before the prompt entered).
  prompts: { text: string; context?: readonly string[]; logsBefore: number }[]
  // Each append that reached the world (only on a kit that routes it).
  appends: any[]
  scriptCalls: (name: string) => (readonly string[])[]
  lastStatus: () => string | undefined
  // The mocked engine clock: advancing it runs the adapter's scheduled
  // (detached) work, such as the uncached lanes read.
  clock: any
}

const ok = (stdout = "", stderr = "") => ({ exitCode: 0, stdout, stderr })
export const exit = (exitCode: number, stdout = "", stderr = ""): Answer => ({ exitCode, stdout, stderr })
export const record = (fields: Record<string, string>): Answer =>
  ok(Object.entries(fields).map(([k, v]) => `${k}=${v}\n`).join(""))

// The lane-status.sh report for a run with no lanes and no holds.
export const NO_LANES = ok("lanes=\nholds=\nage=0\nstale=no\nsummary=no lanes\n")

// The gate scripts, when a case does not say otherwise: Gate 2 and the tier
// pin allow, nothing is a merge command (and no merge target resolves);
// lane-status.sh reports no lanes.
const DEFAULT_SCRIPTS: Record<string, ScriptHandler> = {
  "hook-gate2-guard.sh": (args) =>
    args[0] === "--is-merge" ? exit(3) : args[0] === "--merge-target" ? exit(4, "unresolvable=no merge invocation\n") : exit(0),
  "hook-require-model-pin.sh": () => exit(0),
  "lane-status.sh": () => NO_LANES,
}

export function world(on: any, opts: WorldOptions = {}): World {
  const w: World = {
    runs: [],
    status: [],
    logs: [],
    tools: [],
    reads: [],
    prompts: [],
    appends: [],
    scriptCalls: (name) => w.runs.filter((r) => base(r.argv[0]) === name).map((r) => r.argv.slice(1)),
    lastStatus: () => w.status[w.status.length - 1],
    clock: undefined,
  }
  mock.env(on, opts.env ?? {})
  w.clock = mock.clock(on)
  on("session.version", () => ({ value: { version: opts.version ?? "2.1.288", base: opts.version ?? "2.1.288" } }))
  on("session.id", () => {
    if (opts.failSessionId) throw new Error("session id unavailable")
    return { value: opts.sessionId ?? SESSION }
  })
  on("session.cwd", () => ({ value: opts.cwd ?? "/work/repo" }))
  on("ui.status", ($: any, e: any) => {
    if (opts.failStatus) throw new Error("status refused")
    w.status.push(e.text)
    return { value: undefined }
  })
  on("ui.log", ($: any, e: any) => { w.logs.push(e.text); return { value: undefined } })
  on("tool.register", ($: any, e: any) => { w.tools.push(e.name); return { value: { tool: `mcp__dodi-dev__${e.name}` } } })
  on("fs.read", ($: any, e: any) => {
    w.reads.push(String(e.path))
    const hit = Object.entries(opts.files ?? {}).find(([suffix]) => String(e.path).endsWith(suffix))
    if (!hit) throw new Error(`ENOENT: ${e.path}`)
    return { value: hit[1] }
  })
  // Engine events the adapter observes, answered as core would.
  on("session.compact", ($: any, e: any) => (opts.compact ?? (() => ({ messages: [{ role: "user", text: "summary", toolUses: [] }] })))(e))
  on("session.end", ($: any, e: any) => ({ sessionId: e.sessionId }))
  on("session.start", ($: any, e: any) => ({ cwd: e.cwd }))
  on("turn.start", ($: any, e: any) => ({ turnId: e.turnId }))
  on("prompt.submit", ($: any, e: any) => {
    w.prompts.push({ text: e.text, context: e.context, logsBefore: w.logs.length })
    return { text: e.text, ...(e.context ? { context: e.context } : {}) }
  })
  // Kept: passed on to the kit's floor, which keeps the row as stored.
  on("session.append", ($: any, e: any, next: any) => {
    w.appends.push(e)
    return opts.append === "keep" ? next(e) : { deny: APPEND_REFUSED }
  })
  on("turn.complete", ($: any, e: any) => ({ text: e.text ?? "" }))
  on("process.run", ($: any, e: any) => {
    const run: Run = { argv: e.argv, init: e.init }
    w.runs.push(run)
    const handler = { ...DEFAULT_SCRIPTS, ...opts.scripts }[base(e.argv[0])]
    if (!handler) throw new Error(`no script stub for ${e.argv[0]}`)
    const a = handler(e.argv.slice(1), run)
    if (a === "throw") throw new Error(`spawn failed: ${e.argv[0]}`)
    return { value: { exitCode: a.exitCode, stdout: a.stdout ?? "", stderr: a.stderr ?? "", isStdoutTruncated: false, isStderrTruncated: false } }
  })
  return w
}

export function base(p: string): string {
  const s = String(p)
  return s.slice(s.lastIndexOf("/") + 1)
}

// The tool beneath the plugin: the engine running the tool, as far as a gate
// can see it. Its answer is what an allowed call resolves to.
export function toolBottom(on: any) {
  const ran: any[] = []
  on("tool.call", ($: any, e: any) => { ran.push(e); return { result: `ran ${e.tool}` } })
  return ran
}

export const isDenied = (r: any) => typeof r?.deny === "string"
