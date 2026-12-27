# dodi-dev

Contributor instructions for the dodi-dev plugin. Agent harnesses load this file into any session that reads a file in this repository, so it stays short.

**Before you change a skill, script, hook, plugin manifest or anything in `dodi-dev/config/`, read [DOCTRINE.md](DOCTRINE.md).** A session that only runs the skills needs nothing from it.

- There is one canonical skill tree, `dodi-dev/skills/*/SKILL.md`, served to Claude Code, Codex and Grok Build. Never add a copied tree.
- Skills stay short, and each has a size limit. A step with one right answer is a script; a step that needs judgment is a sentence or two of prose.
- The routing table ships in the plugin at `dodi-dev/config/router/`. It is May's approval artifact: change it only by PR, and show May its diff before it merges.
- This repository is public to read. Never write to `main` directly: every change goes through a pull request, and only a person merges it.
- A released skill change bumps the version in every version-bearing manifest in the same change; whoever merges a version move into `main` then runs the `plugin-release` skill, which tags, fast-forwards the release checkout and updates the three runtimes.
- Verify with `scripts/validate-plugin-metadata.sh`, `scripts/validate-skills.py` and `scripts/run-tests.sh`.
