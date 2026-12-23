# dodi-dev

Contributor instructions for the dodi-dev plugin. Agent harnesses load this file into any session that reads a file in this repository, including every driver and lane reading a skill, so it stays short: `scripts/validate-phase-skills.sh` fails it above 4 KB.

**Before you change a skill, script, hook, template, plugin manifest or the routing table here, read [DOCTRINE.md](DOCTRINE.md).** It holds the model tiers, dispatch discipline, the deterministic skeleton, the validators and the release rules; a § citation of that doctrine anywhere in this tree points at it. A session that only runs the skills needs nothing from it.

- There is one canonical skill tree, `dodi-dev/skills/*/SKILL.md`, served to Claude Code, Codex and Grok Build. Never add a copied tree.
- Skills are harness-neutral: one SKILL.md must read correctly on all three runtimes.
- The routing table and its policy notes ship in the plugin at `dodi-dev/config/router/`. The table is May's approval artifact: change it only by PR, and show May its diff before the epic→main merge that carries the change (the `README.md` beside it).
- A released skill change bumps the version in every version-bearing manifest in the same change; whoever merges a version move into `main` then runs the `plugin-release` skill, which tags, fast-forwards the release checkout and updates the three runtimes (DOCTRINE.md § Editing Rules).
- Verify with `scripts/validate-plugin-metadata.sh`, `scripts/validate-phase-skills.sh`, `scripts/validate-ticket-comment-templates.sh` and `scripts/validate-skill-conformance.sh`.
