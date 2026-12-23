// Offline integration proof for the Claude Code adapter (KPR-791 spec § 2,
// Testing contract): the adapter's hooks are driven against the REAL scripts —
// hook-require-model-pin.sh, hook-gate2-guard.sh, phase.sh, driver-claim.sh,
// tree-step.sh, comment-species.sh — with Linear stubbed (driver-claim.sh's
// DRIVER_CLAIMS_TSV fixture, and for tree-step.sh's coherence gate the offline
// fake behind the curl stub, ADAPTER_FAKE_LINEAR) and gh stubbed on PATH. "Denies exactly when its script denies" is
// asserted by running each script directly on the same payload.
//
// The engine is emulated as far as the adapter can see it: a plugin's hooks on
// one event run as one chain in registration order, and a failure anywhere in
// the chain is answered by the outermost registration's `.catch`, with
// `next.called` saying whether the call went beneath the plugin (the behaviour
// observed under `claude plugin test` on 2.1.288). Invoked by
// test-adapter-integration.sh, which builds the fixtures and the environment.
import { spawnSync } from "node:child_process"
import { readFileSync, writeFileSync } from "node:fs"
import { register } from "../../hooks/adapter.js"

const PLUGIN = process.env.ADAPTER_PLUGIN_ROOT
const FIX = process.env.ADAPTER_FIXTURES
const SESSION = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
let failures = 0
const check = (label, cond, detail = "") => {
  if (cond) console.log(`ok   ${label}`)
  else { failures += 1; console.log(`FAIL ${label}${detail ? ` — ${detail}` : ""}`) }
}

// --- the engine, emulated --------------------------------------------------
const regs = []
const on = (event, a, b) => {
  const reg = { event, matcher: b === undefined ? undefined : a, hook: b === undefined ? a : b, handler: undefined }
  regs.push(reg)
  return { catch: (h) => { reg.handler = h } }
}
register(on, {})

const timers = []
// Runs the queued timers and lets their work settle (the scripts run through
// spawnSync, so one macrotask turn after the callbacks is enough).
async function runTimers() {
  while (timers.length) {
    const t = timers.shift()
    if (!t.cancelled) t.fn()
    await new Promise((r) => setTimeout(r, 0))
  }
}
const world = { cwd: FIX, logs: [], status: [], tools: [], appends: [], session: SESSION }
const $ = {
  plugin: { root: PLUGIN },
  session: {
    version: async () => ({ version: "2.1.288", base: "2.1.288" }),
    id: async () => world.session,
    // The engine's append, as far as the adapter can see it: the row is kept
    // on the conversation named (main when no agentId) and answered as stored.
    append: async (args) => {
      world.appends.push(args)
      return { message: { ...args.message, role: "user", isMeta: true }, uuid: `row-${world.appends.length}` }
    },
    cwd: async () => world.cwd,
  },
  process: {
    run: async (argv, init = {}) => {
      // A case may state tree-step.sh's answer (world.treeStepAnswer) to reach
      // answers the real script never gives; every other script stays real.
      if (world.treeStepAnswer && argv[0].endsWith("/tree-step.sh")) return world.treeStepAnswer
      const r = spawnSync(argv[0], argv.slice(1), {
        input: init.stdin ?? "", env: process.env, cwd: world.cwd, encoding: "utf8", timeout: init.timeoutMs,
      })
      if (r.error) throw r.error
      return { exitCode: r.status ?? 1, stdout: r.stdout ?? "", stderr: r.stderr ?? "" }
    },
  },
  fs: {
    read: async (p) => {
      if (world.failRead) throw new Error(`EIO: ${p}`)
      if (world.hangRead) return new Promise(() => {})
      return readFileSync(p, "utf8")
    },
  },
  env: { get: async (name) => process.env[name] },
  // `after` queues the adapter's detached work (the uncached lanes read);
  // runTimers() runs it, so it runs inside the environment a case sets.
  clock: {
    sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
    after: (ms, fn) => { const t = { fn, cancelled: false }; timers.push(t); return { cancel: () => { t.cancelled = true } } },
  },
  ui: { log: (t) => world.logs.push(t), status: (t) => world.status.push(t) },
  tool: { register: async (spec) => { world.tools.push(spec.name); return { tool: `mcp__dodi-dev__${spec.name}` } } },
}

const matches = (m, e) =>
  m === undefined || Object.entries(m).every(([k, v]) => (Array.isArray(v) ? v.includes(e[k]) : e[k] === v))

const validToolResult = (r) => r && (typeof r.deny === "string" || "result" in r)

async function dispatch(event, e, bottom, valid = () => true) {
  const chain = regs.filter((r) => r.event === event && matches(r.matcher, e))
  let called = false
  const run = (i) => async (ev) => {
    if (i === chain.length) { called = true; return bottom(ev) }
    const r = await chain[i].hook($, ev, run(i + 1))
    if (!valid(r)) throw new Error("invalid result")
    return r
  }
  try {
    return await run(0)(e)
  } catch (error) {
    const outer = chain.find((r) => r.handler)
    if (!outer) return bottom(e)
    const next = (ev) => bottom(ev)
    next.called = called
    next.error = { kind: "throw", message: error.message, budget: 1000 }
    return outer.handler($, e, next)
  }
}

const ranTools = []
const toolBottom = (ev) => { ranTools.push(ev); return { result: `ran ${ev.tool}` } }
const call = (e) => dispatch("tool.call", e, toolBottom, validToolResult)
const denied = (r) => typeof r?.deny === "string"

// --- scripts, run directly -------------------------------------------------
const script = (name, args = [], stdin = "") => {
  const r = spawnSync(`${PLUGIN}/scripts/${name}`, args, { input: stdin, env: process.env, cwd: world.cwd, encoding: "utf8" })
  return { exitCode: r.status ?? 1, stdout: r.stdout ?? "", stderr: r.stderr ?? "" }
}
const withEnv = async (vars, fn) => {
  const saved = {}
  for (const [k, v] of Object.entries(vars)) { saved[k] = process.env[k]; if (v === undefined) delete process.env[k]; else process.env[k] = v }
  try { return await fn() } finally {
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v }
  }
}
const LOOPS = [["main", {}], ["subagent", { agentId: "a0123456789abcdef" }]]

// --- 1. tier-pin gate == hook-require-model-pin.sh -------------------------
const DISPATCHES = [
  { description: "x", prompt: "y" },
  { model: "sonnet", prompt: "y" },
  { model: "opus", description: "Run DOD-1143 replica-set contract suite", prompt: "y" },
  { model: "claude-fable-5", description: "Run the designer unit-test suite", prompt: "y" },
  { model: "opus", description: "State-reader for epic DOD-1140", prompt: "y" },
  { model: "haiku", description: "Run DOD-1143 replica-set contract suite", prompt: "y" },
  { model: "fable", description: "Pre-PR fable final DOD-1197", prompt: "y" },
  { model: "opus", description: "Integrated-head epic review r1", prompt: "Read the diff and run the full test suite before judging." },
  { model: "opus", description: "Run the flaky replica-set suite", prompt: "tier-justified: needs judgment" },
  { model: "astra", description: "Run the contract test suite", prompt: "y" },
  { model: "grok-4.7", description: "Run the designer unit-test suite", prompt: "y" },
]
for (const allow of [undefined, "1", "0", ""]) {
  await withEnv({ KPR_ALLOW_UNPINNED: allow }, async () => {
    for (const d of DISPATCHES) {
      const direct = script("hook-require-model-pin.sh", [], JSON.stringify({ tool_input: d }))
      for (const [loop, extra] of LOOPS) {
        for (const tool of ["Agent", "Task"]) {
          const r = await call({ tool, ...d, ...extra })
          check(`tier pin (${loop}, ${tool}, KPR_ALLOW_UNPINNED=${allow ?? "unset"}) ${JSON.stringify(d).slice(0, 60)} → ${direct.exitCode ? "deny" : "allow"}`,
            denied(r) === (direct.exitCode !== 0), JSON.stringify(r).slice(0, 200))
        }
      }
    }
  })
}

// --- 2. Gate 2 gate == hook-gate2-guard.sh ---------------------------------
// Fixture repos: "protected" (origin acme/protected) and "open" (acme/open).
const MERGES = [
  "git status",
  "gh pr merge 9",
  "gh pr merge 9 --squash",
  "gh pr merge https://github.com/acme/protected/pull/9",
  "gh pr merge https://github.com/other/widgets/pull/3",
]
const GH = [
  { GH_STUB_JSON: '{"baseRefName":"epic/kpr-1","url":"https://github.com/acme/protected/pull/9"}', GH_STUB_FAIL: undefined },
  { GH_STUB_JSON: '{"baseRefName":"main","url":"https://github.com/acme/protected/pull/9"}', GH_STUB_FAIL: undefined },
  { GH_STUB_JSON: '{"baseRefName":"epic/x","url":"https://github.com/other/repo/pull/9"}', GH_STUB_FAIL: undefined },
  { GH_STUB_JSON: undefined, GH_STUB_FAIL: "1" },
]
for (const repos of [undefined, "acme/protected", "PROTECTED"]) {
  for (const gh of GH) {
    await withEnv({ KPR_GATE2_REPOS: repos, ...gh }, async () => {
      for (const dir of ["protected", "open"]) {
        world.cwd = `${FIX}/${dir}`
        for (const command of MERGES) {
          const direct = script("hook-gate2-guard.sh", [], JSON.stringify({ tool_input: { command }, cwd: world.cwd }))
          for (const [loop, extra] of LOOPS) {
            const r = await call({ tool: "Bash", command, ...extra })
            check(`Gate 2 (${loop}, KPR_GATE2_REPOS=${repos ?? "unset"}, ${dir}, gh=${gh.GH_STUB_FAIL ? "fail" : gh.GH_STUB_JSON.slice(15, 35)}) "${command}" → ${direct.exitCode ? "deny" : "allow"}`,
              denied(r) === (direct.exitCode !== 0), JSON.stringify(r).slice(0, 200))
          }
        }
      }
    })
  }
}
world.cwd = `${FIX}/open`

// --- 3. Driver fence through phase.sh and driver-claim.sh verify -----------
const phase = (...args) => script("phase.sh", args)
const tsv = (rows) => rows.map((r) => r.join("\t")).join("\n")
const OWN_FRESH = tsv([["c1", "2026-10-01T00:00:00Z", "run-9", "1"]])
const OTHER_FRESH = tsv([["c0", "2026-09-30T00:00:00Z", "run-8", "2"], ["c1", "2026-10-01T00:00:00Z", "run-9", "1"]])
const ALL_STALE = tsv([["c1", "2026-10-01T00:00:00Z", "run-9", "99"]])
const NO_CLAIMS_FILE = `${FIX}/no-claims.tsv`
writeFileSync(NO_CLAIMS_FILE, "")
const MERGE = "gh pr merge 12 --squash"
// A command that only mentions a merge (driver ruling 2026-10-16 restores the
// grep, which pre-PR r10 had swapped for an echo): denied in a driver session,
// the pre-KPR-796 fallback everywhere else.
const MENTION = "grep -rn 'gh pr merge' skills/"
const COMMIT_MENTION = "git commit -m 'docs: run gh pr merge <url> after the gate'"
// The fence's merge recognition: 0 a merge, 3 not one; 1 (a generic error, or
// a signal-killed child) is never "not a merge", so the adapter denies on it.
for (const [command, want] of [[MERGE, 0], [MENTION, 0], [COMMIT_MENTION, 0], ["git status", 3], ["ls -la", 3]]) {
  const r = script("hook-gate2-guard.sh", ["--is-merge"], JSON.stringify({ tool_input: { command } }))
  check(`fence: --is-merge "${command}" exits ${want}`, r.exitCode === want, `${r.exitCode} ${r.stderr}`)
}

await withEnv({ KPR_GATE2_REPOS: "acme/protected" }, async () => {
  for (const [loop, extra] of LOOPS) {
    phase("clear", SESSION)
    // Manual session (no record): unaffected while phase.sh works.
    await withEnv({ DRIVER_CLAIMS_TSV: ALL_STALE }, async () => {
      check(`fence (${loop}) no record: merge allowed`, !denied(await call({ tool: "Bash", command: MERGE, ...extra })))
      // driver ruling 2026-10-16: outside a driver session a mention takes the
      // pre-KPR-796 fallback: allowed in an unprotected checkout, denied in a protected one
      for (const command of [MENTION, COMMIT_MENTION]) {
        check(`fence (${loop}) no record, unprotected checkout: mention allowed "${command}"`,
          !denied(await call({ tool: "Bash", command, ...extra })))
        world.cwd = `${FIX}/protected`
        const r = await call({ tool: "Bash", command, ...extra })
        world.cwd = `${FIX}/open`
        check(`fence (${loop}) no record, protected checkout: mention denied by Gate 2 "${command}"`,
          denied(r) && /hook-gate2-guard.sh/.test(r.deny) && !/driver fence/.test(r.deny), JSON.stringify(r).slice(0, 200))
      }
    })
    // Guard record (no epic/run): the fence does not apply.
    phase("set", SESSION, "drive-epic", "guard")
    await withEnv({ DRIVER_CLAIMS_TSV: ALL_STALE }, async () => {
      check(`fence (${loop}) guard record: merge allowed`, !denied(await call({ tool: "Bash", command: MERGE, ...extra })))
    })
    // Driver session: epic and run recorded at boot, kept through loop.
    phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-9", "--run", "run-9")
    phase("set", SESSION, "drive-epic", "loop")
    // "no claims" is an empty fixture FILE (the reader's empty answer, verify
    // exit 1); a read error is its own case below. Unsetting DRIVER_CLAIMS_TSV
    // would fall through to the Linear reader.
    for (const [label, claims, want] of [["own fresh claim", OWN_FRESH, false], ["ownership lost", OTHER_FRESH, true], ["all stale", ALL_STALE, true], ["no claims", NO_CLAIMS_FILE, true]]) {
      await withEnv({ DRIVER_CLAIMS_TSV: claims }, async () => {
        const v = script("driver-claim.sh", ["verify", "KPR-9", "run-9"])
        if (label === "no claims") {
          check(`fence (${loop}) no claims: verify reports no fresh claim (exit 1), not a read error`,
            v.exitCode === 1 && /no fresh open claim/.test(v.stderr), `${v.exitCode} ${v.stderr}`)
        }
        // KPR-796 § 2: past a passing verify, the coherence link resolves the
        // merge's target from its text; a bare number and a quoted mention
        // resolve to no PR, so a driver session denies both whatever verify
        // says, naming verify when it fails and the resolver when it passes.
        for (const command of [MERGE, MENTION, COMMIT_MENTION]) {
          const r = await call({ tool: "Bash", command, ...extra })
          const named = v.exitCode !== 0 ? /driver-claim.sh verify/ : /hook-gate2-guard.sh --merge-target/
          check(`fence (${loop}) driver session, ${label} (verify exit ${v.exitCode}) "${command}" → deny`,
            denied(r) && named.test(r.deny) && (want || v.exitCode === 0), JSON.stringify(r).slice(0, 200))
        }
        check(`fence (${loop}) driver session, ${label}: a non-merge command is allowed`, !denied(await call({ tool: "Bash", command: "git status", ...extra })))
      })
    }
    // The claims read failing (no Linear key: linear-api.sh refuses before any
    // transport): verify exits 2 and the fence denies, naming it.
    await withEnv({ DRIVER_CLAIMS_TSV: undefined, LINEAR_API_KEY: undefined }, async () => {
      const v = script("driver-claim.sh", ["verify", "KPR-9", "run-9"])
      check(`fence (${loop}) claims read error: verify exits 2`, v.exitCode === 2 && /read error/.test(v.stderr), `${v.exitCode} ${v.stderr}`)
      const r = await call({ tool: "Bash", command: MERGE, ...extra })
      check(`fence (${loop}) claims read error: merge denied, naming it`, denied(r) && /exited 2/.test(r.deny) && /read error/.test(r.deny), JSON.stringify(r).slice(0, 200))
    })
    phase("clear", SESSION)
  }
  // phase.sh failing: every merge denied in every session; non-merges allowed.
  await withEnv({ KPR_PHASE_HOME: "relative/home", DRIVER_CLAIMS_TSV: OWN_FRESH }, async () => {
    check("phase.sh fails as configured (exit 2)", phase("get", SESSION).exitCode === 2)
    for (const [loop, extra] of LOOPS) {
      const r = await call({ tool: "Bash", command: MERGE, ...extra })
      check(`fence (${loop}) phase.sh failing: merge denied`, denied(r) && /KPR_PHASE_HOME must be absolute/.test(r.deny), JSON.stringify(r).slice(0, 200))
      check(`fence (${loop}) phase.sh failing: non-merge allowed`, !denied(await call({ tool: "Bash", command: "ls", ...extra })))
    }
  })
})

// --- 3b. KPR-787: the landing merge (sub-epic → root) from a `tree`-phase root
// session. Gate 2 passes it (its base is an epic branch, not main), and the
// driver fence covers it: it passes only while driver-claim.sh verify passes
// for the root. The command is the tree phase's route, PR reference first
// (spec-review Rec 6: a flag-first command reads the current branch's PR).
{
  // KPR-796 § 2: the landing merge names its PR by URL, and the root's
  // coherence gate (tree-step.sh coherence --merge, real, over the offline
  // fake: the root carries coherence-pending, its audit is clean) arms it.
  const LANDING = "gh pr merge https://github.com/acme/protected/pull/7 --merge --match-head-commit 0123abcd"
  const TO_ROOT = { GH_STUB_JSON: '{"baseRefName":"epic/kpr-100","url":"https://github.com/acme/protected/pull/7","number":7}', GH_STUB_FAIL: undefined }
  writeFileSync(`${FIX}/linear-root.json`, JSON.stringify({ issues: [
    { identifier: "KPR-100", labels: ["epic-signed-off", "coherence-pending"], comments: [] },
    { identifier: "KPR-101", parent: "KPR-100", labels: ["spec-ready"] },
  ] }))
  await withEnv({ KPR_GATE2_REPOS: "acme/protected", ADAPTER_FAKE_LINEAR: `${FIX}/linear-root.json`, ...TO_ROOT }, async () => {
    world.cwd = `${FIX}/bound`
    const g2 = script("hook-gate2-guard.sh", [], JSON.stringify({ tool_input: { command: LANDING }, cwd: world.cwd }))
    check("landing: Gate 2 passes the sub → root merge (base epic/<root>), PR reference first", g2.exitCode === 0, `${g2.exitCode} ${g2.stderr}`)
    const ism = script("hook-gate2-guard.sh", ["--is-merge"], JSON.stringify({ tool_input: { command: LANDING } }))
    check("landing: the fence recognises the landing merge as a merge", ism.exitCode === 0, `${ism.exitCode}`)
    for (const [loop, extra] of LOOPS) {
      phase("clear", SESSION)
      phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-100", "--run", "run-9")
      phase("set", SESSION, "drive-epic", "tree")
      const rec = phase("get", SESSION).stdout
      check(`landing (${loop}): the tree-phase record keeps the root and run`, /phase=tree/.test(rec) && /epic=KPR-100/.test(rec) && /run=run-9/.test(rec), rec)
      for (const [label, claims, want] of [["root claim fresh", OWN_FRESH, false], ["root ownership lost", OTHER_FRESH, true], ["root claim stale", ALL_STALE, true], ["no root claim", NO_CLAIMS_FILE, true]]) {
        await withEnv({ DRIVER_CLAIMS_TSV: claims }, async () => {
          const v = script("driver-claim.sh", ["verify", "KPR-100", "run-9"])
          const r = await call({ tool: "Bash", command: LANDING, ...extra })
          check(`landing (${loop}) tree-phase root session, ${label} (verify exit ${v.exitCode}) → ${want ? "deny" : "allow"}`,
            denied(r) === want && denied(r) === (v.exitCode !== 0), JSON.stringify(r).slice(0, 200))
        })
      }
      phase("clear", SESSION)
    }
    // Root → main stays blocked for an agent, whatever the claim, through Bash and Monitor.
    await withEnv({ GH_STUB_JSON: '{"baseRefName":"main","url":"https://github.com/acme/protected/pull/8"}', DRIVER_CLAIMS_TSV: OWN_FRESH }, async () => {
      for (const tool of ["Bash", "Monitor"]) {
        const r = await call({ tool, command: "gh pr merge 8 --merge" })
        check(`landing: the root epic PR into main stays blocked (Gate 2, ${tool})`, denied(r) && /Gate 2 gate/.test(r.deny), JSON.stringify(r).slice(0, 200))
      }
    })
  })
  world.cwd = `${FIX}/open`
}

// --- 3c. KPR-796 § 2: the coherence link, through the REAL tree-step.sh ------
// A driver session's merge, named by URL, passes only when tree-step.sh
// coherence <epic> --repo <cwd> --merge --pr <url> answers `armed`; the fence
// answers exactly as the script does, for Bash and Monitor payloads alike.
{
  const URL12 = "https://github.com/acme/protected/pull/12"
  const LIN = `${FIX}/linear-flat.json`
  const flat = (labels, comments = []) => writeFileSync(LIN, JSON.stringify({ issues: [
    { identifier: "KPR-9", labels, comments },
    { identifier: "KPR-91", parent: "KPR-9", labels: ["spec-ready"] },
    { identifier: "KPR-77", labels: ["epic-signed-off", "coherence-pending"], comments: [] },
    { identifier: "KPR-771", parent: "KPR-77", labels: [] },
  ] }))
  const VIEW = (base, n = 12) => `{"baseRefName":"${base}","url":"https://github.com/acme/protected/pull/${n}","number":${n}}`
  const gateRun = (epic, url) => script("tree-step.sh", ["coherence", epic, "--repo", world.cwd, "--merge", "--pr", url])
  await withEnv({ KPR_GATE2_REPOS: "acme/protected", ADAPTER_FAKE_LINEAR: LIN, DRIVER_CLAIMS_TSV: OWN_FRESH,
                  GH_STUB_JSON: VIEW("epic/kpr-9"), GH_STUB_LIST: "[]", GH_STUB_FAIL: undefined }, async () => {
    world.cwd = `${FIX}/bound`
    phase("clear", SESSION)
    phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-9", "--run", "run-9")
    phase("set", SESSION, "drive-epic", "loop")
    const CASES = [
      // [label, labels, gh list, view, command, epic for the direct run, want allow]
      ["armed", ["epic-signed-off", "coherence-pending"], "[]", VIEW("epic/kpr-9"), `gh pr merge ${URL12} --squash`, true, /^armed/],
      ["unarmed (no coherence-pending)", ["epic-signed-off"], "[]", VIEW("epic/kpr-9"), `gh pr merge ${URL12} --squash`, false, /reason=unarmed/],
      ["unclean (an unregistered merge)", ["epic-signed-off", "coherence-pending"],
        '[{"number":3,"mergeCommit":{"oid":"abc1234def"},"mergedAt":"2026-10-01T00:00:00Z"}]', VIEW("epic/kpr-9"),
        `gh pr merge ${URL12} --squash`, false, /reason=unclean/],
      ["target-mismatch (another base)", ["epic-signed-off", "coherence-pending"], "[]", VIEW("epic/kpr-8"),
        `gh pr merge ${URL12} --squash`, false, /reason=target-mismatch/],
      ["target-mismatch (another repository)", ["epic-signed-off", "coherence-pending"], "[]", VIEW("epic/kpr-9"),
        "gh pr merge https://github.com/acme/other/pull/12 --squash", false, /reason=target-mismatch/],
    ]
    for (const [label, labels, list, view, command, want, says] of CASES) {
      flat(labels)
      await withEnv({ GH_STUB_LIST: list, GH_STUB_JSON: view }, async () => {
        const url = /(https:\S+)/.exec(command)[1]
        const direct = gateRun("KPR-9", url)
        check(`coherence: tree-step.sh answers ${label}`, says.test(direct.stdout) && (direct.exitCode === 0) === want, `${direct.exitCode} ${direct.stdout} ${direct.stderr}`)
        for (const tool of ["Bash", "Monitor"]) {
          for (const [loop, extra] of LOOPS) {
            const r = await call({ tool, command, ...extra })
            check(`coherence (${loop}, ${tool}) ${label} → ${want ? "allow" : "deny"}`,
              denied(r) === !want && (want || (/tree-step.sh coherence KPR-9/.test(r.deny) && says.test(r.deny))), JSON.stringify(r).slice(0, 240))
          }
        }
      })
    }
    // Only the explicit `armed` answer allows: tree-step.sh stated to exit 0
    // with any other answer (or an `armed` that is malformed or about another
    // PR) denies, past the real Gate 2, --is-merge, phase.sh, verify and
    // --merge-target (KPR-796 pre-PR r1).
    flat(["epic-signed-off", "coherence-pending"])
    for (const [label, out] of [
      ["clean", "clean\nfact.label=yes\nfact.merged=0\n"],
      ["refused", `refused\nreason=unarmed\nfact.pr=${URL12}\n`],
      ["empty output", ""],
      ["garbage", "%%%\n"],
      ["armed with trailing junk", `armed junk\nfact.pr=${URL12}\n`],
      ["armed for another PR", "armed\nfact.pr=https://github.com/acme/protected/pull/13\n"],
    ]) {
      world.treeStepAnswer = { exitCode: 0, stdout: out, stderr: "" }
      try {
        for (const tool of ["Bash", "Monitor"]) {
          for (const [loop, extra] of LOOPS) {
            const r = await call({ tool, command: `gh pr merge ${URL12} --squash`, ...extra })
            check(`coherence (${loop}, ${tool}) exit 0 answering ${label} → deny`,
              denied(r) && /tree-step.sh coherence KPR-9/.test(r.deny) && /without the explicit `armed` answer/.test(r.deny), JSON.stringify(r).slice(0, 240))
          }
        }
      } finally {
        world.treeStepAnswer = undefined
      }
    }
    // A read failure is exit 2: an epic whose branch is not published.
    flat(["epic-signed-off", "coherence-pending"])
    phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-77", "--run", "run-9")
    const v77 = gateRun("KPR-77", URL12)
    check("coherence: an unbound epic branch is exit 2", v77.exitCode === 2, `${v77.exitCode} ${v77.stderr}`)
    await withEnv({ DRIVER_CLAIMS_TSV: tsv([["c1", "2026-10-01T00:00:00Z", "run-9", "1"]]) }, async () => {
      const r = await call({ tool: "Bash", command: `gh pr merge ${URL12} --squash` })
      check("coherence: exit 2 denies, naming tree-step.sh", denied(r) && /tree-step.sh coherence KPR-77/.test(r.deny) && /exited 2/.test(r.deny), JSON.stringify(r).slice(0, 240))
    })
    phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-9", "--run", "run-9")
    // The resolver refuses a bare number, two merges and a disagreeing flag
    // before any audit (GH_REPO lets Gate 2 scope the bare number and pass it).
    await withEnv({ GH_REPO: "acme/protected" }, async () => {
      for (const command of ["gh pr merge 12 --squash", `gh pr merge ${URL12} && gh pr merge ${URL12}`, `gh pr merge ${URL12} --repo acme/other`]) {
        const r = await call({ tool: "Bash", command })
        check(`coherence: the resolver refuses "${command}"`, denied(r) && /--merge-target/.test(r.deny), JSON.stringify(r).slice(0, 240))
      }
    })
    phase("clear", SESSION)
  })
  world.cwd = `${FIX}/open`
}

// --- 4. Phase brief, from the real phase.sh and the real phase files --------
{
  const before = world.logs.length
  phase("set", SESSION, "drive-epic", "guard")
  const want = (p) => `keepur-phase-brief: drive-epic/${p}\n${readFileSync(`${PLUGIN}/skills/drive-epic/phases/${p}.md`, "utf8")}`
  const r1 = await call({ tool: "Bash", command: "true" })
  check("brief: guard brief attached on the main loop", r1.context?.[0] === want("guard"))
  check("brief: unchanged phase attaches nothing", (await call({ tool: "Bash", command: "true" })).context === undefined)
  check("brief: a subagent never carries it", (await call({ tool: "Bash", command: "true", agentId: "a0123456789abcdef" })).context === undefined)
  phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-9", "--run", "run-9")
  check("brief: phase change attaches the new brief", (await call({ tool: "Bash", command: "true" })).context?.[0] === want("boot"))
  const compacted = await dispatch("session.compact", { trigger: "auto", messages: [{ role: "user", text: "x", toolUses: [] }] },
    () => ({ messages: [{ role: "user", text: "summary", toolUses: [] }] }))
  check("brief: re-attached after compaction", compacted.messages?.[1]?.text === want("boot"))
  check("brief: not repeated after the compaction re-attached it", (await call({ tool: "Bash", command: "true" })).context === undefined)
  check("brief: no hook was skipped", world.logs.length === before, world.logs.slice(before).join(" | "))
}

// --- 4b. Phase brief at session and turn start (review r1, finding A) ------
// A session key this process has not attached a brief for stands for a
// resumed session or a fresh process: the brief is appended to the main
// conversation before any tool call, once per marker. Its own epic and run,
// with lanes from a fixture, so § 7's lane-status.sh cache stays untouched.
await withEnv({ LANE_STATUS_FIXTURE: `${FIX}/lanes-4b.txt` }, async () => {
  writeFileSync(`${FIX}/lanes-4b.txt`, "lanes=\nholds=\n")
  const before = world.logs.length
  const want = (p) => `keepur-phase-brief: drive-epic/${p}\n${readFileSync(`${PLUGIN}/skills/drive-epic/phases/${p}.md`, "utf8")}`
  const rows = () => world.appends.map((a) => ({ agentId: a.agentId, type: a.message.type, text: a.message.content.map((b) => b.text).join("") }))
  const start = () => dispatch("session.start", { cwd: FIX, surface: "terminal", isInteractive: true }, (e) => ({ cwd: e.cwd }))
  const turnStart = (turnId = "T") => dispatch("turn.start", { text: "", turnId }, (e) => ({ turnId: e.turnId }))
  const RESUMED = "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff"
  const FRESH = "cccccccc-dddd-4eee-8fff-aaaaaaaaaaaa"
  world.session = RESUMED
  phase("set", RESUMED, "drive-epic", "boot", "--epic", "KPR-8", "--run", "run-8")
  phase("set", RESUMED, "drive-epic", "loop")
  await start()
  check("brief at session start: appended once to the main conversation, marker first",
    rows().length === 1 && rows()[0].agentId === undefined && rows()[0].type === "user" && rows()[0].text === want("loop"), JSON.stringify(rows()).slice(0, 200))
  await turnStart()
  check("brief at session start: the turn start does not append it again", rows().length === 1)
  check("brief at session start: the first main-loop call does not repeat it", (await call({ tool: "Bash", command: "true" })).context === undefined)
  check("brief at session start: a subagent's call never carries it", (await call({ tool: "Bash", command: "true", agentId: "a0123456789abcdef" })).context === undefined)
  check("brief at session start: no row names a subagent", world.appends.every((a) => a.agentId === undefined))
  const compacted = await dispatch("session.compact", { trigger: "auto", messages: [{ role: "user", text: "x", toolUses: [] }] },
    () => ({ messages: [{ role: "user", text: "summary", toolUses: [] }] }))
  check("brief at session start: compaction still re-attaches it", compacted.messages?.[1]?.text === want("loop"))
  await turnStart("T2")
  check("brief at session start: the turn after a compaction does not append it", rows().length === 1)
  world.session = FRESH
  phase("set", FRESH, "drive-epic", "guard")
  await turnStart("T3")
  check("brief at turn start: a record this process has not attached is appended", rows().length === 2 && rows()[1].agentId === undefined && rows()[1].text === want("guard"))
  await turnStart("T4")
  check("brief at turn start: a guard record stays put and is not appended again", rows().length === 2)
  phase("set", FRESH, "drive-epic", "boot", "--epic", "KPR-8", "--run", "run-8b")
  await turnStart("T5")
  check("brief at turn start: a phase change appends the new marker", rows().length === 3 && rows()[2].text === want("boot"))
  await runTimers()
  check("brief at session/turn start: no hook was skipped", world.logs.length === before, world.logs.slice(before).join(" | "))
  phase("clear", RESUMED)
  phase("clear", FRESH)
  world.session = SESSION
})

// --- 4c. Phase brief at prompt submit (review r1) ---------------------------
// An append at turn start reaches only the turn's second request; one at
// prompt submit reaches its first (observed under `claude -p` on 2.1.288). So a
// record this process has not attached is appended at prompt submit, before
// the prompt enters; the turn start that follows appends nothing more, and a
// turn with no prompt.submit (a continuation) still gets it at turn start. Its
// own epic and run, with lanes from a fixture, so § 7's cache stays untouched.
await withEnv({ LANE_STATUS_FIXTURE: `${FIX}/lanes-4c.txt` }, async () => {
  writeFileSync(`${FIX}/lanes-4c.txt`, "lanes=\nholds=\n")
  const before = world.logs.length
  const first = world.appends.length
  const want = (p) => `keepur-phase-brief: drive-epic/${p}\n${readFileSync(`${PLUGIN}/skills/drive-epic/phases/${p}.md`, "utf8")}`
  const rows = () => world.appends.slice(first).map((a) => ({ agentId: a.agentId, type: a.message.type, text: a.message.content.map((b) => b.text).join("") }))
  const entered = []
  const submit = (text) => dispatch("prompt.submit", { text, wait: false, origin: { kind: "composer" } },
    (e) => { entered.push({ text: e.text, rowsBefore: rows().length }); return { text: e.text } })
  const turnStart = (turnId, text = "") => dispatch("turn.start", { text, turnId }, (e) => ({ turnId: e.turnId }))
  const PROMPTED = "dddddddd-eeee-4fff-8aaa-bbbbbbbbbbbb"
  const CONTINUED = "eeeeeeee-ffff-4aaa-8bbb-cccccccccccc"
  world.session = PROMPTED
  phase("set", PROMPTED, "drive-epic", "boot", "--epic", "KPR-12", "--run", "run-12")
  const r = await submit("drive KPR-12")
  check("brief at prompt submit: the prompt enters unchanged", r.text === "drive KPR-12" && entered.length === 1 && entered[0].text === "drive KPR-12")
  check("brief at prompt submit: appended to the main conversation before the prompt entered, marker first",
    entered[0].rowsBefore === 1 && rows().length === 1 && rows()[0].agentId === undefined && rows()[0].type === "user" && rows()[0].text === want("boot"),
    JSON.stringify(rows()).slice(0, 200))
  await turnStart("P1", "drive KPR-12")
  check("brief at prompt submit: that turn's start does not append it again", rows().length === 1)
  check("brief at prompt submit: the first main-loop call does not repeat it", (await call({ tool: "Bash", command: "true" })).context === undefined)
  await submit("again")
  check("brief at prompt submit: an unchanged phase appends nothing on the next prompt", rows().length === 1 && entered[1].rowsBefore === 1)
  phase("set", PROMPTED, "drive-epic", "loop")
  await submit("next")
  check("brief at prompt submit: a phase change appends the new marker before the prompt enters",
    rows().length === 2 && entered[2].rowsBefore === 2 && rows()[1].agentId === undefined && rows()[1].text === want("loop"))
  world.session = CONTINUED
  phase("set", CONTINUED, "drive-epic", "guard")
  await turnStart("C1")
  check("brief at turn start: a turn with no prompt.submit still gets it (the fallback door)",
    rows().length === 3 && rows()[2].agentId === undefined && rows()[2].text === want("guard"))
  check("brief at prompt submit: no row names a subagent", world.appends.every((a) => a.agentId === undefined))
  await runTimers()
  check("brief at prompt submit: no hook was skipped", world.logs.length === before, world.logs.slice(before).join(" | "))
  phase("clear", PROMPTED)
  phase("clear", CONTINUED)
  world.session = SESSION
})

// --- 5. Script-backed tools return the real scripts' output ----------------
{
  const got = await call({ tool: "mcp__dodi-dev__phase", action: "get" })
  const direct = phase("get", SESSION)
  check("tool phase get returns phase.sh's output", got.result === `phase.sh exited 0\n${direct.stdout.replace(/\n$/, "")}`, got.result)
  const species = await call({ tool: "mcp__dodi-dev__comment_species", body: "# Lane Checkpoint\nbody" })
  const sp = script("comment-species.sh", [], "# Lane Checkpoint\nbody")
  check("tool comment_species returns comment-species.sh's output", species.result === `comment-species.sh exited ${sp.exitCode}\n${sp.stdout.replace(/\n$/, "")}`, species.result)
  // KPR-797 § 12: register_kind runs the real register-kind.sh (a usage refusal: no Linear read).
  const rk = await call({ tool: "mcp__dodi-dev__register_kind", action: "makeup", issue: "KPR-9", gate: "spec-review" })
  const rkd = script("register-kind.sh", ["makeup", "KPR-9", "--gate", "spec-review", "--key", ""])
  check("tool register_kind returns register-kind.sh's output",
    rkd.exitCode === 2 && rk.result === `register-kind.sh exited 2\n[stderr]\n${rkd.stderr.replace(/\n$/, "")}`, rk.result)
  // KPR-797 § 12: epic_step runs the real epic-step.sh (a usage refusal: no Linear read).
  const es = await call({ tool: "mcp__dodi-dev__epic_step", action: "select", epic: "KPR-9", run: "run-9", repo: "/nonexistent", ceiling: 0 })
  const esd = script("epic-step.sh", ["select", "KPR-9", "--run", "run-9", "--repo", "/nonexistent", "--ceiling", "0"])
  check("tool epic_step returns epic-step.sh's output",
    esd.exitCode === 2 && es.result === `epic-step.sh exited 2\n[stderr]\n${esd.stderr.replace(/\n$/, "")}`, es.result)
  await withEnv({ DRIVER_CLAIMS_TSV: OTHER_FRESH }, async () => {
    const v = await call({ tool: "mcp__dodi-dev__driver_claim", action: "verify", epic: "KPR-9", run: "run-9" })
    check("tool driver_claim verify returns driver-claim.sh's output", /^driver-claim\.sh exited 1\n\[stderr\]\nownership lost/.test(v.result), v.result)
  })
}

// --- 5b. A completed call keeps its result when the brief read fails --------
// Review r2: the script (or the gated tool) ran; the post-call brief read
// throws. The caller gets the call's own output and one log line, never an
// error in its place and never a second run. A gate that throws before the
// call still denies.
{
  // A session key this process has attached nothing for, so the brief is read.
  const KEY = "r2r2r2r2-0000-4000-8000-000000000005"
  world.session = KEY
  phase("set", KEY, "drive-epic", "boot")
  world.failRead = true
  const before = world.logs.length
  const ranBefore = ranTools.length
  const species = await call({ tool: "mcp__dodi-dev__comment_species", body: "# Lane Checkpoint\nbody" })
  const sp = script("comment-species.sh", [], "# Lane Checkpoint\nbody")
  check("brief read fails after comment_species ran: the caller gets the script's output",
    species.result === `comment-species.sh exited ${sp.exitCode}\n${sp.stdout.replace(/\n$/, "")}` && species.context === undefined, JSON.stringify(species))
  check("brief read fails after comment_species ran: one log line names the skipped hook",
    world.logs.length === before + 1 && /tool\.call \(mcp__dodi-dev__comment_species\) hook was skipped/.test(world.logs.at(-1)), world.logs.slice(before).join(" | "))
  const bash = await call({ tool: "Bash", command: "true" })
  check("brief read fails after a gated Bash call ran: its result stands, run once",
    bash.result === "ran Bash" && bash.context === undefined && ranTools.length === ranBefore + 1, JSON.stringify(bash))
  check("brief read fails after a gated Bash call ran: one log line names the skipped hook",
    world.logs.length === before + 2 && /tool\.call \(Bash\) hook was skipped/.test(world.logs.at(-1)), world.logs.slice(before).join(" | "))
  world.failRead = false
  await withEnv({ KPR_ADAPTER_FAULT: "throw:gate2" }, async () => {
    const r = await call({ tool: "Bash", command: "true" })
    check("a gate that throws before the call still denies, and the call never runs",
      denied(r) && /failed closed/.test(r.deny) && ranTools.length === ranBefore + 1, JSON.stringify(r))
  })
  phase("clear", KEY)
  world.session = SESSION
}

// --- 5c. The shared .catch's saved-result branch (review r3 advisory) -------
// A script-backed tool completed, then the brief hook above it overran its
// budget. The engine answers the overrun with the outermost `.catch`, with
// `next.called` false (the link never went beneath the adapter). The handler is
// driven directly here, as the engine would: the caller keeps the script's
// output and one line is logged. No fault switch is involved, so the documented
// deny-only promise of KPR_ADAPTER_FAULT is untouched.
{
  const KEY = "r3r3r3r3-0000-4000-8000-000000000006"
  world.session = KEY
  phase("set", KEY, "drive-epic", "boot")
  world.hangRead = true
  const before = world.logs.length
  const ranBefore = ranTools.length
  const e = { tool: "mcp__dodi-dev__comment_species", body: "# Lane Checkpoint\nbody", tool_use_id: "toolu_r3_saved" }
  const chain = regs.filter((r) => r.event === "tool.call" && matches(r.matcher, e))
  const budget = new Promise((_, rej) => setTimeout(() => rej(new Error("overran its budget")), 800))
  const run = (i) => async (ev) => (i === chain.length ? toolBottom(ev) : chain[i].hook($, ev, run(i + 1)))
  let got
  try { got = await Promise.race([run(0)(e), budget]) } catch (error) {
    const next = (ev) => toolBottom(ev)
    next.called = false
    next.error = { kind: "overrun", message: error.message, budget: 1000 }
    got = await chain.find((r) => r.handler).handler($, e, next)
  }
  const sp = script("comment-species.sh", [], "# Lane Checkpoint\nbody")
  check("brief hook overran after comment_species ran: the caller gets the script's output",
    got.result === `comment-species.sh exited ${sp.exitCode}\n${sp.stdout.replace(/\n$/, "")}` && !denied(got), JSON.stringify(got))
  check("brief hook overran after comment_species ran: the call is not replayed beneath the adapter", ranTools.length === ranBefore)
  check("brief hook overran after comment_species ran: one log line names the skipped hook",
    world.logs.length === before + 1 && /tool\.call \(mcp__dodi-dev__comment_species\) hook was skipped/.test(world.logs.at(-1)), world.logs.slice(before).join(" | "))
  world.hangRead = false
  phase("clear", KEY)
  world.session = SESSION
}

// --- 6. session.end: clear clears the record; resume and exit keep it -----
{
  phase("set", SESSION, "drive-epic", "loop")
  for (const reason of ["resume", "prompt_input_exit", "other", "logout"]) {
    await dispatch("session.end", { reason, sessionId: SESSION, resume: {} }, (e) => ({ sessionId: e.sessionId }))
    check(`session.end ${reason} keeps the record`, phase("get", SESSION).exitCode === 0)
  }
  await dispatch("session.end", { reason: "clear", sessionId: SESSION, resume: {} }, (e) => ({ sessionId: e.sessionId }))
  check("session.end clear clears the record", phase("get", SESSION).exitCode === 3)
}

// --- 7. Status line from the real phase.sh ---------------------------------
{
  const turn = () => dispatch("turn.start", { text: "", turnId: "T" }, (e) => ({ turnId: e.turnId }))
  phase("set", SESSION, "drive-epic", "boot", "--epic", "KPR-9", "--run", "run-9")
  const LANES = `${FIX}/lanes.txt`
  writeFileSync(LANES, "lanes=KPR-10,KPR-11\nholds=coherence-pending\n")
  const BASE = "keepur drive-epic · KPR-9 · boot · run run-9"
  const LINE = `${BASE} · lanes KPR-10,KPR-11 · holds coherence-pending`
  await withEnv({ LANE_STATUS_FIXTURE: LANES }, async () => {
    await turn()
    // The hook itself asks the cache only, and nothing is cached yet.
    check("status: the turn start's own line answers from the cache (nothing read yet)", world.status.at(-1) === `${BASE} · lanes not read yet`, String(world.status.at(-1)))
    check("status: no Linear read ran inside the hook", timers.length === 1, String(timers.length))
    await runTimers()
  })
  check("status: the detached read lands: driver session line with lanes and holds from lane-status.sh", world.status.at(-1) === LINE, String(world.status.at(-1)))
  // Inside the TTL the cache answers: the fixture is gone, the line stands.
  await turn()
  await runTimers()
  check("status: lane-status.sh serves its cache inside the TTL", world.status.at(-1) === LINE, String(world.status.at(-1)))
  // Past the TTL with Linear unreachable (no key, so no transport): the stale
  // lanes stay on the line, aged and with the error.
  await withEnv({ KPR_LANE_STATUS_TTL: "0", LINEAR_API_KEY: undefined }, async () => {
    await new Promise((r) => setTimeout(r, 1100))
    await turn()
    await runTimers()
  })
  check("status: a failed lanes read shows the stale lanes with the error",
    String(world.status.at(-1)).startsWith(`${LINE} · as of `) && /lanes read failed: linear-api: LINEAR_API_KEY is not set/.test(String(world.status.at(-1))),
    String(world.status.at(-1)))
  // The next hook's cached answer keeps showing that failure.
  await call({ tool: "Bash", command: "true" })
  check("status: the cached answer after a failed read still names it", /lanes read failed: linear-api: LINEAR_API_KEY is not set/.test(String(world.status.at(-1))), String(world.status.at(-1)))
  phase("clear", SESSION)
  await turn()
  check("status: no record clears the line", world.status.at(-1) === undefined)
  await withEnv({ KPR_PHASE_HOME: "relative/home" }, turn)
  check("status: phase.sh error is shown", /^dodi-dev: phase\.sh get exited 2: phase\.sh: KPR_PHASE_HOME must be absolute$/.test(String(world.status.at(-1))), String(world.status.at(-1)))
}

if (failures) { console.log(`${failures} failure(s)`); process.exit(1) }
console.log("adapter integration tests ok")
