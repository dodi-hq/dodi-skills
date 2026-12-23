#!/usr/bin/env bash
# Integration proof for the Claude Code adapter's gates, brief, tools and
# record lifecycle against the REAL scripts (KPR-791 spec § Testing contract;
# plan Child 4 Integration). Linear is stubbed through driver-claim.sh's
# DRIVER_CLAIMS_TSV fixture and lane-status.sh's LANE_STATUS_FIXTURE, gh
# through a PATH stub, and curl through a PATH stub that fails the run if any
# case reaches for the network. The coherence link's real tree-step.sh
# (KPR-796 § 2) reads Linear through that same curl stub, which answers from
# the offline fake (fixtures/fake-linear-tree.py) over ADAPTER_FAKE_LINEAR's
# state file only while a case sets it; the protected checkout's GitHub origin
# is rewritten to a local bare repository carrying the epic branches. Needs
# node >= 22.7, python3 and git.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$HERE/../.." && pwd)"

command -v node >/dev/null || { echo "test-adapter-integration: node not found — concrete blocker" >&2; exit 2; }

# Env tests start clean: no inherited KPR_*, DODI_* or LINEAR_* settings.
for name in $(compgen -e | grep -E '^(KPR|DODI|LINEAR)_' || true); do unset "$name"; done
unset GH_REPO DRIVER_CLAIMS_TSV GH_STUB_JSON GH_STUB_FAIL GH_STUB_LIST LANE_STATUS_FIXTURE ADAPTER_FAKE_LINEAR

FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT
git init -q "$FIX/protected" && git -C "$FIX/protected" remote add origin git@github.com:acme/protected.git
git init -q "$FIX/open" && git -C "$FIX/open" remote add origin https://github.com/acme/open.git
# "bound": a second checkout of acme/protected for the coherence link, whose
# origin is rewritten to a local bare repository carrying main and the
# published epic branches the audit binds to (never fetched). The "protected"
# checkout keeps a plain origin, so Gate 2's bare fallback reads it unchanged.
git init -q --bare "$FIX/origin-protected.git"
git init -q "$FIX/bound" && git -C "$FIX/bound" remote add origin git@github.com:acme/protected.git
git -C "$FIX/bound" config "url.$FIX/origin-protected.git.insteadOf" git@github.com:acme/protected.git
git -C "$FIX/bound" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
for b in main epic/kpr-9 epic/kpr-100; do git -C "$FIX/bound" push -q origin "HEAD:refs/heads/$b" 2>/dev/null; done

mkdir "$FIX/bin"
# KPR-797 § 4: tree-step.sh reads origin expanded (`git remote get-url origin`);
# the stand-in answers the bound checkout's configured URL for that one call.
cp "$HERE/fixtures/git-configured-origin.sh" "$FIX/bin/git"
cat >"$FIX/bin/gh" <<'STUB'
#!/usr/bin/env bash
[[ "${GH_STUB_FAIL:-0}" == "1" ]] && { echo "stub gh failure" >&2; exit 1; }
# `pr list` (the coherence audit's merged-PR discovery) answers GH_STUB_LIST.
[[ "${1:-} ${2:-}" == "pr list" ]] && { printf '%s' "${GH_STUB_LIST:-[]}"; exit 0; }
printf '%s' "${GH_STUB_JSON:-}"
STUB
chmod +x "$FIX/bin/gh"

# The network is stubbed, and the stubs are mandatory: Linear is reached only
# through curl (linear-api.sh), so a curl on PATH that records the attempt and
# fails means no case can reach real Linear; a sentinel key lets linear-api.sh
# get as far as that curl, and any recorded attempt fails the run. gh is the
# stub above.
cat >"$FIX/bin/curl" <<STUB
#!/usr/bin/env python3
import json, os, subprocess, sys
a = sys.argv[1:]
state = os.environ.get("ADAPTER_FAKE_LINEAR")
if not state or "https://api.linear.app/graphql" not in a or "--data" not in a:
    with open("$FIX/network.log", "a") as f:
        f.write("curl %s\\n" % " ".join(a))
    sys.exit("curl stub: the integration proof must not reach the network")
p = json.loads(a[a.index("--data") + 1])
r = subprocess.run(["python3", "$PLUGIN/scripts/tests/fixtures/fake-linear-tree.py", state, p["query"],
                    json.dumps(p.get("variables") or {})], capture_output=True, text=True)
sys.stdout.write(r.stdout)
sys.stderr.write(r.stderr)
sys.exit(0 if r.returncode == 0 else 22)
STUB
chmod +x "$FIX/bin/curl"
export LINEAR_API_KEY="integration-stub-must-not-be-sent"
# The cases that unset LINEAR_API_KEY prove the no-key path, so the keys-file
# fallback (linear-api.sh) must find no keys file — never the host's own.
export KPR_LINEAR_ENV_FILE="$FIX/no-linear.env"

export PATH="$FIX/bin:$PATH"
export KPR_PHASE_HOME="$FIX/phase" KPR_LANE_STATUS_HOME="$FIX/lane-status"
export ADAPTER_PLUGIN_ROOT="$PLUGIN" ADAPTER_FIXTURES="$FIX"

node "$HERE/adapter-integration-driver.mjs" > "$FIX/out.txt" || { grep -E '^FAIL|failure' "$FIX/out.txt" >&2; exit 1; }
if [[ -s "$FIX/network.log" ]]; then
  echo "FAIL a case reached for the network (Linear through curl):" >&2
  cat "$FIX/network.log" >&2
  exit 1
fi
grep -c '^ok ' "$FIX/out.txt" | sed 's/^/checks passed: /'
tail -n 1 "$FIX/out.txt"
