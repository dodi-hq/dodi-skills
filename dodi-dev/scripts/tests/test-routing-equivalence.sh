#!/usr/bin/env bash
# KPR-1077 § 7 equivalence run (the plan's F7): with KPR_ROUTING_TABLE unset and one empty
# KPR_ROUTER_HOME, the real scripts answer the same from three places --
#   keepur   the plugin in place, run from a directory of this checkout,
#   other    the plugin in place, run from another git repository (holding a decoy table),
#   cache    a cache-shaped copy of the plugin (scripts/ and config/router/, no git), run from a non-git dir --
# for the three baseline requests: Frontier hard; Capable none under gate review-early; Capable none.
#   ai-dispatch.sh --print-route, plain (and, KPR-1092, the same with --epic none) and with
#   --epic none --runtime claude-code --seat-effort high (KPR-1077's answer plus its request and epic);
#   review-step.sh executor, given a selected routed line built from the route's candidates, so the
#   attribution proves the executor resolved the same table (the resolver's own subcommand is no evidence).
# Every answer must also equal the one the shipped table itself implies, computed here by a separate reader.
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$HERE/../.." && pwd)"
TABLE="$PLUGIN/config/router/routing-table.json"
set -euo pipefail

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
bad() { echo "FAIL $*" >&2; fail=1; }

# One empty router home for every run, so stored episodes cannot make two runs differ.
mkdir -p "$tmp/router-home" "$tmp/telemetry" "$tmp/out"

# The three places.
cache="$tmp/cache"
mkdir -p "$cache/scripts" "$cache/config"
for f in "$PLUGIN"/scripts/*; do
  [[ "$(basename "$f")" == tests || "$(basename "$f")" == __pycache__ ]] && continue
  cp -R "$f" "$cache/scripts/"
done
cp -R "$PLUGIN/config/router" "$cache/config/router"
[[ -f "$cache/config/router/routing-table.json" ]] || { echo "FAIL the cache-shaped copy holds no table" >&2; exit 1; }

other="$tmp/other"
mkdir -p "$other/config/router"
python3 - "$TABLE" "$other/config/router/routing-table.json" <<'PY'
import json, sys
t = json.load(open(sys.argv[1]))
for route in t["routes"].values():
    for cands in route.values():
        cands[0]["model"] = "decoy-model"
json.dump(t, open(sys.argv[2], "w"))
PY
git -C "$other" init -q
nogit="$tmp/nogit"; mkdir -p "$nogit"

plugin_of() { case "$1" in cache) echo "$cache" ;; *) echo "$PLUGIN" ;; esac; }
cwd_of() { case "$1" in keepur) echo "$HERE" ;; other) echo "$other" ;; cache) echo "$nogit" ;; esac; }

# in_place PLACE CMD...: the command from that place's cwd, the variable unset, the one empty home.
in_place() {
  local place="$1"; shift
  ( cd "$(cwd_of "$place")" && env -u KPR_ROUTING_TABLE KPR_ROUTER_HOME="$tmp/router-home" \
      KPR_TELEMETRY_HOME="$tmp/telemetry" PYTHONDONTWRITEBYTECODE=1 "$@" </dev/null )
}
# in_place_in FILE PLACE CMD...: in_place, with FILE on stdin.
in_place_in() {
  local file="$1" place="$2"; shift 2
  ( cd "$(cwd_of "$place")" && env -u KPR_ROUTING_TABLE KPR_ROUTER_HOME="$tmp/router-home" \
      KPR_TELEMETRY_HOME="$tmp/telemetry" PYTHONDONTWRITEBYTECODE=1 "$@" <"$file" )
}

# expect KIND TIER POLICY GATE: what the shipped table implies (read directly, not through the scripts).
expect() {
  python3 - "$TABLE" "$@" <<'PY'
import json, re, sys
table, kind, tier, policy, gate = sys.argv[1:6]
t = json.load(open(table))
T = tier.capitalize()
cands = ((t.get("gates") or {}).get(gate, {}).get(T, {}).get(policy)) or t["routes"][T][policy]
if kind in ("plain", "short"):
    for i, c in enumerate(cands, 1):
        print("%d:%s:%s@%s" % (i, c["cli"], c["model"], c["effort"]))
if kind == "short":
    first = cands[0]
    if first["cli"] != "claude":
        print("shortcut=script reason=not-own-cli")
    elif first["model"] not in ("fable", "opus", "sonnet", "haiku") or first["effort"] != "high":
        print("shortcut=script reason=not-seatable")
    else:
        print("shortcut=native model=" + first["model"])
if kind == "routed":  # a selected line in ai-dispatch.sh's grammar: rank 1 selected, the rest not reached
    parts = ["%d:%s:%s@%s=%s" % (i, c["cli"], c["model"], c["effort"], "selected" if i == 1 else "not-reached")
             for i, c in enumerate(cands, 1)]
    print("ai-dispatch: routed decision=selected run_id=run-1 retry_at=- " + " ".join(parts)
          + " downgraded=false decided_at=2026-12-20T00:00:00.000Z")
if kind == "seat":  # what the executor's seat line must carry for rank 1
    c = cands[0]
    print("pool=%s effort=%s" % (c["pool"], c["effort"]))
PY
}

# Each request with the bound seat whose required request it is (KPR-1092: the executor works the request
# out from the seat; a ticket with no epic walks the table).
requests=("frontier hard - outline-check" "capable none review-early sync-review" "capable none - revalidation")
printf '%s\n' '{"epic": null, "register": null}' >"$tmp/no-epic.json"
idx=0
for req in "${requests[@]}"; do
  read -r tier policy gate seat_word <<<"$req"
  idx=$((idx + 1))
  gate_args=(); request="$tier/$policy"; table_gate="-"
  if [[ "$gate" != - ]]; then gate_args=(--gate "$gate"); request="$tier/$policy/$gate"; table_gate="$gate"; fi
  routed_line="$(expect routed "$tier" "$policy" "$table_gate")"
  want_seat="$(expect seat "$tier" "$policy" "$table_gate")"
  for place in keepur other cache; do
    p="$(plugin_of "$place")"
    tag="$place request $idx ($request)"
    # --print-route, plain.
    if ! in_place "$place" bash "$p/scripts/ai-dispatch.sh" --tier "$tier" --policy "$policy" ${gate_args[@]+"${gate_args[@]}"} \
        --print-route >"$tmp/out/$place.$idx.plain" 2>"$tmp/out/$place.$idx.plain.err"; then
      bad "$tag: --print-route failed: $(cat "$tmp/out/$place.$idx.plain.err")"
    fi
    # KPR-1092 (F3): the same listing with --epic none.
    if ! in_place "$place" bash "$p/scripts/ai-dispatch.sh" --tier "$tier" --policy "$policy" ${gate_args[@]+"${gate_args[@]}"} \
        --print-route --epic none >"$tmp/out/$place.$idx.none" 2>"$tmp/out/$place.$idx.none.err"; then
      bad "$tag: --print-route --epic none failed: $(cat "$tmp/out/$place.$idx.none.err")"
    fi
    cmp -s "$tmp/out/$place.$idx.plain" "$tmp/out/$place.$idx.none" || bad "$tag: --epic none changed the listing"
    # --print-route with the native short-cut question (KPR-1092: it takes --epic).
    if ! in_place "$place" bash "$p/scripts/ai-dispatch.sh" --tier "$tier" --policy "$policy" ${gate_args[@]+"${gate_args[@]}"} \
        --print-route --epic none --runtime claude-code --seat-effort high >"$tmp/out/$place.$idx.short" 2>"$tmp/out/$place.$idx.short.err"; then
      bad "$tag: --print-route --runtime failed: $(cat "$tmp/out/$place.$idx.short.err")"
    fi
    # review-step.sh executor on a selected line naming those candidates.
    if ! in_place_in "$tmp/no-epic.json" "$place" bash "$p/scripts/review-step.sh" executor-of KPR-11 --seat "$seat_word" \
        --round 1 --runtime claude-code --routed "$routed_line" >"$tmp/out/$place.$idx.exec" 2>"$tmp/out/$place.$idx.exec.err"; then
      bad "$tag: executor failed: $(cat "$tmp/out/$place.$idx.exec.err")"
    fi
    expect plain "$tier" "$policy" "$table_gate" >"$tmp/out/want.$idx.plain"
    # KPR-1077's answer, plus (KPR-1092 ⚠ A9) the request it answers and its epic.
    expect short "$tier" "$policy" "$table_gate" | sed '$ s|$| request='"$tier/$policy/$table_gate"' epic=none|' >"$tmp/out/want.$idx.short"
    cmp -s "$tmp/out/$place.$idx.plain" "$tmp/out/want.$idx.plain" ||
      bad "$tag: plain answer differs from the shipped table's: $(cat "$tmp/out/$place.$idx.plain") / want $(cat "$tmp/out/want.$idx.plain")"
    cmp -s "$tmp/out/$place.$idx.short" "$tmp/out/want.$idx.short" ||
      bad "$tag: short-cut answer differs from the shipped table's: $(cat "$tmp/out/$place.$idx.short") / want $(cat "$tmp/out/want.$idx.short")"
    grep -q "decoy-model" "$tmp/out/$place.$idx.plain" "$tmp/out/$place.$idx.exec" && bad "$tag: another repo's table was read"
    # The seat the executor attributed: the table's rank-1 pool and effort.
    for kv in $want_seat; do
      grep -Eq -- " $kv( |\$)" "$tmp/out/$place.$idx.exec" || bad "$tag: executor line lacks $kv: $(cat "$tmp/out/$place.$idx.exec")"
    done
  done
  # The same answers from every place, byte for byte.
  for kind in plain short exec; do
    cmp -s "$tmp/out/keepur.$idx.$kind" "$tmp/out/other.$idx.$kind" || bad "request $idx $kind: keepur and other differ"
    cmp -s "$tmp/out/keepur.$idx.$kind" "$tmp/out/cache.$idx.$kind" || bad "request $idx $kind: keepur and cache differ"
  done
  [[ -s "$tmp/out/keepur.$idx.exec" ]] || bad "request $idx: the executor answered nothing"
done

# The variable still wins in every place (a set variable is read, the plugin's copy is not).
for place in keepur other cache; do
  p="$(plugin_of "$place")"
  python3 - "$TABLE" "$tmp/marker.json" <<'PY'
import json, sys
t = json.load(open(sys.argv[1]))
t["routes"]["Capable"]["none"][0]["model"] = "marker-model"
json.dump(t, open(sys.argv[2], "w"))
PY
  got="$( ( cd "$(cwd_of "$place")" && env KPR_ROUTING_TABLE="$tmp/marker.json" KPR_ROUTER_HOME="$tmp/router-home" \
      KPR_TELEMETRY_HOME="$tmp/telemetry" PYTHONDONTWRITEBYTECODE=1 bash "$p/scripts/ai-dispatch.sh" --tier capable \
      --policy none --print-route </dev/null ) 2>&1 || true)"
  grep -q ":marker-model@" <<<"$got" || bad "$place: a set variable's table was not read ($got)"
done

if (( fail )); then echo "routing equivalence tests FAILED" >&2; exit 1; fi
echo "routing equivalence tests ok"
