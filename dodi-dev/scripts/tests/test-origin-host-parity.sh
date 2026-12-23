#!/usr/bin/env bash
# KPR-796 final r1 — one binding, one host reader. tree-step.sh's audit binding
# (parse_remote) and hook-gate2-guard.sh's checkout fallback (fallback_repo)
# both read a checkout's origin; each must name the same HOST/OWNER/NAME for
# every origin in one table: an SSH alias resolved through `ssh -G` (stubbed
# here), *.github.com and a trailing dot read as github.com, an https host
# never resolved. The hook's reading is the --repo its gh lookup names.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/../hook-gate2-guard.sh"
STEP="$HERE/../tree-step.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL $*" >&2; exit 1; }

for name in $(compgen -e | grep -E '^(KPR|DODI)_' || true); do unset "$name"; done
unset GH_REPO GH_HOST
export KPR_GATE2_REPOS="acme/protected"

mkdir -p "$tmp/bin"
cat >"$tmp/bin/ssh" <<'STUB'
#!/usr/bin/env bash
# ssh -G <host>: two ~/.ssh/config aliases; any other host is its own hostname
[ "$1" = -G ] || exit 255
case "$2" in
  gh-alias) echo "hostname ssh.github.com" ;;
  ent-alias) echo "hostname Enterprise.Example" ;;
  *) echo "hostname $2" ;;
esac
echo "port 22"
STUB
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_STUB_LOG"
echo '{"baseRefName":"epic/x","url":"https://github.com/acme/protected/pull/7"}'
STUB
chmod +x "$tmp/bin/ssh" "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" GH_STUB_LOG="$tmp/gh.log"

# origin | the HOST/OWNER/NAME both readers must name
table=(
  "https://github.com/acme/protected.git|github.com/acme/protected"
  "https://WWW.GitHub.com/acme/protected|github.com/acme/protected"
  "https://github.com./acme/protected.git|github.com/acme/protected"
  "https://enterprise.example/acme/protected.git|enterprise.example/acme/protected"
  "https://gh-alias/acme/protected.git|gh-alias/acme/protected"
  "git@github.com:acme/protected.git|github.com/acme/protected"
  "git@ssh.github.com:acme/protected.git|github.com/acme/protected"
  "git@gh-alias:acme/protected.git|github.com/acme/protected"
  "git@ent-alias:acme/protected|enterprise.example/acme/protected"
  "git@ENTERPRISE.example:acme/protected.git|enterprise.example/acme/protected"
  "ssh://git@gh-alias/acme/protected.git|github.com/acme/protected"
  "ssh://git@ssh.github.com:443/acme/protected.git|github.com/acme/protected"
  "ssh://git@ent-alias:22/acme/protected|enterprise.example/acme/protected"
  "ssh://git@enterprise.example./acme/protected.git|enterprise.example/acme/protected"
)

step_reads() {  # <checkout> -> tree-step.sh's HOST/OWNER/NAME for its origin
  python3 - "$STEP" "$1" <<'PY'
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}
exec(compile(body, sys.argv[1], "exec"), g)
print(g["gh_repo"](sys.argv[2]))
PY
}
gather_reads() {  # <checkout> -> epic-step.sh / reconcile-step.sh's PR-read binding (KPR-801)
  python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import epic_step_gather as g; print(g.audited_repo(sys.argv[2]))' "$HERE/.." "$1"
}
hook_reads() {  # <checkout> -> the --repo the hook's fallback lookup names
  local p
  : >"$GH_STUB_LOG"
  p="$(python3 -c 'import json,sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": "gh pr merge 7"}, "cwd": sys.argv[1]}))' "$1")"
  printf '%s' "$p" | bash "$GATE" >/dev/null 2>&1 || true
  sed -n 's/.*--repo \([^ ]*\).*/\1/p' "$GH_STUB_LOG"
}

n=0
for row in "${table[@]}"; do
  origin="${row%%|*}" want="${row#*|}"
  co="$tmp/co-$n"; n=$((n + 1))
  git init -q "$co"
  git -C "$co" remote add origin "$origin"
  got_step="$(step_reads "$co")"
  got_hook="$(hook_reads "$co")"
  [[ "$got_step" == "$want" ]] || fail "tree-step reads $origin as '$got_step', want $want"
  [[ "$got_hook" == "$want" ]] || fail "the hook reads $origin as '$got_hook', want $want"
  got_gather="$(gather_reads "$co")"
  [[ "$got_gather" == "$want" ]] || fail "epic-step's PR reads bind $origin as '$got_gather', want $want"
done
[[ "$n" -eq 14 ]] || fail "the table ran $n rows, not 14"
# KPR-797 § 4 (KPR-796 advisory A): an origin written through an insteadOf
# rewrite is read expanded, by tree-step.sh's audited() as by the hook
# (`git remote get-url origin`), never as the raw configured value.
co="$tmp/co-insteadof"
git init -q "$co"
git -C "$co" config url."https://github.com/".insteadOf "gh-short:"
git -C "$co" remote add origin "gh-short:acme/protected.git"
got_step="$(step_reads "$co")"
got_hook="$(hook_reads "$co")"
[[ "$got_step" == github.com/acme/protected ]] || fail "tree-step reads an insteadOf origin as '$got_step'"
[[ "$got_hook" == github.com/acme/protected ]] || fail "the hook reads an insteadOf origin as '$got_hook'"
echo "origin-host parity ok ($n origins)"
