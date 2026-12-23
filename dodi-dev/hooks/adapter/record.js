// Reading a script's answer — pure functions, no `$` (the loader follows `$`
// only into functions of the hooks module's own file). The adapter judges what
// a script printed and how it exited; it never computes the answer itself.

export function firstLine(s) {
  return String(s ?? "").trim().split("\n")[0] ?? ""
}

export function errorText(err) {
  return err instanceof Error ? err.message : String(err)
}

/** `key=value` lines → object (first occurrence wins, as phase.sh's own reader). */
export function parseRecord(stdout) {
  const fields = {}
  for (const line of String(stdout ?? "").split("\n")) {
    const i = line.indexOf("=")
    if (i <= 0) continue
    const k = line.slice(0, i)
    if (!(k in fields)) fields[k] = line.slice(i + 1).trim()
  }
  return fields
}

/**
 * The session's phase record from what `phase.sh get <key>` did:
 *   { kind: "record", skill, phase, file, epic?, run? }  exit 0 with a whole record
 *   { kind: "none" }                                     exit 3 (no record)
 *   { kind: "error", message }                           anything else, including a
 *                                                        record missing skill/phase/file
 * `run` is the script's `{ exitCode, stdout, stderr }`, or `{ error }` when it
 * could not be run at all.
 */
export function phaseRecordFrom(run) {
  if (run.error !== undefined) {
    return { kind: "error", message: `phase.sh get could not run: ${errorText(run.error)}` }
  }
  if (run.exitCode === 3) return { kind: "none" }
  if (run.exitCode !== 0) {
    const why = firstLine(run.stderr) || firstLine(run.stdout) || "no output"
    return { kind: "error", message: `phase.sh get exited ${run.exitCode}: ${why}` }
  }
  const f = parseRecord(run.stdout)
  if (!f.skill || !f.phase || !f.file) {
    return { kind: "error", message: "phase.sh get printed a record without skill=, phase= and file=" }
  }
  const rec = { kind: "record", skill: f.skill, phase: f.phase, file: f.file }
  if (f.epic) rec.epic = f.epic
  if (f.run) rec.run = f.run
  return rec
}

export const MARKER_PREFIX = "keepur-phase-brief: "

/** `keepur-phase-brief: drive-epic/loop` for a drive-epic `loop` record. */
export function markerFor(rec) {
  return `${MARKER_PREFIX}${rec.skill}/${rec.phase}`
}

/** The brief: the marker line first, then the phase file's content. */
export function briefText(rec, content) {
  return `${markerFor(rec)}\n${content}`
}

/**
 * `lane-status.sh` arguments for a record that names an epic and a run (a
 * driver past boot), or null: lanes and holds belong to a driver run.
 */
export function laneArgs(rec) {
  return rec.kind === "record" && rec.epic && rec.run ? [rec.epic, rec.run] : null
}

/**
 * The lanes-and-holds text from what `lane-status.sh` did: its own `summary=`
 * line on exit 0 (the script renders lanes, holds, staleness and a failed
 * read); `lanes not read yet` on exit 3 (`--cached`, nothing cached); the error
 * otherwise. `run` is `{ exitCode, stdout, stderr }` or `{ error }`.
 */
export function laneTextFrom(run) {
  if (run.error !== undefined) return `lanes unknown: lane-status.sh could not run: ${errorText(run.error)}`
  if (run.exitCode === 3) return "lanes not read yet"
  if (run.exitCode === 0) {
    const summary = parseRecord(run.stdout).summary
    if (summary) return summary
    return "lanes unknown: lane-status.sh printed no summary="
  }
  const why = firstLine(run.stderr) || firstLine(run.stdout) || "no output"
  return `lanes unknown: lane-status.sh exited ${run.exitCode}: ${why}`
}

/**
 * The status line for a phase record: `keepur drive-epic · KPR-772 · loop ·
 * run <id>` for a record, then the lanes-and-holds text when there is one; the
 * error for a failing phase.sh; nothing (undefined clears the line) when there
 * is no record.
 */
export function statusText(rec, lanes) {
  if (rec.kind === "none") return undefined
  if (rec.kind === "error") return `dodi-dev: ${rec.message}`
  const parts = [`keepur ${rec.skill}`, rec.epic ?? "no epic", rec.phase]
  if (rec.run) parts.push(`run ${rec.run}`)
  if (lanes) parts.push(lanes)
  return parts.join(" · ")
}

/**
 * `$.session.append`'s arguments for the brief: one user-role text row on the
 * main conversation. No `agentId`, on purpose: a subagent's conversation never
 * carries the brief.
 */
export function briefAppendArgs(text) {
  return { message: { type: "user", content: [{ type: "text", text }] } }
}
