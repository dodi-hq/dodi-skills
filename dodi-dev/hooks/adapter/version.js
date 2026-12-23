// The adapter's version gate (KPR-791 spec § 2.7).
//
// The mods API moves between releases and this build exposes no manifest
// field for a minimum version, so every adapter hook asks the engine's version
// first (adapter.js `supported`) and passes straight through below the
// minimum: an old build gets the absent-mod path, never a half-loaded adapter.
// A build whose version cannot be read or parsed is treated the same way.
// Pure functions only: the loader follows `$` into functions of the hooks
// module's own file, never across an import.

// The Claude Code version the adapter is tested on (`claude plugin test` and
// `claude plugin validate` were run against it). Raise it when the adapter is
// re-tested on a newer build; never lower it below a build it was not run on.
export const MIN_CLAUDE_CODE_VERSION = "2.1.288"

// "2.1.288" or "2.1.288-dev" → [2, 1, 288]; anything else → null.
export function parseVersion(s) {
  const m = /^(\d+)\.(\d+)\.(\d+)/.exec(String(s ?? ""))
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null
}

// True when `version` is at or above `minimum`; false when either is unparseable.
export function atLeast(version, minimum = MIN_CLAUDE_CODE_VERSION) {
  const v = parseVersion(version)
  const min = parseVersion(minimum)
  if (!v || !min) return false
  for (let i = 0; i < 3; i += 1) {
    if (v[i] !== min[i]) return v[i] > min[i]
  }
  return true
}
