// Task 4.6 — the status line (spec § 2.5).
import { test, expect, describe } from "claude-code/testing"
import { world, toolBottom, exit, record, base, type Answer } from "./harness.ts"

const START = { cwd: "/work/repo", surface: "terminal", isInteractive: true }
const FILES = { "/skills/drive-epic/phases/boot.md": "# Boot\n", "/skills/drive-epic/phases/loop.md": "# Loop\n" }
const drive = (phase: string, extra: Record<string, string> = {}) =>
  record({ skill: "drive-epic", phase, file: `skills/drive-epic/phases/${phase}.md`, ...extra })
const shown = (w: any) => w.status.filter((t: any) => t !== undefined)

describe("status line", () => {
  test("a driver session shows the skill, the epic, the phase and the run", async ($, on) => {
    const w = world(on, { files: FILES, scripts: { "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }) } })
    await $.session.start(START as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · no lanes")
  })

  test("a record before boot shows its phase with no epic", async ($, on) => {
    const w = world(on, { files: FILES, scripts: { "phase.sh": () => record({ skill: "drive-epic", phase: "guard", file: "skills/drive-epic/phases/guard.md" }) } })
    await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · no epic · guard")
  })

  test("no record: nothing is shown", async ($, on) => {
    const w = world(on, { scripts: { "phase.sh": () => exit(3) } })
    toolBottom(on)
    await $.session.start(START as any)
    await $.turn.start({ text: "hi", turnId: "T1" } as any)
    await $.tool.call({ tool: "Bash", command: "ls" } as any)
    expect(shown(w)).toEqual([])
    expect(w.lastStatus()).toBeUndefined()
  })

  test("phase.sh errors: the line shows the error, in any session", async ($, on) => {
    const w = world(on, { scripts: { "phase.sh": () => exit(2, "", "phase.sh: state lock busy: /x/.lock is held by 1:h:2") } })
    await $.turn.start({ text: "hi", turnId: "T1" } as any)
    expect(w.lastStatus()).toBe("dodi-dev: phase.sh get exited 2: phase.sh: state lock busy: /x/.lock is held by 1:h:2")
  })

  test("phase.sh that cannot run shows that on the line", async ($, on) => {
    const w = world(on, { scripts: { "phase.sh": () => "throw" } })
    await $.turn.start({ text: "hi", turnId: "T1" } as any)
    expect(w.lastStatus()).toStartWith("dodi-dev: phase.sh get could not run: ")
  })

  test("a phase change shows after the main-loop call that declared it; a subagent's call does not refresh it", async ($, on) => {
    const state = { answer: drive("boot", { epic: "KPR-9", run: "run-9" }) as Answer }
    const w = world(on, { files: FILES, scripts: { "phase.sh": () => state.answer } })
    toolBottom(on)
    await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · boot · run run-9 · no lanes")
    state.answer = drive("loop", { epic: "KPR-9", run: "run-9" })
    await $.tool.call({ tool: "Bash", command: "true", agentId: "a0123456789abcdef" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · boot · run run-9 · no lanes")
    await $.tool.call({ tool: "Bash", command: "true" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · no lanes")
    state.answer = exit(3)
    await $.turn.start({ text: "", turnId: "T2" } as any)
    expect(w.lastStatus()).toBeUndefined()
  })

  test("an unchanged line is not redrawn", async ($, on) => {
    const w = world(on, { files: FILES, scripts: { "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }) } })
    toolBottom(on)
    await $.session.start(START as any)
    for (let i = 0; i < 3; i += 1) {
      await $.turn.start({ text: "", turnId: `T${i}` } as any)
      await $.tool.call({ tool: "Bash", command: "true" } as any)
    }
    expect(w.status).toEqual(["keepur drive-epic · KPR-9 · loop · run run-9 · no lanes"])
  })

  test("a driver run's line carries the lanes and holds lane-status.sh renders, for its epic and run", async ($, on) => {
    const w = world(on, {
      files: FILES,
      scripts: {
        "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }),
        "lane-status.sh": () => exit(0, "lanes=KPR-10,KPR-11\nholds=coherence-pending\nage=0\nstale=no\nsummary=lanes KPR-10,KPR-11 · holds coherence-pending\n"),
      },
    })
    await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes KPR-10,KPR-11 · holds coherence-pending")
    expect(w.scriptCalls("lane-status.sh")).toEqual([["KPR-9", "run-9", "--cached"]])
  })

  test("staleness and a failed read show on the line as the script renders them", async ($, on) => {
    const w = world(on, {
      files: FILES,
      scripts: {
        "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }),
        "lane-status.sh": () => exit(0, "lanes=KPR-10\nholds=\nage=600\nstale=yes\nerror=linear-api: transport error\nsummary=lanes KPR-10 · as of 10m ago · lanes read failed: linear-api: transport error\n"),
      },
    })
    await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes KPR-10 · as of 10m ago · lanes read failed: linear-api: transport error")
  })

  test("lane-status.sh failing, not run yet, or unable to run never blocks the line", async ($, on) => {
    const state = { answer: exit(2, "", "lane-status: KPR_LANE_STATUS_HOME must be absolute") as Answer }
    const w = world(on, {
      files: FILES,
      scripts: { "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }), "lane-status.sh": () => state.answer },
    })
    toolBottom(on)
    await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes unknown: lane-status.sh exited 2: lane-status: KPR_LANE_STATUS_HOME must be absolute")
    state.answer = exit(3)
    await $.tool.call({ tool: "Bash", command: "true" } as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes not read yet")
    state.answer = "throw"
    await $.turn.start({ text: "", turnId: "T2" } as any)
    expect(w.lastStatus()).toStartWith("keepur drive-epic · KPR-9 · loop · run run-9 · lanes unknown: lane-status.sh could not run: ")
    // The turn-start brief append is skipped under this kit (see harness.ts); nothing else is.
    expect(w.logs.filter((l) => !l.includes("phase brief (turn start)"))).toEqual([])
  })

  test("no hook awaits Linear: every hook asks --cached, and the uncached read runs detached on the clock", async ($, on) => {
    const w = world(on, { files: FILES, scripts: { "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }) } })
    toolBottom(on)
    await $.session.start(START as any)
    await $.turn.start({ text: "", turnId: "T1" } as any)
    await $.tool.call({ tool: "Bash", command: "true" } as any)
    await $.tool.call({ tool: "Bash", command: "true", agentId: "a0123456789abcdef" } as any)
    // Every call a hook made was --cached; nothing uncached has run yet.
    expect(w.scriptCalls("lane-status.sh")).toEqual([["KPR-9", "run-9", "--cached"], ["KPR-9", "run-9", "--cached"], ["KPR-9", "run-9", "--cached"]])
    // The clock runs the two scheduled reads (session start, turn start).
    await w.clock.advance(0)
    expect(w.scriptCalls("lane-status.sh").filter((a) => !a.includes("--cached"))).toEqual([["KPR-9", "run-9"], ["KPR-9", "run-9"]])
  })

  test("a session start whose hooks answer before Linear does: the line shows the cache, then the read's report when it lands", async ($, on) => {
    const lanes = (args: readonly string[]) => args.includes("--cached")
      ? exit(3)
      : exit(0, "lanes=KPR-10\nholds=\nage=0\nstale=no\nsummary=lanes KPR-10\n")
    const w = world(on, { files: FILES, scripts: { "phase.sh": () => drive("loop", { epic: "KPR-9", run: "run-9" }), "lane-status.sh": lanes } })
    await $.session.start(START as any)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes not read yet")
    await w.clock.advance(0)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes KPR-10")
  })

  test("a detached read that lands after the run changed draws nothing; one that fails shows its error", async ($, on) => {
    const state = { answer: drive("loop", { epic: "KPR-9", run: "run-9" }) as Answer }
    const lane = { answer: exit(2, "", "lane-status: the last lanes read did not finish (killed or hung)") as Answer }
    const w = world(on, {
      files: FILES,
      scripts: { "phase.sh": () => state.answer, "lane-status.sh": (args) => (args.includes("--cached") ? exit(3) : lane.answer) },
    })
    await $.turn.start({ text: "", turnId: "T1" } as any)
    state.answer = exit(3)
    await w.clock.advance(0)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes not read yet")
    state.answer = drive("loop", { epic: "KPR-9", run: "run-9" })
    await $.turn.start({ text: "", turnId: "T2" } as any)
    await w.clock.advance(0)
    expect(w.lastStatus()).toBe("keepur drive-epic · KPR-9 · loop · run run-9 · lanes unknown: lane-status.sh exited 2: lane-status: the last lanes read did not finish (killed or hung)")
    lane.answer = "throw"
    await $.turn.start({ text: "", turnId: "T3" } as any)
    await w.clock.advance(0)
    expect(w.lastStatus()).toStartWith("keepur drive-epic · KPR-9 · loop · run run-9 · lanes unknown: lane-status.sh could not run: ")
  })

  test("records without an epic and a run never ask lane-status.sh", async ($, on) => {
    const w = world(on, {
      files: FILES,
      scripts: { "phase.sh": () => record({ skill: "drive-epic", phase: "guard", file: "skills/drive-epic/phases/guard.md" }) },
    })
    await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(w.runs.filter((r) => base(r.argv[0]) === "lane-status.sh")).toEqual([])
  })

  // Advisory (plan review): a throwing status hook is skipped and logged.
  test("a status hook that throws is skipped and logged; the turn and the session start go on", async ($, on) => {
    const w = world(on, { failSessionId: true, scripts: { "phase.sh": () => exit(3) } })
    const t: any = await $.turn.start({ text: "", turnId: "T1" } as any)
    expect(t.turnId).toBe("T1")
    const s: any = await $.session.start(START as any)
    expect(s.cwd).toBe("/work/repo")
    expect(w.status).toEqual([])
    expect(w.logs[0]).toContain("turn start (status line, phase brief) hook was skipped")
    expect(w.logs[1]).toContain("session start (tools, status line, phase brief) hook was skipped")
  })
})
