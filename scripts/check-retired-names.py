#!/usr/bin/env python3
"""Retired-name check (KPR-1078, spec section 3.10).

A retired product is named nowhere in the living dev skills. This check reads
every file under <root> (the repository root) except those under the
top-level `docs/` directory, which holds dated history and stays as written. A
file fails when its path or any line of its text names the retired product, in
any case: that covers a `services/<name>/` path, a `<NAME>_` variable and a
plain word alike.

The name is assembled from fragments, here and in the check's own test, so
neither file names it. They are the only files where it may be assembled; the
name built from fragments anywhere else is a review finding.

Nothing is skipped silently. A check that could not read something it was
asked to cover has not shown the tree clean, so it fails: an unreadable root, a
directory it cannot list, a file it cannot open or read, a symlink (never
followed, so what it points at is never scanned), and anything that is neither
a regular file nor a directory. Text is read as bytes and a NUL byte is
dropped before lines are split, so a UTF-16 file names it too. A line is a
physical one: it ends at CRLF, CR or LF only, so the reported line is the one
a text editor shows.

Usage: check-retired-names.py <root>
Exit 0 when the tree is clean; 1 listing each hit as `path: ...` or
`path:line: ...` (remove the mention); 2 on a usage error; 3 when something
could not be read or was not scanned (listed as `path: unreadable ...`; fix the
tree or its permissions, then run it again). Hits and read failures are all
listed in one run; exit 3 wins over exit 1.
"""
import os
import re
import stat
import sys

_WORD = "".join(("flo", "rist"))
NAME = re.compile(_WORD, re.IGNORECASE)
NAME_BYTES = re.compile(_WORD.encode("ascii"), re.IGNORECASE)  # ASCII-only case folding
# A physical line ends at CRLF, a lone CR or a lone LF: never at a Unicode separator
# (U+0085, U+2028, VT, FF, FS..RS), which str.splitlines would also split on.
LINE_END = re.compile(rb"\r\n|\r|\n")
HISTORY = "docs"  # the one exempt directory, at the top of <root>
REPOSITORY = ".git"  # git's own store when <root> is the repository root: not part of the tree


def show(rel):
    """A path safe to print on one line: control characters and undecodable bytes escaped."""
    out = rel.encode("utf-8", "backslashreplace").decode("ascii", "backslashreplace")
    return "".join(c if c.isprintable() else repr(c)[1:-1] for c in out)


def hits(root):
    """(hits, unread): each a list of `path...` lines."""
    found, unread = [], []

    def refuse(rel, why):
        unread.append("%s: unreadable (%s)" % (show(rel), why))

    def walk_error(e):  # os.walk's default is to ignore a directory it cannot list
        rel = os.path.relpath(e.filename, root) if e.filename else "."
        refuse(rel, e.strerror or "cannot list")

    try:
        os.listdir(root)
    except OSError as e:
        refuse(".", e.strerror or "cannot list")
        return found, unread
    for top, dirs, files in os.walk(root, onerror=walk_error):
        if top == root and HISTORY in dirs:
            dirs.remove(HISTORY)
        if top == root and REPOSITORY in dirs:
            dirs.remove(REPOSITORY)
        dirs.sort()
        for d in dirs:  # os.walk lists a symlinked directory but never enters it
            if os.path.islink(os.path.join(top, d)):
                refuse(os.path.relpath(os.path.join(top, d), root), "a symlinked directory is not followed")
        for name in sorted(files):
            path = os.path.join(top, name)
            rel = os.path.relpath(path, root)
            if NAME.search(rel):
                found.append("%s: the path names it" % show(rel))
            try:
                mode = os.lstat(path).st_mode
                if stat.S_ISLNK(mode):
                    refuse(rel, "a symlink is not followed")
                    continue
                if not stat.S_ISREG(mode):
                    refuse(rel, "not a regular file")
                    continue
                with open(path, "rb") as f:
                    data = f.read()
            except OSError as e:
                refuse(rel, e.strerror or "cannot read")
                continue
            # NULs go first, so UTF-16 text reads as ASCII and its CRLF stays one line end.
            for n, line in enumerate(LINE_END.split(data.replace(b"\x00", b"")), 1):
                if NAME_BYTES.search(line):
                    found.append("%s:%d: names it" % (show(rel), n))
    return found, unread


def main(argv):
    if len(argv) != 1 or not os.path.isdir(argv[0]):
        print("usage: check-retired-names.py <root>", file=sys.stderr)
        return 2
    found, unread = hits(argv[0])
    if found:
        print("a retired name appears under %s (outside %s/); remove the mention:" % (argv[0], HISTORY), file=sys.stderr)
        print("\n".join(found), file=sys.stderr)
    if unread:
        print("the check could not read or scan these under %s, so it cannot call the tree clean:" % argv[0], file=sys.stderr)
        print("\n".join(unread), file=sys.stderr)
        return 3
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
