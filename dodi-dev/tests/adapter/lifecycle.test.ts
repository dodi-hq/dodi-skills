// Task 4.3 — the record follows session.end (spec § 2.1, Record lifecycle).
import { test, expect, describe } from "claude-code/testing"
import { world, toolBottom, exit, record, type Answer } from "./harness.ts"

const END = { resume: { sessionId: "x" } }

describe("record lifecycle", () => {
  test("clear (/clear) clears the ending session's record", async ($, on) => {
    const w = world(on, { scripts: { "phase.sh": () => exit(0) } })
    const r: any = await $.session.end({ reason: "clear", sessionId: "sess-clear", ...END } as any)
    expect(r.sessionId).toBe("sess-clear")
    expect(w.scriptCalls("phase.sh")).toEqual([["clear", "sess-clear"]])
    expect(w.logs).toEqual([])
  })

  for (const reason of ["resume", "prompt_input_exit", "other", "logout"]) {
    test(`${reason} keeps the record (no phase.sh call)`, async ($, on) => {
      const w = world(on, { scripts: { "phase.sh": () => exit(0) } })
      const r: any = await $.session.end({ reason, sessionId: "sess-keep", ...END } as any)
      expect(r.sessionId).toBe("sess-keep")
      expect(w.runs).toEqual([])
    })
  }

  test("a failing phase.sh clear is logged and the session still ends", async ($, on) => {
    const w = world(on, { scripts: { "phase.sh": () => exit(2, "", "phase.sh: state home is a symlink") } })
    const r: any = await $.session.end({ reason: "clear", sessionId: "sess-fail", ...END } as any)
    expect(r.sessionId).toBe("sess-fail")
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain("phase.sh clear sess-fail exited 2: phase.sh: state home is a symlink")
  })

  test("a session.end hook that throws is skipped and logged", async ($, on) => {
    const w = world(on, { scripts: { "phase.sh": () => "throw" } })
    const r: any = await $.session.end({ reason: "clear", sessionId: "sess-throw", ...END } as any)
    expect(r.sessionId).toBe("sess-throw")
    expect(w.logs[0]).toContain("session.end record hook was skipped")
  })

  test("after a clear the same conversation attaches the brief again once a phase is declared", async ($, on) => {
    const state = { answer: record({ skill: "drive-epic", phase: "guard", file: "skills/drive-epic/phases/guard.md" }) as Answer }
    world(on, {
      sessionId: "sess-reset",
      files: { "/skills/drive-epic/phases/guard.md": "# Guard\n" },
      scripts: { "phase.sh": (args) => (args[0] === "get" ? state.answer : exit(0)) },
    })
    toolBottom(on)
    const first: any = await $.tool.call({ tool: "Bash", command: "true" } as any)
    expect(first.context).toHaveLength(1)
    await $.session.end({ reason: "clear", sessionId: "sess-reset", ...END } as any)
    const again: any = await $.tool.call({ tool: "Bash", command: "true" } as any)
    expect(again.context?.[0]).toStartWith("keepur-phase-brief: drive-epic/guard\n")
  })
})
