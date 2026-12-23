# shellcheck shell=bash
# Shared fixtures for the KPR-787 landing tests (sourced, never run): the
# test-tree-landing*.sh files. Sources tree-harness.sh.
# land501: root KPR-500 with its driver claim (run runR); sub-epic 501 signed,
# running, every child merged with its verdict, `# Ready To Land` at its pushed
# head and labeled (KPR-869 § 6: no marker anywhere). open501 [makeup]: land501, then the
# attempt posted (A1), its label applied and the worktree at the candidate (wt501). R <write> [issue] args: a write
# as the root's driver. G <step> <outcome> [evidence] [args]: a gate record of
# attempt ${A:-$A1}.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/tree-harness.sh"
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z; commits are dated 2026-10-05
D="2026-10-11T"                    # comments a test adds: before the writes' clock

tw() { tree_run tree-write.sh "$@"; }
expect() {  # <rc> <label> [output substring]
  [[ "$TREE_RC" == "$1" ]] || th_fail "$2: exit $TREE_RC, want $1; output: $TREE_OUT"
  [[ -z "${3:-}" || "$TREE_OUT" == *"$3"* ]] || th_fail "$2: output lacks [$3]: $TREE_OUT"
}
R() { tw "$1" "${2:-KPR-501}" --epic KPR-500 --run runR --repo "$TH_REPO" "${@:3}"; }
body() {  # <issue> <header> : the newest such comment's body
  python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
cs=[c for i in st["issues"] if i["identifier"]==sys.argv[2] for c in i.get("comments",[]) if c["body"].startswith(sys.argv[3])]
print(sorted(cs, key=lambda c: (c["createdAt"], c["id"]))[-1]["body"] if cs else "")' "$TH_STATE" "$1" "$2"
}
# land501: root KPR-500 with its driver claim; 501 signed, running, every child
# merged with its verdict, `# Ready To Land` at its pushed head, labeled (no
# marker: KPR-869 § 6). The writes' comments are stamped from 2026-10-11T12:00Z on.
land501() {
  tree_teardown; tree_setup program; tree_git
  tedit "st['clock'] = 1791720000"
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tclaim KPR-500 runR
  tlabel KPR-501 epic-signed-off
  tg_branch epic/kpr-501 epic/kpr-500; tg_commit epic/kpr-501 "501 work" >/dev/null
  tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
  if [[ -n "${REAL_CHILDREN:-}" ]]; then  # real child merges: M511, M512 on epic/kpr-501
    tg_branch mokie/kpr-511 epic/kpr-501; tg_commit mokie/kpr-511 "511" >/dev/null
    M511="$(tg_merge epic/kpr-501 mokie/kpr-511)"
    tg_branch mokie/kpr-512 epic/kpr-501; tg_commit mokie/kpr-512 "512" >/dev/null
    M512="$(tg_merge epic/kpr-501 mokie/kpr-512)"
    tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED "$(tg_head mokie/kpr-511)" "$M511"
    tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED "$(tg_head mokie/kpr-512)" "$M512"
    tcomment KPR-501 "${D}02:00:00.000Z" "$(trec verdict child=KPR-511 sha="${M511:0:12}")"
    tcomment KPR-501 "${D}02:01:00.000Z" "$(trec verdict child=KPR-512 sha="${M512:0:12}")"
  else
    tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
    tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
    tcomment KPR-501 "${D}02:00:00.000Z" "$(trec verdict child=KPR-511 sha=1111111)"
    tcomment KPR-501 "${D}02:01:00.000Z" "$(trec verdict child=KPR-512 sha=2222222)"
  fi
  H501="$(tg_head epic/kpr-501)"; RH="$(tg_head epic/kpr-500)"
  tcomment KPR-501 "${D}03:00:00.000Z" "$(trec rtl sub=KPR-501 head="$H501" roothead="$RH")"
  tlabel KPR-501 ready-to-land
}
attempt_id() { sed -n 's/.*attempt=\([^ ]*\).*/\1/p' <<<"$TREE_OUT" | head -n 1; }
# wt501 : the parked sub-epic's worktree (idempotent), checked out at the
# pushed epic/kpr-501; WS its path. Every gate step records only there.
wt501() {
  if [[ ! -d "$TH_TMP/wt-501" ]]; then
    git -C "$TH_REPO" fetch -q origin; git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-501" epic/kpr-501 2>/dev/null
  fi
  # shellcheck disable=SC2034  # read by the sourcing tests
  WS="$(cd "$TH_TMP/wt-501" && pwd -P)"
}
# open501 [makeup] : land501, the attempt posted and its label applied; A1 its
# id; the sub-epic worktree at the candidate (wt501).
open501() {
  land501; wt501
  if [[ -n "${1:-}" ]]; then
    tcomment KPR-501 "${D}02:05:00.000Z" $'# Decision Register Entry\n\nKind: FABLE_MAKEUP · Gate: `review-final` · Merge SHA: `1111111`\n'
  fi
  R landing-attempt KPR-501 --makeup "${1:-none}"; expect 0 "fixture: the attempt" "posted landing-attempt"
  A1="$(attempt_id)"
  R apply-coherence-pending KPR-500; expect 0 "fixture: fail closed"
}
# A coherence pass stages the landing transfer (tree-write.sh landing-gate):
# G adds the staged inputs — verdict, context, the report and transcript files
# (stage_files writes the defaults when absent), run id — before its own
# arguments, which override them; NOSTAGE=1 adds none.
CTX="$(printf 'context' | shasum -a 256 | cut -c1-64)"
RUNID="20261011T120000Z-4242-17"
# shellcheck disable=SC2120  # the sourcing tests pass extra lines
report() {  # [extra line...] : the staged proposal and the review report, full text
  printf '%s\n' "## Proposed Entry" "" "D7: the resolver contract binds every landing." "" "## Review Report" "" \
    "- **Coherence:** ALIGNED" "- Affected children: none" "- Canon summary update: D7 added." "$@" >"$TH_TMP/report.md"
}
stage_files() {
  [[ -s "$TH_TMP/report.md" ]] || report
  [[ -s "$TH_TMP/transcript.txt" ]] || printf '%s\n' "reviewer output" "TRANSCRIPT-BODY-NEVER-PUBLISHED é" >"$TH_TMP/transcript.txt"
}
G() {
  local st=()
  if [[ "$1 $2" == "coherence pass" && -z "${NOSTAGE:-}" ]]; then
    stage_files
    st=(--verdict ALIGNED --context "$CTX" --report-file "$TH_TMP/report.md" --transcript-file "$TH_TMP/transcript.txt" --run-id "$RUNID")
  fi
  R landing-gate KPR-501 --attempt "${A:-$A1}" --step "$1" --outcome "$2" --evidence "${3:-bash ci.sh exit 0}" ${st[@]+"${st[@]}"} "${@:4}"
}
