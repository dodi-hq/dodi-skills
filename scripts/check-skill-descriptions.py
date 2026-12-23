#!/usr/bin/env python3
"""Description and frontmatter check (KPR-791, spec section 4).

Each `<skills-root>/<skill>/SKILL.md` frontmatter holds only `name`,
`description` and `model` (the fields every runtime accepts, plus the `model`
pin dodi-dev already uses); `name` matches the directory. The description is
one line of at most 1,024 characters (the tightest limit across the three
runtimes), third person (no first or second person word, no imperative opener),
and says when to use the skill (a `Use ...` or `when` clause).

Continuations are rejected, not parsed: any indented frontmatter line (a wrapped
plain scalar or the body of a `|` / `>` block) is a problem, so the whole
description is always the single physical line the length and person checks see.

Usage: check-skill-descriptions.py <skills-root>
Exit 0 when clean; 1 listing every problem as `path: message`.
"""
import json
import re
import sys
from pathlib import Path

from _skilltree import rel, report

DESCRIPTION_LIMIT = 1024
ALLOWED = {"name", "description", "model"}
PERSON = re.compile(
    r"\b(I|I'm|I'll|I've|we|we're|we'll|our|ours|my|me|you|you're|you'll|your|yours|us)\b",
    re.IGNORECASE)
IMPERATIVE_OPENERS = {
    "add", "assess", "build", "check", "create", "dispatch", "drive", "execute",
    "file", "generate", "implement", "load", "make", "mature", "open", "pick",
    "read", "review", "run", "start", "submit", "verify", "write",
}
WHEN = re.compile(r"\b(Use|when|whenever)\b")


def frontmatter(text):
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return None
    for i in range(1, len(lines)):
        if lines[i].strip() == "---":
            return lines[1:i]
    return None


NON_STRING = re.compile(r"^(~|null|true|false|yes|no|on|off|[-+]?(\d[\d_]*\.?\d*|\.\d+)([eE][-+]?\d+)?|0x[0-9a-fA-F]+|\.inf|\.nan)$",
                        re.IGNORECASE)


def decode_scalar(raw):
    """Decode a one-line YAML scalar to its string value, or return (None, why) when it is not a
    plain string scalar (flow list/mapping, block indicator, anchor/alias/tag, number/bool/null)."""
    if raw == "":
        return "", None
    c = raw[0]
    if c == '"':
        try:
            val, end = json.JSONDecoder().raw_decode(raw)
        except ValueError:
            return None, "an unterminated or unsupported double-quoted scalar"
        rest = raw[end:].strip()
        if rest and not rest.startswith("#"):
            return None, "text after the closing quote"
        return val, None
    if c == "'":
        i, out = 1, []
        while i < len(raw):
            if raw[i] == "'":
                if raw[i + 1:i + 2] == "'":
                    out.append("'")
                    i += 2
                    continue
                rest = raw[i + 1:].strip()
                if rest and not rest.startswith("#"):
                    return None, "text after the closing quote"
                return "".join(out), None
            out.append(raw[i])
            i += 1
        return None, "an unterminated single-quoted scalar"
    if c in "[{":
        return None, "a flow sequence or mapping (the value must be a string)"
    if c in "|>":
        return None, "a block scalar (description must be one non-empty line)"
    if c in "&*!%@`":
        return None, f"an anchor, alias, tag or reserved indicator (`{c}`)"
    if c in "-?:" and (len(raw) == 1 or raw[1] in " \t"):
        return None, f"a block indicator (`{c}`)"
    plain = re.split(r"\s#", raw, maxsplit=1)[0].rstrip()
    if ": " in plain or plain.endswith(":"):
        return None, "a plain scalar containing `: ` (an embedded mapping)"
    if NON_STRING.match(plain):
        return None, "a non-string value (number, boolean or null)"
    return plain, None


def check(root):
    problems = []
    for path in sorted(Path(root).glob("*/SKILL.md")):
        name = rel(root, path)
        fm = frontmatter(path.read_text(encoding="utf-8"))
        if fm is None:
            problems.append(f"{name}: no frontmatter")
            continue
        fields = {}
        for line in fm:
            m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
            if m:
                fields[m.group(1)] = m.group(2).strip()
            elif line.strip() and not line.startswith((" ", "\t")):
                problems.append(f"{name}: unparseable frontmatter line: {line}")
            elif line.strip():
                problems.append(f"{name}: indented frontmatter continuation line is not allowed "
                                f"(keep every field on one line): {line.strip()[:60]}")
        for key in ("name", "description"):
            if key in fields:
                val, why = decode_scalar(fields[key])
                if why:
                    problems.append(f"{name}: `{key}` must be a plain string scalar, not {why}")
                    fields[key] = None
                else:
                    fields[key] = val
        for key in sorted(set(fields) - ALLOWED):
            problems.append(f"{name}: frontmatter field `{key}` is not allowed "
                            f"(only {', '.join(sorted(ALLOWED))})")
        if fields.get("name") != path.parent.name:
            problems.append(f"{name}: frontmatter `name` must be `{path.parent.name}`")
        desc = fields.get("description")
        if "description" in fields and desc is None:
            continue  # already reported as a non-string value
        if not desc:
            problems.append(f"{name}: description must be one non-empty line")
            continue
        if len(desc) > DESCRIPTION_LIMIT:
            problems.append(f"{name}: description is {len(desc)} characters; limit {DESCRIPTION_LIMIT}")
        person = PERSON.search(desc)
        if person:
            problems.append(f"{name}: description is not third person (`{person.group(0)}`)")
        opener = re.match(r"[A-Za-z]+", desc)
        if opener and opener.group(0).lower() in IMPERATIVE_OPENERS:
            problems.append(f"{name}: description opens with an imperative (`{opener.group(0)}`); "
                            "write third person (`Opens ...`) or open with `Use when`")
        if not WHEN.search(desc):
            problems.append(f"{name}: description does not say when to use the skill "
                            "(no `Use ...` or `when` clause)")
    return problems


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    return report("description", check(sys.argv[1]))


if __name__ == "__main__":
    sys.exit(main())
