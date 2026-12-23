#!/usr/bin/env bash
# KPR-797 § 5 — dispatch-eligible.sh's two confirmation forms. `--lane mature`
# is the predicate without the readiness requirement (labels, open blockers);
# `--scope no-new-canon` waives exactly the coherence-pending checks on epic-of
# and root-of (a tree hold, a missing label and an open blocker still refuse);
# the two together are refused. The flagless predicate is pinned by
# test-tree-call-sites.sh's byte-for-byte baseline, unchanged. Offline:
# fixtures/fake-linear-tree.py.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/dispatch-eligible.sh"
trap tree_teardown EXIT

tree_setup flat
# KPR-3 lacks ready-to-implement; KPR-4 is blocked by the open KPR-3.
tree_expect 1 "missing label: ready-to-implement" "plain: readiness label" dispatch-eligible.sh KPR-3
tree_expect 0 "eligible: KPR-3" "--lane mature: no readiness label needed" dispatch-eligible.sh KPR-3 --lane mature
tree_expect 1 "open blocker: KPR-3" "plain: an open blocker" dispatch-eligible.sh KPR-4
tree_expect 0 "eligible: KPR-4" "--lane mature runs beside an open blocker" dispatch-eligible.sh KPR-4 --lane mature
tree_expect 0 "eligible: KPR-2" "--scope with nothing waived prints the plain answer" dispatch-eligible.sh KPR-2 --scope no-new-canon
# KPR-10 is unsigned and coherence-pending.
tree_expect 1 "epic KPR-10 lacks epic-signed-off
epic KPR-10 is coherence-pending" "--lane mature still needs Gate 1" dispatch-eligible.sh KPR-11 --lane mature
tree_expect 1 "epic KPR-10 lacks epic-signed-off" "--scope never waives signoff" dispatch-eligible.sh KPR-11 --scope no-new-canon
tlabel KPR-10 epic-signed-off
tree_expect 1 "epic KPR-10 is coherence-pending" "plain: the hold refuses" dispatch-eligible.sh KPR-11
tree_expect 1 "epic KPR-10 is coherence-pending" "--lane mature: the hold refuses (no exemption)" dispatch-eligible.sh KPR-11 --lane mature
tree_expect 0 "eligible: KPR-11 scope=no-new-canon" "--scope waives epic-of's coherence-pending" dispatch-eligible.sh KPR-11 --scope no-new-canon
tunlabel KPR-11 ready-to-implement
tree_expect 1 "missing label: ready-to-implement" "--scope: a missing label still refuses" dispatch-eligible.sh KPR-11 --scope no-new-canon
tlabel KPR-11 ready-to-implement
tedit "iss['KPR-11']['parent'] = 'KPR-10'; iss['KPR-3']['parent'] = 'KPR-10'; iss['KPR-3']['blocks'] = ['KPR-11']"
tree_expect 1 "open blocker: KPR-3" "--scope: an open blocker still refuses" dispatch-eligible.sh KPR-11 --scope no-new-canon
tree_run dispatch-eligible.sh KPR-11 --lane mature --scope no-new-canon
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"a mature lane is not exempt"* ]] && ! grep -q '^eligible' <<<"$TREE_OUT" \
  || th_fail "--scope with --lane mature: exit $TREE_RC: $TREE_OUT"
tree_run dispatch-eligible.sh KPR-11 --scope everything
[[ "$TREE_RC" == 2 ]] || th_fail "an unknown scope: exit $TREE_RC: $TREE_OUT"
tree_teardown

# Pre-PR r4: the ticket's labels and blockers are read whole. A connection
# answered without its pagination facts (a blocker past the page would read
# as none) is a failed read, exit 2 with no answer, in every form (revert:
# eligible).
tree_setup flat
for conn in inverseRelations labels; do
  for form in "" "--lane mature" "--scope no-new-canon"; do
    tedit "st['omit'] = 'hasNextPage'; st['omit_in'] = ['$conn']; st['omit_on'] = ['KPR-2']"
    # shellcheck disable=SC2086
    tree_run dispatch-eligible.sh KPR-2 $form
    [[ "$TREE_RC" == 2 ]] && ! grep -q '^eligible' <<<"$TREE_OUT" \
      || th_fail "a partial $conn read ($form): exit $TREE_RC: $TREE_OUT"
  done
done
tedit "st.pop('omit', None); st.pop('omit_in', None); st.pop('omit_on', None)"
tree_expect 0 "eligible: KPR-2" "the whole read still answers" dispatch-eligible.sh KPR-2
tree_teardown

tree_setup tree
tlabel KPR-100 coherence-pending
tree_expect 1 "root KPR-100 is coherence-pending" "plain: a root's hold" dispatch-eligible.sh KPR-111
tree_expect 0 "eligible: KPR-111 scope=no-new-canon" "--scope waives root-of's coherence-pending" dispatch-eligible.sh KPR-111 --scope no-new-canon
tree_teardown

tree_setup holds
tlabel KPR-950 coherence-pending
tree_expect 1 "root KPR-950 has an unresolved tree hold: sync:2222222" \
  "--scope never waives a tree hold (only coherence-pending)" dispatch-eligible.sh KPR-961 --scope no-new-canon
tree_expect 1 "root KPR-950 is coherence-pending
root KPR-950 has an unresolved tree hold: sync:2222222" "--lane mature: the hold and the tree hold refuse" dispatch-eligible.sh KPR-961 --lane mature
# Pre-PR r5: each exit-0 epic-tree.sh answer is read by its grammar; a
# garbled one is exit 2 with no answer in every form (revert: a garbled kind
# skips the root's labels and holds and answers eligible).
mv "$TH_SHIM/epic-tree.sh" "$TH_SHIM/epic-tree-real.sh"
# (Pre-PR r23, finding 2's class: `labels: leading-space` is no longer here: a
# label is any non-empty text holding no LF, surrounding whitespace its own;
# see the r23 block below.)
for garble in "kind:garbled" "kind:" "kind:root extra" "epic-of:not an id" "root-of:" \
              "labels:b"$'\n'"a" "labels:a"$'\n\n'"b" "holds:sync:2222222"$'\t'"everywhere" "holds:no-tab-here"; do
  sub="${garble%%:*}"; ans="${garble#*:}"
  printf '#!/usr/bin/env bash\nif [[ "$1" == %q ]]; then printf "%%s\\n" %q; exit 0; fi\nexec /bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@"\n' \
    "$sub" "$ans" >"$TH_SHIM/epic-tree.sh"
  for form in "" "--lane mature" "--scope no-new-canon"; do
    # shellcheck disable=SC2086
    tree_run dispatch-eligible.sh KPR-961 $form
    [[ "$TREE_RC" == 2 ]] && ! grep -q '^eligible' <<<"$TREE_OUT" \
      || th_fail "r5 a garbled epic-tree.sh $sub answer ($ans, $form): exit $TREE_RC: $TREE_OUT"
  done
done
# Pre-PR r20 (finding 1): a relayed tracker identifier (the parent relation's,
# a tree hold's dependent sub-epic) is read by its shape exactly, in python:
# lower case, whitespace, a trailing `?` and a non-ASCII digit are each a
# failed read in every form (revert: `\d` read `dependent:KPR-96` + U+0661 as a
# dependent hold, so --scope answered eligible; a lower-case one likewise).
for garble in "epic-of:kpr-950" "epic-of: KPR-950" "epic-of:KPR-950?" "epic-of:KPR-95"$'\xd9\xa0' \
              "root-of:kpr-950" "root-of:KPR-950 " "root-of:KPR-95"$'\xef\xbc\x90' \
              "holds:sync:2222222"$'\t'"dependent:kpr-961" "holds:sync:2222222"$'\t'"dependent:KPR-96"$'\xd9\xa1' \
              "holds:sync:2222222"$'\t'"dependent:KPR-961?" "holds:sync:2222222"$'\t'"dependent:KPR-96"$'\xef\xbc\x91'; do
  sub="${garble%%:*}"; ans="${garble#*:}"
  printf '#!/usr/bin/env bash\nif [[ "$1" == %q ]]; then printf "%%s\\n" %q; exit 0; fi\nexec /bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@"\n' \
    "$sub" "$ans" >"$TH_SHIM/epic-tree.sh"
  for form in "" "--lane mature" "--scope no-new-canon"; do
    # shellcheck disable=SC2086
    tree_run dispatch-eligible.sh KPR-961 $form
    [[ "$TREE_RC" == 2 ]] && ! grep -q '^eligible' <<<"$TREE_OUT" \
      || th_fail "r20 a malformed identifier in an epic-tree.sh $sub answer ($ans, $form): exit $TREE_RC: $TREE_OUT"
  done
done
# control: a well-formed dependent hold reads (it is no tree hold: --scope waives the rest)
printf '#!/usr/bin/env bash\nif [[ "$1" == holds ]]; then printf "sync:2222222\\tdependent:KPR-961\\n"; exit 0; fi\nexec /bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@"\n' \
  >"$TH_SHIM/epic-tree.sh"
tree_expect 0 "eligible: KPR-961 scope=no-new-canon" "r20 control: a well-formed dependent hold reads" \
  dispatch-eligible.sh KPR-961 --scope no-new-canon
# Pre-PR r23 (finding 2's class): epic-tree.sh labels' answer is one name per
# LF line; any other character is the name's own. The label reader refused a
# name holding a tab, a CR or surrounding whitespace (register-kind.sh refused
# a comma too), so an unrelated valid label failed the read (revert: exit 2 in
# every form). Each form answers as without the extra label.
printf '#!/usr/bin/env bash\nexec /bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@"\n' >"$TH_SHIM/epic-tree.sh"
for form in "" "--lane mature" "--scope no-new-canon"; do
  # shellcheck disable=SC2086
  tree_run dispatch-eligible.sh KPR-961 $form
  r23_want="$TREE_RC $TREE_OUT"
  for extra in 'Straße, API' $'API\tv2' ' padded ' $'cr\rlabel' 'zz, coherence-pending'; do
    export R23_EXTRA="$extra"
    printf '%s\n' '#!/usr/bin/env bash' \
      'if [[ "$1" == labels ]]; then out="$(/bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@")" || exit $?' \
      '  OUT="$out" python3 -c '"'"'import os; n = [l for l in os.environ["OUT"].split("\n") if l] + [os.environ["R23_EXTRA"]]; print("\n".join(sorted(set(n))))'"'"'; exit 0; fi' \
      'exec /bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@"' >"$TH_SHIM/epic-tree.sh"
    # shellcheck disable=SC2086
    tree_run dispatch-eligible.sh KPR-961 $form
    [[ "$TREE_RC $TREE_OUT" == "$r23_want" ]] \
      || th_fail "r23 an epic-tree.sh labels answer holding '$extra' ($form): want '$r23_want', got '$TREE_RC $TREE_OUT'"
  done
done
unset R23_EXTRA
mv "$TH_SHIM/epic-tree-real.sh" "$TH_SHIM/epic-tree.sh"
tree_teardown

# Pre-PR r16 (class H), the reviewer's repro: the transport encoding is read
# strictly before any fact. The environment hands python an invalid UTF-8 byte
# as a lone surrogate, which json.loads accepts, so `blocks` followed by an FF
# byte was no `blocks`: KPR-4's open blocker read as none and the answer was
# `eligible: KPR-4` (exit 0; the control is exit 1, `open blocker: KPR-3`). A
# byte that is no UTF-8, a JSON escape naming a lone surrogate and U+FFFD are
# each a failed read (exit 2, no answer) wherever they reach a fact: the
# ticket's relations or labels, or an epic-tree.sh answer (the epic's labels).
tree_setup flat
cat >"$TH_SHIM/linear-api.sh" <<STUB
linear_gql() {
  python3 "$TH_FIX/fake-linear-tree.py" "$TH_STATE" "\$1" "\${2:-}" | python3 -c '
import sys
data = sys.stdin.buffer.read()
try:
    old, new = open(sys.argv[1], "rb").read().split(b"\\0")
    data = data.replace(old, new)
except FileNotFoundError:
    pass
sys.stdout.buffer.write(data)' "$TH_TMP/garble"
}
STUB
tree_expect 1 "open blocker: KPR-3" "r16 control: the stub passes a clean read through" dispatch-eligible.sh KPR-4
while IFS='|' read -r label from to ticket form; do
  [[ -n "$label" ]] || continue
  printf '%s\0%b' "$from" "$to" >"$TH_TMP/garble"
  # shellcheck disable=SC2086
  tree_run dispatch-eligible.sh "$ticket" $form
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^eligible' <<<"$TREE_OUT" \
    || th_fail "r16 $label ($ticket $form): exit $TREE_RC: $TREE_OUT"
done <<ROWS
an FF byte in a relation type (the reviewer's repro)|"blocks"|"blocks\xff"|KPR-4|
an FF byte inside a relation type|"blocks"|"bl\xffocks"|KPR-4|
a lone-surrogate escape in a relation type|"blocks"|"blocks\\\\udcff"|KPR-4|
U+FFFD in a relation type|"blocks"|"blocks\xef\xbf\xbd"|KPR-4|
a truncated character in a relation type|"blocks"|"blocks\xc3"|KPR-4|
a truncated character in a blocker's state|"started"|"started\xe2\x80"|KPR-4|
an FF byte in a readiness label|"ready-to-implement"|"ready-to-implement\xff"|KPR-2|
an FF byte in a readiness label (--scope)|"ready-to-implement"|"ready-to-implement\xff"|KPR-2|--scope no-new-canon
an FF byte in a label, --lane mature|"spec-ready"|"spec-ready\xff"|KPR-2|--lane mature
an FF byte in the ticket's identifier|"KPR-2"|"KPR-2\xff"|KPR-2|
r20 a blocker identifier with a trailing ?|"KPR-3"|"KPR-3?"|KPR-4|
r20 a blocker identifier with a trailing space|"KPR-3"|"KPR-3 "|KPR-4|
r20 a blocker identifier in lower case|"KPR-3"|"kpr-3"|KPR-4|
r20 a blocker identifier with an Arabic-Indic digit|"KPR-3"|"KPR-\xd9\xa3"|KPR-4|
r20 a blocker identifier with a trailing ? (--lane mature)|"KPR-3"|"KPR-3?"|KPR-4|--lane mature
r20 the ticket's identifier in lower case|"KPR-2"|"kpr-2"|KPR-2|
r20 the ticket's identifier with a leading space|"KPR-2"|" KPR-2"|KPR-2|
r20 the ticket's identifier with a fullwidth digit|"KPR-2"|"KPR-\xef\xbc\x92"|KPR-2|
ROWS
rm -f "$TH_TMP/garble"
tree_expect 0 "eligible: KPR-2" "r16 control: a clean read still answers" dispatch-eligible.sh KPR-2
tree_teardown
echo "PASS test-dispatch-eligible"
