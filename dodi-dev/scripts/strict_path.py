#!/usr/bin/env python3
"""The strict existence rule (KPR-797 pre-PR r13, class F; r14, class G).

One home for the test five scripts read a path's existence by:
ai-dispatch.sh's short-cut store read, context-size.sh --window-start's
transcript discovery, manifest-append.sh locate, reap-workers.sh's manifest
and cleanup-branch.sh's worktree. Each loads this file from its own
directory, by path.

present(path) is True when <path> exists (os.lstat: a dangling symlink
exists), False when it is provably absent, and raises OSError when that
cannot be decided. Provably absent: the final entry does not exist in a
directory that does (its nearest existing ancestor is a directory). Anything
else raises: an ancestor that does not resolve or is no directory, a
directory that cannot be searched, a missing directory followed by `..`.
An undecidable path is a failed read, never absent, fresh or empty.

A path that does not read as text is undecidable too, before any lookup
(pre-PR r22, finding 2: a router home holding a raw 0xFF byte or U+FFFD,
otherwise absent, answered `fresh`, so `shortcut=native`): its bytes (a str
from the environment or argv holds an undecodable byte as a lone surrogate,
surrogateescape) must be UTF-8, and it holds no U+FFFD (the mark of a byte
lost upstream: it names no file the writer named). Any other valid Unicode
reads.

Decided on the caller's own spelling (pre-PR r14, class G: a path decided in
one spelling and used in another). The walk splits the path exactly as given
(os.path.split never collapses `..`, `.` or a symlink), so every step names
what the caller's own open(), stat() or `git -C` resolves. Never hand it an
os.path.abspath or normpath of a path you then open by its own spelling:
abspath collapses `link/..` by its text while the I/O follows the link first,
so the check and the read named two locations (r13's inlined copies answered
`fresh`, "no manifest" and "no worktree" for a store, a manifest and a
worktree that existed).
"""
import os
import stat


def _failed(path, err):
    return OSError("%s: %s" % (path, err.strerror or err))


def readable(path):
    """<path> when it reads as text (UTF-8 bytes, no U+FFFD); else OSError."""
    try:
        text = os.fsencode(path).decode("utf-8")
    except (UnicodeError, TypeError):
        raise OSError("%r: not a path that reads (not UTF-8)" % (path,)) from None
    if "\ufffd" in text:
        raise OSError("%r: not a path that reads (holds U+FFFD)" % (path,))
    return path


def present(path):
    """True when <path> exists, False when it is provably absent; OSError
    when that cannot be decided (see the module docstring)."""
    readable(path)
    try:
        os.lstat(path)
        return True
    except FileNotFoundError:
        pass
    except OSError as err:
        raise _failed(path, err) from None
    head, tail = os.path.split(path)
    if not tail:
        # A trailing slash: `<head>/` names <head> as a directory, absent
        # exactly when <head> is. A present <head> whose `/` form does not
        # exist is a symlink that does not resolve.
        if not head or head == path or present(head):
            raise OSError("%s: cannot be read" % path)
        return False
    if tail == os.pardir:
        # `<head>/..` with no entry: <head> does not resolve, so which
        # directory `..` names is undecided (its text alone would read it as
        # <head>'s parent, a directory the I/O never opens).
        raise OSError("%s: cannot be read (`..` after a directory that does not resolve)" % path)
    head = head or os.curdir
    if tail == os.curdir:
        # `<head>/.` is absent exactly when <head> is; a present <head> is a
        # symlink that does not resolve.
        if present(head):
            raise OSError("%s: cannot be read" % path)
        return False
    if present(head):
        try:
            is_dir = stat.S_ISDIR(os.stat(head).st_mode)
        except OSError as err:
            raise _failed(head, err) from None
        if not is_dir:
            raise OSError("%s: not a directory" % head)
    return False
