#!/usr/bin/env bash
# Skill conformance (KPR-791 / KPR-809): runs every structure and budget check
# over the real skills tree. Run from the repository root.
#   contents      reference files over 100 lines open with a contents list
#   depth         required reading is one level deep, from every entry point
#   descriptions  third person, says when to use, <= 1,024 chars; frontmatter fields
#   budgets       each SKILL.md within its budget; no number raised vs the base set
#                 (latest reachable dodi-dev-v* tag, KPR_BUDGET_BASE_REF refs,
#                 origin/main and origin/epic/* merge-bases; see check-skill-budgets.py)
# Router form is checked by validate-phase-skills.sh.
set -euo pipefail

skills=dodi-dev/skills
python3 scripts/check-skill-contents.py "$skills"
python3 scripts/check-skill-depth.py "$skills"
python3 scripts/check-skill-descriptions.py "$skills"
python3 scripts/check-skill-budgets.py "$skills" skill-budgets.json

echo "skill conformance ok"
