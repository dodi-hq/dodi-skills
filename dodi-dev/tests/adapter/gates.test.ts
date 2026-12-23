// Task 4.5 — the gates enforce through their scripts (spec § 2.4; failure and
// degrade table). Each gate denies exactly when its script denies, for the
// main loop and for a subagent, and fails closed on every error path. These
// cases state each script's answer; test-adapter-integration.sh drives the
// same gates against the real scripts.
import { test, expect, describe } from "claude-code/testing"
import { world, toolBottom, exit, record, isDenied, SESSION, type Answer } from "./harness.ts"

const SUB = "a0123456789abcdef"
const LOOPS: [string, Record<string, string>][] = [["main loop", {}], ["subagent", { agentId: SUB }]]
// A driver merges one PR per command, named by its URL (KPR-796 § 2).
const PR = "https://github.com/acme/x/pull/12"
const MERGE = `gh pr merge ${PR} --squash`
const BARE_MERGE = "gh pr merge 12 --squash"
// The command reader's answers, stated the way the script answers them:
// --is-merge (0 a merge, 3 not one) and --merge-target (a literal URL, else 4).
const MERGE_RE = /gh\s+pr\s+merge/
const reader = (args: readonly string[], run: any, gate2: Answer = exit(0)) => {
  const command = JSON.parse(run.init.stdin).tool_input.command
  if (args[0] === "--is-merge") return exit(MERGE_RE.test(command) ? 0 : 3)
  if (args[0] === "--merge-target") {
    const m = /^gh pr merge (https:\/\/github\.com\/(\S+?)\/pull\/(\d+))(\s|$)/.exec(command)
    return m ? exit(0, `host=github.com\nrepository=${m[2]}\nnumber=${m[3]}\nurl=${m[1]}\n`) : exit(4, "unresolvable=the PR is not a literal pull-request URL\n")
  }
  return gate2
}
const ARMED = exit(0, `armed\nfact.audit=clean\nfact.pr=${PR}\nfact.base=epic/kpr-9\n`)
const AGENT = { tool: "Agent", subagent_type: "general-purpose", model: "opus", description: "Run the suite", prompt: "go" }
const driver = (extra: Record<string, string> = {}) =>
  record({ skill: "drive-epic", phase: "loop", file: "skills/drive-epic/phases/loop.md", epic: "KPR-9", run: "run-9", ...extra })
const FILES = { "/skills/drive-epic/phases/loop.md": "# Loop\n", "/skills/drive-epic/phases/guard.md": "# Guard\n" }
// An overrun case waits for the engine to cut the hook off and for the adapter's
// `.catch` to answer: a hook's budget (40 s from Claude Code 2.1.339, 10 s
// before) and then the catch budget (15 s, 1 s before). The limit sits above
// their sum on either build.
const OVERRUN_TIMEOUT_MS = 90_000

const stdinOf = (w: any, script: string, i = 0) =>
  JSON.parse(w.runs.filter((r: any) => r.argv[0].endsWith(`/${script}`))[i].init.stdin)

describe("tier-pin gate (hook-require-model-pin.sh)", () => {
  for (const [loop, extra] of LOOPS) {
    for (const [code, denied] of [[0, false], [2, true], [1, true], [127, true]] as const) {
      test(`${loop}: script exit ${code} → ${denied ? "denied" : "allowed"}`, async ($, on) => {
        const w = world(on, { cwd: "/work/lane", scripts: { "hook-require-model-pin.sh": () => exit(code, "", code ? "BLOCKED by dodi-dev tier-fit guard: mechanical" : "") } })
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ ...AGENT, ...extra } as any)
        expect(isDenied(r)).toBe(denied)
        expect(ran.length).toBe(denied ? 0 : 1)
        const payload = stdinOf(w, "hook-require-model-pin.sh")
        expect(payload.tool_input).toEqual({ subagent_type: "general-purpose", model: "opus", description: "Run the suite", prompt: "go" })
        expect(payload.cwd).toBe("/work/lane")
        if (denied) {
          expect(r.deny).toContain("hook-require-model-pin.sh")
          expect(r.deny).toContain("dispatch pin and tier fit")
          expect(r.deny).toContain("BLOCKED by dodi-dev tier-fit guard: mechanical")
        }
      })
    }
  }

  test("the Task spelling is gated too", async ($, on) => {
    const w = world(on, { scripts: { "hook-require-model-pin.sh": () => exit(2, "", "unpinned") } })
    toolBottom(on)
    const r: any = await $.tool.call({ ...AGENT, tool: "Task" } as any)
    expect(isDenied(r)).toBe(true)
    expect(w.scriptCalls("hook-require-model-pin.sh")).toHaveLength(1)
  })

  test("a script that cannot run is denied through .catch", async ($, on) => {
    world(on, { scripts: { "hook-require-model-pin.sh": () => "throw" } })
    const ran = toolBottom(on)
    const r: any = await $.tool.call(AGENT as any)
    expect(r.deny).toContain("tier pin gate (hook-require-model-pin.sh) failed closed")
    expect(ran).toHaveLength(0)
  })
})

describe("Gate 2 gate (hook-gate2-guard.sh)", () => {
  for (const [loop, extra] of LOOPS) {
    for (const [code, denied] of [[0, false], [2, true], [1, true]] as const) {
      test(`${loop}: script exit ${code} → ${denied ? "denied" : "allowed"}`, async ($, on) => {
        const w = world(on, {
          cwd: "/work/repo",
          scripts: { "hook-gate2-guard.sh": (args) => (args[0] === "--is-merge" ? exit(3) : exit(code, "", code ? "BLOCKED by dodi-dev Gate 2 guard: this PR targets 'main'" : "")) },
        })
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
        expect(isDenied(r)).toBe(denied)
        expect(ran.length).toBe(denied ? 0 : 1)
        const payload = stdinOf(w, "hook-gate2-guard.sh")
        expect(payload.tool_input).toEqual({ command: MERGE })
        expect(payload.cwd).toBe("/work/repo")
        if (denied) {
          expect(r.deny).toContain("Gate 2 gate: hook-gate2-guard.sh")
          expect(r.deny).toContain("BLOCKED by dodi-dev Gate 2 guard: this PR targets 'main'")
        }
      })
    }
  }

  test("a script that cannot run is denied through .catch", async ($, on) => {
    world(on, { scripts: { "hook-gate2-guard.sh": (args) => (args[0] === "--is-merge" ? exit(3) : "throw") } })
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: "ls" } as any)
    expect(r.deny).toContain("Gate 2 and driver fence gates (hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh) failed closed")
    expect(ran).toHaveLength(0)
  })

  // KPR-796 A4: Monitor runs a shell command with the same payload shape.
  for (const [code, denied] of [[0, false], [2, true]] as const) {
    test(`Monitor: script exit ${code} → ${denied ? "denied" : "allowed"}`, async ($, on) => {
      const w = world(on, { scripts: { "hook-gate2-guard.sh": (args, run) => reader(args, run, exit(code, "", code ? "BLOCKED" : "")), "phase.sh": () => exit(3) } })
      const ran = toolBottom(on)
      const r: any = await $.tool.call({ tool: "Monitor", command: BARE_MERGE, description: "watch" } as any)
      expect(isDenied(r)).toBe(denied)
      expect(ran.length).toBe(denied ? 0 : 1)
      expect(stdinOf(w, "hook-gate2-guard.sh").tool_input).toEqual({ command: BARE_MERGE, description: "watch" })
    })
  }
})

describe("driver fence", () => {
  // Merge recognition (--is-merge) and the merge target (--merge-target) are
  // the guard's own command reader; the stub answers them from the command
  // text the way the script does. The coherence gate answers armed by default.
  const isMerge = (args: readonly string[], run: any) => reader(args, run)
  function fenceWorld(on: any, phase: Answer, verify: Answer | (() => Answer), coherence: Answer | (() => Answer) = ARMED) {
    return world(on, {
      files: FILES,
      scripts: {
        "hook-gate2-guard.sh": isMerge,
        "phase.sh": (args) => (args[0] === "get" ? phase : exit(2, "", "unexpected")),
        "driver-claim.sh": typeof verify === "function" ? verify : () => verify,
        "tree-step.sh": typeof coherence === "function" ? coherence : () => coherence,
      },
    })
  }

  for (const [loop, extra] of LOOPS) {
    test(`${loop}: a merge in a driver session is allowed when verify passes`, async ($, on) => {
      const w = fenceWorld(on, driver(), exit(0, "fence ok session_run_id=run-9\n"))
      const ran = toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
      expect(isDenied(r)).toBe(false)
      expect(ran).toHaveLength(1)
      expect(w.scriptCalls("driver-claim.sh")).toEqual([["verify", "KPR-9", "run-9"]])
    })

    for (const [code, out] of [[1, "ownership lost: oldest-fresh is other not run-9"], [1, "no fresh open claim (own-claim-closed or all-stale)"], [2, "read error"]] as const) {
      test(`${loop}: a merge in a driver session is denied when verify exits ${code} (${out})`, async ($, on) => {
        fenceWorld(on, driver(), exit(code, "", `${out}\n`))
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
        expect(isDenied(r)).toBe(true)
        expect(ran).toHaveLength(0)
        expect(r.deny).toContain("driver-claim.sh verify KPR-9 run-9")
        expect(r.deny).toContain(out)
      })
    }

    test(`${loop}: a command that only mentions the merge phrase is denied in a driver session when verify fails`, async ($, on) => {
      fenceWorld(on, driver(), exit(1, "", "ownership lost"))
      toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: "grep -rn 'gh pr merge' skills/", ...extra } as any)
      expect(isDenied(r)).toBe(true)
    })

    // KPR-796 § 2's accepted false positive: a command that only quotes a
    // merge resolves to no PR, so in a driver session it is denied even when
    // verify passes (it was allowed before the coherence link).
    test(`${loop}: a merge mention is denied in a driver session even when verify passes`, async ($, on) => {
      const w = fenceWorld(on, driver(), exit(0, "fence ok\n"))
      toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: "grep -rn 'gh pr merge' skills/", ...extra } as any)
      expect(isDenied(r)).toBe(true)
      expect(r.deny).toContain("hook-gate2-guard.sh --merge-target")
      expect(w.scriptCalls("tree-step.sh")).toEqual([])
    })

    test(`${loop}: a non-merge command in a driver session never asks verify`, async ($, on) => {
      const w = fenceWorld(on, driver(), exit(1, "", "ownership lost"))
      toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: "git status", ...extra } as any)
      expect(isDenied(r)).toBe(false)
      expect(w.scriptCalls("driver-claim.sh")).toEqual([])
    })

    test(`${loop}: a manual session's merge is unaffected while phase.sh works (no record)`, async ($, on) => {
      const w = fenceWorld(on, exit(3), exit(1, "", "must not be asked"))
      const ran = toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
      expect(isDenied(r)).toBe(false)
      expect(ran).toHaveLength(1)
      expect(w.scriptCalls("driver-claim.sh")).toEqual([])
    })

    // Driver ruling 2026-10-16: outside a driver session a mention is Gate 2's
    // alone (its pre-KPR-796 fallback; here it allows, as in an unprotected
    // checkout), and the fence's resolver is never asked; inside one it is denied.
    for (const mention of ["grep -rn 'gh pr merge' skills/", "git commit -m 'docs: run gh pr merge <url> after the gate'"]) {
      test(`${loop}: a manual session's mention is Gate 2's alone: ${mention}`, async ($, on) => {
        const w = fenceWorld(on, exit(3), exit(1, "", "must not be asked"))
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ tool: "Bash", command: mention, ...extra } as any)
        expect(isDenied(r)).toBe(false)
        expect(ran).toHaveLength(1)
        expect(w.scriptCalls("hook-gate2-guard.sh").filter((a) => a[0] === "--merge-target")).toEqual([])
      })
      test(`${loop}: a driver session denies the mention: ${mention}`, async ($, on) => {
        fenceWorld(on, driver(), exit(0, "fence ok\n"))
        toolBottom(on)
        const r: any = await $.tool.call({ tool: "Bash", command: mention, ...extra } as any)
        expect(isDenied(r)).toBe(true)
        expect(r.deny).toContain("hook-gate2-guard.sh --merge-target")
      })
    }

    test(`${loop}: guard and ruling records carry no epic or run, so the fence does not apply`, async ($, on) => {
      const state = { answer: record({ skill: "drive-epic", phase: "guard", file: "skills/drive-epic/phases/guard.md" }) as Answer }
      const w = fenceWorld(on, state.answer, exit(1, "", "must not be asked"))
      toolBottom(on)
      expect(isDenied(await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any))).toBe(false)
      expect(w.scriptCalls("driver-claim.sh")).toEqual([])
    })

    test(`${loop}: phase.sh failing denies merges in every session, and only merges`, async ($, on) => {
      const w = fenceWorld(on, exit(2, "", "phase.sh: state home /x is group/other-writable"), exit(0))
      const ran = toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
      expect(isDenied(r)).toBe(true)
      expect(r.deny).toContain("phase.sh get")
      expect(r.deny).toContain("state home /x is group/other-writable")
      expect(r.deny).toContain("in every session")
      expect(w.scriptCalls("driver-claim.sh")).toEqual([])
      const ls: any = await $.tool.call({ tool: "Bash", command: "ls", ...extra } as any)
      expect(isDenied(ls)).toBe(false)
      expect(ran.map((e: any) => e.command)).toEqual(["ls"])
    })
  }

  test("phase.sh that cannot run, or prints no whole record, also denies merges", async ($, on) => {
    const state = { answer: "throw" as Answer }
    world(on, {
      scripts: { "hook-gate2-guard.sh": isMerge, "phase.sh": () => state.answer, "driver-claim.sh": () => exit(0) },
    })
    toolBottom(on)
    expect(isDenied(await $.tool.call({ tool: "Bash", command: MERGE } as any))).toBe(true)
    state.answer = exit(0, "skill=drive-epic\n")
    expect(isDenied(await $.tool.call({ tool: "Bash", command: MERGE } as any))).toBe(true)
  })

  test("the session key the fence reads is the session's id", async ($, on) => {
    const w = fenceWorld(on, exit(3), exit(0))
    toolBottom(on)
    await $.tool.call({ tool: "Bash", command: MERGE, agentId: SUB } as any)
    expect(w.scriptCalls("phase.sh")[0]).toEqual(["get", SESSION])
  })

  test("merge recognition failing (--is-merge exit 2) denies", async ($, on) => {
    world(on, { scripts: { "hook-gate2-guard.sh": (args) => (args[0] === "--is-merge" ? exit(2, "", "boom") : exit(0)) } })
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: "ls" } as any)
    expect(r.deny).toContain("hook-gate2-guard.sh --is-merge")
    expect(ran).toHaveLength(0)
  })

  // Advisory A1: 1 is bash's generic error and a signal-killed run's status,
  // never "not a merge" (that is 3), so a transient kill cannot skip the fence.
  test("merge recognition exiting 1 (an error or a killed run) denies; only 3 means not a merge", async ($, on) => {
    world(on, { scripts: { "hook-gate2-guard.sh": (args) => (args[0] === "--is-merge" ? exit(1) : exit(0)) } })
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: "ls" } as any)
    expect(r.deny).toContain("hook-gate2-guard.sh --is-merge")
    expect(r.deny).toContain("exit 1")
    expect(ran).toHaveLength(0)
  })

  test("verify that cannot run is denied through .catch", async ($, on) => {
    fenceWorld(on, driver(), () => "throw")
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: MERGE } as any)
    expect(r.deny).toContain("Gate 2 and driver fence gates (hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh) failed closed")
    expect(ran).toHaveLength(0)
  })

  // --- KPR-796 § 2: the coherence link -------------------------------------
  // After verify, the fence resolves the merge's target (--merge-target) and
  // asks tree-step.sh coherence --merge for that PR: only `armed` allows.
  for (const [loop, extra] of LOOPS) {
    for (const tool of ["Bash", "Monitor"]) {
      test(`${loop}, ${tool}: an armed merge is allowed, in the fence order`, async ($, on) => {
        const w = fenceWorld(on, driver(), exit(0, "fence ok\n"))
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ tool, command: MERGE, ...extra } as any)
        expect(isDenied(r)).toBe(false)
        expect(ran).toHaveLength(1)
        // Gate 2 first, then --is-merge → get → verify → target resolution → coherence.
        const steps = w.runs.map((x) => [x.argv[0].slice(x.argv[0].lastIndexOf("/") + 1), x.argv[1] ?? "-"].join(" "))
        const at = (step: string) => steps.indexOf(step)
        const [gate2, recognise, verify, resolve, cohere] =
          ["hook-gate2-guard.sh -", "hook-gate2-guard.sh --is-merge", "driver-claim.sh verify",
           "hook-gate2-guard.sh --merge-target", "tree-step.sh coherence"].map(at)
        const get = steps.findIndex((x, i) => x === "phase.sh get" && i > recognise && i < verify)
        expect([gate2, recognise, verify, resolve, cohere].every((i) => i >= 0) && get >= 0).toBe(true)
        expect(gate2 < recognise && recognise < get && get < verify && verify < resolve && resolve < cohere).toBe(true)
        expect(w.scriptCalls("tree-step.sh")).toEqual([["coherence", "KPR-9", "--repo", "/work/repo", "--merge", "--pr", PR]])
        expect(stdinOf(w, "hook-gate2-guard.sh", 2).tool_input.command).toBe(MERGE)
      })
    }

    for (const [label, answer, code, said] of [
      ["unarmed", exit(1, "refused\nreason=unarmed\nfact.audit=clean\n"), 1, "reason=unarmed"],
      ["unclean", exit(1, "refused\nreason=unclean\nfact.unregistered=abc123\n"), 1, "reason=unclean"],
      ["target-mismatch", exit(1, "refused\nreason=target-mismatch\nfact.base=main\n"), 1, "reason=target-mismatch"],
      ["a read failure (exit 2)", exit(2, "", "tree-step: gh pr list failed for merged PRs into epic/kpr-9"), 2, "gh pr list failed"],
    ] as const) {
      test(`${loop}: ${label} denies, naming tree-step.sh and its output`, async ($, on) => {
        fenceWorld(on, driver(), exit(0, "fence ok\n"), answer)
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
        expect(isDenied(r)).toBe(true)
        expect(ran).toHaveLength(0)
        expect(r.deny).toContain(`tree-step.sh coherence KPR-9 --repo /work/repo --merge --pr ${PR}`)
        expect(r.deny).toContain(`exited ${code}`)
        expect(r.deny).toContain(said)
      })
    }

    // Only the explicit `armed` answer for this PR allows: an exit 0 that says
    // anything else is not the gate's yes (KPR-796 pre-PR r1).
    for (const [label, out] of [
      ["clean", `clean\nfact.label=yes\nfact.merged=0\n`],
      ["refused", `refused\nreason=unarmed\nfact.pr=${PR}\n`],
      ["empty output", ""],
      ["garbage", "%%%\n"],
      ["armed with trailing junk", `armed junk\nfact.pr=${PR}\n`],
      ["Armed (case)", `Armed\nfact.pr=${PR}\n`],
      ["armed after a blank line", `\narmed\nfact.pr=${PR}\n`],
      ["armed beside a reason", `armed\nreason=unclean\nfact.pr=${PR}\n`],
      ["armed for another PR", "armed\nfact.pr=https://github.com/acme/x/pull/13\n"],
      ["armed naming no PR", "armed\nfact.audit=clean\n"],
    ] as const) {
      for (const tool of ["Bash", "Monitor"]) {
        test(`${loop}, ${tool}: an exit 0 answering ${label} denies`, async ($, on) => {
          fenceWorld(on, driver(), exit(0, "fence ok\n"), exit(0, out))
          const ran = toolBottom(on)
          const r: any = await $.tool.call({ tool, command: MERGE, ...extra } as any)
          expect(isDenied(r)).toBe(true)
          expect(ran).toHaveLength(0)
          expect(r.deny).toContain(`tree-step.sh coherence KPR-9 --repo /work/repo --merge --pr ${PR}`)
          expect(r.deny).toContain("without the explicit `armed` answer")
        })
      }
    }

    test(`${loop}: a merge the resolver cannot bind (a bare number) is denied before the coherence gate`, async ($, on) => {
      const w = fenceWorld(on, driver(), exit(0, "fence ok\n"))
      const ran = toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: BARE_MERGE, ...extra } as any)
      expect(isDenied(r)).toBe(true)
      expect(ran).toHaveLength(0)
      expect(r.deny).toContain("hook-gate2-guard.sh --merge-target")
      expect(r.deny).toContain("exited 4")
      expect(w.scriptCalls("tree-step.sh")).toEqual([])
    })

    test(`${loop}: a failing verify denies before target resolution and the coherence gate`, async ($, on) => {
      const w = fenceWorld(on, driver(), exit(1, "", "ownership lost"))
      toolBottom(on)
      expect(isDenied(await $.tool.call({ tool: "Monitor", command: MERGE, ...extra } as any))).toBe(true)
      expect(w.scriptCalls("hook-gate2-guard.sh").filter((a) => a[0] === "--merge-target")).toEqual([])
      expect(w.scriptCalls("tree-step.sh")).toEqual([])
    })
  }

  test("a resolver answer without exactly one URL is a resolver failure", async ($, on) => {
    const w = world(on, {
      files: FILES,
      scripts: {
        "hook-gate2-guard.sh": (args, run) => (args[0] === "--merge-target" ? exit(0, "host=github.com\n") : reader(args, run)),
        "phase.sh": () => driver(), "driver-claim.sh": () => exit(0), "tree-step.sh": () => ARMED,
      },
    })
    toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: MERGE } as any)
    expect(r.deny).toContain("hook-gate2-guard.sh --merge-target")
    expect(w.scriptCalls("tree-step.sh")).toEqual([])
  })

  test("the coherence gate outside a driver session is never asked", async ($, on) => {
    const w = fenceWorld(on, exit(3), exit(0), exit(1, "refused\nreason=unarmed\n"))
    toolBottom(on)
    expect(isDenied(await $.tool.call({ tool: "Bash", command: MERGE } as any))).toBe(false)
    expect(w.scriptCalls("tree-step.sh")).toEqual([])
  })

  test("a coherence gate that cannot run is denied through .catch", async ($, on) => {
    fenceWorld(on, driver(), exit(0), () => "throw")
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: MERGE } as any)
    expect(r.deny).toContain("Gate 2 and driver fence gates (hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh) failed closed")
    expect(ran).toHaveLength(0)
  })

  for (const fault of ["throw", "invalid"]) {
    test(`${fault} scoped to the coherence link: verify passes, the link fails closed`, async ($, on) => {
      const w = world(on, {
        env: { KPR_ADAPTER_FAULT: `${fault}:coherence` }, files: FILES,
        scripts: { "hook-gate2-guard.sh": (args, run) => reader(args, run), "phase.sh": () => driver(),
          "driver-claim.sh": () => exit(0), "tree-step.sh": () => ARMED },
      })
      const ran = toolBottom(on)
      const r: any = await $.tool.call({ tool: "Bash", command: MERGE } as any)
      expect(r.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
      expect(w.scriptCalls("driver-claim.sh")).toEqual([["verify", "KPR-9", "run-9"]])
      expect(w.scriptCalls("tree-step.sh")).toEqual([])
      expect(ran).toHaveLength(0)
    })
  }

  test("overrun scoped to the coherence link fails closed", { timeoutMs: OVERRUN_TIMEOUT_MS }, async ($, on) => {
    const w = world(on, {
      env: { KPR_ADAPTER_FAULT: "overrun:coherence" }, files: FILES,
      scripts: { "hook-gate2-guard.sh": (args, run) => reader(args, run), "phase.sh": () => driver(),
        "driver-claim.sh": () => exit(0), "tree-step.sh": () => ARMED },
    })
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Monitor", command: MERGE } as any)
    expect(r.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
    expect(w.scriptCalls("tree-step.sh")).toEqual([])
    expect(ran).toHaveLength(0)
  })
})

describe("fail-closed through .catch: a gate hook that throws, returns an invalid result or overruns", () => {
  for (const fault of ["throw", "invalid"]) {
    for (const [loop, extra] of LOOPS) {
      test(`${loop}, ${fault}: every gate denies`, async ($, on) => {
        world(on, { env: { KPR_ADAPTER_FAULT: fault } })
        const ran = toolBottom(on)
        const agent: any = await $.tool.call({ ...AGENT, ...extra } as any)
        expect(agent.deny).toContain("tier pin gate (hook-require-model-pin.sh) failed closed")
        const bash: any = await $.tool.call({ tool: "Bash", command: "ls", ...extra } as any)
        expect(bash.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
        expect(ran).toHaveLength(0)
      })
    }
  }

  // The kit lets a held wait go once it outlives a hook's budget (40 s of real
  // time from Claude Code 2.1.339, 10 s before), as the engine does a hook that
  // overran: one case of that length for all gates.
  test("overrun: every gate denies", { timeoutMs: OVERRUN_TIMEOUT_MS }, async ($, on) => {
    world(on, { env: { KPR_ADAPTER_FAULT: "overrun" } })
    const ran = toolBottom(on)
    const [agent, bash, sub]: any[] = await Promise.all([
      $.tool.call(AGENT as any),
      $.tool.call({ tool: "Bash", command: "ls" } as any),
      $.tool.call({ tool: "Bash", command: "ls", agentId: SUB } as any),
    ])
    expect(agent.deny).toContain("tier pin gate (hook-require-model-pin.sh) failed closed")
    expect(bash.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
    expect(sub.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
    expect(ran).toHaveLength(0)
  })

  test("a failure after an allowed gated call ran is logged, and the call's result stands", async ($, on) => {
    // The brief (not a gate) fails after the gates allowed and the tool ran:
    // the shared .catch sees the call went beneath the adapter and replays it.
    const w = world(on, {
      scripts: { "phase.sh": () => record({ skill: "drive-epic", phase: "loop", file: "skills/drive-epic/phases/absent.md" }) },
    })
    const ran = toolBottom(on)
    for (const call of [AGENT, { tool: "Bash", command: "ls" }]) {
      const r: any = await $.tool.call(call as any)
      expect(isDenied(r)).toBe(false)
      expect(r.result).toBe(`ran ${call.tool}`)
    }
    expect(ran).toHaveLength(2)
    expect(w.logs).toHaveLength(2)
    expect(w.logs[0]).toContain("tool.call (Agent) hook was skipped")
  })

  // Scoped faults (KPR_ADAPTER_FAULT=<mode>:<gate>): Gate 2 allows and the
  // fence itself faults, so the fence's own .catch path is exercised.
  const fenceFaultWorld = (on: any, fault: string) => world(on, {
    env: { KPR_ADAPTER_FAULT: fault }, files: FILES,
    scripts: {
      "hook-gate2-guard.sh": (args, run) => reader(args, run),
      "phase.sh": () => driver(),
      "driver-claim.sh": () => exit(0, "fence ok\n"),
      "tree-step.sh": () => ARMED,
    },
  })
  for (const fault of ["throw", "invalid"]) {
    for (const [loop, extra] of LOOPS) {
      test(`${loop}, ${fault} scoped to the fence: Gate 2 runs and allows, the fence fails closed`, async ($, on) => {
        const w = fenceFaultWorld(on, `${fault}:fence`)
        const ran = toolBottom(on)
        const r: any = await $.tool.call({ tool: "Bash", command: MERGE, ...extra } as any)
        expect(r.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
        // Gate 2 ran (no --is-merge: the fence faulted before its first script).
        expect(w.scriptCalls("hook-gate2-guard.sh")).toEqual([[]])
        expect(w.scriptCalls("driver-claim.sh")).toEqual([])
        expect(ran).toHaveLength(0)
        // The other gates are untouched by a fence-scoped switch.
        const agent: any = await $.tool.call({ ...AGENT, ...extra } as any)
        expect(isDenied(agent)).toBe(false)
      })
    }
  }

  test("a fault scoped to another gate leaves the fence to its scripts", async ($, on) => {
    const w = fenceFaultWorld(on, "throw:tier-pin")
    toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: MERGE } as any)
    expect(isDenied(r)).toBe(false)
    expect(w.scriptCalls("driver-claim.sh")).toEqual([["verify", "KPR-9", "run-9"]])
  })

  test("a fault scoped to Gate 2 denies before the fence is reached", async ($, on) => {
    const w = fenceFaultWorld(on, "invalid:gate2")
    toolBottom(on)
    const r: any = await $.tool.call({ tool: "Bash", command: MERGE } as any)
    expect(isDenied(r)).toBe(true)
    expect(w.scriptCalls("hook-gate2-guard.sh")).toEqual([])
  })

  test("overrun scoped to the fence: Gate 2 allows, the fence fails closed", { timeoutMs: OVERRUN_TIMEOUT_MS }, async ($, on) => {
    const w = fenceFaultWorld(on, "overrun:fence")
    const ran = toolBottom(on)
    const [main, sub]: any[] = await Promise.all([
      $.tool.call({ tool: "Bash", command: MERGE } as any),
      $.tool.call({ tool: "Bash", command: MERGE, agentId: SUB } as any),
    ])
    for (const r of [main, sub]) {
      expect(r.deny).toMatch(/Gate 2 and driver fence gates \(hook-gate2-guard.sh, phase.sh, driver-claim.sh, tree-step.sh\) failed closed/)
    }
    expect(w.scriptCalls("hook-gate2-guard.sh")).toEqual([[], []])
    expect(w.scriptCalls("driver-claim.sh")).toEqual([])
    expect(ran).toHaveLength(0)
  })

  test("the fault switch does nothing to non-gate tools", async ($, on) => {
    world(on, { env: { KPR_ADAPTER_FAULT: "throw" } })
    const ran = toolBottom(on)
    const r: any = await $.tool.call({ tool: "Read", file_path: "/x" } as any)
    expect(isDenied(r)).toBe(false)
    expect(ran).toHaveLength(1)
  })
})
