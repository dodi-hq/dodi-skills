// Task 4.1 — the adapter loads only where it is tested (spec § 2 intro, § 2.7).
import { test, expect, describe } from "claude-code/testing"
import { atLeast, parseVersion, MIN_CLAUDE_CODE_VERSION } from "../../hooks/adapter/version.js"
import { world, toolBottom, exit, isDenied } from "./harness.ts"

describe("version gate", () => {
  test("atLeast compares release triples and refuses what it cannot parse", async () => {
    expect(MIN_CLAUDE_CODE_VERSION).toBe("2.1.288")
    expect(atLeast("2.1.288")).toBe(true)
    expect(atLeast("2.1.288-dev")).toBe(true)
    expect(atLeast("2.1.289")).toBe(true)
    expect(atLeast("2.2.0")).toBe(true)
    expect(atLeast("3.0.0")).toBe(true)
    expect(atLeast("2.1.287")).toBe(false)
    expect(atLeast("2.0.999")).toBe(false)
    expect(atLeast("1.9.999")).toBe(false)
    expect(atLeast("")).toBe(false)
    expect(atLeast(undefined)).toBe(false)
    expect(atLeast("next")).toBe(false)
    expect(parseVersion("2.1.288 (Claude Code)")).toEqual([2, 1, 288])
  })

  // Every adapter hook passes through below the minimum: no script runs, no
  // status, no tool, no brief; each call reaches the engine unchanged. Every
  // script stub throws, so a hook that did any work would fail the case.
  test("below the minimum version every adapter hook passes through", async ($, on) => {
    const boom = () => "throw" as const
    const w = world(on, {
      version: "2.1.287",
      scripts: { "phase.sh": boom, "hook-gate2-guard.sh": boom, "hook-require-model-pin.sh": boom, "driver-claim.sh": boom },
    })
    const ran = toolBottom(on)
    const compacted: any = await $.session.compact({ trigger: "auto", messages: [{ role: "user", text: "x", toolUses: [] }] } as any)
    expect(compacted.messages.map((m: any) => m.text)).toEqual(["summary"])
    await $.session.end({ reason: "clear", sessionId: "old", resume: { sessionId: "old" } } as any)
    await $.session.start({ cwd: "/work/repo", surface: null, isInteractive: false } as any)
    await $.turn.start({ text: "", turnId: "T1" } as any)
    const tool: any = await $.tool.call({ tool: "mcp__dodi-dev__phase", action: "get" } as any)
    expect(tool.result).toBe("ran mcp__dodi-dev__phase")
    const merge = await $.tool.call({ tool: "Bash", command: "gh pr merge 5 --squash" } as any)
    expect(isDenied(merge)).toBe(false)
    expect((merge as any).context).toBeUndefined()
    const unpinned = await $.tool.call({ tool: "Agent", description: "Run the suite", prompt: "x", subagent_type: "general-purpose" } as any)
    expect(isDenied(unpinned)).toBe(false)
    const sub = await $.tool.call({ tool: "Bash", command: "gh pr merge 5", agentId: "a0123456789abcdef" } as any)
    expect(isDenied(sub)).toBe(false)
    expect(ran.length).toBe(4)
    expect(w.runs).toEqual([])
    expect(w.status).toEqual([])
    expect(w.tools).toEqual([])
    expect(w.logs).toEqual([])
  })

  test("an unreadable engine version is the absent-mod path, never a half-loaded adapter", async ($, on) => {
    const w = world(on, { version: "unknown", scripts: { "hook-gate2-guard.sh": () => exit(2, "", "denied") } })
    toolBottom(on)
    const r = await $.tool.call({ tool: "Bash", command: "gh pr merge 5" } as any)
    expect(isDenied(r)).toBe(false)
    expect(w.runs).toEqual([])
  })
})

describe("composition", () => {
  // The no-re-entry guard is registered first and ungated: its decisions are
  // the same at any version (its own offline proof, test-hooks-module.sh,
  // covers the full table against hooks.js directly).
  for (const version of ["2.1.287", "2.1.288"]) {
    test(`the no-re-entry guard decides as before (engine ${version})`, async ($, on) => {
      world(on, { version, scripts: {} })
      const ran = toolBottom(on)
      const id = await $.tool.call({ tool: "SendMessage", to: "a0123456789abcdef", message: "hi" } as any)
      expect(isDenied(id)).toBe(true)
      expect(String((id as any).deny)).toContain("dodi-dev no-re-entry rule")
      const lead = await $.tool.call({ tool: "SendMessage", to: "main", message: "hi" } as any)
      expect(isDenied(lead)).toBe(false)
      const peer = await $.tool.call({ tool: "SendMessage", to: "local_4fec39bd-7e43-4642-acd0-2e0aacff08c1", message: "hi" } as any)
      expect(isDenied(peer)).toBe(false)
      expect(ran.map((e: any) => e.to)).toEqual(["main", "local_4fec39bd-7e43-4642-acd0-2e0aacff08c1"])
    })
  }
})
