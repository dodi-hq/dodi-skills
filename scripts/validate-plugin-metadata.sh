#!/usr/bin/env bash
set -euo pipefail

python3 -m json.tool .claude-plugin/marketplace.json >/dev/null
python3 -m json.tool dodi-dev/.claude-plugin/plugin.json >/dev/null
python3 -m json.tool .agents/plugins/marketplace.json >/dev/null
python3 -m json.tool dodi-dev/.codex-plugin/plugin.json >/dev/null
python3 -m json.tool .grok-plugin/marketplace.json >/dev/null
python3 -m json.tool dodi-dev/.grok-plugin/plugin.json >/dev/null

# Identity guard (spec 7.4): scan the tree except docs/ for predecessor
# identity strings. Every token below is assembled from fragments so that
# this file (which the guard also scans) never matches itself.
python3 - <<'PY'
import os
import re
import sys
from pathlib import Path

D = 'do' + 'di'
# Matched case-insensitively. The plugin, marketplace and owner names are this
# repository's own and are not listed; the two predecessor scheduled-task names
# are. Entries are regular expressions.
ALWAYS_FORBIDDEN = [
    re.escape(f'{D}-drive-epic'),
    re.escape(f'{D}-reconcile-tickets'),
]
ALWAYS_FORBIDDEN_RE = re.compile('|'.join(ALWAYS_FORBIDDEN), re.IGNORECASE)
KNOBS = ('ALLOW_UNPINNED', 'CLEAN_PARK_HOME', 'DIGEST_GATE_HOME', 'DIGEST_GATE_MAX', 'GATE2_REPOS')
# Conditionally forbidden: label -> regex. Knob labels are the name without
# the legacy prefix; 'marker' is the legacy clean-park marker; 'dot-dir' is
# the legacy state directory not followed by a word character.
CONDITIONAL = {knob: re.compile(re.escape(D.upper() + '_' + knob)) for knob in KNOBS}
CONDITIONAL['marker'] = re.compile(re.escape(f'{D}-clean-park'))
CONDITIONAL['dot-dir'] = re.compile(r'\.' + D + r'(?!\w|-skills|-dev)')

# Allowlist: file -> {label: exact number of matches}. The counts cover only
# the lines that implement, test or document the legacy fallbacks today, so
# any added (or removed) occurrence in an allowlisted file fails the guard and
# needs a deliberate edit here.
# Known limitation: counts are per file and pattern, so swapping one line for
# another in the same file (deleting a real fallback line and adding a new
# legacy line with the same pattern) keeps the count and passes. Review changes
# to these files by hand, and update the counts deliberately whenever a
# fallback site is added, removed or moved.
ALLOWLIST = {
    'DOCTRINE.md': {'dot-dir': 2},
    'dodi-dev/scripts/hook-require-model-pin.sh': {'ALLOW_UNPINNED': 2},
    'dodi-dev/scripts/hook-gate2-guard.sh': {'GATE2_REPOS': 2},
    'dodi-dev/scripts/clean-park.py': {'CLEAN_PARK_HOME': 1, 'marker': 1, 'dot-dir': 2},
    'dodi-dev/scripts/tests/test-hooks-payload.sh': {'ALLOW_UNPINNED': 9, 'GATE2_REPOS': 11},
    'dodi-dev/scripts/manifest-append.sh': {'dot-dir': 2},
    'dodi-dev/scripts/tests/test-manifest-append.sh': {'dot-dir': 6},
    'dodi-dev/scripts/tests/test-read-gate-matrix.py': {'dot-dir': 1},
    'dodi-dev/scripts/tests/test-clean-park.py': {'CLEAN_PARK_HOME': 5, 'marker': 2, 'dot-dir': 5},
    'dodi-dev/skills/epic-orchestrator/clean-park.md': {'CLEAN_PARK_HOME': 1, 'dot-dir': 1},
    'dodi-dev/skills/epic-orchestrator/execution-model.md': {'dot-dir': 1},
}

EXCLUDED_DIRS = {'docs', 'dodi-dev/worktrees'}
SKIPPED_DIR_NAMES = {'.git', '__pycache__', 'node_modules'}


def scanned_files():
    for root, dirs, files in os.walk('.'):
        rel_root = os.path.relpath(root, '.')
        kept = []
        for name in sorted(dirs):
            rel = os.path.normpath(os.path.join(rel_root, name))
            if name in SKIPPED_DIR_NAMES or rel in EXCLUDED_DIRS:
                continue
            if os.path.exists(os.path.join(root, name, '.git')):
                continue  # nested checkout
            kept.append(name)
        dirs[:] = kept
        for name in sorted(files):
            if name.endswith('.pyc') or name == '.DS_Store':
                continue
            yield os.path.normpath(os.path.join(rel_root, name))


offenders = []
seen = set()
for rel in scanned_files():
    seen.add(rel)
    try:
        text = Path(rel).read_text(encoding='utf-8')
    except (UnicodeDecodeError, OSError) as exc:
        if rel in ALLOWLIST:
            offenders.append(f'{rel}: allowlisted fallback site could not be read ({type(exc).__name__}); fix the file or update the allowlist')
        continue
    allowed = ALLOWLIST.get(rel, {})
    hits = {label: [] for label in CONDITIONAL}
    for lineno, line in enumerate(text.splitlines(), 1):
        for match in ALWAYS_FORBIDDEN_RE.finditer(line):
            offenders.append(f'{rel}:{lineno}: forbidden identity string {match.group(0)!r}')
        for label, pattern in CONDITIONAL.items():
            for match in pattern.finditer(line):
                hits[label].append((lineno, match.group(0)))
    for label, found in hits.items():
        expected = allowed.get(label, 0)
        if len(found) == expected:
            continue
        if expected == 0:
            for lineno, text_match in found:
                offenders.append(f'{rel}:{lineno}: legacy identity {text_match!r} outside its allowlisted fallback site')
        elif not found:
            offenders.append(f'{rel}: allowlist expects {expected} {label!r} fallback match(es), found none; update the allowlist')
        else:
            for lineno, text_match in found:
                offenders.append(
                    f'{rel}:{lineno}: legacy identity {text_match!r}; allowlist expects exactly {expected} '
                    f'{label!r} fallback match(es) in this file, found {len(found)}'
                )
for rel in sorted(set(ALLOWLIST) - seen):
    offenders.append(f'{rel}: allowlisted fallback site missing; update the allowlist')

if offenders:
    print('identity guard failed; offending lines:', file=sys.stderr)
    for entry in offenders:
        print(f'  {entry}', file=sys.stderr)
    sys.exit(1)
PY

# Release-tag guard: metadata files agreeing with each other (checked below)
# is not enough — two independently developed branches can each bump to the
# same "next" version, one already tagged and merged, the other prepared
# before rebasing. Require the agreed version to be at or ahead of every
# release this repo has already tagged, and to match that release's content
# whenever it is not strictly ahead (see the Python block below for why a
# bare "strictly greater" rule is wrong). `git tag -l` lists every matching
# tag regardless of ancestry to HEAD, so a tag from a sibling branch not yet
# merged into this branch's history is still caught — a `git describe` or
# `--merged` form scoped to HEAD would miss exactly that case.
latest_release_tags="$(git tag -l 'dodi-dev-v*' 2>/dev/null || true)"
if [[ -z "$latest_release_tags" ]]; then
  # Best-effort self-heal for a shallow or tags-less checkout (actions/checkout
  # without fetch-tags fetches no tags at all). A failed fetch here (no
  # `origin`, no network, no auth) is expected in some contexts and must not
  # be fatal by itself — only the still-empty result below is.
  git fetch --quiet origin 'refs/tags/dodi-dev-v*:refs/tags/dodi-dev-v*' >/dev/null 2>&1 || true
  latest_release_tags="$(git tag -l 'dodi-dev-v*' 2>/dev/null || true)"
fi
if [[ -z "$latest_release_tags" ]]; then
  echo "cannot verify plugin version against release history: no dodi-dev-v* tags reachable; ensure the checkout has tag access (e.g. not a shallow/tags-less clone) and retry" >&2
  exit 1
fi
export KEEPUR_DEV_RELEASE_TAGS="$latest_release_tags"

python3 - <<'PY'
import json
import os
import re
import subprocess
import sys
from pathlib import Path

market = json.loads(Path('.claude-plugin/marketplace.json').read_text())
codex_market = json.loads(Path('.agents/plugins/marketplace.json').read_text())
grok_market = json.loads(Path('.grok-plugin/marketplace.json').read_text())
claude = json.loads(Path('dodi-dev/.claude-plugin/plugin.json').read_text())
codex = json.loads(Path('dodi-dev/.codex-plugin/plugin.json').read_text())
grok = json.loads(Path('dodi-dev/.grok-plugin/plugin.json').read_text())

market_version = market['plugins'][0]['version']
assert market_version == claude['version'], (market_version, claude['version'])
assert claude['version'] == codex['version'], (claude['version'], codex['version'])
assert claude['version'] == grok['version'], (claude['version'], grok['version'])
assert grok_market['plugins'][0]['version'] == grok['version'], (
    grok_market['plugins'][0]['version'], grok['version']
)

assert market['plugins'][0]['source'] == './dodi-dev', market['plugins'][0]['source']
assert codex_market['plugins'][0]['source']['path'] == './dodi-dev', codex_market['plugins'][0]['source']['path']
assert grok_market['plugins'][0]['source']['path'] == './dodi-dev', grok_market['plugins'][0]['source']['path']

for label, manifest in (('claude marketplace', market), ('codex marketplace', codex_market), ('grok marketplace', grok_market)):
    assert manifest['name'] == 'dodi-skills', (label, manifest['name'])
for label, name in (
    ('claude plugin', claude['name']),
    ('codex plugin', codex['name']),
    ('grok plugin', grok['name']),
    ('claude marketplace entry', market['plugins'][0]['name']),
    ('codex marketplace entry', codex_market['plugins'][0]['name']),
    ('grok marketplace entry', grok_market['plugins'][0]['name']),
):
    assert name == 'dodi-dev', (label, name)

def parse_semver(raw):
    m = re.fullmatch(r'(\d+)\.(\d+)\.(\d+)', raw)
    return tuple(int(part) for part in m.groups()) if m else None

current_version = parse_semver(claude['version'])
if current_version is None:
    print(f"plugin version is not a valid X.Y.Z semver string: {claude['version']!r}", file=sys.stderr)
    sys.exit(1)

parsed_tags = []
for tag in os.environ['KEEPUR_DEV_RELEASE_TAGS'].splitlines():
    tag = tag.strip()
    if not tag:
        continue
    parsed = parse_semver(tag[len('dodi-dev-v'):])
    if parsed is None:
        print(f"unparseable dodi-dev-v* tag (expected dodi-dev-vX.Y.Z): {tag}", file=sys.stderr)
        sys.exit(1)
    parsed_tags.append((parsed, tag))

latest_version, latest_tag = max(parsed_tags)
tag_by_version = dict(parsed_tags)
CONTENT_PATHS = ('dodi-dev', '.claude-plugin', '.agents', '.grok-plugin')

def content_matches_tag(tag):
    diff = subprocess.run(['git', 'diff', '--quiet', tag, '--', *CONTENT_PATHS])
    if diff.returncode not in (0, 1):
        print(f"could not compare working tree against {tag} (git diff exit {diff.returncode})", file=sys.stderr)
        sys.exit(1)
    return diff.returncode == 0

# A version number denotes exactly one piece of shipped content, so ahead of
# the latest tag is the only case that needs no further check. Equal to (or
# below) some tag is only a defect when the content differs from what that
# tag shipped:
#   - `main` right after a release (or any branch unchanged since) has
#     version == latest tag with IDENTICAL content, and must pass — a tag
#     lands on the very commit that carries its version (DOCTRINE.md "Tag
#     every release ... on its version-bump commit"), so that equality holds
#     from that commit until the next bump.
#   - A branch merely behind main's latest release — e.g. a long-lived epic
#     branch that hasn't synced main's newest dodi-dev bump yet, unchanged
#     since ITS OWN last release — is equally not a defect: its version is
#     below the *latest* tag but still equals, and matches the content of,
#     an *earlier* one. Confirmed against this repo's live epic/kpr-515
#     branch: it is pushed to on nearly every commit (CI runs `dev-skills`
#     on every push to `epic/**`, unconditionally), so an unconditional
#     "below latest fails" would turn every such push red the moment main
#     tags a release the epic hasn't picked up — not a rare edge case here.
#   - Different content at an already-used version number is the actual
#     collision this guard exists for either way: two branches independently
#     bumping to the same "next" version, or a version whose dodi-dev
#     content was edited without a bump.
if current_version > latest_version:
    pass
else:
    own_tag = tag_by_version.get(current_version)
    if own_tag is None:
        print(
            f"plugin version {claude['version']} has never been tagged as a release and is behind "
            f"the latest tagged release {latest_tag}; bump the version in every version-bearing "
            f"metadata file before merging",
            file=sys.stderr,
        )
        sys.exit(1)
    if not content_matches_tag(own_tag):
        behind_note = "" if current_version == latest_version else f", and is behind the latest tagged release {latest_tag}"
        print(
            f"plugin version {claude['version']} is already tagged as {own_tag} with different "
            f"content{behind_note}; bump the version in every version-bearing metadata file before merging",
            file=sys.stderr,
        )
        sys.exit(1)

print(f"plugin metadata ok: {claude['version']}")
PY
