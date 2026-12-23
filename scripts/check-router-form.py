#!/usr/bin/env python3
"""Router-form check (KPR-791, spec section 5 Structure checks).

A router SKILL.md holds, in this order: the contract, the standing rules
(first after the contract), its phase table (phased) or mode table (mode), and
the absent-mod instruction. A phased router's phase table must also agree with
`phase.sh get`'s phase-to-file mapping and cover every phase `phase.sh phases`
lists (spec review Rec 2).

Usage: check-router-form.py <phased|mode> <skill-dir> <plugin-root>
Exit 0 when the router is well formed; 1 naming every missing part.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PHASE_PATH = re.compile(r"phases/[A-Za-z0-9._-]+\.md")
LINK = re.compile(r"\[[^\]]*\]\(([^)]*)\)")
ANY_PATH = re.compile(r"[A-Za-z0-9._/-]+\.md")


def sections(text):
    """Return [(heading, body)] for every `## ` section, in file order."""
    out, head, buf = [], None, []
    for line in text.splitlines():
        if line.startswith("## "):
            if head is not None:
                out.append((head, "\n".join(buf)))
            head, buf = line[3:].strip(), []
        elif head is not None:
            buf.append(line)
    if head is not None:
        out.append((head, "\n".join(buf)))
    return out


def table_header(body):
    """The header cells of the first table in `body`, or []."""
    for line in body.splitlines():
        line = line.strip()
        if line.startswith("|"):
            return [c.strip().lower() for c in line.strip("|").split("|")]
    return []


def table_rows(body):
    rows = []
    for line in body.splitlines():
        line = line.strip()
        if not line.startswith("|"):
            continue
        cells = [c.strip() for c in line.strip("|").split("|")]
        if all(re.fullmatch(r":?-{3,}:?", c) for c in cells if c):
            continue
        rows.append(cells)
    return rows[1:]  # drop the header row


def phase_sh_file(plugin_root, skill, phase, home):
    """Ask the real phase.sh which file it maps `phase` to; None if rejected."""
    script = os.path.join(plugin_root, "scripts", "phase.sh")
    env = dict(os.environ, KPR_PHASE_HOME=home)
    key = "router-form-check"
    subprocess.run(["bash", script, "clear", key], env=env, capture_output=True)
    st = subprocess.run(["bash", script, "set", key, skill, phase], env=env,
                        capture_output=True, text=True)
    if st.returncode != 0:
        return None
    got = subprocess.run(["bash", script, "get", key], env=env,
                         capture_output=True, text=True)
    subprocess.run(["bash", script, "clear", key], env=env, capture_output=True)
    for line in got.stdout.splitlines():
        if line.startswith("file="):
            return line[5:]
    return None


def phase_inventory(plugin_root, skill):
    """The canonical phase list, asked of phase.sh itself; None if it fails."""
    script = os.path.join(plugin_root, "scripts", "phase.sh")
    got = subprocess.run(["bash", script, "phases", skill],
                         capture_output=True, text=True)
    if got.returncode != 0:
        return None
    return [ln.strip() for ln in got.stdout.splitlines() if ln.strip()]


def check(kind, skill_dir, plugin_root):
    problems = []
    skill = os.path.basename(os.path.normpath(skill_dir))
    md = Path(skill_dir) / "SKILL.md"
    if not md.is_file():
        return [f"{md}: missing"]
    secs = sections(md.read_text(encoding="utf-8"))
    heads = [h for h, _ in secs]
    bodies = dict(secs)

    table_head = "Phase table" if kind == "phased" else "Mode table"
    if "Contract" not in heads:
        problems.append("missing contract (a `## Contract` section)")
    if "Standing rules" not in heads:
        problems.append("missing standing rules (a `## Standing rules` section)")
    elif "Contract" in heads:
        c, r = heads.index("Contract"), heads.index("Standing rules")
        if r != c + 1:
            problems.append("standing rules not placed first after the contract "
                            f"(`## {heads[c + 1]}` comes between them)" if r > c else
                            "standing rules placed before the contract")
    if table_head not in heads:
        problems.append(f"missing {table_head.lower()} (a `## {table_head}` section)")
    else:
        for before in ("Contract", "Standing rules"):
            if before in heads and heads.index(table_head) < heads.index(before):
                problems.append(f"{table_head.lower()} placed before the {before.lower()}")
    absent = [h for h in heads if h.lower().startswith("without the adapter")]
    if not absent:
        problems.append("missing absent-mod instruction "
                        "(a `## Without the adapter` section)")
    else:
        for before in ("Contract", "Standing rules", table_head):
            if before in heads and heads.index(absent[0]) < heads.index(before):
                problems.append(f"absent-mod instruction placed before the {before.lower()}")
        body = bodies[absent[0]]
        if kind == "phased":
            for need in ("phase.sh get", "keepur-phase-brief", "no record"):
                if need not in body:
                    problems.append(f"absent-mod instruction does not mention `{need}`")
        elif "mode table" not in body.lower():
            problems.append("absent-mod instruction does not point at the mode table")

    if table_head in heads:
        rows = table_rows(bodies[table_head])
        if not rows:
            problems.append(f"{table_head.lower()} has no rows")
        if kind == "mode":
            for cells in rows:
                # A link counts as its target: `[text](../x/y.md)` names `../x/y.md`.
                cell_text = LINK.sub(r"\1", " ".join(cells[1:]))
                refs = sorted(set(ANY_PATH.findall(cell_text)))
                if not refs:
                    problems.append(f"mode table row names no file: {cells[0] if cells else ''}")
                for ref in refs:
                    if not (Path(skill_dir) / ref).is_file():
                        problems.append(f"mode table names a missing file: {ref}")
        else:
            table = {}
            # The File column names the phase's own file; other columns (such
            # as "Also read") may list further required reads (KPR-809).
            header = table_header(bodies[table_head])
            fcol = header.index("file") if "file" in header else 1
            for cells in rows:
                ids = re.findall(r"`([a-z][a-z0-9-]*)`", cells[0]) if cells else []
                refs = sorted(set(PHASE_PATH.findall(cells[fcol] if len(cells) > fcol else "")))
                if len(ids) != 1 or len(refs) != 1:
                    problems.append("phase table row needs one `phase` id and one phases/<id>.md file: "
                                    + " | ".join(cells))
                    continue
                table[ids[0]] = refs[0]
            home = tempfile.mkdtemp(prefix="router-form-")
            os.chmod(home, 0o700)
            try:
                on_disk = {p.stem for p in (Path(skill_dir) / "phases").glob("*.md")}
                canon = phase_inventory(plugin_root, skill)
                if canon is None:
                    problems.append(f"phase.sh lists no phases for `{skill}`")
                    canon = []
                for phase in canon:
                    if phase not in table:
                        problems.append(f"phase.sh phase `{phase}` is missing from the phase table")
                    if not (Path(skill_dir) / "phases" / f"{phase}.md").is_file():
                        problems.append(f"phase.sh phase `{phase}` has no file phases/{phase}.md")
                for phase in sorted(set(table) | on_disk):
                    want = phase_sh_file(plugin_root, skill, phase, home)
                    if phase not in table:
                        if phase in on_disk:
                            problems.append(f"phase file phases/{phase}.md is not in the phase table")
                        continue
                    if want is None:
                        problems.append(f"phase table names `{phase}`, which phase.sh rejects")
                    elif want != f"skills/{skill}/{table[phase]}":
                        problems.append(f"phase table maps `{phase}` to {table[phase]}, "
                                        f"phase.sh get says {want}")
                    if not (Path(skill_dir) / table[phase]).is_file():
                        problems.append(f"phase table names a missing file: {table[phase]}")
            finally:
                shutil.rmtree(home, ignore_errors=True)
    return problems


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in ("phased", "mode"):
        print(__doc__, file=sys.stderr)
        return 2
    problems = check(sys.argv[1], sys.argv[2], sys.argv[3])
    for p in problems:
        print(f"router form ({sys.argv[2]}): {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
