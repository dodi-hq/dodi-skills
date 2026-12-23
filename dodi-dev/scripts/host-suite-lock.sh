#!/usr/bin/env bash
# The host suite lock (KPR-522 spec § 3.7): one full suite on this host at a
# time. Every full-suite command `verify` and `submit-ticket-pr` run takes this
# lock, and any other taker on the host that follows the same protocol shares
# it; the protocol is pinned by dodi-dev/scripts/tests/test-host-suite-lock.sh.
#
# Usage:
#   host-suite-lock.sh run [--] <command> [args...]
#       Take the lock (the wait rule below), run the command as the leader of
#       its OWN process group, release, and exit with the command's own exit
#       code (128+N for a command killed by signal N). Not taken: exit 75,
#       naming the owner on stderr; the command never runs. The command is
#       an executable (not a shell builtin); wrap a pipeline in `bash -c`.
#       Its stdin is inherited, but it is not the terminal's foreground
#       group: a suite must not read the terminal.
#       The lock is released only once the command's whole process group is
#       seen gone: when the command ends with members of its group still
#       running, or the run is signalled (INT, TERM, HUP), the group is sent
#       that signal (TERM for stragglers) and waited on, bounded by
#       KEEPUR_HOST_SUITE_LOCK_STOP_MS; a group still running after it KEEPS
#       the lock held (its suite is still running) and the run says so — the
#       operator checks the host, then runs `break`. A process that leaves the
#       group (setsid, setpgid) is not followed.
#   host-suite-lock.sh status
#       Print `free`, or `held <live|dead|unknown>: <detail>` and the owner
#       file, then, when anyone is queued, the queue next-first. Read-only.
#       Exit 0.
#   host-suite-lock.sh break
#       Operator only, after checking the host. Breaks are SERIALIZED behind
#       the break mutex `<path>.breaking` (an atomic `mkdir`, holding its own
#       owner.json in the same five-field format, holder
#       `host-suite-lock.sh break:$USER`): a break first takes it, and when it
#       is already held refuses AT ONCE (exit 2) naming its holder - a break
#       never waits on the mutex and never breaks it. A breaker that crashed
#       leaves it behind: the operator checks the host and removes
#       `<path>.breaking` by hand (the refusal says so). Holding it, break
#       judges the lock (after the 1 s settle when it has no owner file) and
#       acts by ONE rule per judgment (KPR-758 review round 5):
#         - a LIVE owner: refused, exit 2.
#         - NO owner file (an owner-less directory): never renamed or
#           detached; removed ONLY by a single rmdir(path), which is atomic
#           and fails (ENOTEMPTY/EEXIST) once anything is linked in - so when
#           a taker published after the judgment, the rmdir fails and break
#           refuses (exit 2) saying an owner just appeared; that lock is
#           untouched. A directory holding other files is refused.
#         - an owner that reads DEAD: the owner is read ONCE, printed, and
#           bound to: the directory is renamed to a unique sibling tombstone
#           `<path>.broken.<pid>.<rand>`, and only when the tombstone is the
#           very directory and owner it printed are its files removed;
#           anything else is renamed back and refused, exit 2 - a break never
#           removes a lock it did not print. The detach is safe because no
#           taker can be inside that directory: it exists, so a new taker's
#           mkdir fails, and a link into it fails EEXIST on the published
#           owner.json - its only owner is the dead one.
#         - a malformed owner file, an owner of another host (unknown), a
#           directory with stray files, or a non-directory path: refused,
#           exit 2, nothing removed - the operator checks the host and, if
#           no suite is running, removes it by hand (`rm -r <path>`; the
#           refusal says so).
#       The mutex is released (owner-checked) on every way out,
#       cleared or refused; INT/TERM/HUP are held off until it is. Because
#       a second break can only judge the lock after taking the mutex, it
#       re-reads it and sees whoever took the lock after the first break
#       cleared it (live: refused) - two breaks never both act on one judged
#       owner. Ordinary takers (`run`) never touch the mutex.
#       Exit 0 when cleared (also when already free); 2 when the path holds
#       anything else.
#
# Env:
#   KEEPUR_HOST_SUITE_LOCK          the lock directory, absolute
#                                   (default $HOME/.keepur/host-suite.lock)
#   KEEPUR_HOST_SUITE_LOCK_WAIT_MS  how long a LIVE owner is waited on
#                                   (default 1800000 = 30 min; 0 = never wait)
#   KEEPUR_HOST_SUITE_LOCK_POLL_MS  how often a waiter re-reads (default 5000)
#   KEEPUR_HOST_SUITE_LOCK_STOP_MS  how long `run` waits, after signalling
#                                   the command's group, to see it gone
#                                   before it keeps the lock (default 30000)
#   KEEPUR_HOST_SUITE_LOCK_HOLDER   the owner's holder (default
#                                   host-suite-lock.sh:$USER)
#
# The protocol (identical on both sides):
#   take    = atomic `mkdir` of the lock directory (exists = held), then
#             the owner record PUBLISHED, never overwritten (KPR-758 review
#             round 4): written complete to `<path>.owner.<pid>.<rand>.tmp`
#             BESIDE the lock directory, hard-linked to `<lock>/owner.json`
#             (link(2) fails EEXIST when an owner.json is already there, so a
#             publication can never clobber another owner's), then the
#             temporary unlinked. The take is BOUND to the directory it made:
#             its dev/ino is read (lstat) right after the mkdir, and after the
#             link the path is lstat-ed again and owner.json read back. The
#             take counts only when the link succeeded, the dev/ino is the
#             same and the read-back is byte-identical to its own record;
#             otherwise it is ABANDONED - refused (exit 75), the command never
#             runs. A taker whose directory vanished before it published
#             (link ENOENT) left nothing behind and just retries the take.
#             No flock (absent on macOS), no advisory file locks.
#   mutual exclusion: a take COUNTS only once its owner.json is linked into
#             the directory it made and read back there. Two facts carry it:
#             (1) at most ONE owner.json is ever published into any one
#             directory (link fails EEXIST), and none is replaced; (2) a
#             directory holding a published owner leaves the path only by its
#             owner's own release or by `break`, and `break` refuses a live
#             owner. The only removal of a directory with NO owner is break's
#             single rmdir(path) (and a taker's own abandon cleanup, also
#             rmdir): rmdir is atomic against the link, so it either removes
#             an EMPTY directory - in which no take counts yet; the taker's
#             link then meets ENOENT and it retries, or it resumes into a
#             directory another taker made and (1) aborts one of them - or it
#             fails because the owner is already linked in, and the directory
#             stays. `break` never renames an owner-less directory (KPR-758
#             review round 5: a detach there could carry off a taker that
#             publishes after the judgment and starts its suite, freeing the
#             path for another). It renames only a directory whose published
#             owner reads dead, which no taker can enter (its mkdir fails,
#             its link fails EEXIST). So a counted take's directory stays at
#             the path while its owner lives, and a second take can count
#             only by publishing into that same directory - which (1) forbids.
#   abandon = cleanup removes only what is provably the take's own: its
#             temporary (a unique name), and its own still-EMPTY directory
#             (same dev/ino; rmdir removes only an empty directory, so it can
#             never remove a published owner). An owner record a take
#             published into a directory that proved not to be its own is
#             LEFT where it is - never unlinked by path, which could not be
#             bound to it - and that directory is never removed: it reads as
#             that take's owner and needs the operator (`break` once it reads
#             dead). That
#             fails safe: no two suites run. (A temporary left by a taker
#             killed between write and unlink is inert litter beside the
#             lock; nothing reads it.)
#   owner   = exactly { pid, holder, startedAt, host, command }: pid a positive
#             integer (the `run` process itself), the three strings non-empty,
#             startedAt UTC `YYYY-MM-DDTHH:MM:SS.mmmZ`. The record is unique per
#             acquisition: a take is one per `run` process (its own
#             pid).
#   live    = owner host is this host, its pid runs (EPERM counts) and did not
#             start after startedAt (+1 s; `ps -o lstart=`); dead = not
#             running or a later process (pid reuse); unknown = no owner file
#             after a 1 s settle, a malformed one, a non-directory path, or
#             another host.
#   queue   = `run` serves its waiters in arrival order (KPR-999). Each run
#             joins the sibling directory `<path>.queue` before its first take,
#             with a ticket holding its own owner record: written complete
#             beside the queue, renamed in as `<seq>.<pid>.<rand>.ticket`, seq
#             one past the highest in the queue (a sequence, so no clock is
#             read). A ticket visible when a run reads the queue therefore has
#             a lower seq than that run's, so it is served first, always. Two
#             runs that overlap (neither saw the other) can tie on seq; the
#             name breaks the tie, either order being right, and if both ever
#             read as head the mkdir picks one. A ticket never moves once
#             published. Only the head may try the take, and it holds its ticket
#             until its owner is published. A run that releases and runs again
#             is a new arrival, behind everyone already queued, even with the
#             lock free. A ticket ahead of a run that reads dead by the owner
#             rule below is removed by that run (the name is unique, so that
#             can never remove another ticket); a ticket that cannot be judged
#             (malformed, another host) is passed over and left for the
#             operator, shown by `status`. The queue only ORDERS takers: the
#             mkdir above stays the only mutual exclusion, so a queue that
#             cannot be written degrades to an unqueued take and never blocks
#             one. The wait bound covers the whole wait, queue included; a run
#             whose turn does not come in it exits 75, and any way out leaves
#             the queue (the directory goes when empty, by rmdir, which an
#             arrival's rename either precedes or retries after). `break` never
#             touches the queue. A taker that does not queue can still
#             land between two handoffs, as can a run started before this
#             change.
#   NEVER broken automatically: a live owner is waited on (bounded); a dead
#   or unknown owner is not waited on and refuses at once — a dead pid does
#   not prove its suite stopped. Only the holder's release or `break` clears
#   it. Release is owner-checked (all five fields) and runs once per take:
#   the directory is renamed to a sibling tombstone `<path>.released.<pid>.<rand>`
#   only when the owner file is ours, re-checked inside it, then removed; a
#   tombstone that is not ours is renamed back AT ONCE (only while the path
#   reads free), and when it cannot be, that is a lock-protocol violation,
#   reported loudly, with nothing deleted.
#   The residual guarantee: a live holder's lock leaves the path only by its
#   own release or by `break`, `break` refuses a live owner, and breaks are
#   serialized (the break mutex) so no break acts on a judgment another
#   break's clear has made stale. So a release
#   can only displace someone else's lock (for the instant between its rename
#   and its rename back) if an operator removed a LIVE holder's lock by hand,
#   which `break` refuses — and it never deletes it.
#
# Exit: run → the command's exit code, 75 lock not taken, 2 usage/error;
#       status/break → 0, 2 error or refusal.
set -euo pipefail

usage() {
  echo "usage: host-suite-lock.sh run [--] <command> [args...] | status | break" >&2
  exit 2
}

# The protocol's core, in python3 (JSON, mkdir/rename, the liveness probe).
# Subcommands: run <command> [args...] | status | break
HSL_PY='
import errno, json, os, re, signal, socket, stat, subprocess, sys, time
from datetime import datetime, timezone

OWNER = "owner.json"
OWNER_TMP_INFIX = ".owner."
TOMB_INFIX = ".released."
BROKEN_INFIX = ".broken."
BREAK_MUTEX_SUFFIX = ".breaking"
MUTEX_DONE_INFIX = ".done."
QUEUE_SUFFIX = ".queue"
TICKET_NAME = re.compile(r"^(\d+)\.\d+\.[0-9a-f]+\.ticket$")
KEYS = ["command", "holder", "host", "pid", "startedAt"]
STARTED_AT = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$")
SETTLE_S = 1.0
SLACK_S = 1.0

def fail(msg):
    print("host-suite-lock: " + msg, file=sys.stderr)
    sys.exit(2)

def lock_path():
    p = os.environ.get("KEEPUR_HOST_SUITE_LOCK", "")
    if p:
        if not os.path.isabs(p):
            fail("KEEPUR_HOST_SUITE_LOCK must be an absolute path (got %s)" % json.dumps(p))
        return p
    home = os.environ.get("HOME", "")
    if not home or not os.path.isabs(home):
        fail("KEEPUR_HOST_SUITE_LOCK is unset and HOME is not an absolute path: the host suite lock has no path")
    return os.path.join(home, ".keepur", "host-suite.lock")

def int_env(name, default):
    v = os.environ.get(name, "")
    if v == "":
        return default
    if not re.match(r"^\d+$", v):
        fail("%s must be a non-negative integer of milliseconds (got %s)" % (name, json.dumps(v)))
    return int(v)

def parse_owner(text):
    try:
        d = json.loads(text)
    except ValueError:
        return None, "the owner file is not JSON"
    if not isinstance(d, dict):
        return None, "the owner file is not a JSON object"
    keys = sorted(d.keys())
    if keys != KEYS:
        return None, "the owner file keys are %s, not exactly %s" % (json.dumps(keys), json.dumps(KEYS))
    pid = d["pid"]
    if isinstance(pid, bool) or not isinstance(pid, int) or pid <= 0:
        return None, "the owner file pid is not a positive integer"
    for k in ("holder", "host", "command"):
        if not isinstance(d[k], str) or d[k] == "":
            return None, "the owner file %s is not a non-empty string" % k
    s = d["startedAt"]
    if not isinstance(s, str) or not STARTED_AT.match(s):
        return None, "the owner file startedAt is not a UTC YYYY-MM-DDTHH:MM:SS.mmmZ time"
    try:
        datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%fZ")
    except ValueError:
        return None, "the owner file startedAt is not a UTC YYYY-MM-DDTHH:MM:SS.mmmZ time"
    return d, None

def started_epoch(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=timezone.utc).timestamp()

def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True

def proc_start(pid):
    try:
        out = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True,
                             env=dict(os.environ, LC_ALL="C"), timeout=10)
    except Exception:
        return None
    s = out.stdout.strip()
    if out.returncode != 0 or not s:
        return None
    try:
        return time.mktime(time.strptime(s, "%a %b %d %H:%M:%S %Y"))
    except ValueError:
        return None

def liveness(owner):
    here = socket.gethostname()
    if owner["host"] != here:
        return "unknown", "its host %s is not this host %s, so its pid cannot be probed" % (owner["host"], here)
    pid = owner["pid"]
    if not alive(pid):
        return "dead", "its pid %d is not running" % pid
    st = proc_start(pid)
    if st is not None and st > started_epoch(owner["startedAt"]) + SLACK_S:
        at = datetime.fromtimestamp(st, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        return "dead", "its pid %d is running but started %s, after the lock was taken (%s) - the pid was reused" % (pid, at, owner["startedAt"])
    if st is None:
        return "live", "its pid %d is running (its start time could not be read)" % pid
    return "live", "its pid %d is running" % pid

def inspect(path):
    settled = False
    while True:
        try:
            with open(os.path.join(path, OWNER)) as f:
                text = f.read()
        except NotADirectoryError:
            return {"kind": "held", "owner": None, "liveness": "unknown", "detail": "the lock path %s exists but is not a directory" % path}
        except FileNotFoundError:
            if not os.path.lexists(path):
                return {"kind": "free"}
            if not settled:
                settled = True
                time.sleep(SETTLE_S)
                continue
            return {"kind": "held", "owner": None, "liveness": "unknown",
                    "detail": "the lock directory %s has no %s (a taker died before writing it, or a break stopped half-way)" % (path, OWNER)}
        owner, problem = parse_owner(text)
        if owner is None:
            return {"kind": "held", "owner": None, "liveness": "unknown", "detail": problem}
        live, detail = liveness(owner)
        return {"kind": "held", "owner": owner, "liveness": live, "detail": detail}

def describe(owner):
    if owner is None:
        return "an owner whose owner file cannot be read"
    return "pid %d (holder %s, host %s, since %s, running %s)" % (owner["pid"], owner["holder"], owner["host"], owner["startedAt"], json.dumps(owner["command"]))

def owner_text(owner):
    return json.dumps({k: owner[k] for k in ("pid", "holder", "startedAt", "host", "command")}, indent=2) + "\n"

class Abandoned(Exception):
    """A take that made its directory but could not bind its own owner record
    to it (the protocol header: mutual exclusion). Not taken; the command must
    not run."""

def same_dir(a, b):
    return a is not None and b is not None and (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino)

def drop_own_empty_dir(path, made):
    # Only the take\x27s own directory (its dev/ino), and only while empty:
    # rmdir never removes a published owner.
    try:
        if same_dir(os.lstat(path), made):
            os.rmdir(path)
    except OSError:
        pass

def try_take(path, owner):
    """True when taken; False when held, or when the directory this take made
    vanished before its owner was published (nothing of the take is left - a
    retry is safe). Raises Abandoned when the owner could not be bound to the
    directory this take made."""
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    try:
        os.mkdir(path, 0o700)
    except FileExistsError:
        return False
    try:
        made = os.lstat(path)
    except FileNotFoundError:
        return False
    text = owner_text(owner)
    tmp = "%s%s%d.%s.tmp" % (path, OWNER_TMP_INFIX, owner["pid"], os.urandom(6).hex())
    try:
        try:
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w") as f:
                f.write(text)
        except BaseException:
            drop_own_empty_dir(path, made)
            raise
        try:
            os.link(tmp, os.path.join(path, OWNER))
        except FileExistsError:
            raise Abandoned("the lock directory this take made was cleared and taken again before its owner could be published (another owner\x27s %s is in it); this take was abandoned and published nothing" % OWNER)
        except FileNotFoundError:
            drop_own_empty_dir(path, made)
            return False
        except BaseException:
            drop_own_empty_dir(path, made)
            raise
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    back = raw_owner(path)
    try:
        now = os.lstat(path)
    except OSError:
        now = None
    if not same_dir(now, made) or back != text:
        raise Abandoned("this take\x27s owner was published into a lock directory it did not make (its own was cleared, and the path taken again, while it paused); this take was abandoned and its owner record is left there - it is not provably this take\x27s to remove: check the host, then run host-suite-lock.sh break")
    return True

def queue_dir(path):
    return path + QUEUE_SUFFIX

def queued(q):
    # Ticket names, next first: by sequence, a tie by name. Nothing else in
    # the directory is a ticket. No directory is an empty queue; a directory
    # that cannot be listed raises OSError.
    try:
        names = os.listdir(q)
    except FileNotFoundError:
        return []
    found = []
    for name in names:
        m = TICKET_NAME.match(name)
        if m:
            found.append((int(m.group(1)), name))
    return [name for _, name in sorted(found)]

def publish_ticket(q, owner):
    """Join the queue behind every ticket in it, by one rename of a complete
    record. Returns the ticket name, or None when the queue cannot be written:
    the queue only orders takers, so that run goes on unqueued."""
    tmp = "%s.%d.%s.tmp" % (q, owner["pid"], os.urandom(6).hex())
    try:
        os.makedirs(os.path.dirname(q), mode=0o700, exist_ok=True)
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(owner_text(owner))
        for _ in range(100):
            current = queued(q)
            seq = int(current[-1].split(".")[0]) + 1 if current else 1
            name = "%d.%d.%s.ticket" % (seq, owner["pid"], os.urandom(6).hex())
            try:
                os.mkdir(q, 0o700)
            except FileExistsError:
                pass
            try:
                os.rename(tmp, os.path.join(q, name))
                return name
            except FileNotFoundError:
                continue  # the queue emptied and was removed in between
        print("host-suite-lock: the queue %s kept vanishing; this run is not queued" % q, file=sys.stderr)
    except OSError as e:
        print("host-suite-lock: the queue %s could not be joined (%s); this run is not queued" % (q, e), file=sys.stderr)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    return None

def drop_ticket(q, name):
    try:
        os.unlink(os.path.join(q, name))
    except OSError:
        pass
    try:
        os.rmdir(q)  # atomic: refused while any ticket is in it
    except OSError:
        pass

def read_ticket(q, name):
    """(record, liveness, detail): liveness is the owner rule, or gone when
    the ticket has left, or unknown when it cannot be judged. Whatever sits
    at that name, this never blocks and never raises."""
    try:
        # O_NONBLOCK: an open or read of a FIFO must not hang a waiter
        fd = os.open(os.path.join(q, name), os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    except FileNotFoundError:
        return None, "gone", "the ticket has left the queue"
    except OSError as e:
        return None, "unknown", "the ticket cannot be read (%s)" % e
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None, "unknown", "the ticket is not a regular file"
        chunks = []
        while True:
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            chunks.append(chunk)
        record, problem = parse_owner(b"".join(chunks).decode("utf-8"))
        if record is None:
            return None, "unknown", problem
        live, detail = liveness(record)
        return record, live, detail
    except (OSError, ValueError, RecursionError, OverflowError) as e:
        return None, "unknown", "the ticket cannot be judged (%s)" % e
    finally:
        os.close(fd)

def waiting_ahead(q, mine):
    """(present, next, count): whether this run\x27s ticket is still queued, the
    first live ticket ahead of it (None = this run is the head), and how many
    tickets are ahead from that one on; None when the queue cannot be listed.
    Removes dead tickets it meets; stops at the first live one, so one poll
    probes one ticket."""
    try:
        names = queued(q)
    except OSError:
        return None
    if mine not in names:
        return False, None, 0
    ahead = names[:names.index(mine)]
    for i, name in enumerate(ahead):
        record, live, detail = read_ticket(q, name)
        if live == "live":
            return True, record, len(ahead) - i
        if live == "dead":
            print("host-suite-lock: removed the queue ticket of a dead waiter, %s - %s" % (describe(record), detail), file=sys.stderr)
            try:
                os.unlink(os.path.join(q, name))
            except OSError:
                pass
    return True, None, 0

def acquire(pid, command):
    """The owner dict when taken, else the exit code (75 refused, 128+N
    signalled while waiting)."""
    path = lock_path()
    wait_ms = int_env("KEEPUR_HOST_SUITE_LOCK_WAIT_MS", 1800000)
    poll_ms = int_env("KEEPUR_HOST_SUITE_LOCK_POLL_MS", 5000)
    holder = os.environ.get("KEEPUR_HOST_SUITE_LOCK_HOLDER", "") or "host-suite-lock.sh:%s" % (os.environ.get("USER", "") or "unknown")
    now = datetime.now(timezone.utc)
    started = now.strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (now.microsecond // 1000)
    owner = {"pid": pid, "holder": holder, "startedAt": started, "host": socket.gethostname(), "command": command}
    deadline = time.monotonic() + wait_ms / 1000.0
    frees = 0
    announced = None
    q = queue_dir(path)
    ticket = publish_ticket(q, owner)
    try:
        while True:
            if STOP["signal"] is not None:
                return 128 + STOP["signal"]
            nxt, ahead = None, 0
            if ticket is not None:
                place = waiting_ahead(q, ticket)
                if place is not None and not place[0]:
                    print("host-suite-lock: this run\x27s queue ticket was removed from %s; it joins the back of the queue" % q, file=sys.stderr)
                    ticket = publish_ticket(q, owner)
                    place = waiting_ahead(q, ticket) if ticket is not None else None
                if ticket is not None and (place is None or not place[0]):
                    # the queue only orders takers: one that cannot be read
                    # must not hold this run back
                    print("host-suite-lock: the queue %s cannot be read; this run is not queued" % q, file=sys.stderr)
                    drop_ticket(q, ticket)
                    ticket = None
                if ticket is not None:
                    _, nxt, ahead = place
            if nxt is None:
                try:
                    if try_take(path, owner):
                        return owner
                except Abandoned as e:
                    print("host-suite-lock: the host suite lock %s was not taken - %s" % (path, e), file=sys.stderr)
                    return 75
            state = inspect(path)
            if state["kind"] == "free" and nxt is None:
                frees += 1
                if frees > 100:
                    fail("the host suite lock %s refused 100 takes while reading free" % path)
                continue
            frees = 0
            left = deadline - time.monotonic()
            behind = "%d waiter(s) queued ahead of this run (next: %s)" % (ahead, describe(nxt)) if nxt is not None else ""
            if state["kind"] == "free":
                if left <= 0:
                    print("host-suite-lock: the host suite lock %s is free but %s, and its turn did not come within the %d ms wait (KEEPUR_HOST_SUITE_LOCK_WAIT_MS); retry when the host is free" % (path, behind, wait_ms), file=sys.stderr)
                    return 75
                message = behind
                key = json.dumps([None, nxt, ahead], sort_keys=True)
            else:
                who = "the host suite lock %s is held by %s" % (path, describe(state["owner"]))
                if state["liveness"] != "live":
                    print("host-suite-lock: %s - %s; a held lock is never broken automatically (its suite may outlive its owner): check the host, then run host-suite-lock.sh break" % (who, state["detail"]), file=sys.stderr)
                    return 75
                if left <= 0:
                    print("host-suite-lock: %s - %s, and it stayed held through the %d ms wait (KEEPUR_HOST_SUITE_LOCK_WAIT_MS); retry when the host is free" % (who, state["detail"], wait_ms), file=sys.stderr)
                    return 75
                message = "%s (%s)" % (who, state["detail"])
                if behind:
                    message += "; " + behind
                key = json.dumps([state["owner"], nxt, ahead], sort_keys=True)
            if key != announced:
                announced = key
                print("host-suite-lock: waiting up to %d ms - %s" % (wait_ms, message), file=sys.stderr)
            nap(min(poll_ms / 1000.0, left))
            if STOP["signal"] is not None:
                return 128 + STOP["signal"]
    finally:
        # every way out, a take included: a taker holds its ticket until its
        # owner is published, so the next waiter never sees a free lock early
        if ticket is not None:
            drop_ticket(q, ticket)

def read_owner(d):
    try:
        with open(os.path.join(d, OWNER)) as f:
            text = f.read()
    except (FileNotFoundError, NotADirectoryError):
        return None, None
    owner, _ = parse_owner(text)
    return text, owner

def is_mine(owner, mine):
    return owner is not None and all(owner[k] == mine[k] for k in KEYS)

def tombstone(path, infix):
    return "%s%s%d.%s" % (path, infix, os.getpid(), os.urandom(6).hex())

def put_back(tomb, path, what):
    # A tombstone that proved not to be the one judged goes back AT ONCE,
    # closing the window its rename opened - but never over a path that was
    # taken again in between (that taker keeps it): then two owners
    # directories exist, a lock-protocol violation, and nothing is deleted.
    if not os.path.lexists(path):
        try:
            os.rename(tomb, path)
            return
        except OSError:
            pass
    fail("lock-protocol violation: the host suite lock %s changed owner while it was being %s, and it could not be put back because the path was taken in between; that owner\x27s lock directory is left at %s and nothing was deleted - check the host" % (path, what, tomb))

def release(mine):
    # Safe against the path being re-taken between the owner check and the
    # removal: the directory is RENAMED to a unique sibling tombstone (atomic,
    # so the path is free from that instant), the owner re-checked INSIDE the
    # tombstone, and only then removed. A tombstone that is not ours is put
    # back at once (put_back) - never deleted.
    path = lock_path()
    text, owner = read_owner(path)
    if text is None:
        if not os.path.lexists(path):
            return 0
        print("host-suite-lock: not released - %s has no owner file; it is not this run\x27s to remove" % path, file=sys.stderr)
        return 0
    if not is_mine(owner, mine):
        print("host-suite-lock: not released - %s is held by %s, not this run" % (path, describe(owner)), file=sys.stderr)
        return 0
    tomb = tombstone(path, TOMB_INFIX)
    try:
        os.rename(path, tomb)
    except FileNotFoundError:
        return 0
    _, now_owner = read_owner(tomb)
    if not is_mine(now_owner, mine):
        put_back(tomb, path, "released")
        print("host-suite-lock: not released - %s changed owner to %s while it was being released; it was put back" % (path, describe(now_owner)), file=sys.stderr)
        return 0
    try:
        os.unlink(os.path.join(tomb, OWNER))
    except FileNotFoundError:
        pass
    try:
        os.rmdir(tomb)
    except OSError as e:
        if e.errno not in (errno.ENOENT, errno.ENOTEMPTY, errno.EEXIST):
            raise
    return 0

def print_queue(path):
    # Read-only: a dead ticket is shown, and removed only by a waiter behind it.
    q = queue_dir(path)
    rows = []
    try:
        names = queued(q)
    except OSError as e:
        print("the queue %s cannot be read (%s)" % (q, e))
        return
    for name in names:
        record, live, detail = read_ticket(q, name)
        if live != "gone":
            rows.append("%s: %s - %s" % (live, describe(record) if record is not None else "ticket %s" % name, detail))
    if rows:
        print("queued %d, next first:" % len(rows))
        for i, row in enumerate(rows, 1):
            print("  %d. %s" % (i, row))

def status():
    path = lock_path()
    state = inspect(path)
    if state["kind"] == "free":
        print("free")
    else:
        print("held %s: %s" % (state["liveness"], state["detail"]))
        if state["owner"] is not None:
            print(owner_text(state["owner"]), end="")
    print_queue(path)
    return 0

def raw_owner(d):
    try:
        with open(os.path.join(d, OWNER)) as f:
            return f.read()
    except (FileNotFoundError, NotADirectoryError):
        return None

def strays(entries):
    return sorted(e for e in entries if e != OWNER)

def now_started():
    now = datetime.now(timezone.utc)
    return now.strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (now.microsecond // 1000)

def take_break_mutex(path):
    # The break mutex: an atomic mkdir of <path>.breaking with its own owner
    # record. Held by another break -> refused AT ONCE, naming it; never
    # waited on, never broken (a crashed breaker\x27s mutex is removed by hand).
    m = path + BREAK_MUTEX_SUFFIX
    me = {"pid": os.getpid(), "holder": "host-suite-lock.sh break:%s" % (os.environ.get("USER", "") or "unknown"),
          "startedAt": now_started(), "host": socket.gethostname(), "command": "break %s" % path}
    for _ in range(3):
        try:
            if try_take(m, me):
                return me
        except Abandoned as e:
            fail("break refused - the break mutex %s was not taken: %s" % (m, e))
        state = inspect(m)
        if state["kind"] == "free":
            continue  # the other break just released it: try again
        fail("break refused - another break holds the break mutex %s: %s, held %s (%s). A break never waits on the mutex and never breaks it: if that break is still running, let it finish and run status; if it crashed, check the host, remove %s by hand (rm -r %s), then break again" % (m, describe(state["owner"]), state["liveness"], state["detail"], m, m))
    fail("break refused - the break mutex %s kept changing hands; run status, then break again" % m)

def release_break_mutex(path, me):
    # Owner-checked: renamed to a unique tombstone only while its owner is
    # this break, re-checked inside, then removed; one that is not ours is
    # renamed back (while the path reads free) and never deleted.
    m = path + BREAK_MUTEX_SUFFIX
    _, owner = read_owner(m)
    if not is_mine(owner, me):
        print("host-suite-lock: the break mutex %s is no longer this break\x27s (%s); it was left as it is" % (m, describe(owner)), file=sys.stderr)
        return
    tomb = tombstone(m, MUTEX_DONE_INFIX)
    try:
        os.rename(m, tomb)
    except FileNotFoundError:
        return
    _, now_owner = read_owner(tomb)
    if not is_mine(now_owner, me):
        if not os.path.lexists(m):
            try:
                os.rename(tomb, m)
                return
            except OSError:
                pass
        print("host-suite-lock: the break mutex %s changed owner while it was being released; it is left at %s and nothing was deleted - check the host" % (m, tomb), file=sys.stderr)
        return
    try:
        for e in os.listdir(tomb):
            if e == OWNER:
                os.unlink(os.path.join(tomb, e))
        os.rmdir(tomb)
    except OSError as e:
        print("host-suite-lock: the break mutex %s was released to %s but that directory could not be removed (%s); remove it by hand" % (m, tomb, e), file=sys.stderr)

def break_lock():
    # Serialized behind the break mutex, taken first and released on every
    # way out (finally); INT/TERM/HUP are blocked meanwhile and delivered
    # once it is released, so a signal never strands it.
    path = lock_path()
    sigs = {signal.SIGINT, signal.SIGTERM, signal.SIGHUP}
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.pthread_sigmask(signal.SIG_BLOCK, sigs)
    try:
        me = take_break_mutex(path)
        try:
            return break_held(path)
        finally:
            release_break_mutex(path, me)
    finally:
        signal.pthread_sigmask(signal.SIG_UNBLOCK, sigs)

def break_ownerless(path, state):
    # An owner-less directory (KPR-758 review round 5) is NEVER renamed or
    # detached: a taker may be between its mkdir and its link, and once it has
    # linked it has a take that counts. It is removed only by ONE rmdir(path):
    # atomic, and refused (ENOTEMPTY/EEXIST) once anything is in it - a
    # taker\x27s publication is a hard link INTO the directory, so after it the
    # rmdir fails and the break refuses, the new owner\x27s lock untouched.
    # Before it, an empty directory carries no take that counts (a take counts
    # only after its link and read-back), so removing it stops no suite: that
    # taker\x27s link meets ENOENT and it retries.
    try:
        entries = os.listdir(path)
    except FileNotFoundError:
        print("free: nothing to break at %s" % path)
        return 0
    if OWNER in entries:
        fail("the host suite lock %s had no owner when it was judged, and an owner was published into it since (a taker is taking it now); nothing was removed - run status, then break again if it is still stale" % path)
    if entries:
        fail("%s has no owner file but holds %s; nothing was removed - check the host, and if no suite is running remove it by hand (rm -r %s)" % (path, json.dumps(sorted(entries)), path))
    print("breaking the host suite lock %s, held %s by %s (%s)" % (path, state["liveness"], describe(None), state["detail"]))
    try:
        os.rmdir(path)
    except FileNotFoundError:
        print("free: the lock %s was released before it could be broken" % path)
        return 0
    except OSError as e:
        if e.errno in (errno.ENOTEMPTY, errno.EEXIST):
            fail("the host suite lock %s is no longer empty - an owner was published into it after it was judged (a taker is taking it now); nothing was removed - run status, then break again if it is still stale" % path)
        fail("the owner-less lock %s could not be removed (%s); nothing was removed - check the host" % (path, e))
    print("cleared")
    return 0

def break_held(path):
    # Runs holding the break mutex. A live owner is refused outright; an
    # owner-less directory goes to break_ownerless (one rmdir, never a
    # detach); a malformed or foreign-host owner is refused (removed by hand).
    # Only a published owner that reads DEAD is detached, by rename to a unique
    # tombstone: no taker can be inside that directory - it exists, so a new
    # taker\x27s mkdir fails, and a link into it meets the published owner.json
    # (EEXIST) - so its only owner is the dead one. The break reads that owner
    # ONCE and binds to it: the directory (its identity, from lstat before the
    # owner was read) and the exact owner file text; the tombstone is removed
    # only when it is that very directory with that very owner file, anything
    # else is put back and refused.
    if not os.path.lexists(path):
        print("free: nothing to break at %s" % path)
        return 0
    if not os.path.isdir(path) or os.path.islink(path):
        fail("%s is not a lock directory; inspect it and remove it by hand" % path)
    try:
        judged_dir = os.lstat(path)
    except FileNotFoundError:
        print("free: nothing to break at %s" % path)
        return 0
    state = inspect(path)
    if state["kind"] == "free":
        print("free: nothing to break at %s" % path)
        return 0
    if state["liveness"] == "live":
        fail("the host suite lock %s is held by %s - %s; break refuses a LIVE owner (its suite may be running now): wait for it, or stop that process, then break again" % (path, describe(state["owner"]), state["detail"]))
    if state["owner"] is None:
        text = raw_owner(path)
        if text is None:
            if not os.path.lexists(path):
                print("free: the lock %s was released before it could be broken" % path)
                return 0
            if not os.path.isdir(path) or os.path.islink(path):
                fail("%s is not a lock directory; inspect it and remove it by hand" % path)
            return break_ownerless(path, state)
        read, problem = parse_owner(text)
        if read is not None:
            fail("the host suite lock %s had no readable owner when it was judged, and an owner was published into it since (a taker is taking it now); nothing was removed - run status, then break again if it is still stale" % path)
        fail("the host suite lock %s has an owner file break cannot read (%s); break never removes an owner it cannot judge - check the host, and if no suite is running remove it by hand (rm -r %s)" % (path, problem, path))
    if state["liveness"] != "dead":
        fail("the host suite lock %s is held by %s - %s; break removes only an owner it reads dead - check that host, and if no suite is running remove it by hand (rm -r %s)" % (path, describe(state["owner"]), state["detail"], path))
    judged_text = raw_owner(path)
    judged_owner = parse_owner(judged_text)[0] if judged_text is not None else None
    if json.dumps(judged_owner, sort_keys=True) != json.dumps(state["owner"], sort_keys=True):
        fail("the lock %s changed while it was being judged; nothing was removed - run status, then break again if it is still stale" % path)
    try:
        stray = strays(os.listdir(path))
    except FileNotFoundError:
        stray = []
    if stray:
        fail("%s holds %s besides its owner file; nothing was removed - inspect it and remove it by hand" % (path, json.dumps(stray)))
    print("breaking the host suite lock %s, held %s by %s (%s)" % (path, state["liveness"], describe(state["owner"]), state["detail"]))
    if state["owner"] is not None:
        print(owner_text(state["owner"]), end="")
    tomb = tombstone(path, BROKEN_INFIX)
    try:
        os.rename(path, tomb)
    except FileNotFoundError:
        print("free: the lock %s was released before it could be broken" % path)
        return 0
    try:
        now_dir = os.lstat(tomb)
        entries = os.listdir(tomb)
    except OSError:
        now_dir, entries = None, []
    same = (now_dir is not None and (now_dir.st_dev, now_dir.st_ino) == (judged_dir.st_dev, judged_dir.st_ino)
            and raw_owner(tomb) == judged_text and not strays(entries))
    if not same:
        put_back(tomb, path, "broken")
        fail("the lock %s changed while it was being broken (it is no longer the lock printed above); it was put back and nothing was removed - run status, then break again if it is still stale" % path)
    for e in entries:
        try:
            os.unlink(os.path.join(tomb, e))
        except FileNotFoundError:
            pass
    try:
        os.rmdir(tomb)
    except OSError as e:
        fail("the lock %s was detached to %s but that directory could not be removed (%s); the lock itself is free - remove it by hand" % (path, tomb, e))
    print("cleared")
    return 0

# ---- run: the command in its own process group --------------------------

STOP = {"signal": None}

def on_signal(signum, _frame):
    if STOP["signal"] is None:
        STOP["signal"] = signum

def nap(seconds):
    # a sleep a stop signal cuts short (checked every 50 ms)
    until = time.monotonic() + seconds
    while STOP["signal"] is None:
        left = until - time.monotonic()
        if left <= 0:
            return
        time.sleep(min(0.05, left))

def group_running(pgid):
    # Whether any process of the group (or its leader, before its setpgid) is
    # running: zombies are not running. Read from `ps` so a member of another
    # user (EPERM to signal 0) still counts; a `ps` that cannot be read
    # counts as running - a lock is never released on a guess. No process
    # at all with that group id or pid (ESRCH for both) is gone without `ps`.
    absent = 0
    for probe in (lambda: os.killpg(pgid, 0), lambda: os.kill(pgid, 0)):
        try:
            probe()
        except ProcessLookupError:
            absent += 1
        except OSError:
            pass
    if absent == 2:
        return False
    try:
        out = subprocess.run(["ps", "-A", "-o", "pid=,pgid=,stat="], capture_output=True, text=True,
                             env=dict(os.environ, LC_ALL="C"), timeout=10)
    except Exception:
        return True
    if out.returncode != 0:
        return True
    for line in out.stdout.splitlines():
        parts = line.split()
        if len(parts) < 3:
            continue
        try:
            pid, pg = int(parts[0]), int(parts[1])
        except ValueError:
            continue
        if (pg == pgid or pid == pgid) and not parts[2].startswith("Z"):
            return True
    return False

def signal_group(pgid, signum):
    for send in (lambda: os.killpg(pgid, signum), lambda: os.kill(pgid, signum)):
        try:
            send()
        except OSError:
            pass

def stop_group(proc, signum, stop_ms):
    """Signal the command group and wait, bounded, to see it gone; True when
    it was seen gone. The leader is reaped as it goes (never a zombie)."""
    pgid = proc.pid
    proc.poll()
    if not group_running(pgid):
        return True
    signal_group(pgid, signum)
    deadline = time.monotonic() + stop_ms / 1000.0
    while True:
        proc.poll()
        if not group_running(pgid):
            return True
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.05)

def run(argv):
    if argv and argv[0] == "--":
        argv = argv[1:]
    if not argv:
        print("usage: host-suite-lock.sh run [--] <command> [args...] | status | break", file=sys.stderr)
        return 2
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, on_signal)
    stop_ms = int_env("KEEPUR_HOST_SUITE_LOCK_STOP_MS", 30000)
    got = acquire(os.getpid(), " ".join(argv))
    if not isinstance(got, dict):
        return got
    rc = 0
    proc = None
    if STOP["signal"] is None:
        try:
            # its own process-group leader: signalled, waited on and seen gone
            # as a GROUP (a suite tree outlives its leader); the dispositions
            # are the defaults again after the exec
            proc = subprocess.Popen(argv, preexec_fn=os.setpgrp)
        except FileNotFoundError:
            print("host-suite-lock: %s: command not found" % argv[0], file=sys.stderr)
            rc = 127
        except PermissionError:
            print("host-suite-lock: %s: permission denied" % argv[0], file=sys.stderr)
            rc = 126
        except OSError as e:
            print("host-suite-lock: %s: %s" % (argv[0], e), file=sys.stderr)
            rc = 126
    gone = True
    if proc is not None:
        while proc.poll() is None and STOP["signal"] is None:
            time.sleep(0.05)
        if proc.returncode is not None:
            rc = proc.returncode if proc.returncode >= 0 else 128 - proc.returncode
        # the command ended or the run was signalled: its whole group must be
        # gone before the lock is - the signal the run got, TERM for stragglers
        gone = stop_group(proc, STOP["signal"] or signal.SIGTERM, stop_ms)
    if STOP["signal"] is not None:
        rc = 128 + STOP["signal"]
    # one release per take, whatever arrives now: a further signal only sets
    # the (already set) stop and never cuts the release short
    if gone:
        release(got)
    else:
        print("host-suite-lock: the lock %s is KEPT held - the command\x27s process group (pgid %d) is still running %d ms after it was signalled; a suite still running keeps the host\x27s lock: check the host (stop that group), then run host-suite-lock.sh break" % (lock_path(), proc.pid, stop_ms), file=sys.stderr)
    return rc

cmd = sys.argv[1] if len(sys.argv) > 1 else ""
if cmd == "run":
    sys.exit(run(sys.argv[2:]))
if cmd == "status":
    sys.exit(status())
if cmd == "break":
    sys.exit(break_lock())
fail("unknown core command %s" % json.dumps(cmd))
'

core() { python3 -c "$HSL_PY" "$@"; }

sub="${1:-}"
[[ -n "$sub" ]] || usage
shift
case "$sub" in
  # exec: the run is this very process (its pid is the owner's pid)
  run) exec python3 -c "$HSL_PY" run "$@" ;;
  status) (( $# == 0 )) || usage; core status ;;
  break) (( $# == 0 )) || usage; core break ;;
  *) usage ;;
esac
