#!/usr/bin/env python3
"""The one seat-declaration recognizer (KPR-1092 § 3.6).

A seat dispatch's prompt carries the worker self-declaration DOCTRINE.md
§ Dispatch Discipline requires and scripts/validate-phase-skills.sh holds
every template to: a `You are …` sentence whose first parenthetical names
the tier and declared effort it is dispatched at, `(<Tier> tier, <effort>
effort …)`, one unit per tier a multi-seat template serves. Only that
sentence counts: it opens a line or follows a sentence's end, and its
parenthetical comes before the sentence ends; a fragment quoted inside other
text (after a backtick or a quotation mark, or mid-sentence) declares
nothing. A prompt whose only declared tier is Fast is not a seat, since Fast
has no route.

Both launch checks read it: ai-dispatch.sh's explicit mode refuses a prompt
that declares a seat, and hook-require-model-pin.sh binds a native seat
prompt's quoted short-cut answer to the tiers it declares. Each loads this
file from its own directory.

  seat_declaration.py tiers   (stdin: the prompt) -> the declared seat tiers,
                              comma-separated in declaration order, or none
"""
import re
import sys

TIERS = ("Frontier", "Capable", "Standard", "Fast")
# "You are" where a sentence starts: the text's start, a line's start after
# indentation, or after a sentence's end (. ! ? :) and whitespace.
_OPEN = re.compile(r"(?:\A|(?<=\n)|(?<=[.!?:]\s))[ \t]*(?:[-*>][ \t]+)?You are\b")
_UNIT = re.compile(r"\b(Frontier|Capable|Standard|Fast) tier,\s*(?:[a-z-]+ effort|no effort axis)\b")


def parentheticals(text, at):
    """The parentheticals of the sentence that starts at <at>: it ends at a
    `.`, `!` or `?` outside any parenthesis that ends a word (whitespace or
    the text's end follows), at a blank line outside any parenthesis, or at
    the text's end. No length bounds it (pre-PR r1 finding 2: a 1,200-character
    cut once read a declaration whose parenthetical closed past it as none,
    so both launch checks passed a seat)."""
    out, depth, start, i = [], 0, None, at
    end = len(text)
    while i < end:
        c = text[i]
        if c == "(":
            if depth == 0:
                start = i + 1
            depth += 1
        elif c == ")" and depth:
            depth -= 1
            if depth == 0:
                out.append(text[start:i])
        elif depth == 0 and (c in ".!?" and (i + 1 == len(text) or text[i + 1].isspace())
                             or text.startswith("\n\n", i) or re.match(r"\n[ \t]*\n", text[i:i + 40])):
            break
        i += 1
    return out


def declared_tiers(prompt):
    """Every tier the prompt's `You are …` declarations name, in order, each once."""
    text = prompt if isinstance(prompt, str) else ""
    out = []
    for m in _OPEN.finditer(text):
        for par in parentheticals(text, m.end()):
            for u in _UNIT.finditer(re.sub(r"\s+", " ", par)):
                if u.group(1) not in out:
                    out.append(u.group(1))
    return out


def seat_tiers(prompt):
    """The declared tiers that make the prompt a seat: every one but Fast."""
    return [t for t in declared_tiers(prompt) if t != "Fast"]


def main(argv):
    if argv != ["tiers"]:
        print("usage: seat_declaration.py tiers (stdin: the prompt)", file=sys.stderr)
        return 2
    try:
        prompt = sys.stdin.buffer.read().decode("utf-8")
    except UnicodeDecodeError:
        print("seat_declaration: the prompt is not UTF-8", file=sys.stderr)
        return 2
    print(",".join(seat_tiers(prompt)) or "none")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
