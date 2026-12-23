// Task 4.2 — the phase brief reaches the main loop (spec § 2.2).
import { test, expect, describe } from "claude-code/testing"
import { world, toolBottom, exit, record, SKIPPED_APPEND, type Answer } from "./harness.ts"

const FILES = {
  "/skills/drive-epic/phases/guard.md": "# Guard phase body\n",
  "/skills/drive-epic/phases/boot.md": "# Boot phase body\n",
  "/skills/drive-epic/phases/loop.md": "# Loop phase body\n",
}

// A phase.sh whose `get` answers whatever the case currently says.
function phaseStub(state: { answer: Answer }) {
  return (args: readonly string[]): Answer => {
    if (args[0] !== "get") return exit(2, "", `unexpected phase.sh ${args.join(" ")}`)
    return state.answer
  }
}
const drive = (phase: string, extra: Record<string, string> = {}) =>
  record({ skill: "drive-epic", phase, file: `skills/drive-epic/phases/${phase}.md`, ...extra })

const call = ($: any, extra: Record<string, unknown> = {}) => $.tool.call({ tool: "Bash", command: "echo hi", ...extra } as any)
const briefs = (r: any) => (r?.context ?? []) as string[]
const conversation = [{ role: "user", text: "drive KPR-1", toolUses: [] }]
const START = { cwd: "/work/repo", surface: "terminal", isInteractive: true }
const turn = ($: any, turnId = "T1") => $.turn.start({ text: "", turnId } as any)

describe("phase brief", () => {
  test("a main-loop call in a driver session carries the brief, its marker first, its file resolved against the plugin root", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const w = world(on, { sessionId: "brief-1", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    const r = await call($)
    expect(briefs(r)).toHaveLength(1)
    const [first, ...body] = briefs(r)[0].split("\n")
    expect(first).toBe("keepur-phase-brief: drive-epic/loop")
    expect(body.join("\n")).toBe("# Loop phase body\n")
    expect(w.scriptCalls("phase.sh")).toEqual([["get", "brief-1"]])
    expect(w.reads).toHaveLength(1)
    expect(w.reads[0]).toEndWith("/skills/drive-epic/phases/loop.md")
    expect(w.reads[0].startsWith("/")).toBe(true)
    expect(w.reads[0]).not.toContain("/../")
    const phaseRun = w.runs.find((r) => r.argv[0].endsWith("/phase.sh"))
    expect(phaseRun?.argv[0]).toBe(w.reads[0].replace("/skills/drive-epic/phases/loop.md", "/scripts/phase.sh"))
  })

  test("the brief is unchanged while the phase is: attached once, again only on a phase change", async ($, on) => {
    const state = { answer: drive("boot", { epic: "KPR-1", run: "r1" }) }
    world(on, { sessionId: "brief-2", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/boot\n")
    expect(briefs(await call($))).toEqual([])
    expect(briefs(await call($))).toEqual([])
    state.answer = drive("loop", { epic: "KPR-1", run: "r1" })
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/loop\n")
    expect(briefs(await call($))).toEqual([])
  })

  // Advisory A3: the marker is claimed before the file read is awaited.
  test("parallel main-loop calls right after a phase change attach the brief once", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const w = world(on, { sessionId: "brief-par", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    const rs = await Promise.all([call($), call($), call($), call($)])
    expect(rs.map((r) => briefs(r).length).reduce((a, b) => a + b, 0)).toBe(1)
    expect(w.reads).toHaveLength(1)
  })

  test("a brief whose file read fails is given back: the next main-loop call attaches it", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const files: Record<string, string> = {}
    const w = world(on, { sessionId: "brief-giveback", files, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    const first: any = await call($)
    expect(briefs(first)).toEqual([])
    expect(first.result).toBe("ran Bash")
    expect(w.logs.some((l) => l.includes("hook was skipped"))).toBe(true)
    Object.assign(files, FILES)
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/loop\n")
  })

  test("a subagent's call never carries the brief", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const w = world(on, { sessionId: "brief-3", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    for (let i = 0; i < 3; i += 1) {
      const r = await call($, { agentId: "a0123456789abcdef" })
      expect(briefs(r)).toEqual([])
    }
    expect(w.reads).toEqual([])
    // ...while the main loop still gets it.
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/loop\n")
  })

  test("compaction: the brief is re-attached to the compacted conversation, then not repeated", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    world(on, {
      sessionId: "brief-4", files: FILES, scripts: { "phase.sh": phaseStub(state) },
      compact: () => ({ messages: [{ role: "user", text: "summary of the session", toolUses: [] }] }),
    })
    toolBottom(on)
    expect(briefs(await call($))).toHaveLength(1)
    const compacted: any = await $.session.compact({ trigger: "auto", messages: conversation } as any)
    expect(compacted.messages).toHaveLength(2)
    expect(compacted.messages[0].text).toBe("summary of the session")
    const last = compacted.messages[1]
    expect(last.role).toBe("user")
    expect(last.text.split("\n")[0]).toBe("keepur-phase-brief: drive-epic/loop")
    expect(last.text).toContain("# Loop phase body")
    // Re-attached by the compaction itself: the next call does not repeat it.
    expect(briefs(await call($))).toEqual([])
  })

  test("a subagent's compaction, a precompute and a vetoed compaction get no brief", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    let veto = false
    const w = world(on, {
      sessionId: "brief-5", files: FILES, scripts: { "phase.sh": phaseStub(state) },
      compact: () => (veto ? { skip: "vetoed" } : { messages: [{ role: "user", text: "summary", toolUses: [] }] }),
    })
    const sub: any = await $.session.compact({ trigger: "auto", agentId: "a0123456789abcdef", messages: conversation } as any)
    expect(sub.messages.map((m: any) => m.text)).toEqual(["summary"])
    const pre: any = await $.session.compact({ trigger: "precompute", messages: conversation } as any)
    expect(pre.messages.map((m: any) => m.text)).toEqual(["summary"])
    veto = true
    const skipped: any = await $.session.compact({ trigger: "manual", messages: conversation } as any)
    expect(skipped.skip).toBe("vetoed")
    expect(w.reads).toEqual([])
  })

  test("no record: nothing is attached, on a call or a compaction", async ($, on) => {
    const state = { answer: exit(3) }
    const w = world(on, { sessionId: "brief-6", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))).toEqual([])
    const c: any = await $.session.compact({ trigger: "manual", messages: conversation } as any)
    expect(c.messages).toHaveLength(1)
    expect(w.reads).toEqual([])
  })

  test("phase.sh errors: nothing is attached", async ($, on) => {
    const state = { answer: exit(2) as Answer }
    const w = world(on, { sessionId: "brief-7", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    for (const answer of [exit(2, "", "phase.sh: state home is a symlink"), "throw" as const, exit(0, "garbage\n")]) {
      state.answer = answer
      expect(briefs(await call($))).toEqual([])
    }
    expect(w.reads).toEqual([])
  })

  test("a guard record left by a no-op exit is attached once per conversation, not on every call", async ($, on) => {
    const state = { answer: drive("guard") }
    world(on, { sessionId: "brief-8", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/guard\n")
    for (let i = 0; i < 5; i += 1) expect(briefs(await call($))).toEqual([])
    const c: any = await $.session.compact({ trigger: "auto", messages: conversation } as any)
    expect(c.messages[1].text).toStartWith("keepur-phase-brief: drive-epic/guard\n")
    expect(briefs(await call($))).toEqual([])
  })

  test("a record cleared and declared again re-attaches the brief", async ($, on) => {
    const state = { answer: drive("guard") as Answer }
    world(on, { sessionId: "brief-9", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))).toHaveLength(1)
    state.answer = exit(3)
    expect(briefs(await call($))).toEqual([])
    state.answer = drive("guard")
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/guard\n")
  })

  test("a denied call carries no brief", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    world(on, { sessionId: "brief-10", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    on("tool.call", () => ({ deny: "refused beneath" }))
    const r: any = await call($)
    expect(r.deny).toBe("refused beneath")
    expect(r.context).toBeUndefined()
  })

  // Advisory (plan review): a throwing injection hook is skipped and logged.
  test("an injection hook that throws is skipped and logged; the call's result stands", async ($, on) => {
    const state = { answer: record({ skill: "drive-epic", phase: "loop", file: "skills/drive-epic/phases/missing.md" }) }
    const w = world(on, { sessionId: "brief-11", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    const r: any = await call($)
    expect(r.result).toBe("ran Bash")
    expect(r.context).toBeUndefined()
    const c: any = await $.session.compact({ trigger: "manual", messages: conversation } as any)
    expect(c.messages.map((m: any) => m.text)).toEqual(["summary"])
    expect(w.logs).toHaveLength(2)
    expect(w.logs[0]).toContain("tool.call (Bash) hook was skipped")
    expect(w.logs[1]).toContain("phase brief (compaction) hook was skipped")
  })
  // Review r1 (finding A): a record with no brief in the conversation yet — a
  // resumed session, a fresh process — is appended to the main conversation at
  // session start / turn start, before any tool call. The world refuses a
  // plugin's `$.session.append` on every kit (harness.ts), so these cases prove
  // when the adapter tries it and what a failed try leaves; the appended row
  // itself is proved by test-adapter-integration.sh and, on a kit that routes
  // the append, by the "kept" case below.

  test("session start and turn start try the brief for an existing record; a failed try is logged, not remembered, and the next door attaches it", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const w = world(on, { sessionId: "brief-12", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    const s: any = await $.session.start(START as any)
    expect(s.cwd).toBe("/work/repo")
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-1 · loop · run r1 · no lanes")
    expect(w.reads).toHaveLength(1)
    expect(w.reads[0]).toEndWith("/skills/drive-epic/phases/loop.md")
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toMatch(SKIPPED_APPEND("session start"))
    const t: any = await turn($)
    expect(t.turnId).toBe("T1")
    expect(w.logs).toHaveLength(2)
    expect(w.logs[1]).toMatch(SKIPPED_APPEND("turn start"))
    // Nothing was remembered: the first main-loop call carries it...
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/loop\n")
    // ...and once attached, no later door tries again.
    await turn($, "T2")
    expect(briefs(await call($))).toEqual([])
    expect(w.logs).toHaveLength(2)
  })

  test("a brief already attached by a call or a compaction is not tried again at turn start; a phase change is", async ($, on) => {
    const state = { answer: drive("guard") as Answer }
    const w = world(on, { sessionId: "brief-13", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))).toHaveLength(1)
    for (let i = 0; i < 3; i += 1) await turn($, `T${i}`)
    const c: any = await $.session.compact({ trigger: "auto", messages: conversation } as any)
    expect(c.messages[1].text).toStartWith("keepur-phase-brief: drive-epic/guard\n")
    await turn($, "T9")
    expect(w.logs).toEqual([])
    state.answer = drive("boot", { epic: "KPR-1", run: "r1" })
    await turn($, "T10")
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toMatch(SKIPPED_APPEND("turn start"))
    expect(w.reads.at(-1)).toEndWith("/skills/drive-epic/phases/boot.md")
  })

  test("no record, or phase.sh failing: session and turn start try nothing", async ($, on) => {
    const state = { answer: exit(3) as Answer }
    const w = world(on, { sessionId: "brief-14", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    await $.session.start(START as any)
    await turn($)
    state.answer = exit(2, "", "phase.sh: state home is a symlink")
    await turn($, "T2")
    expect(w.reads).toEqual([])
    expect(w.logs).toEqual([])
  })

  test("a record cleared between turns is forgotten: declared again, the next turn start tries it", async ($, on) => {
    const state = { answer: drive("guard") as Answer }
    const w = world(on, { sessionId: "brief-15", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))).toHaveLength(1)
    state.answer = exit(3)
    await turn($)
    state.answer = drive("guard")
    await turn($, "T2")
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toMatch(SKIPPED_APPEND("turn start"))
  })

  test("the brief file unreadable at turn start: skipped and logged; the status line and the turn go on", async ($, on) => {
    const state = { answer: record({ skill: "drive-epic", phase: "loop", file: "skills/drive-epic/phases/missing.md" }) }
    const w = world(on, { sessionId: "brief-16", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    const t: any = await turn($)
    expect(t.turnId).toBe("T1")
    expect(w.lastStatus()).toBe("keepur drive-epic · no epic · loop")
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain("phase brief (turn start) hook was skipped")
    expect(w.logs[0]).not.toContain("session.append")
  })

  test("a regular subagent never carries the brief, after session and turn start too", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    world(on, { sessionId: "brief-17", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    await $.session.start(START as any)
    await turn($)
    for (let i = 0; i < 3; i += 1) expect(briefs(await call($, { agentId: "a0123456789abcdef" }))).toEqual([])
  })

  // From 2.1.295 the kit routes a plugin's append to the test's hooks; on an
  // older kit it is rejected before them, and the try is logged as above.
  test("kept: an append the engine keeps is one main-conversation row, marker first, and no later door repeats it", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const w = world(on, { sessionId: "brief-18", append: "keep", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    await $.session.start(START as any)
    if (w.appends.length === 0) {
      expect(w.logs[0]).toMatch(SKIPPED_APPEND("session start"))
      return
    }
    expect(w.logs).toEqual([])
    expect(w.appends).toHaveLength(1)
    const row = w.appends[0]
    expect(row.agentId).toBeUndefined()
    expect(row.message.role).toBe("user")
    expect(row.message.content[0].text.split("\n")[0]).toBe("keepur-phase-brief: drive-epic/loop")
    await turn($)
    await $.prompt.submit({ text: "go on" } as any)
    expect(briefs(await call($))).toEqual([])
    expect(w.appends).toHaveLength(1)
    // A phase change is appended once more.
    state.answer = drive("boot", { epic: "KPR-1", run: "r1" })
    await turn($, "T2")
    expect(w.appends).toHaveLength(2)
    expect(w.appends[1].message.content[0].text).toStartWith("keepur-phase-brief: drive-epic/boot\n")
  })
})

// Review r1 (prompt submit): an append at turn start reaches only the turn's
// second request, an append at prompt submit its first (observed under
// `claude -p` on 2.1.288). So prompt submit tries the brief before the prompt
// enters; turn start stays the fallback for a turn with no prompt.submit.
describe("phase brief at prompt submit", () => {
  const submit = ($: any, text = "go on") => $.prompt.submit({ text } as any)

  test("prompt submit tries the brief for an unattached record before the prompt enters; the prompt goes on unchanged", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-1", run: "r1" }) }
    const w = world(on, { sessionId: "brief-20", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    const r: any = await submit($, "drive KPR-1")
    expect(r.text).toBe("drive KPR-1")
    expect(w.prompts).toHaveLength(1)
    expect(w.prompts[0].text).toBe("drive KPR-1")
    expect(w.prompts[0].context).toBeUndefined()
    // The try (failed in this kit) happened before the prompt entered.
    expect(w.prompts[0].logsBefore).toBe(1)
    expect(w.logs[0]).toMatch(SKIPPED_APPEND("prompt submit"))
    expect(w.reads).toHaveLength(1)
    expect(w.reads[0]).toEndWith("/skills/drive-epic/phases/loop.md")
    expect(w.scriptCalls("phase.sh")).toEqual([["get", "brief-20"]])
    // Nothing was remembered: the turn start tries again, then a call attaches it.
    await turn($)
    expect(w.logs).toHaveLength(2)
    expect(w.logs[1]).toMatch(SKIPPED_APPEND("turn start"))
    expect(briefs(await call($))[0]).toStartWith("keepur-phase-brief: drive-epic/loop\n")
  })

  test("a brief already attached is not tried at prompt submit; a phase change is", async ($, on) => {
    const state = { answer: drive("guard") as Answer }
    const w = world(on, { sessionId: "brief-21", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    toolBottom(on)
    expect(briefs(await call($))).toHaveLength(1)
    for (let i = 0; i < 3; i += 1) await submit($, `p${i}`)
    expect(w.prompts.map((p) => p.text)).toEqual(["p0", "p1", "p2"])
    expect(w.logs).toEqual([])
    state.answer = drive("boot", { epic: "KPR-1", run: "r1" })
    await submit($)
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toMatch(SKIPPED_APPEND("prompt submit"))
    expect(w.prompts.at(-1)?.logsBefore).toBe(1)
    expect(w.reads.at(-1)).toEndWith("/skills/drive-epic/phases/boot.md")
  })

  test("no record, or phase.sh failing: prompt submit tries nothing and the prompt enters", async ($, on) => {
    const state = { answer: exit(3) as Answer }
    const w = world(on, { sessionId: "brief-22", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    await submit($, "a")
    state.answer = exit(2, "", "phase.sh: state home is a symlink")
    await submit($, "b")
    expect(w.prompts.map((p) => p.text)).toEqual(["a", "b"])
    expect(w.reads).toEqual([])
    expect(w.logs).toEqual([])
  })

  test("the session id unreadable: skipped and logged, the prompt still enters", async ($, on) => {
    const w = world(on, { failSessionId: true, files: FILES })
    const r: any = await submit($, "hello")
    expect(r.text).toBe("hello")
    expect(w.prompts.map((p) => p.text)).toEqual(["hello"])
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain("prompt submit (phase brief) hook was skipped")
  })

  test("an older engine: prompt submit does nothing", async ($, on) => {
    const state = { answer: drive("loop") }
    const w = world(on, { version: "2.1.200", files: FILES, scripts: { "phase.sh": phaseStub(state) } })
    await submit($, "x")
    expect(w.prompts.map((p) => p.text)).toEqual(["x"])
    expect(w.runs).toEqual([])
    expect(w.logs).toEqual([])
  })
})
