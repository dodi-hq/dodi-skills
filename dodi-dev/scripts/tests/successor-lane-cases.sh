# shellcheck shell=bash
# The lane answers KPR-998 must not move (sourced, never run): every trigger
# case of test-successor.sh, replayed in order against "$SUCC" over one
# record directory (the `--epic` register reads and the injected read failure
# included, and each refusal against a new and an existing record). Prints one
# transcript: each case's exit code and its raw stdout and stderr bytes
# (trailing newlines kept), temporary paths normalized. No other file drives
# trigger. fixtures/successor-lane-baseline.txt is
# this transcript as b8b1f17c9's scripts answered it, recorded by running this
# replay with SUCC pointed at a checkout of that commit (it cannot be derived
# at test time: b8b1f17c9 lives on an epic branch that does not survive a
# squash merge). Regenerate it only if a lane answer is meant to change.
# Needs successor-harness.sh's sh_setup.

_lane_show() {  # file: its exact bytes, temporary paths normalized
  python3 -c 'import os,sys
sys.stdout.buffer.write(open(sys.argv[1], "rb").read().replace(os.fsencode(sys.argv[2]), b"<TMP>"))' "$1" "$SH_TMP"
}
_lane_case() {  # label, then the trigger command
  local label="$1" case_rc=0; shift
  "$@" >"$SH_TMP/lane.out" 2>"$SH_TMP/lane.err" || case_rc=$?
  printf '### %s\nrc=%s\n--stdout\n' "$label" "$case_rc"
  _lane_show "$SH_TMP/lane.out"
  printf '%s\n' '--stderr'
  _lane_show "$SH_TMP/lane.err"
}
_lane_strig() {  # label run seam
  _lane_case "$1" bash "$SUCC" trigger --context unavailable --context-park 400000 --run "$2" --seam "$3" --active-lanes 1 --work dispatchable --seam-budget 3
}
_lane_trig() {  # label context lanes work [seams] [context-park]
  _lane_case "$1" bash "$SUCC" trigger --context "$2" --context-park "${6:-400000}" --seams "${5:-0}" --active-lanes "$3" --work "$4"
}
_lane_bad_record() {  # label content(printf format)
  # shellcheck disable=SC2059
  printf "$2" >"$SUCC_HOME/seams/runM"
  _lane_strig "$1" runM KPR-2:testing
  od -c "$SUCC_HOME/seams/runM"
  rm -f "$SUCC_HOME/seams/runM"
}

_lane_mode() {  # minute source [Context-park value]: a bulleted MODE entry on KPR-1
  sh_comment KPR-1 "2026-10-07T00:0$1:00.000Z" "# Decision Register Entry

\`Kind: MODE\` · Epic: \`KPR-1\` · Seam: \`2026-10-07T00:0$1:00Z\`

- \`Concurrency: 1\`
- \`Authorized-by: may via $2\`${3:+
- \`Context-park: $3\`}"
}
_lane_register() {  # test-successor.sh's KPR-1 register: reads 220000, one malformed entry warned about
  sh_linear_init KPR-1
  _lane_mode 1 "Gate 1 delegation"
  _lane_mode 2 "in-session direction" 250000
  _lane_mode 3 "driver judgment" 250000
  _lane_mode 4 "driver judgment" 900000
  _lane_mode 5 "auto-downgrade"
  sh_comment KPR-1 "2026-10-07T00:06:00.000Z" $'# Decision Register Entry\n\n`Kind: MODE` · Epic: `KPR-1`\n\n- `Concurrency: 2`\n- `Context-park: 600000`'
  sh_comment KPR-1 "2026-10-07T00:07:00.000Z" $'# Decision Register Entry\n\nKind: MODE\n- Authorized-by: may via in-session direction\n- Context-park: lots'
  _lane_mode 8 "in-session direction" 220000
}

lane_baseline_replay() {
  rm -rf "$SUCC_HOME"; mkdir -p "$SUCC_HOME"
  sh_linear_init KPR-1
  # --- numeric callers -------------------------------------------------------
  _lane_trig below-half 199999 0 dispatchable
  _lane_trig at-half 200000 0 dispatchable
  _lane_trig mid-lane 399999 2 dispatchable
  _lane_trig threshold-mid-lane 400000 2 none
  _lane_trig threshold-between 500000 0 dispatchable
  _lane_trig empty-parks 300000 0 none
  _lane_trig pending-human 900000 0 pending-human
  _lane_trig capacity-only 300000 0 capacity-only
  _lane_trig context-park-input 100 0 dispatchable 0 150
  _lane_trig unavailable-11 unavailable 0 dispatchable 11
  _lane_trig unavailable-12 unavailable 1 dispatchable 12
  _lane_trig unavailable-empty unavailable 0 none 3
  _lane_case budget-override bash "$SUCC" trigger --context unavailable --context-park 400000 --seams 5 --active-lanes 1 --work dispatchable --seam-budget 5
  printf 'linear-calls=%s\n' "$(wc -l <"$FAKE_LINEAR_STATE.log" | tr -d ' ')"
  _lane_case usage bash "$SUCC" trigger --context 1 --context-park 0 --seams 0 --active-lanes 0 --work none
  # --- --epic: the threshold read, then its failure ------------------------------
  _lane_register
  _lane_case epic-reads bash "$SUCC" trigger --context 110000 --epic KPR-1 --seams 0 --active-lanes 0 --work dispatchable
  _lane_case epic-below-threshold bash "$SUCC" trigger --context 110000 --epic KPR-1 --seams 0 --active-lanes 1 --work dispatchable
  sh_fail_on "query"
  _lane_case epic-read-fails bash "$SUCC" trigger --context 900000 --epic KPR-1 --seams 11 --active-lanes 1 --work dispatchable
  _lane_case epic-read-fails-at-budget bash "$SUCC" trigger --context 10 --epic KPR-1 --seams 12 --active-lanes 1 --work dispatchable
  _lane_case epic-read-fails-still-parks bash "$SUCC" trigger --context 10 --epic KPR-1 --seams 0 --active-lanes 0 --work none
  sh_fail_on ""
  _lane_case epic-fallback-usage bash "$SUCC" trigger --context 1 --epic KPR-1 --context-park 400000 --seams 0 --active-lanes 0 --work none
  _lane_case epic-bad-id bash "$SUCC" trigger --context 1 --epic ../x --seams 0 --active-lanes 0 --work none
  _lane_case dash-work-numeric bash "$SUCC" trigger --context 1 --context-park 400000 --seams 0 --active-lanes 0 --work -
  _lane_case dash-work-durable bash "$SUCC" trigger --context 1 --context-park 400000 --run runW --seam KPR-2:testing --active-lanes 0 --work -
  # --- the durable lane count --------------------------------------------------
  _lane_strig first runA KPR-2:testing
  _lane_strig repeat runA KPR-2:testing
  _lane_strig second-key runA KPR-3:needs-plan
  _lane_strig not-countable runA KPR-2:needs-spec
  _lane_strig implementing runA KPR-2:implementing
  _lane_strig none runA KPR-2:none
  _lane_strig unknown runA KPR-2:prose-seam
  _lane_strig reaches-budget runA KPR-2:verifying
  cat "$SUCC_HOME/seams/runA"
  _lane_strig new-run runB KPR-2:testing
  touch -t 202001010000 "$SUCC_HOME/seams/runA"
  _lane_strig prunes runC KPR-4:testing
  ls "$SUCC_HOME/seams"
  mkdir -p "$SUCC_HOME/seams/runD"
  _lane_strig record-is-a-directory runD KPR-2:testing
  rmdir "$SUCC_HOME/seams/runD"
  chmod 500 "$SUCC_HOME/seams"
  _lane_strig record-unwritable runE KPR-2:testing
  chmod 700 "$SUCC_HOME/seams"
  _lane_bad_record outside-grammar 'garbage\n'
  _lane_bad_record bad-status 'KPR-3:testing\tcounted-twice\n'
  _lane_bad_record missing-status 'KPR-3:testing\n'
  _lane_bad_record valid-then-garbage 'KPR-3:testing\tcounted\nnot a record\n'
  _lane_bad_record empty ''
  _lane_bad_record partial 'KPR-3:testing\tcounted'
  _lane_bad_record blank-line 'KPR-3:testing\tcounted\n\n'
  _lane_bad_record not-utf8 '\377\376\n'
  ln -s "$SUCC_HOME/seams/nowhere" "$SUCC_HOME/seams/runL"
  _lane_strig dangling-link runL KPR-2:testing
  rm -f "$SUCC_HOME/seams/runL"
  # `cat` and `awk` that fail, in the trigger's own process only.
  printf 'KPR-3:testing\tcounted\nKPR-4:testing\tcounted\n' >"$SUCC_HOME/seams/runI"
  local inj="$SH_TMP/lane-inject"; mkdir -p "$inj"
  printf '#!/bin/sh\nexit 2\n' >"$inj/cat"; printf '#!/bin/sh\nexit 2\n' >"$inj/awk"; chmod +x "$inj/cat" "$inj/awk"
  _lane_case injected-read-failure env "PATH=$inj:$PATH" bash "$SUCC" trigger --context unavailable --context-park 400000 --run runI --seam KPR-2:testing --active-lanes 1 --work dispatchable --seam-budget 3
  cat "$SUCC_HOME/seams/runI"
  rm -rf "$inj" "$SUCC_HOME/seams/runI"
  _lane_case seam-and-seams bash "$SUCC" trigger --context 1 --context-park 400000 --seams 1 --run runA --seam KPR-2:testing --active-lanes 1 --work dispatchable
  _lane_case seam-without-ticket bash "$SUCC" trigger --context 1 --context-park 400000 --run runA --seam testing --active-lanes 1 --work dispatchable
  _lane_case seam-without-run bash "$SUCC" trigger --context 1 --context-park 400000 --seam KPR-2:testing --active-lanes 1 --work dispatchable
  local bad
  touch -t 202001010000 "$SUCC_HOME/seams/runB"   # stale: a refusal prunes nothing
  for bad in "--work bogus" "--active-lanes x" "--seam-budget 0" "--context-park 0" "--epic bad.id" "--work"; do
    # shellcheck disable=SC2086
    _lane_case "refusal $bad" bash "$SUCC" trigger --context 1 --run runF --seam KPR-2:testing --active-lanes 1 --work dispatchable --context-park 400000 $bad
    # shellcheck disable=SC2086
    _lane_case "refusal-existing $bad" bash "$SUCC" trigger --context 1 --run runB --seam KPR-9:testing --active-lanes 1 --work dispatchable --context-park 400000 $bad
    cat "$SUCC_HOME/seams/runB"
    ls "$SUCC_HOME/seams"
  done
  touch "$SUCC_HOME/seams/runB"
  ls "$SUCC_HOME/seams"
}
