#!/usr/bin/env bash
# A `git` stand-in for the offline harnesses (KPR-797 § 4), installed as `git`
# in a harness's stub bin directory. The harnesses point a checkout's GitHub
# origin at a local bare repository through `url.<path>.insteadOf`: an offline
# transport redirect, not the operator's rewrite under test. Since KPR-797
# tree-step.sh's audited() reads the origin as Gate 2 does (`git remote
# get-url origin`, which expands insteadOf), so this stand-in answers exactly
# that call, `git -C <dir> remote get-url origin`, with the origin's configured
# URL (the GitHub repository the fixture stands for) and passes every other
# git call to the real git unchanged. The expansion itself is proven against
# the real git by test-origin-host-parity.sh.
self="$(cd "$(dirname "$0")" && pwd)"
real=""
oldifs="$IFS"; IFS=:
for d in $PATH; do
  [ "$d" = "$self" ] && continue
  [ -x "$d/git" ] && { real="$d/git"; break; }
done
IFS="$oldifs"
[ -n "$real" ] || { echo "git stand-in: no real git on PATH" >&2; exit 127; }
if [ "$#" -eq 5 ] && [ "$1" = -C ] && [ "$3" = remote ] && [ "$4" = get-url ] && [ "$5" = origin ]; then
  exec "$real" -C "$2" config --get remote.origin.url
fi
exec "$real" "$@"
