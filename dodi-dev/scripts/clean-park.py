#!/usr/bin/env python3
"""Durable clean parking. No commits, process termination, or context resets."""
from __future__ import annotations

import argparse
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lane_records as lr  # noqa: E402  (the seam and cause vocabularies, KPR-797 § 11)


class ParkError(Exception):
    pass


def require(ok, message):
    if not ok:
        raise ParkError(message)


def stamp():
    return dt.datetime.now(dt.timezone.utc).isoformat()


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def setting(name, legacy):
    """(variable actually read, value): the KPR_* name, then its legacy DODI_*
    name. Present means set, so an empty or invalid value is never skipped."""
    for key in (name, legacy):
        if key in os.environ:
            return key, os.environ[key]
    return None, None


_default_homes = {}


def default_state_home():
    """~/.keepur/clean-park if it exists, else an existing legacy
    ~/.dodi/clean-park, else ~/.keepur/clean-park (created by state_home).
    Resolved once per process, so one run never splits state across the two;
    nothing is ever copied or merged between them. A symlink counts as present
    and is then refused by state_home, never silently skipped."""
    home = Path.home()
    if home not in _default_homes:
        new, legacy = home / '.keepur/clean-park', home / '.dodi/clean-park'
        _default_homes[home] = legacy if not os.path.lexists(new) and os.path.lexists(legacy) else new
    return _default_homes[home]


def readable_path(value, what):
    """<value> (a path from the environment, surrogateescape) when it reads
    as text: UTF-8, no U+FFFD (pre-PR r22, class 2: a path input is read
    before any presence decision on it; a state home spelled with a byte lost
    upstream named another directory, where no marker was found and the Stop
    hook let a pending park stop)."""
    try:
        return lr.path(lr.strict(value, what), what)
    except ValueError as exc:
        raise ParkError(f'{what} does not read as a path ({exc})') from None


def state_home():
    source, value = setting('KPR_CLEAN_PARK_HOME', 'DODI_CLEAN_PARK_HOME')
    if source:
        readable_path(value, source)
    else:
        readable_path(str(Path.home()), 'the home directory')
    path = Path(value) if source else default_state_home()
    require(path.is_absolute(), f'{source or "default state directory"} must be absolute')
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    require(not path.is_symlink() and path.stat().st_uid == os.getuid(), 'state directory must belong to this user')
    require(path.stat().st_mode & 0o077 == 0, 'state directory must have mode 0700')
    return path.resolve()


def atomic(path, value):
    fd, name = tempfile.mkstemp(prefix='.park-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as out:
            json.dump(value, out, indent=2)
            out.write('\n')
            out.flush()
            os.fsync(out.fileno())
        os.replace(name, path)
        directory = os.open(path.parent, os.O_RDONLY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(name):
            os.unlink(name)


@contextlib.contextmanager
def locked(path, blocking=True):
    with open(str(path) + '.lock', 'a') as lock:
        os.chmod(lock.name, 0o600)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (0 if blocking else fcntl.LOCK_NB))
        except BlockingIOError:
            raise ParkError('another clean-park operation is running')
        yield


PARK_MARKER = 'keepur-clean-park'
# Read-only fallback: parks armed under 0.23.1 wrote this marker into their
# locked brief body and into claim bodies. It is never emitted.
LEGACY_PARK_MARKER = 'dodi-clean-park'


def park_marker(park_id, name=PARK_MARKER):
    return '<!-- ' + name + ':' + park_id + ' -->'


def has_park_marker(body, park_id):
    """The one marker check: this park's new or legacy marker is in body.
    The closing ` -->` makes the match exact to park_id, so a foreign park
    never matches under either name."""
    return any(park_marker(park_id, name) in body for name in (PARK_MARKER, LEGACY_PARK_MARKER))


def read_json(path, what):
    """A JSON file through the one read gate (pre-PR r17, lane_records.gate):
    its bytes strictly decoded and the whole document validated (no lone
    surrogate anywhere; no U+FFFD in a key or a machine field, pre-PR r18:
    the brief, a record's brief body and its error are prose; any other valid
    Unicode reads, Ruling 9) before any field of it decides anything; else
    ValueError (exit 2)."""
    return lr.gate(Path(path).read_bytes(), what)


def _field_line(name):
    return re.compile(r'- ' + re.escape(name) + r': `([^`]+)`')


def claim_window(body):
    """A driver claim's own window in minutes by KPR-869 § 7, as
    driver-claim.sh's window_of reads it: the one `- Lease window: `<n>m``
    line, n a positive integer, capped at 45; absent, malformed, zero or
    repeated with another value reads as 45."""
    vals = set()
    for line in lr.lines(body):
        if line.startswith('- Lease window:'):
            m = re.fullmatch(r'- Lease window: `([1-9][0-9]{0,5})m`', line)
            vals.add(int(m.group(1)) if m else None)
    if len(vals) != 1 or None in vals:
        return 45
    return min(vals.pop(), 45)


def field(body, name):
    # A line by the one framing (lane_records.lines, pre-PR r22): the line
    # set the read gate validated (a re.M `^`/`$` reads LF lines only).
    pat = _field_line(name)
    matches = [m.group(1) for m in (pat.fullmatch(l) for l in lr.lines(body)) if m]
    require(len(matches) == 1, 'claim must contain exactly one ' + name)
    return matches[0]


def replace_field(body, name, value):
    field(body, name)
    pat = _field_line(name)
    out = []
    for l in lr.lines(body, keepends=True):  # each line keeps its own break
        text = lr.lines(l)[0]
        out.append(f'- {name}: `{value}`' + l[len(text):] if pat.fullmatch(text) else l)
    return ''.join(out)


def alive(pid):
    try:
        os.kill(pid, 0)  # Probe only: never send a termination signal.
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def command(argv, cwd=None):
    result = subprocess.run(argv, cwd=cwd, text=True, capture_output=True)
    require(result.returncode == 0, f'{argv[0]} failed ({result.returncode}): {result.stderr.strip()[:800]}')
    return result.stdout.strip()


# A releasing driver record's cause, defaulted from its exit state (KPR-797 § 11).
RELEASING_CAUSE = {'parked': 'park', 'refresh-park': 'refresh', 'bloat-handoff': 'bloat'}
LANES = ('deliver', 'mature', 'between-lanes')


def validate_request(raw):
    require(isinstance(raw, dict), 'request must be a JSON object')
    r = dict(raw)
    required = ('session_id', 'worktree', 'branch', 'remote', 'manifest', 'ticket_id', 'ticket_claim_id', 'seam', 'brief')
    allowed = set(required) | {'native_session_id', 'mode', 'driver', 'source_branch', 'cause', 'lane', 'surface'}
    require(not set(r) - allowed, 'unknown request fields: ' + ', '.join(sorted(set(r) - allowed)))
    for key in required:
        require(isinstance(r.get(key), str) and r[key].strip(), f'{key} must be a nonempty string')
    r.setdefault('mode', 'manual')
    require(r['mode'] in ('manual', 'driver'), 'mode must be manual or driver')
    for key in ('session_id', 'native_session_id', 'ticket_id', 'ticket_claim_id', 'seam', 'cause', 'lane', 'surface'):
        if key in r:
            require(isinstance(r[key], str) and r[key] and not any(c in r[key] for c in '\n\r`'), key + ' must be a single line without backticks')
    # Pre-PR r18 (finding 2's class): an id is one token, no whitespace (a
    # session id `srid-1 ` names no session the manifest's rows carry).
    # Pre-PR r19: by the one id rule (lane_records.well_formed_id: no
    # whitespace, control or format character in any script).
    for key in ('session_id', 'native_session_id', 'ticket_id', 'ticket_claim_id'):
        if key in r:
            require(lr.well_formed_id(r[key]), key + ' must be one id without whitespace')
    # The seam is a deliver checkpoint or a mature state (loop.md), countable or
    # not, or `none` for a between-lanes or close-out park; free text goes in brief.
    require(r['seam'] in lr.SEAMS, 'seam must be one of ' + ', '.join(lr.SEAMS) + '; pass none between lanes and put the narrative in brief')
    require('lane' not in r or r['lane'] in LANES, 'lane must be one of ' + ', '.join(LANES))
    # The environment's session id through the one read gate too (pre-PR r17):
    # it names the native marker and is stored in the record, which every
    # later load reads through the gate.
    r.setdefault('native_session_id', lr.gate_text(os.environ.get('CLAUDE_CODE_SESSION_ID', ''), '$CLAUDE_CODE_SESSION_ID'))
    # An unset environment session id is none (''); a set one is an id (pre-PR r19).
    require(r['native_session_id'] == '' or lr.well_formed_id(r['native_session_id']),
            'native_session_id must be one id without whitespace')
    for key in ('worktree', 'manifest'):
        require(Path(r[key]).is_absolute(), key + ' must be absolute')
        r[key] = str(Path(r[key]).resolve())
    require(Path(r['worktree']).is_dir(), 'worktree does not exist')
    require(not r['remote'].startswith('-'), 'invalid remote')
    command(['git', 'check-ref-format', 'refs/heads/' + r['branch']])
    r.setdefault('source_branch', r['branch'])
    require(isinstance(r['source_branch'], str) and r['source_branch'], 'source_branch must be a nonempty string')
    command(['git', 'check-ref-format', 'refs/heads/' + r['source_branch']])
    driver = r.get('driver')
    require(r['mode'] == 'driver' or not (isinstance(driver, dict) and driver.get('exit_state') == 'lane-only'), 'lane-only is a driver exit state; manual mode is refused')
    require((r['mode'] == 'driver') == isinstance(driver, dict), 'driver mode requires a driver object; manual mode forbids it')
    # By its shape, never its truthiness (KPR-797 pre-PR r11): an empty driver
    # object is a driver object whose fields are missing, refused here.
    if isinstance(driver, dict):
        require(set(driver) == {'epic_id', 'claim_id', 'refresher_pid', 'exit_state'}, 'driver requires epic_id, claim_id, refresher_pid, exit_state')
        for key in ('epic_id', 'claim_id'):
            # Pre-PR r19 (the one id rule): as written, never a stripped or
            # whitespace-holding id.
            require(lr.well_formed_id(driver[key]), 'driver ' + key + ' is required, one id without whitespace')
        require(type(driver['refresher_pid']) is int and driver['refresher_pid'] > 1, 'refresher_pid must be an integer greater than 1')
        require(driver['exit_state'] in ('lane-only', 'parked', 'refresh-park', 'bloat-handoff'), 'invalid driver exit_state')
        if 'cause' not in r and driver['exit_state'] in RELEASING_CAUSE:
            r['cause'] = RELEASING_CAUSE[driver['exit_state']]
        if driver['exit_state'] == 'lane-only':
            # The manifest attributes rows by tracker identifier; a UUID here
            # would read this lane's own live rows as a sibling's.
            # Pre-PR r18: as the rows carry it (TRACKER_ID, upper case ASCII).
            require(TRACKER_ID.fullmatch(r['ticket_id']), 'lane-only ticket_id must be the tracker identifier its manifest rows carry')
    require(r.get('cause') in lr.CAUSES, 'cause must be one of ' + ', '.join(lr.CAUSES) + ' (a releasing driver record defaults it from its exit state)')
    return r


def lane_only(r):
    """A driver park of one lane: ticket-scoped, no refresher stop, no driver release."""
    return r.get('mode') == 'driver' and (r.get('driver') or {}).get('exit_state') == 'lane-only'


# A tracker identifier as the manifest carries it (manifest-append.sh writes
# it upper-cased): ASCII letters and digits only (pre-PR r18); the one shape,
# lane_records.TRACKER_ID (pre-PR r20), which a Linear answer's identifiers
# are held to as well.
TRACKER_ID = lr.TRACKER_ID


def check_workers(r):
    path = Path(r['manifest'])
    require(path.is_file(), 'dispatch manifest is missing (provide an empty file when no workers were dispatched)')
    active, owners = set(), {}
    # The one read gate (pre-PR r17): the manifest is strictly decoded and
    # every row validated whole (lane_records.gate: no lone surrogate
    # anywhere; no U+FFFD in a key or a machine field, the free-text result
    # excepted, pre-PR r18) before any ownership or
    # worker decision reads it. A ticket holding a lone surrogate or U+FFFD
    # once read an unreaped worker as another lane's, so the lane-only
    # settle check passed with the worker live.
    # Rows split at LF alone (pre-PR r22, finding 3: lr.jsonl_rows), so a raw
    # U+2028 or NEL inside a row's result stays in its row.
    for line in lr.jsonl_rows(lr.strict(path.read_bytes(), 'the dispatch manifest')):
        if not line.strip():
            continue
        item = lr.gate(line, 'a dispatch manifest row')
        require(isinstance(item, dict), 'invalid manifest record')
        # The first PRESENT key of worker_id (the schema) and worker (legacy
        # rows) is the row's worker (KPR-797 pre-PR r12): a present but
        # malformed worker_id is refused, never read through the legacy key,
        # which let a broken reap row close another worker's dispatch.
        key = next((k for k in ('worker_id', 'worker') if k in item), None)
        worker = item[key] if key else None
        require(lr.well_formed_id(worker),  # the one id rule (pre-PR r19)
                'manifest record has no readable worker id' + (f' ({key}={worker!r})' if key else ''))
        if 'reaped' not in item:
            require(item.get('session_id') == r['session_id'], 'manifest dispatch belongs to a different session')
            require(worker not in active, 'duplicate live worker in manifest')
            active.add(worker)
            owners[worker] = item.get('ticket')
        else:
            require(item.get('session_id', r['session_id']) == r['session_id'], 'manifest reap belongs to a different session')
            require(item.get('reaped') is True and worker in active, 'invalid or out-of-order reap record')
            active.remove(worker)
    if lane_only(r):
        # Ticket-scoped settle check, attributed as reap-workers.sh --ticket
        # does: a live row is another lane's only when its ticket is a
        # tracker identifier (TRACKER_ID: ASCII, upper case, as
        # manifest-append.sh writes it) other than this lane's. Pre-PR r18
        # (finding 2): any other ticket (none, `KPR-11 `, `KPR-11?`,
        # `kpr-12`, a non-ASCII digit) cannot be shown to be a sibling's, so
        # its worker stays live here (refused), never read as another lane's.
        ticket = r['ticket_id'].upper()
        undecided = sorted(w for w in active if not (isinstance(owners[w], str) and TRACKER_ID.fullmatch(owners[w])))
        require(not undecided, 'unreaped workers whose ticket does not read as a tracker identifier: '
                + ', '.join('%s (ticket=%r)' % (w, owners[w]) for w in undecided))
        active = {w for w in active if owners[w] == ticket}
    require(not active, 'unreaped workers: ' + ', '.join(sorted(active)))


class Park:
    def __init__(self, path, record):
        self.path, self.record, self.r = path, record, record['request']

    def save(self):
        self.record['updated_at'] = stamp()
        atomic(self.path, self.record)

    def gql(self, query, variables):
        env = dict(os.environ)
        if env.get('LINEAR_DODI_API_KEY'):
            env['LINEAR_API_KEY'] = env['LINEAR_DODI_API_KEY']
        # With no key in the environment linear-api.sh reads the keys file, and
        # the comment-uuid writes carry no identifier: the ticket names the
        # workspace for every request, so the park never half-authenticates.
        env['LINEAR_KEY_FOR'] = self.r['ticket_id'].upper()
        # The answer's bytes as Linear sent them (pre-PR r25): linear_gql's own
        # $(...) drops a NUL before the read gate below could refuse it.
        env['LINEAR_API_VERBATIM'] = '1'
        result = subprocess.run(['bash', str(Path(__file__).with_name('linear-api.sh')), query, json.dumps(variables)], env=env, capture_output=True)
        require(result.returncode == 0, f'Linear request failed (exit {result.returncode}); check API transport and credentials')
        # The one read gate (pre-PR r17, lane_records.gate): the whole answer,
        # comment bodies included, is validated before any claim, id or brief
        # is selected from it (ValueError), never a fact of another spelling.
        response = lr.gate(result.stdout, 'the Linear answer')
        require(not response.get('errors') and isinstance(response.get('data'), dict), 'Linear returned GraphQL errors or missing data')
        return response['data']

    def comments(self, issue_id):
        nodes, cursor, seen, canonical = [], None, set(), None
        while True:
            data = self.gql('query($id: String!, $after: String) { issue(id: $id) { id identifier comments(first: 100, after: $after) { nodes { id body createdAt } pageInfo { hasNextPage endCursor } } } }', {'id': issue_id, 'after': cursor})
            issue = data.get('issue')
            require(isinstance(issue, dict) and issue.get('id'), 'Linear issue not found: ' + issue_id)
            require(issue_id in (issue['id'], issue.get('identifier')), 'Linear returned a different issue')
            require(canonical in (None, issue['id']), 'issue identity changed during pagination')
            canonical = issue['id']
            comments = issue['comments']
            page = comments['pageInfo']
            # Pre-PR r4: a page is read by its shape; a missing or non-boolean
            # hasNextPage is a partial read, never the last page.
            require(isinstance(comments['nodes'], list) and isinstance(page.get('hasNextPage'), bool)
                    and all(isinstance(n, dict) and isinstance(n.get('id'), str) and isinstance(n.get('body'), str)
                            and isinstance(n.get('createdAt'), str) for n in comments['nodes']),
                    'malformed comment page; refusing a partial read')
            nodes.extend(comments['nodes'])  # sound whole: gql's one read gate (pre-PR r17)
            if not page['hasNextPage']:
                return canonical, nodes
            cursor = page['endCursor']
            require(cursor and cursor not in seen, 'invalid comment pagination')
            seen.add(cursor)

    def children(self, epic_id):
        """The epic's direct children's identifiers, every page read."""
        found, cursor, seen = [], None, set()
        while True:
            data = self.gql('query($id: String!, $after: String) { issue(id: $id) { id identifier children(first: 100, after: $after) { nodes { id identifier } pageInfo { hasNextPage endCursor } } } }', {'id': epic_id, 'after': cursor})
            issue = data.get('issue')
            require(isinstance(issue, dict) and issue.get('id'), 'Linear issue not found: ' + epic_id)
            require(epic_id in (issue['id'], issue.get('identifier')), 'Linear returned a different issue')
            children = issue['children']
            page = children['pageInfo']
            require(isinstance(children['nodes'], list) and isinstance(page.get('hasNextPage'), bool)
                    and all(isinstance(n, dict) and isinstance(n.get('identifier'), str) and TRACKER_ID.fullmatch(n['identifier'])
                            for n in children['nodes']), 'malformed children page; refusing a partial read')
            found.extend(n['identifier'] for n in children['nodes'])
            if not page['hasNextPage']:
                return found
            cursor = page['endCursor']
            require(cursor and cursor not in seen, 'invalid children pagination')
            seen.add(cursor)

    def open_run_claims(self):
        """(child, claim id, action) for every other child of the driver's
        epic whose newest `# Ticket Claim` is open (lane_records' one
        claim-state rule) and carries this run's session id (KPR-797 § 11
        N-lane order). Uncached: every begin reads afresh."""
        own = []
        for child in self.children(self.r['driver']['epic_id']):
            if lr.same_id(child, self.r['ticket_id']):
                continue  # this lane's own ticket, ASCII case aside; any other spelling is another child (r15; Ruling 9)
            _, nodes = self.comments(child)
            # The one claim recognizer (lane_records.is_species, pre-PR r5),
            # so a claim another reader sees is never missed, ordered by the
            # time each createdAt reads as (lane_records.by_created, pre-PR
            # r9): an unreadable one refuses (ValueError, exit 2), never sorts
            # first (an empty createdAt on a newer open claim once left an
            # older closed claim the newest, and the open lane unbound).
            claims = lr.by_created([n for n in nodes if lr.is_species(n['body'], lr.TICKET_CLAIM)])
            if not claims:
                continue
            newest = lr.claim_of(claims[-1])
            if newest['open'] and newest['run'] == self.r['session_id']:
                own.append((child, newest['id'], newest['action']))
        return own

    def claim(self, driver=False):
        r = self.r
        issue, cid, species = (r['driver']['epic_id'], r['driver']['claim_id'], lr.DRIVER_CLAIM) if driver else (r['ticket_id'], r['ticket_claim_id'], lr.TICKET_CLAIM)
        uuid, nodes = self.comments(issue)
        matches = [n for n in nodes if n['id'] == cid]
        require(len(matches) == 1, 'exact owned claim not found: ' + cid)
        claim = matches[0]
        require(lr.is_species(claim['body'], species), 'wrong claim species: ' + cid)
        require(field(claim['body'], 'Session run id') == r['session_id'], 'claim belongs to a different session: ' + cid)
        return claim, nodes

    def driver_fence(self, quiescent=False):
        if self.r['mode'] != 'driver':
            return
        claim, nodes = self.claim(True)
        require(field(claim['body'], 'Exit state') == 'open', 'driver claim is no longer open')
        now = dt.datetime.now(dt.timezone.utc)
        # Each claim, this one included, is fresh or stale by its OWN recorded
        # window (KPR-869 § 7, normative; pre-PR r4), exactly as
        # driver-claim.sh verify selects: an older driver's 45m claim is never
        # read stale early, and a fresh owner is never refused over a claim
        # past its own window. This driver's own window must still read (a
        # damaged one of its own refuses, never reads as 45).
        require(re.fullmatch(r'[1-9][0-9]*m', field(claim['body'], 'Lease window')), 'invalid driver lease window')
        fresh = []
        for item in nodes:
            if not lr.is_species(item['body'], lr.DRIVER_CLAIM):
                continue
            if field(item['body'], 'Exit state') != 'open':
                continue
            refreshed = dt.datetime.fromisoformat(field(item['body'], 'Refreshed at').replace('Z', '+00:00'))
            require(refreshed.tzinfo is not None, 'driver timestamp needs a timezone')
            if (now - refreshed).total_seconds() < claim_window(item['body']) * 60:
                fresh.append(item)
        require(any(n['id'] == claim['id'] for n in fresh), 'driver claim is stale')
        # Oldest-fresh by the time each createdAt reads as (pre-PR r9): an
        # unreadable one refuses (ValueError), never sorts first and wins.
        require(lr.by_created(fresh)[0]['id'] == claim['id'], 'driver lost oldest-fresh ownership')
        require(alive(self.r['driver']['refresher_pid']) != quiescent, 'refresher must be stopped and quiescent' if quiescent else 'refresher is not running')
        return claim

    def ticket_state(self):
        claim, nodes = self.claim()
        state = field(claim['body'], 'Exit state')
        closed_by_us = state == 'RESUMABLE' and self.marked(claim['body'])
        require(state == '<open>' or closed_by_us, 'ticket claim was closed by another operation')
        if not closed_by_us:
            claimed_at = dt.datetime.fromisoformat(claim['createdAt'].replace('Z', '+00:00'))
            require(claimed_at.tzinfo is not None, 'ticket timestamp needs a timezone')
            for item in nodes:
                if not lr.is_species(item['body'], lr.TICKET_CLAIM) or item['id'] == claim['id']:
                    continue
                created_at = dt.datetime.fromisoformat(item['createdAt'].replace('Z', '+00:00'))
                require(created_at.tzinfo is not None, 'ticket timestamp needs a timezone')
                if created_at < claimed_at:
                    continue  # Older legacy history need not carry modern fields.
                if field(item['body'], 'Session run id') == self.r['session_id']:
                    continue
                # A later owner supersedes this acquisition even after it exits.
                # Older stale acquisitions are ordinary history, not a veto.
                require(created_at < claimed_at, 'ticket ownership is superseded or ambiguous: ' + item['id'])
        return claim, closed_by_us

    def marker(self):
        """The marker emitted by new mutations of this park."""
        return park_marker(self.record['park_id'])

    def marked(self, body):
        return has_park_marker(body, self.record['park_id'])

    def targets(self):
        """Brief destinations: the ticket, plus the epic for a releasing driver record."""
        epic = [self.r['driver']['epic_id']] if self.r['mode'] == 'driver' and not lane_only(self.r) else []
        return list(dict.fromkeys([self.r['ticket_id']] + epic))

    def git(self, *args):
        return command(['git', '-C', self.r['worktree'], *args])

    def checkout(self):
        require(self.git('rev-parse', '--show-toplevel') == self.r['worktree'], 'declared path is not the worktree root')
        require(self.git('symbolic-ref', '--quiet', '--short', 'HEAD') == self.r['source_branch'], 'checked-out branch differs from declared source branch')
        require(not self.git('status', '--porcelain', '--untracked-files=all'), 'worktree is dirty; commit intended artifacts first')
        sha = self.git('rev-parse', 'HEAD')
        require(not self.record.get('sha') or self.record['sha'] == sha, 'HEAD changed after anchor was locked; refusing to move the old anchor')
        return sha

    def remote_sha(self):
        rows = self.git('ls-remote', '--refs', self.record['push_url'], 'refs/heads/' + self.r['branch']).splitlines()
        require(len(rows) <= 1, 'ambiguous remote branch')
        return rows[0].split()[0] if rows else None

    def prepare_anchor(self):
        sha = self.checkout()
        check_workers(self.r)
        self.driver_fence()
        self.ticket_state()
        urls = self.git('remote', 'get-url', '--push', '--all', self.r['remote']).splitlines()
        require(len(urls) == 1 and urls[0] and not urls[0].startswith('-'), 'remote must have one explicit push URL')
        if self.record.get('sha'):
            require(self.record['push_url'] == urls[0], 'remote push URL changed after anchor was locked')
        else:
            # brief_body is locked together with the anchor and never
            # re-rendered: a stored body (including a legacy-marked one from
            # 0.23.1) is posted and matched verbatim, so dedup stays exact.
            require(not self.record.get('brief_body'), 'continuation brief body is locked without an anchor')
            self.record.update(sha=sha, push_url=urls[0])
            # The machine fields precede the narrative, so a reader's first
            # match is the writer's (KPR-797 § 11); a record armed before them
            # has no cause, lane or surface and writes none.
            fields = [f'- Session run id: `{self.r["session_id"]}`']
            if self.r.get('cause'):
                fields.append(f'- Cause: `{self.r["cause"]}`')
            if self.r.get('lane'):
                fields.append(f'- Ticket / lane: `{self.r["ticket_id"]} / {self.r["lane"]}`')
            if self.r.get('surface'):
                fields.append(f'- Predicted surface: `{self.r["surface"]}`')
            fields += [f'- Resume commit: `{sha}`', f'- Branch: `{self.r["branch"]}`', f'- Last completed seam: `{self.r["seam"]}`']
            self.record['brief_body'] = '\n'.join(['# Continuation Brief', '', self.marker(), *fields, '', self.r['brief']])
            self.save()

    def before_mutation(self):
        self.checkout()
        check_workers(self.r)
        claim = self.ticket_state()
        require(not claim[1], 'ticket claim is already released; retry read-only completion')
        self.driver_fence()
        return claim

    def post_brief(self, issue_id):
        uuid, nodes = self.comments(issue_id)
        matching = [n for n in nodes if self.marked(n['body']) and lr.is_species(n['body'], lr.CONTINUATION_BRIEF)]
        require(len(matching) <= 1, 'duplicate continuation briefs need reconciliation')
        if matching:
            require(matching[0]['body'] == self.record['brief_body'], 'continuation brief differs from locked anchor')
            return matching[0]['id']
        self.before_mutation()
        data = self.gql('mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { id } } }', {'input': {'issueId': uuid, 'body': self.record['brief_body']}})
        mutation = data.get('commentCreate', {})
        require(mutation.get('success') is True and mutation.get('comment', {}).get('id'), 'Linear did not confirm continuation brief creation')
        cid = mutation['comment']['id']
        _, current = self.comments(issue_id)
        require(any(n['id'] == cid and n['body'] == self.record['brief_body'] for n in current), 'continuation brief readback failed')
        return cid

    def update_claim(self, cid, body):
        data = self.gql('mutation($id: String!, $input: CommentUpdateInput!) { commentUpdate(id: $id, input: $input) { success } }', {'id': cid, 'input': {'body': body}})
        require(data.get('commentUpdate', {}).get('success') is True, 'Linear did not confirm claim update')

    def run(self):
        if self.record['status'] == 'completed':
            return self.verify_completed()
        require(self.record['status'] != 'interrupted', 'interrupted park requires recovery; it cannot report successful cleanup')
        if self.record['phase'] == 'awaiting-refresher-stop':
            self.verify_anchor_and_briefs()
            require(self.ticket_state()[1], 'ticket release no longer holds')
            return
        if self.ticket_state()[1]:
            # A lost release response may leave only the local receipt unfinished.
            # Never recover it by pushing or writing through a released claim.
            self.verify_anchor_and_briefs()
            self.complete_preparation()
            return
        self.prepare_anchor()
        if self.remote_sha() != self.record['sha']:
            self.before_mutation()
            self.git('push', '--', self.record['push_url'], self.record['sha'] + ':refs/heads/' + self.r['branch'])
        require(self.remote_sha() == self.record['sha'], 'remote SHA does not match the locked anchor')
        self.record['phase'] = 'pushed'
        self.save()
        for target in self.targets():
            self.record['brief_ids'][target] = self.post_brief(target)
            self.save()
        claim, closed = self.ticket_state()
        if not closed:
            claim, closed = self.before_mutation()
            require(not closed, 'ticket state changed during release; retry readback')
            body = replace_field(claim['body'], 'Exit state', 'RESUMABLE')
            body = replace_field(body, 'Exited at', stamp())
            body = replace_field(body, 'Evidence', 'resume commit ' + self.record['sha'] + '; continuation brief ' + self.record['brief_ids'][self.r['ticket_id']])
            body += '\n\n' + self.marker() + '\nResume commit: `' + self.record['sha'] + '`'
            self.update_claim(claim['id'], body)
        require(self.ticket_state()[1], 'ticket release readback failed')
        self.complete_preparation()

    def complete_preparation(self):
        self.record['ticket_released'] = True
        if self.r['mode'] == 'driver' and not lane_only(self.r):
            self.record.update(phase='awaiting-refresher-stop', status='pending', error=None)
        else:
            self.verify_completed()
            self.record.update(phase='done', status='completed', error=None)
        self.save()

    def finish(self, confirmed):
        if self.record['status'] == 'completed':
            return self.verify_completed()
        require(self.record['status'] != 'interrupted', 'interrupted park cannot be finished')
        require(self.r['mode'] == 'driver' and self.record['phase'] == 'awaiting-refresher-stop', 'finish requires awaiting-refresher-stop')
        require(confirmed, '--refresher-stopped confirms the process AND every in-flight refresh request are quiescent')
        require(not alive(self.r['driver']['refresher_pid']), 'refresher process is still running')
        check_workers(self.r)
        self.checkout()
        self.verify_anchor_and_briefs()
        require(self.ticket_state()[1], 'ticket claim is not released')
        claim, _ = self.claim(True)
        expected = self.r['driver']['exit_state']
        if field(claim['body'], 'Exit state') == expected and self.marked(claim['body']):
            pass  # Recovery after successful mutation but lost response/receipt.
        else:
            claim = self.driver_fence(quiescent=True)
            require(field(claim['body'], 'Exit state') == 'open', 'driver changed before release')
            body = replace_field(claim['body'], 'Exit state', expected)
            body = replace_field(body, 'Released at', stamp()) + '\n\n' + self.marker()
            self.update_claim(claim['id'], body)
        claim, _ = self.claim(True)
        require(field(claim['body'], 'Exit state') == expected and self.marked(claim['body']), 'driver release readback failed')
        self.verify_completed()
        self.record.update(status='completed', phase='done', error=None, refresher_quiescent=True)
        self.save()

    def verify_anchor_and_briefs(self):
        require(self.record.get('sha') and self.remote_sha() == self.record['sha'], 'remote no longer matches the saved anchor')
        for target in self.targets():
            _, nodes = self.comments(target)
            require(any(n['id'] == self.record['brief_ids'].get(target) and n['body'] == self.record['brief_body'] for n in nodes), 'saved continuation brief is missing or changed')

    def verify_completed(self):
        self.verify_anchor_and_briefs()
        require(self.ticket_state()[1], 'completed ticket release no longer holds')
        if self.r['mode'] == 'driver' and not lane_only(self.r):
            claim, _ = self.claim(True)
            require(field(claim['body'], 'Exit state') == self.r['driver']['exit_state'] and self.marked(claim['body']), 'completed driver release no longer holds')

    def interrupt(self, reason, workers_stopped, refresher_stopped):
        require(self.record['status'] != 'completed', 'completed parks cannot be interrupted')
        require(reason.strip() and workers_stopped, 'interrupt requires a reason and --workers-stopped confirmation')
        check_workers(self.r)
        # A lane-only interrupt is lane-scoped: the ticket-scoped worker check
        # only, and the driver's refresher keeps running for its other lanes.
        releasing = self.r['mode'] == 'driver' and not lane_only(self.r)
        if releasing:
            require(refresher_stopped and not alive(self.r['driver']['refresher_pid']), 'interrupt requires a stopped refresher and confirmation all refresh requests are quiescent')
        self.record.update(status='interrupted', interrupted_reason=reason, cleanup_complete=False, workers_stopped=True)
        if releasing:
            self.record['refresher_quiescent'] = True
        self.save()


def park_identity(session_id, ticket_id, ordinal):
    """One park's id: workflow session, ticket and helper-assigned ordinal."""
    return digest('\n'.join((session_id, ticket_id, str(ordinal))))


def record_identity(record):
    """The id a stored record must carry. Records armed before 0.32.0 have no
    ordinal and keep their session-only key, so they still load and finish."""
    r = record['request']
    if 'ordinal' not in record:
        return digest(r['session_id'])
    require(type(record['ordinal']) is int and record['ordinal'] >= 1, 'invalid park ordinal')
    return park_identity(r['session_id'], r['ticket_id'], record['ordinal'])


def park_path(home, park_id):
    return home / ('park-' + park_id + '.json')


def select_park(home, r):
    """(path, record) for a begin, under the index lock. The latest
    record for this session and ticket decides: one not yet completed (pending,
    incomplete or interrupted) is retried and must match the request; after a
    completed one the next ordinal opens, unless the request is that same
    completed request (an idempotent recheck). Interrupted opens no ordinal."""
    latest = None
    legacy = park_path(home, digest(r['session_id']))
    if legacy.exists():
        record = read_json(legacy, 'a park record')
        if record['request']['ticket_id'] == r['ticket_id']:
            latest = (legacy, record)
    ordinal = 1
    while park_path(home, park_identity(r['session_id'], r['ticket_id'], ordinal)).exists():
        path = park_path(home, park_identity(r['session_id'], r['ticket_id'], ordinal))
        latest = (path, read_json(path, 'a park record'))
        ordinal += 1
    if latest:
        path, record = latest
        if record['status'] != 'completed' or record['request'] == r:
            require(record['request'] == r, 'session already has a different immutable park request for this ticket')
            return path, record
        require(record['request']['ticket_claim_id'] != r['ticket_claim_id'], 'an earlier park already released this ticket claim; a re-park binds the claim acquired on resume')
    park_id = park_identity(r['session_id'], r['ticket_id'], ordinal)
    return park_path(home, park_id), {'version': 2, 'owner_uid': os.getuid(), 'park_id': park_id, 'ordinal': ordinal, 'request': r, 'status': 'pending', 'phase': 'armed', 'brief_ids': {}, 'created_at': stamp(), 'error': None}


def interrupted_lane_claims(home, session_id):
    """The ticket claim ids this session's interrupted lane-only records bind."""
    bound = set()
    for path in home.glob('park-*.json'):
        record = read_json(path, 'a park record')
        request = record.get('request') or {}
        if request.get('session_id') == session_id and lane_only(request) and record.get('status') == 'interrupted':
            bound.add(request.get('ticket_claim_id'))
    return bound


def releasing_last(home, r, open_claims):
    """§ 11's N-lane order: a releasing driver record is refused while any
    other open claim of its run on the epic's children is not a lane claim
    (mature-ticket or deliver-ticket, read from the live claim) bound, by its
    claim id, to an interrupted lane-only record of this session. A non-lane
    claim can never be bound, even by a lane-only record armed against it,
    so the driver closes it first."""
    bound = interrupted_lane_claims(home, r['session_id'])
    for child, cid, action in open_claims:
        require(action in lr.LANE_ACTIONS,
                f'open claim {cid} on {child} belongs to this run and is a {action or "unreadable-action"} claim, not a lane claim, '
                'so no lane-only park binds it; close it (completed or released-no-op), then begin again')
        require(cid in bound, f'open claim {cid} on {child} belongs to this run and is not bound to an interrupted lane-only park; '
                'park that lane lane-only first, or close a non-lane claim (completed or released-no-op), then begin again')


def begin(request_path):
    r = validate_request(read_json(request_path, 'the request'))  # the one read gate (pre-PR r17)
    home = state_home()
    marker = home / ('native-' + digest(r['native_session_id']) + '.json') if r['native_session_id'] else None
    releasing = r['mode'] == 'driver' and not lane_only(r)
    # Read before the index lock; a failed read refuses and arms nothing.
    open_claims = Park(None, {'request': r}).open_run_claims() if releasing else []
    with locked(home / 'index'):
        if releasing:
            releasing_last(home, r, open_claims)
        path, record = select_park(home, r)
        if lane_only(r) and not path.exists():
            # Arming precondition: the lane is quiescent, its own workers reaped.
            check_workers(r)
        with locked(path, blocking=False):
            if path.exists():
                record = read_json(path, 'the park record')
                require(record['request'] == r, 'session already has a different immutable park request for this ticket')
            if marker and marker.exists():
                prior = read_json(marker, 'the native-session marker')
                if prior['record'] != str(path):
                    previous = read_json(prior['record'], 'the prior park record')
                    require(previous['status'] in ('completed', 'interrupted'), 'native session already has a pending park')
            atomic(path, record)
            if marker:
                atomic(marker, {'native_session_id': r['native_session_id'], 'record': str(path)})
    return path, record


def load_record(path):
    home = state_home()
    path = Path(path)
    require(path.is_absolute() and path.parent == home and not path.is_symlink(), 'record must be an absolute owner-local park path')
    record = read_json(path, 'the park record')
    require(record.get('owner_uid') == os.getuid(), 'park record belongs to another user')
    identity = record_identity(record)
    require(record.get('park_id') == identity and path.name == 'park-' + identity + '.json', 'record does not match its workflow session, ticket and ordinal')
    return path, record


def hook_stop(payload):
    event = json.loads(payload)
    native = event.get('session_id') or os.environ.get('CLAUDE_CODE_SESSION_ID')
    if not native:
        return
    marker = state_home() / ('native-' + digest(native) + '.json')
    if not marker.exists():
        return
    try:
        index = read_json(marker, 'the native-session marker')
        require(index['native_session_id'] == native, 'native marker identity mismatch')
        path, record = load_record(index['record'])
        require(record['request']['native_session_id'] == native, 'park native identity mismatch')
        if record['status'] in ('completed', 'interrupted'):
            return
        lane = lane_only(record['request'])
        settle = ('interrupt with --reason and --workers-stopped after this lane\'s workers are settled; leave the refresher running for the other lanes'
                  if lane else 'interrupt after settling workers/refresher')
        reason = f'Clean park is incomplete ({record["phase"]}). Continue clean-park.sh with record {path}; complete cleanup or explicitly {settle}. Last error: {record.get("error") or "none"}.'
    except (OSError, ValueError, KeyError, ParkError) as exc:
        lane = False
        reason = 'Armed clean-park evidence is unreadable; cleanup remains incomplete: ' + str(exc)
    if event.get('stop_hook_active') is True:
        quiet = 'this lane\'s workers are settled (the refresher keeps running)' if lane else 'workers and refresher are quiescent'
        reason += f' Repeated normal Stop remains blocked. Finish cleanup or explicitly interrupt after {quiet}; do not retry Stop without settling the park.'
    print(json.dumps({'decision': 'block', 'reason': reason}))


def argument_refusal(args, record):
    """The record-dependent argument checks, made before any mutation (KPR-797
    pre-PR r5): finish on an unfinished record, and interrupt on a releasing
    driver record, require --refresher-stopped. A completed record needs
    neither (finish verifies it read-only; interrupt refuses it as a state)."""
    if record['status'] == 'completed':
        return
    if args.command == 'finish':
        require(args.refresher_stopped, '--refresher-stopped confirms the process AND every in-flight refresh request are quiescent')
    if args.command == 'interrupt':
        r = record['request']
        if r['mode'] == 'driver' and not lane_only(r):
            require(args.refresher_stopped, 'interrupt requires a stopped refresher and confirmation all refresh requests are quiescent')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest='command', required=True)
    subs.add_parser('begin').add_argument('request')
    for name in ('run', 'finish', 'status', 'interrupt'):
        sub = subs.add_parser(name)
        sub.add_argument('record')
        if name in ('finish', 'interrupt'):
            sub.add_argument('--refresher-stopped', action='store_true')
        if name == 'interrupt':
            sub.add_argument('--reason', required=True)
            sub.add_argument('--workers-stopped', action='store_true')
    subs.add_parser('hook-stop').add_argument('payload')
    args = parser.parse_args(argv)
    park = None
    try:
        if args.command == 'hook-stop':
            hook_stop(args.payload)
            return 0
        if args.command == 'interrupt':
            # A refused interrupt writes nothing (KPR-797 pre-PR r2): its own
            # arguments are checked before the record is loaded, so the error
            # handler below never records an argument refusal into it.
            require(args.reason.strip() and args.workers_stopped, 'interrupt requires a reason and --workers-stopped confirmation')
        if args.command == 'begin':
            path, record = begin(args.request)
        else:
            path, record = load_record(args.record)
            with locked(path, blocking=False):
                path, record = load_record(args.record)
                park = Park(path, record)
                # Pre-PR r5: a confirmation argument the record requires is
                # checked here, before the save-on-error handler below, so its
                # refusal never records into (mutates) the park record.
                argument_refusal(args, record)
                try:
                    if args.command == 'run':
                        park.run()
                    elif args.command == 'finish':
                        park.finish(args.refresher_stopped)
                    elif args.command == 'interrupt':
                        park.interrupt(args.reason, args.workers_stopped, args.refresher_stopped)
                except (ParkError, OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as exc:
                    if args.command != 'status' and record['status'] != 'completed':
                        record.update(error=str(exc), status='incomplete' if record['status'] != 'interrupted' else 'interrupted')
                        park.save()
                    raise
        print(json.dumps({'record': str(path), **record}))
        return 0
    except (ParkError, OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as exc:
        print(json.dumps({'status': 'incomplete', 'error': str(exc)}))
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
