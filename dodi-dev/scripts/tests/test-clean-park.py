#!/usr/bin/env python3
"""Offline clean-park contract tests: real Git, fake Linear at the curl boundary."""
from contextlib import redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('clean_park', SCRIPTS / 'clean-park.py')
PARK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PARK)
sys.path.insert(0, str(SCRIPTS))
import lane_records as LR  # noqa: E402  (the brief round trip, KPR-797 § 11)
import epic_step as ES  # noqa: E402
FAKE_CURL = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
p = Path(os.environ['PARK_TEST_DB'])
db = json.loads(p.read_text())
payload = json.loads(sys.argv[sys.argv.index('--data') + 1])
q, v = payload['query'], payload['variables']
operation = 'create' if 'commentCreate(' in q else 'update' if 'commentUpdate(' in q else 'read'
db['calls'].append({'operation': operation, 'variables': v})
def save(): p.write_text(json.dumps(db))
if db.pop('transport_fail', False):
    save(); sys.exit(22)
if db.pop('graphql_fail', False):
    save(); print(json.dumps({'errors':[{'message':'fixture failure'}]})); sys.exit(0)
if operation == 'read':
    issue = db['issues'].get(v['id'])
    if not issue:
        issue = next((i for i in db['issues'].values() if i['id'] == v['id']), None)
    if issue and db.get('fail_read_of') == issue['identifier']:
        db.pop('fail_read_of'); save(); sys.exit(22)
    if issue:
        field = 'children' if 'children(' in q else 'comments'
        rows = issue['comments'] if field == 'comments' else [{'id': 'issue-' + c, 'identifier': c} for c in issue.get('children', [])]
        start = int(v.get('after') or 0)
        size = db.get('page_size', 100)
        part = rows[start:start+size]
        data = {'issue': {'id': issue['id'], 'identifier': issue['identifier'], field: {'nodes': part, 'pageInfo': {'hasNextPage': start + size < len(rows), 'endCursor': str(start + size)}}}}
        if field in db.get('null_has_next', []):  # KPR-797 pre-PR r4: a page without its pagination fact
            data['issue'][field]['pageInfo']['hasNextPage'] = None
    else: data = {'issue': None}
else:
    if db.get('fail_operation') == operation:
        db.pop('fail_operation'); save()
        print(json.dumps({'data': {'commentCreate' if operation == 'create' else 'commentUpdate': {'success':False}}})); sys.exit(0)
    db['mutations'].append({'operation':operation, 'variables':v})
    if operation == 'create':
        issue = next(i for i in db['issues'].values() if i['id'] == v['input']['issueId'])
        c = {'id':'brief-' + str(len(db['mutations'])), 'body': v['input']['body'], 'createdAt':'2026-01-01T00:00:00Z'}
        issue['comments'].append(c)
        data = {'commentCreate': {'success': True, 'comment':{'id':c['id']}}}
    else:
        c = next(c for i in db['issues'].values() for c in i['comments'] if c['id'] == v['id'])
        c['body'] = v['input']['body']
        data = {'commentUpdate': {'success':True}}
    if db.get('lose_reply_operation') == operation:
        db.pop('lose_reply_operation'); save(); sys.exit(22)
save()
print(json.dumps({'data':data}))
'''


NEW_MARKER = 'keepur-clean-park'
LEGACY_MARKER = 'dodi-clean-park'  # 0.23.1 parks; accepted on read only.


def marker_for(park_id, name):
    return '<!-- ' + name + ':' + park_id + ' -->'


def ticket_body(session='workflow', state='<open>'):
    return f'# Ticket Claim\n\n- Session run id: `{session}`\n- Exit state: `{state}`\n- Evidence: `<pending>`\n- Exited at: `<pending>`'


def driver_body(session='workflow', state='open', age=0):
    refreshed = PARK.dt.datetime.now(PARK.dt.timezone.utc) - PARK.dt.timedelta(minutes=age)
    return f'# Driver Claim\n\n- Session run id: `{session}`\n- Refreshed at: `{refreshed.isoformat()}`\n- Lease window: `45m`\n- Exit state: `{state}`\n- Released at: `<pending>`'


def scrubbed_environ():
    """os.environ without inherited KPR_* or DODI_* settings."""
    return {k: v for k, v in os.environ.items() if not k.startswith(('KPR_', 'DODI_'))}


class CleanParkTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='clean-park-test-')
        self.root = Path(self.temp.name)
        self.work = self.root / 'work'
        self.remote = self.root / 'remote.git'
        self.home = self.root / 'state'
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        curl = self.bin / 'curl'
        curl.write_text(FAKE_CURL)
        curl.chmod(0o755)
        self.env = dict(scrubbed_environ(), KPR_CLEAN_PARK_HOME=str(self.home), PARK_TEST_DB=str(self.root / 'db.json'), PATH=str(self.bin) + os.pathsep + os.environ['PATH'], LINEAR_API_KEY='fixture-only')
        self.env.pop('CLAUDE_CODE_SESSION_ID', None)
        self.git('init', '--bare', str(self.remote), cwd=self.root)
        self.git('init', str(self.work), cwd=self.root)
        self.git('config', 'user.name', 'Fixture')
        self.git('config', 'user.email', 'fixture@example.invalid')
        self.git('checkout', '-b', 'codex/park-fixture')
        (self.work / 'artifact.txt').write_text('saved work\n')
        self.git('add', 'artifact.txt')
        self.git('commit', '-m', 'fixture')
        self.git('remote', 'add', 'origin', str(self.remote))
        self.manifest = self.root / 'manifest.jsonl'
        self.manifest.write_text('')
        self.request = {'session_id':'workflow', 'native_session_id':'native-other', 'worktree':str(self.work), 'branch':'codex/park-fixture', 'remote':'origin', 'manifest':str(self.manifest), 'ticket_id':'DOD-1', 'ticket_claim_id':'ticket-claim', 'seam':'verifying', 'cause':'stalled', 'brief':'Next: open PR. Reason: verification complete. Concerns: none. Interrupted work: none. Review executor and ledger: recorded.'}
        self.db = {'issues': {'DOD-1': {'id':'issue-1','identifier':'DOD-1','comments':[{'id':'ticket-claim','body':ticket_body(),'createdAt':'2026-01-01T00:00:00Z'}]}, 'DOD-900': {'id':'issue-epic','identifier':'DOD-900','comments':[{'id':'driver-claim','body':driver_body(),'createdAt':'2026-01-01T00:00:00Z'}]}}, 'calls':[], 'mutations':[]}
        self.save_db()
        self.refresher = None

    def tearDown(self):
        if self.refresher is not None:
            self.stop_refresher()
        self.temp.cleanup()

    def git(self, *args, cwd=None):
        p = subprocess.run(['git', *args], cwd=cwd or self.work, text=True, capture_output=True)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout.strip()

    def save_db(self):
        (self.root / 'db.json').write_text(json.dumps(self.db))

    def read_db(self):
        self.db = json.loads((self.root / 'db.json').read_text())
        return self.db

    def invoke(self, *args, ok=True, cwd=None, env=None):
        p = subprocess.run([str(SCRIPTS / 'clean-park.sh'), *map(str,args)], cwd=cwd or self.root, env=env or self.env, text=True, capture_output=True)
        self.assertEqual(p.returncode, 0 if ok else 2, p.stdout + p.stderr)
        return json.loads(p.stdout)

    def arm(self):
        path = self.root / 'request.json'
        path.write_text(json.dumps(self.request))
        self.record = self.invoke('begin', path)['record']
        return self.record

    def driver(self):
        self.refresher = subprocess.Popen([sys.executable, '-c', 'import sys; sys.stdin.read()'], stdin=subprocess.PIPE)
        self.request.update(mode='driver', driver={'epic_id':'DOD-900','claim_id':'driver-claim','refresher_pid':self.refresher.pid,'exit_state':'refresh-park'})

    def stop_refresher(self):
        self.refresher.stdin.close()
        self.assertEqual(self.refresher.wait(timeout=5), 0)
        self.refresher = None

    def claim_text(self, cid):
        db = self.read_db()
        return next(c['body'] for i in db['issues'].values() for c in i['comments'] if c['id'] == cid)

    def hook(self, native='native-other', active=False):
        p = subprocess.run([str(SCRIPTS/'hook-clean-park.sh')], input=json.dumps({'session_id':native,'stop_hook_active':active}), cwd='/', env=self.env, text=True, capture_output=True)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p

    def test_manual_and_completed_recheck_do_not_mutate(self):
        self.arm()
        done = self.invoke('run', self.record)
        self.assertEqual(done['status'], 'completed')
        self.assertEqual(done['sha'], self.git('rev-parse','HEAD'))
        self.assertIn('`RESUMABLE`', self.claim_text('ticket-claim'))
        count = len(self.read_db()['mutations'])
        self.invoke('run', self.record)
        self.assertEqual(len(self.read_db()['mutations']), count)
        self.assertEqual(self.hook().stdout, '')
        self.assertEqual(self.hook(active=True).stdout, '')

    def test_begin_before_final_commit_and_mature_epic_branch(self):
        self.git('checkout','-b','codex/epic')
        self.request['branch'] = 'codex/epic'
        (self.work/'artifact.txt').write_text('intended unfinished work')
        self.arm()
        self.assertNotIn('sha', self.invoke('status',self.record))
        self.invoke('run',self.record,ok=False)
        self.git('add','artifact.txt'); self.git('commit','-m','finish intended artifacts')
        self.assertEqual(self.invoke('run',self.record)['status'],'completed')

    def test_dirty_worktree_blocks_push(self):
        self.arm(); (self.work/'untracked').write_text('dirty')
        result = self.invoke('run',self.record,ok=False)
        self.assertIn('dirty',result['error'])
        self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.git('ls-remote',str(self.remote)), '')

    def test_wrong_branch_and_relative_worktree_rejected(self):
        self.request['worktree']='.'
        path=self.root/'request.json'; path.write_text(json.dumps(self.request))
        self.invoke('begin',path,ok=False)
        self.request['worktree']=str(self.work)
        self.request['branch']='codex/wrong'; self.arm()
        self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])

    def test_unreaped_and_foreign_manifest_records(self):
        self.arm()
        for row in ({'worker_id':'w','session_id':'workflow'}, {'worker_id':'w','session_id':'foreign'}):
            self.manifest.write_text(json.dumps(row)+'\n')
            self.invoke('run',self.record,ok=False)
        self.manifest.write_text(json.dumps({'worker':'w','session_id':'workflow'})+'\n'+json.dumps({'worker':'w','reaped':True})+'\n')
        self.assertEqual(self.invoke('run',self.record)['status'],'completed')

    def test_exact_foreign_or_closed_claim_is_never_released(self):
        self.arm()
        self.db['issues']['DOD-1']['comments'][0]['body']=ticket_body('foreign')
        self.save_db(); self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])
        self.db['issues']['DOD-1']['comments'][0]['body']=ticket_body(state='completed')
        self.save_db(); self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])

    def test_newer_equal_or_closed_successor_blocks_all_writes(self):
        self.arm()
        for created, state in [('2026-02-01T00:00:00Z','<open>'), ('2026-01-01T00:00:00Z','<open>'), ('2026-01-01T01:00:00+01:00','<open>'), ('2026-02-01T00:00:00Z','completed')]:
            with self.subTest(created=created, state=state):
                self.db['issues']['DOD-1']['comments'][1:] = [{'id':'successor-claim','body':ticket_body('successor',state),'createdAt':created}]
                self.save_db()
                failure=self.invoke('run',self.record,ok=False)
                self.assertIn('superseded or ambiguous: successor-claim',failure['error'])
                self.assertEqual(self.git('ls-remote',str(self.remote)), '')
                self.assertFalse(self.read_db()['mutations'])
                self.assertEqual(self.claim_text('ticket-claim'),ticket_body())
                self.assertEqual(self.claim_text('successor-claim'),ticket_body('successor',state))

    def test_older_ticket_claims_allow_exact_current_claim_release(self):
        self.db['issues']['DOD-1']['comments'].extend([
            {'id':'stale-claim','body':ticket_body('stale'),'createdAt':'2025-01-01T00:00:00Z'},
            {'id':'historical-claim','body':ticket_body('historical','completed'),'createdAt':'2025-02-01T00:00:00Z'},
        ])
        self.save_db(); self.arm()
        self.assertEqual(self.invoke('run',self.record)['status'],'completed')
        self.assertEqual(self.claim_text('stale-claim'),ticket_body('stale'))
        self.assertEqual(self.claim_text('historical-claim'),ticket_body('historical','completed'))
        updates=[m['variables']['id'] for m in self.read_db()['mutations'] if m['operation']=='update']
        self.assertEqual(updates,['ticket-claim'])

    def assert_ticket_takeover_at(self, boundary, driver=False):
        if driver:
            self.driver()
        self.arm()
        with patch.dict(os.environ,self.env,clear=True):
            path,record=PARK.load_record(self.record)
            park=PARK.Park(path,record)
            actual=park.before_mutation
            attempts=[]
            snapshot={}
            with patch.object(park,'git',wraps=park.git) as git:
                def lose_before_boundary():
                    attempts.append(1)
                    if len(attempts)==boundary:
                        self.read_db()['issues']['DOD-1']['comments'].append({'id':'successor-claim','body':ticket_body('successor'),'createdAt':'2026-02-01T00:00:00Z'})
                        self.save_db()
                        snapshot['mutations']=list(self.db['mutations'])
                        snapshot['pushes']=sum(c.args[0]=='push' for c in git.call_args_list)
                    return actual()
                with patch.object(park,'before_mutation',side_effect=lose_before_boundary):
                    with self.assertRaisesRegex(PARK.ParkError,'superseded or ambiguous'):
                        park.run()
                self.assertEqual(sum(c.args[0]=='push' for c in git.call_args_list),snapshot['pushes'])
        self.assertEqual(self.read_db()['mutations'],snapshot['mutations'])
        self.assertEqual(self.claim_text('ticket-claim'),ticket_body())
        self.assertEqual(self.claim_text('successor-claim'),ticket_body('successor'))

    def test_ticket_takeover_before_push(self):
        self.assert_ticket_takeover_at(1)
        self.assertEqual(self.git('ls-remote',str(self.remote)), '')

    def test_ticket_takeover_before_brief(self):
        self.assert_ticket_takeover_at(2)

    def test_ticket_takeover_before_release(self):
        self.assert_ticket_takeover_at(3)

    def test_driver_ticket_takeover_before_epic_brief(self):
        self.assert_ticket_takeover_at(3,driver=True)

    def test_driver_ticket_takeover_before_release(self):
        self.assert_ticket_takeover_at(4,driver=True)

    def test_transport_graphql_and_mutation_failure_retry(self):
        self.arm()
        for key, value in [('transport_fail',True),('graphql_fail',True),('fail_operation','create'),('fail_operation','update')]:
            self.read_db()[key]=value; self.save_db()
            self.invoke('run',self.record,ok=False)
            self.assertEqual(self.invoke('status',self.record)['status'],'incomplete')
        self.assertEqual(self.invoke('run',self.record)['status'],'completed')
        briefs=[c for c in self.read_db()['issues']['DOD-1']['comments'] if c['body'].startswith('# Continuation Brief')]
        self.assertEqual(len(briefs),1)

    def test_lost_creation_response_reuses_exact_brief(self):
        self.db['lose_reply_operation']='create'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        self.invoke('run',self.record)
        self.assertEqual(sum(m['operation']=='create' for m in self.read_db()['mutations']),1)

    def test_lost_ticket_release_response_reuses_exact_release(self):
        self.db['lose_reply_operation']='update'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        self.read_db()['issues']['DOD-1']['comments'].append({'id':'successor-claim','body':ticket_body('successor'),'createdAt':'2026-02-01T00:00:00Z'})
        self.save_db(); mutations=list(self.db['mutations'])
        self.invoke('run',self.record)
        self.invoke('run',self.record)
        self.assertEqual(self.read_db()['mutations'],mutations)
        self.assertEqual(sum(m['operation']=='update' for m in self.read_db()['mutations']),1)
        self.assertEqual(self.claim_text('successor-claim'),ticket_body('successor'))

    def test_released_ticket_retry_never_repushes_missing_anchor(self):
        self.db['lose_reply_operation']='update'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        mutations=list(self.read_db()['mutations'])
        self.git('--git-dir='+str(self.remote),'update-ref','-d','refs/heads/codex/park-fixture')
        failure=self.invoke('run',self.record,ok=False)
        self.assertIn('remote no longer matches',failure['error'])
        self.assertEqual(self.git('ls-remote',str(self.remote)), '')
        self.assertEqual(self.read_db()['mutations'],mutations)

    def test_released_ticket_retry_never_recreates_missing_brief(self):
        self.db['lose_reply_operation']='update'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        self.read_db()
        self.db['issues']['DOD-1']['comments'][:]=[c for c in self.db['issues']['DOD-1']['comments'] if c['id']=='ticket-claim']
        self.save_db(); mutations=list(self.db['mutations'])
        failure=self.invoke('run',self.record,ok=False)
        self.assertIn('saved continuation brief is missing',failure['error'])
        self.assertEqual(self.read_db()['mutations'],mutations)

    def test_anchor_never_moves_on_retry(self):
        self.db['fail_operation']='create'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        saved=self.invoke('status',self.record)['sha']
        (self.work/'artifact.txt').write_text('newer unrelated work')
        self.git('add','artifact.txt'); self.git('commit','-m','newer')
        failure=self.invoke('run',self.record,ok=False)
        self.assertIn('HEAD changed',failure['error'])
        self.assertEqual(self.invoke('status',self.record)['sha'],saved)

    def test_remote_push_url_is_locked_and_non_fast_forward_refused(self):
        self.db['fail_operation']='create'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        other=self.root/'other.git'; self.git('init','--bare',str(other),cwd=self.root)
        self.git('remote','set-url','origin',str(other))
        self.invoke('run',self.record,ok=False)
        self.assertEqual(self.git('ls-remote',str(other)), '')

    def test_driver_two_stage_shutdown_and_completed_receipt(self):
        self.driver(); self.arm()
        waiting=self.invoke('run',self.record)
        self.assertEqual(waiting['phase'],'awaiting-refresher-stop')
        self.assertIn('`open`',self.claim_text('driver-claim'))
        count=len(self.read_db()['mutations'])
        self.invoke('run',self.record)
        self.invoke('finish',self.record,ok=False)
        self.invoke('finish',self.record,'--refresher-stopped',ok=False)
        self.assertEqual(len(self.read_db()['mutations']),count)
        self.stop_refresher()
        self.assertEqual(self.invoke('finish',self.record,'--refresher-stopped')['status'],'completed')
        self.assertIn('`refresh-park`',self.claim_text('driver-claim'))
        count=len(self.read_db()['mutations']); self.invoke('finish',self.record)
        self.assertEqual(len(self.read_db()['mutations']),count)

    def test_lost_ticket_release_retry_allows_driver_finish_after_ticket_successor(self):
        self.driver()
        self.db['lose_reply_operation']='update'; self.save_db(); self.arm()
        self.invoke('run',self.record,ok=False)
        self.read_db()['issues']['DOD-1']['comments'].append({'id':'successor-claim','body':ticket_body('successor'),'createdAt':'2026-02-01T00:00:00Z'})
        self.save_db(); mutations=list(self.db['mutations'])
        self.assertEqual(self.invoke('run',self.record)['phase'],'awaiting-refresher-stop')
        self.assertEqual(self.read_db()['mutations'],mutations)
        self.stop_refresher()
        self.assertEqual(self.invoke('finish',self.record,'--refresher-stopped')['status'],'completed')
        added=self.read_db()['mutations'][len(mutations):]
        self.assertEqual([(m['operation'],m['variables']['id']) for m in added],[('update','driver-claim')])
        self.assertEqual(self.claim_text('successor-claim'),ticket_body('successor'))

    def test_delayed_refresh_must_settle_before_release(self):
        self.driver(); self.arm(); self.invoke('run',self.record)
        self.invoke('finish',self.record,'--refresher-stopped',ok=False)
        # The refresh still owns its process/request. Its delayed write lands
        # while the claim is open, then caller joins it before finish.
        self.read_db()['issues']['DOD-900']['comments'][0]['body']=driver_body()
        self.save_db(); self.stop_refresher()
        self.invoke('finish',self.record,'--refresher-stopped')
        self.assertIn('`refresh-park`',self.claim_text('driver-claim'))

    def test_driver_fence_stale_foreign_and_oldest_fresh(self):
        self.driver(); self.arm()
        original=self.db['issues']['DOD-900']['comments'][0]
        for body in [driver_body(age=46),driver_body('foreign'),driver_body(state='parked')]:
            original['body']=body; self.save_db(); self.invoke('run',self.record,ok=False)
            self.assertFalse(self.read_db()['mutations'])
            original=self.db['issues']['DOD-900']['comments'][0]
        original['body']=driver_body()
        self.db['issues']['DOD-900']['comments'].append({'id':'older','body':driver_body('older'),'createdAt':'2025-01-01T00:00:00Z'})
        self.save_db(); self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])

    def test_fence_keeps_future_competitors_and_reads_short_windows_as_their_own(self):
        self.driver(); self.arm()
        competitor={'id':'older','body':driver_body('older',age=-5),'createdAt':'2025-01-01T00:00:00Z'}
        self.db['issues']['DOD-900']['comments'].append(competitor)
        self.save_db(); self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])
        # Pre-PR r4 (KPR-869 § 7, "every staleness reader judges a claim by
        # its own recorded window", as driver-claim.sh verify selects): a 1m
        # competitor refreshed two minutes ago is stale by its own window, so
        # the fence passes it by.
        self.db['issues']['DOD-900']['comments'][-1]['body']=driver_body('older',age=2).replace('`45m`','`1m`')
        self.save_db(); self.invoke('run',self.record)
        self.assertTrue(self.read_db()['mutations'])

    def test_fence_never_refuses_a_fresh_owner_over_a_claim_past_its_own_window(self):
        # Pre-PR r4 (KPR-869 § 7): this driver holds a fresh 45m claim; an
        # older driver's 20m claim, refreshed 30 minutes ago, is stale by its
        # own window, so this driver is the oldest fresh and the fence passes.
        self.driver(); self.arm()
        competitor={'id':'older','body':driver_body('older',age=30).replace('`45m`','`20m`'),'createdAt':'2025-01-01T00:00:00Z'}
        self.db['issues']['DOD-900']['comments'].append(competitor)
        self.save_db(); self.invoke('run',self.record)
        self.assertTrue(self.read_db()['mutations'])

    def test_fence_reads_an_older_drivers_own_window(self):
        # KPR-869 § 7: this driver holds a 20m claim; an older driver's 45m
        # claim, refreshed 30 minutes ago, is fresh by its own window, so the
        # fence refuses (it is older, hence the oldest fresh); one past its own
        # 45m is stale, and the fence passes it by.
        self.driver(); self.arm()
        self.db['issues']['DOD-900']['comments'][0]['body']=driver_body().replace('`45m`','`20m`')
        competitor={'id':'older','body':driver_body('older',age=30),'createdAt':'2025-01-01T00:00:00Z'}
        self.db['issues']['DOD-900']['comments'].append(competitor)
        self.save_db(); self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])
        self.db['issues']['DOD-900']['comments'][-1]['body']=driver_body('older',age=50)
        self.save_db(); self.invoke('run',self.record)
        self.assertTrue(self.read_db()['mutations'])

    def test_driver_fence_checked_at_each_preparation_mutation(self):
        self.driver(); self.arm()
        with patch.dict(os.environ,self.env,clear=True):
            path,record=PARK.load_record(self.record)
            park=PARK.Park(path,record)
            calls=[]
            actual=park.driver_fence
            def fence(*args,**kwargs):
                calls.append('fence'); return actual(*args,**kwargs)
            def update(cid,body):
                self.assertEqual(calls[-1],'fence'); calls.append('update')
                return PARK.Park.update_claim(park,cid,body)
            with patch.object(park,'driver_fence',side_effect=fence), patch.object(park,'update_claim',side_effect=update):
                park.run()
            self.assertEqual(calls.count('fence'),5)  # initial + push + 2 briefs + release

    def assert_fence_loss_at(self, boundary):
        self.driver(); self.arm()
        with patch.dict(os.environ,self.env,clear=True):
            path,record=PARK.load_record(self.record)
            park=PARK.Park(path,record)
            actual=park.before_mutation
            attempts=[]
            def lose_before_boundary():
                attempts.append(1)
                if len(attempts)==boundary:
                    self.read_db()['issues']['DOD-900']['comments'][0]['body']=driver_body(state='taken-over')
                    self.save_db()
                return actual()
            with patch.object(park,'before_mutation',side_effect=lose_before_boundary):
                with self.assertRaisesRegex(PARK.ParkError,'no longer open'):
                    park.run()
        self.assertEqual(len(self.read_db()['mutations']),max(0,boundary-2))
        self.assertIn('`<open>`',self.claim_text('ticket-claim'))

    def test_lost_fence_before_push(self):
        self.assert_fence_loss_at(1)
        self.assertEqual(self.git('ls-remote',str(self.remote)), '')

    def test_lost_fence_before_ticket_brief(self):
        self.assert_fence_loss_at(2)

    def test_lost_fence_before_epic_brief(self):
        self.assert_fence_loss_at(3)

    def test_lost_fence_before_ticket_release(self):
        self.assert_fence_loss_at(4)

    def test_failed_push_and_non_fast_forward_never_release(self):
        self.arm()
        hook=self.remote/'hooks/pre-receive'
        hook.write_text('#!/bin/sh\nexit 1\n'); hook.chmod(0o755)
        self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])
        hook.unlink()
        self.git('push','origin','HEAD:refs/heads/codex/park-fixture')
        writer=self.root/'writer'
        self.git('clone','--branch','codex/park-fixture',str(self.remote),str(writer),cwd=self.root)
        self.git('config','user.name','Fixture',cwd=writer)
        self.git('config','user.email','fixture@example.invalid',cwd=writer)
        (writer/'artifact.txt').write_text('remote successor')
        self.git('add','artifact.txt',cwd=writer); self.git('commit','-m','successor',cwd=writer)
        self.git('push','origin','HEAD:refs/heads/codex/park-fixture',cwd=writer)
        successor=self.git('rev-parse','HEAD',cwd=writer)
        self.invoke('run',self.record,ok=False)
        self.assertIn(successor,self.git('ls-remote',str(self.remote)))
        self.assertFalse(self.read_db()['mutations'])

    def test_dead_refresher_blocks_preparation(self):
        self.driver(); self.arm(); self.stop_refresher()
        self.invoke('run',self.record,ok=False)
        self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.git('ls-remote',str(self.remote)), '')

    def test_corrupt_armed_evidence_blocks_repeatedly_without_erasing_it(self):
        self.arm()
        Path(self.record).write_text('broken JSON')
        self.assertEqual(json.loads(self.hook().stdout)['decision'],'block')
        repeated=json.loads(self.hook(active=True).stdout)
        self.assertEqual(repeated['decision'],'block')
        self.assertIn('incomplete',repeated['reason'])
        self.assertEqual(Path(self.record).read_text(),'broken JSON')

    def test_finish_lost_fence_never_releases_successor(self):
        self.driver(); self.arm(); self.invoke('run',self.record); self.stop_refresher()
        self.read_db()['issues']['DOD-900']['comments'][0]['body']=driver_body(state='taken-over')
        self.db['issues']['DOD-900']['comments'].append({'id':'successor-driver','body':driver_body('next'),'createdAt':'2026-01-02T00:00:00Z'})
        self.save_db(); count=len(self.db['mutations'])
        self.invoke('finish',self.record,'--refresher-stopped',ok=False)
        self.assertEqual(len(self.read_db()['mutations']),count)
        self.assertIn('`open`',self.claim_text('successor-driver'))

    def test_lost_driver_release_response_is_read_back_without_releasing_twice(self):
        self.driver(); self.arm(); self.invoke('run',self.record); self.stop_refresher()
        self.read_db()['lose_reply_operation']='update'; self.save_db()
        self.invoke('finish',self.record,'--refresher-stopped',ok=False)
        count=len(self.read_db()['mutations'])
        self.invoke('finish',self.record,'--refresher-stopped')
        self.assertEqual(len(self.read_db()['mutations']),count)

    def test_interrupt_releases_nothing_and_preserves_failure(self):
        self.arm(); (self.work/'dirty').write_text('dirty'); self.invoke('run',self.record,ok=False)
        result=self.invoke('interrupt',self.record,'--reason','cannot finish','--workers-stopped')
        self.assertEqual(result['status'],'interrupted'); self.assertIn('dirty',result['error'])
        self.assertFalse(result['cleanup_complete']); self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.hook().stdout,'')
        self.assertEqual(self.hook(active=True).stdout,'')
        self.invoke('run',self.record,ok=False)

    def test_refused_interrupt_arguments_write_nothing(self):
        # KPR-797 pre-PR r2: an interrupt refused for its own arguments (no
        # --workers-stopped, a blank reason) is refused before the record is
        # loaded, so the error handler records nothing into it (revert: the
        # record's error and updated_at were rewritten by the refusal).
        self.arm()
        before = Path(self.record).read_text()
        for argv in (('--reason', 'blocked'), ('--reason', '   ', '--workers-stopped')):
            result = self.invoke('interrupt', self.record, *argv, ok=False)
            self.assertIn('--workers-stopped confirmation', result['error'])
            self.assertEqual(Path(self.record).read_text(), before)

    def test_refused_refresher_confirmation_writes_nothing(self):
        # KPR-797 pre-PR r5: a releasing driver record's interrupt, and a
        # finish, without --refresher-stopped are refused before the
        # save-on-error handler, so the refusal never records into the park
        # record (revert: status pending -> incomplete, the error saved).
        self.driver(); self.arm(); self.stop_refresher()
        before = Path(self.record).read_text()
        result = self.invoke('interrupt', self.record, '--reason', 'blocked', '--workers-stopped', ok=False)
        self.assertIn('stopped refresher', result['error'])
        self.assertEqual(Path(self.record).read_text(), before)
        result = self.invoke('finish', self.record, ok=False)
        self.assertIn('--refresher-stopped', result['error'])
        self.assertEqual(Path(self.record).read_text(), before)
        self.assertEqual(self.invoke('status', self.record)['status'], 'pending')

    def test_interrupt_requires_workers_and_refresher_quiescence(self):
        self.driver(); self.arm()
        self.invoke('interrupt',self.record,'--reason','blocked',ok=False)
        self.invoke('interrupt',self.record,'--reason','blocked','--workers-stopped','--refresher-stopped',ok=False)
        self.stop_refresher()
        self.invoke('interrupt',self.record,'--reason','blocked','--workers-stopped',ok=False)
        self.invoke('interrupt',self.record,'--reason','blocked','--workers-stopped','--refresher-stopped')
        self.assertFalse(self.read_db()['mutations'])

    def test_hook_unarmed_pending_retry_native_id_and_changed_cwd(self):
        self.assertEqual(self.hook().stdout,'')
        self.arm()
        self.assertEqual(self.hook('workflow').stdout,'')
        self.assertEqual(json.loads(self.hook().stdout)['decision'],'block')
        repeat=json.loads(self.hook(active=True).stdout)
        self.assertEqual(repeat['decision'],'block')
        self.assertIn('explicitly interrupt',repeat['reason'])
        self.assertIn('do not retry Stop',repeat['reason'])
        self.assertEqual(self.invoke('status',self.record)['status'],'pending')

    def test_repeated_stop_with_live_worker_and_refresher_requires_explicit_interrupt(self):
        self.driver(); self.arm()
        self.manifest.write_text(json.dumps({'worker_id':'w','session_id':'workflow'})+'\n')
        for active in (False,True,True):
            self.assertEqual(json.loads(self.hook(active=active).stdout)['decision'],'block')
        self.invoke('interrupt',self.record,'--reason','cannot finish','--workers-stopped','--refresher-stopped',ok=False)
        self.assertEqual(json.loads(self.hook(active=True).stdout)['decision'],'block')
        with self.manifest.open('a') as manifest:
            manifest.write(json.dumps({'worker_id':'w','reaped':True})+'\n')
        self.invoke('interrupt',self.record,'--reason','cannot finish','--workers-stopped','--refresher-stopped',ok=False)
        self.assertEqual(json.loads(self.hook(active=True).stdout)['decision'],'block')
        self.stop_refresher()
        self.assertEqual(json.loads(self.hook(active=True).stdout)['decision'],'block')
        result=self.invoke('interrupt',self.record,'--reason','cannot finish','--workers-stopped','--refresher-stopped')
        self.assertEqual(result['status'],'interrupted')
        self.assertFalse(result['cleanup_complete'])
        self.assertEqual(self.hook(active=True).stdout,'')
        self.assertFalse(self.read_db()['mutations'])

    def test_native_environment_id_is_supported_and_pending_cannot_be_replaced(self):
        self.request.pop('native_session_id'); self.env['CLAUDE_CODE_SESSION_ID']='native-env'
        self.arm(); self.assertEqual(json.loads(self.hook('native-env').stdout)['decision'],'block')
        self.request['session_id']='another-workflow'
        path=self.root/'request.json'; path.write_text(json.dumps(self.request))
        self.invoke('begin',path,ok=False)

    def test_paginated_claim_and_brief_lookup(self):
        self.db['page_size']=1
        self.db['issues']['DOD-1']['comments'].insert(0,{'id':'other','body':'Some old comment','createdAt':'2025-01-01T00:00:00Z'})
        self.save_db(); self.arm(); self.invoke('run',self.record)

    def test_mature_source_branch_pushes_to_epic_checked_out_elsewhere(self):
        epic_worktree = self.work
        original_sha = self.git('rev-parse', 'HEAD')
        self.git('branch', '-m', 'codex/epic')
        self.git('push', 'origin', 'HEAD:refs/heads/codex/epic')
        mature_worktree = self.root / 'mature-worktree'
        self.git('worktree', 'add', '-b', 'codex/mature-DOD-1', str(mature_worktree), 'HEAD')
        self.work = mature_worktree
        (self.work / 'spec.md').write_text('durable mature artifact\n')
        self.git('add', 'spec.md')
        self.git('commit', '-m', 'mature artifact')
        self.request.update(worktree=str(self.work), source_branch='codex/mature-DOD-1', branch='codex/epic', seam='spec-reviewing')
        self.arm()
        result = self.invoke('run', self.record)
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(self.git('rev-parse', 'HEAD', cwd=epic_worktree), original_sha)
        self.assertEqual(self.git('ls-remote', 'origin', 'refs/heads/codex/epic').split()[0], result['sha'])
        self.assertEqual(self.git('ls-remote', 'origin', 'refs/heads/codex/mature-DOD-1'), '')

    def test_wrong_source_branch_blocks_before_mutation(self):
        self.request['source_branch'] = 'codex/different-source'
        self.arm()
        self.invoke('run', self.record, ok=False)
        self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.git('ls-remote', 'origin'), '')

    def test_older_legacy_claim_without_session_does_not_block_parking(self):
        self.db['issues']['DOD-1']['comments'].append({'id':'legacy', 'body':'# Ticket Claim\n\n- Exit state: `completed`', 'createdAt':'2025-01-01T00:00:00Z'})
        self.save_db()
        self.arm()
        self.assertEqual(self.invoke('run', self.record)['status'], 'completed')

    def test_newer_legacy_claim_without_session_blocks_before_mutation(self):
        self.db['issues']['DOD-1']['comments'].append({'id':'legacy', 'body':'# Ticket Claim\n\n- Exit state: `completed`', 'createdAt':'2026-02-01T00:00:00Z'})
        self.save_db()
        self.arm()
        self.invoke('run', self.record, ok=False)
        self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.git('ls-remote', 'origin'), '')

    def home_env(self, **settings):
        """The fixture env with no home setting, a temp HOME, and `settings`."""
        env = {k: v for k, v in self.env.items() if not k.startswith(('KPR_', 'DODI_'))}
        env.update(HOME=str(self.root / 'home'), **settings)
        return env

    def parks_under(self, directory):
        return sorted(Path(directory).rglob('park-*.json')) if Path(directory).exists() else []

    def begin_with(self, env, ok=True):
        path = self.root / 'request.json'
        path.write_text(json.dumps(self.request))
        return self.invoke('begin', path, ok=ok, env=env)

    def test_env_home_new_wins_over_legacy(self):
        new, legacy = self.root / 'kpr', self.root / 'dodi'
        record = Path(self.begin_with(self.home_env(KPR_CLEAN_PARK_HOME=str(new), DODI_CLEAN_PARK_HOME=str(legacy)))['record'])
        self.assertEqual(record.parent, new.resolve())
        self.assertEqual(self.parks_under(legacy), [])
        self.assertEqual(self.parks_under(self.root / 'home'), [])

    def test_env_home_legacy_alone_is_honored(self):
        legacy = self.root / 'dodi'
        record = Path(self.begin_with(self.home_env(DODI_CLEAN_PARK_HOME=str(legacy)))['record'])
        self.assertEqual(record.parent, legacy.resolve())
        self.assertEqual(self.parks_under(self.root / 'home'), [])

    def test_env_home_neither_uses_default(self):
        (self.root / 'home').mkdir()
        record = Path(self.begin_with(self.home_env())['record'])
        self.assertTrue(record.parent.is_relative_to((self.root / 'home').resolve()), record)
        self.assertEqual([path.resolve() for path in self.parks_under(self.root / 'home')], [record.resolve()])

    # Default home resolution (no KPR_/DODI_ home setting, temp HOME per case):
    # an existing ~/.keepur/clean-park, else an existing ~/.dodi/clean-park,
    # else a new ~/.keepur/clean-park. Never copied or merged between the two.
    def resolution_home(self, new=False, legacy=False, legacy_mode=0o700):
        home = self.root / 'home'
        home.mkdir()
        dirs = {'new': home / '.keepur/clean-park', 'legacy': home / '.dodi/clean-park'}
        if new:
            dirs['new'].mkdir(parents=True, mode=0o700)
        if legacy:
            dirs['legacy'].mkdir(parents=True, mode=0o700)
            (dirs['legacy'] / 'sentinel.json').write_text('{}\n')
            dirs['legacy'].chmod(legacy_mode)
        return home, dirs

    def test_home_resolution_new_only(self):
        home, dirs = self.resolution_home(new=True)
        record = Path(self.begin_with(self.home_env())['record'])
        self.assertEqual(record.parent, dirs['new'].resolve())
        self.assertFalse((home / '.dodi').exists())

    def test_home_resolution_legacy_only_keeps_legacy_and_creates_no_keepur(self):
        home, dirs = self.resolution_home(legacy=True)
        record = Path(self.begin_with(self.home_env())['record'])
        self.assertEqual(record.parent, dirs['legacy'].resolve())
        self.assertEqual(self.invoke('status', record, env=self.home_env())['status'], 'pending')
        self.assertFalse((home / '.keepur').exists())

    def test_home_resolution_both_new_wins_without_merge(self):
        home, dirs = self.resolution_home(new=True, legacy=True)
        record = Path(self.begin_with(self.home_env())['record'])
        self.assertEqual(record.parent, dirs['new'].resolve())
        self.assertEqual(sorted(p.name for p in dirs['legacy'].iterdir()), ['sentinel.json'])
        self.assertFalse((dirs['new'] / 'sentinel.json').exists())
        # The legacy record is not visible through the new home.
        out = self.invoke('status', dirs['legacy'] / record.name, ok=False, env=self.home_env())
        self.assertEqual(out['error'], 'record must be an absolute owner-local park path')

    def test_home_resolution_neither_creates_new_0700(self):
        home, dirs = self.resolution_home()
        record = Path(self.begin_with(self.home_env())['record'])
        self.assertEqual(record.parent, dirs['new'].resolve())
        self.assertEqual(dirs['new'].stat().st_mode & 0o777, 0o700)
        self.assertEqual(record.stat().st_mode & 0o077, 0)
        self.assertFalse((home / '.dodi').exists())

    def test_home_resolution_legacy_keeps_mode_check(self):
        home, dirs = self.resolution_home(legacy=True, legacy_mode=0o755)
        out = self.begin_with(self.home_env(), ok=False)
        self.assertEqual(out['error'], 'state directory must have mode 0700')
        self.assertFalse((home / '.keepur').exists())
        self.assertEqual(sorted(p.name for p in dirs['legacy'].iterdir()), ['sentinel.json'])

    def test_home_resolution_symlinked_new_is_refused_not_skipped(self):
        home, dirs = self.resolution_home(legacy=True)
        target = self.root / 'elsewhere'
        target.mkdir(mode=0o700)
        dirs['new'].parent.mkdir()
        dirs['new'].symlink_to(target)
        out = self.begin_with(self.home_env(), ok=False)
        self.assertEqual(out['error'], 'state directory must belong to this user')
        self.assertEqual(self.parks_under(self.root), [])

    def test_home_resolution_is_once_per_process(self):
        home = self.root / 'home'
        home.mkdir()
        env = self.home_env()
        with patch.dict(os.environ, env, clear=True), patch.object(PARK, '_default_homes', {}):
            first = PARK.default_state_home()
            self.assertEqual(first, home / '.keepur/clean-park')
            (home / '.dodi/clean-park').mkdir(parents=True)
            self.assertEqual(PARK.default_state_home(), first)
            self.assertFalse(first.exists())

    def test_env_home_empty_or_relative_new_is_refused_not_skipped(self):
        for index, bad in enumerate(('', 'relative/state')):
            legacy = self.root / f'dodi-{index}'
            with self.subTest(value=bad):
                out = self.begin_with(self.home_env(KPR_CLEAN_PARK_HOME=bad, DODI_CLEAN_PARK_HOME=str(legacy)), ok=False)
                self.assertEqual(out['status'], 'incomplete')
                self.assertEqual(out['error'], 'KPR_CLEAN_PARK_HOME must be absolute')
                self.assertFalse(legacy.exists())
                self.assertEqual(self.parks_under(self.root / 'home'), [])
                self.assertEqual(self.parks_under(self.root), [])

    def test_env_home_relative_legacy_is_refused_by_name(self):
        out = self.begin_with(self.home_env(DODI_CLEAN_PARK_HOME='relative/state'), ok=False)
        self.assertEqual(out['error'], 'DODI_CLEAN_PARK_HOME must be absolute')
        self.assertEqual(self.parks_under(self.root), [])

    # Marker: new parks emit only keepur-clean-park; every check also accepts
    # the 0.23.1 dodi-clean-park marker, for the same park_id only.
    def as_legacy(self, *args):
        """Run a clean-park command in-process as 0.23.1 did: legacy marker."""
        legacy = lambda park: marker_for(park.record['park_id'], LEGACY_MARKER)
        out = io.StringIO()
        with patch.dict(os.environ, self.env, clear=True), patch.object(PARK.Park, 'marker', legacy), redirect_stdout(out):
            code = PARK.main([*map(str, args)])
        return code, json.loads(out.getvalue())

    def park_id(self):
        return json.loads(Path(self.record).read_text())['park_id']

    def all_bodies(self):
        return [c['body'] for i in self.read_db()['issues'].values() for c in i['comments']]

    def briefs(self, issue='DOD-1'):
        return [c for c in self.read_db()['issues'][issue]['comments'] if c['body'].startswith('# Continuation Brief')]

    def assert_recheck_is_read_only(self, command='run'):
        mutations = list(self.read_db()['mutations'])
        self.assertEqual(self.invoke(command, self.record)['status'], 'completed')
        self.assertEqual(self.read_db()['mutations'], mutations)

    def test_marker_helper_matches_both_names_for_same_park_only(self):
        ours, foreign = 'a' * 64, 'b' * 64
        for name in (NEW_MARKER, LEGACY_MARKER):
            with self.subTest(name=name):
                self.assertTrue(PARK.has_park_marker('x\n' + marker_for(ours, name) + '\ny', ours))
                self.assertFalse(PARK.has_park_marker(marker_for(foreign, name), ours))
                self.assertFalse(PARK.has_park_marker(marker_for(ours[:-1], name), ours))
        self.assertFalse(PARK.has_park_marker('<!-- other-clean-park:' + ours + ' -->', ours))

    def test_new_park_emits_only_new_marker(self):
        self.driver(); self.arm()
        self.invoke('run', self.record); self.stop_refresher()
        self.assertEqual(self.invoke('finish', self.record, '--refresher-stopped')['status'], 'completed')
        new = marker_for(self.park_id(), NEW_MARKER)
        record = json.loads(Path(self.record).read_text())
        self.assertIn(new, record['brief_body'])
        for body in [record['brief_body'], *self.all_bodies()]:
            self.assertNotIn(LEGACY_MARKER, body)
        for cid in ('ticket-claim', 'driver-claim'):
            self.assertIn(new, self.claim_text(cid))
        self.assertEqual([new in b['body'] for issue in ('DOD-1', 'DOD-900') for b in self.briefs(issue)], [True, True])

    def test_legacy_locked_body_unposted_brief_completes_verbatim(self):
        # 0.23.1 locked the anchor and legacy brief_body, then brief creation failed.
        self.db['fail_operation'] = 'create'; self.save_db(); self.arm()
        self.assertEqual(self.as_legacy('run', self.record)[0], 2)
        locked = json.loads(Path(self.record).read_text())['brief_body']
        self.assertIn(marker_for(self.park_id(), LEGACY_MARKER), locked)
        self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        self.assertEqual(json.loads(Path(self.record).read_text())['brief_body'], locked)
        self.assertEqual([b['body'] for b in self.briefs()], [locked])
        self.assert_recheck_is_read_only()

    def test_legacy_posted_brief_is_matched_without_duplicate(self):
        # 0.23.1 posted the legacy-marked brief, then the ticket release failed.
        self.db['fail_operation'] = 'update'; self.save_db(); self.arm()
        self.assertEqual(self.as_legacy('run', self.record)[0], 2)
        self.assertEqual([m['operation'] for m in self.read_db()['mutations']], ['create'])
        legacy = marker_for(self.park_id(), LEGACY_MARKER)
        self.assertEqual(len(self.briefs()), 1)
        self.assertIn(legacy, self.briefs()[0]['body'])
        self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        self.assertEqual([m['operation'] for m in self.read_db()['mutations']], ['create', 'update'])
        self.assertEqual(len(self.briefs()), 1)
        self.assertIn(legacy, self.briefs()[0]['body'])
        # The pending release is a new mutation, so it carries the new marker.
        self.assertIn(marker_for(self.park_id(), NEW_MARKER), self.claim_text('ticket-claim'))
        self.assert_recheck_is_read_only()

    def test_legacy_released_ticket_claim_is_closed_by_us(self):
        # 0.23.1 released the ticket claim with its legacy marker; the reply was lost.
        self.db['lose_reply_operation'] = 'update'; self.save_db(); self.arm()
        self.assertEqual(self.as_legacy('run', self.record)[0], 2)
        claim = self.claim_text('ticket-claim')
        self.assertIn('`RESUMABLE`', claim)
        self.assertIn(marker_for(self.park_id(), LEGACY_MARKER), claim)
        self.assertNotIn(NEW_MARKER, claim)
        mutations = list(self.read_db()['mutations'])
        self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        self.assertEqual(self.read_db()['mutations'], mutations)
        self.assertEqual(self.claim_text('ticket-claim'), claim)
        self.assert_recheck_is_read_only()

    def test_legacy_driver_release_reads_back_and_verifies_completed(self):
        # 0.23.1 ran the whole driver park; the driver release reply was lost.
        self.driver(); self.arm()
        self.assertEqual(self.as_legacy('run', self.record)[1]['phase'], 'awaiting-refresher-stop')
        self.stop_refresher()
        self.read_db()['lose_reply_operation'] = 'update'; self.save_db()
        self.assertEqual(self.as_legacy('finish', self.record, '--refresher-stopped')[0], 2)
        legacy = marker_for(self.park_id(), LEGACY_MARKER)
        for body in [self.claim_text('driver-claim'), self.claim_text('ticket-claim'), *(b['body'] for b in self.briefs() + self.briefs('DOD-900'))]:
            self.assertIn(legacy, body)
            self.assertNotIn(NEW_MARKER, body)
        mutations = list(self.read_db()['mutations'])
        self.assertEqual(self.invoke('finish', self.record, '--refresher-stopped')['status'], 'completed')
        self.assertEqual(self.read_db()['mutations'], mutations)
        self.assert_recheck_is_read_only('finish')
        self.assert_recheck_is_read_only('run')

    def test_legacy_completed_park_rechecks_without_mutation(self):
        self.arm()
        code, done = self.as_legacy('run', self.record)
        self.assertEqual((code, done['status']), (0, 'completed'))
        self.assertTrue(all(NEW_MARKER not in body for body in self.all_bodies()))
        self.assert_recheck_is_read_only()

    def assert_foreign_ticket_marker_is_not_ours(self, name):
        foreign = PARK.digest('another-workflow')
        self.arm()
        # A ticket claim released RESUMABLE under a foreign park.
        released = ticket_body(state='RESUMABLE') + '\n\n' + marker_for(foreign, name)
        self.db['issues']['DOD-1']['comments'][0]['body'] = released
        self.save_db()
        self.assertIn('closed by another operation', self.invoke('run', self.record, ok=False)['error'])
        self.assertFalse(self.read_db()['mutations'])
        self.assertEqual(self.claim_text('ticket-claim'), released)
        # A foreign continuation brief is neither matched nor deduped against.
        self.db['issues']['DOD-1']['comments'][0]['body'] = ticket_body()
        foreign_brief = '# Continuation Brief\n\n' + marker_for(foreign, name) + '\n- Session run id: `another-workflow`'
        self.db['issues']['DOD-1']['comments'].append({'id': 'foreign-brief', 'body': foreign_brief, 'createdAt': '2025-01-01T00:00:00Z'})
        self.save_db()
        self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        self.assertEqual(self.claim_text('foreign-brief'), foreign_brief)
        self.assertEqual(len(self.briefs()), 2)
        self.assertEqual(sum(m['operation'] == 'create' for m in self.read_db()['mutations']), 1)

    def test_foreign_new_marker_ticket_claim_and_brief_are_not_ours(self):
        self.assert_foreign_ticket_marker_is_not_ours(NEW_MARKER)

    def test_foreign_legacy_marker_ticket_claim_and_brief_are_not_ours(self):
        self.assert_foreign_ticket_marker_is_not_ours(LEGACY_MARKER)

    def assert_foreign_driver_marker_is_not_ours(self, name):
        foreign = PARK.digest('another-workflow')
        self.driver(); self.arm(); self.invoke('run', self.record); self.stop_refresher()
        released = driver_body(state='refresh-park') + '\n\n' + marker_for(foreign, name)
        self.read_db()['issues']['DOD-900']['comments'][0]['body'] = released
        self.save_db(); mutations = list(self.db['mutations'])
        self.assertIn('no longer open', self.invoke('finish', self.record, '--refresher-stopped', ok=False)['error'])
        self.assertEqual(self.read_db()['mutations'], mutations)
        self.assertEqual(self.claim_text('driver-claim'), released)

    def test_foreign_new_marker_driver_release_is_not_ours(self):
        self.assert_foreign_driver_marker_is_not_ours(NEW_MARKER)

    def test_foreign_legacy_marker_driver_release_is_not_ours(self):
        self.assert_foreign_driver_marker_is_not_ours(LEGACY_MARKER)

    # Per-park identity (0.32.0): session, ticket and a helper-assigned ordinal.
    def resume_claim(self, cid, ticket='DOD-1', created='2026-02-01T00:00:00Z'):
        """The claim a resumed lane acquires before it can park again."""
        self.read_db()['issues'][ticket]['comments'].append({'id': cid, 'body': ticket_body(), 'createdAt': created})
        self.save_db()

    def commit(self, name, text, cwd=None):
        cwd = cwd or self.work
        (Path(cwd) / name).write_text(text)
        self.git('add', name, cwd=cwd); self.git('commit', '-m', name, cwd=cwd)
        return self.git('rev-parse', 'HEAD', cwd=cwd)

    def test_same_ticket_reparked_in_one_session_opens_next_ordinal(self):
        first = self.arm()
        self.assertEqual(self.invoke('run', first)['status'], 'completed')
        self.assertEqual(self.invoke('status', first)['ordinal'], 1)
        # Re-arming the identical completed request is a read-only recheck, not a new park.
        self.assertEqual(self.arm(), first)
        # A new ordinal must bind the claim acquired on resume, never the released one.
        self.request['seam'] = 'implementing'
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.assertIn('already released this ticket claim', self.invoke('begin', path, ok=False)['error'])
        self.commit('more.txt', 'resumed work\n')
        self.resume_claim('ticket-claim-2')
        self.request['ticket_claim_id'] = 'ticket-claim-2'
        second = self.arm()
        self.assertNotEqual(second, first)
        done = self.invoke('run', second)
        self.assertEqual((done['status'], done['ordinal']), ('completed', 2))
        self.assertNotEqual(done['park_id'], json.loads(Path(first).read_text())['park_id'])
        self.assertEqual(len(self.briefs()), 2)
        for cid, record in (('ticket-claim', first), ('ticket-claim-2', second)):
            claim = self.claim_text(cid)
            self.assertIn('`RESUMABLE`', claim)
            self.assertIn(marker_for(json.loads(Path(record).read_text())['park_id'], NEW_MARKER), claim)
        self.assertEqual(self.hook().stdout, '')

    def test_differing_request_against_incomplete_record_is_refused(self):
        self.db['fail_operation'] = 'create'; self.save_db()
        record = self.arm()
        self.invoke('run', record, ok=False)
        self.assertEqual(self.invoke('status', record)['status'], 'incomplete')
        original = dict(self.request)
        self.request['brief'] = 'A different narrative.'
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.assertIn('different immutable park request', self.invoke('begin', path, ok=False)['error'])
        self.request = original
        self.assertEqual(self.arm(), record)
        self.assertEqual(self.invoke('run', record)['status'], 'completed')

    def test_interrupted_prior_opens_no_new_ordinal(self):
        record = self.arm()
        self.invoke('interrupt', record, '--reason', 'blocked', '--workers-stopped')
        self.resume_claim('ticket-claim-2')
        self.request['ticket_claim_id'] = 'ticket-claim-2'
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.invoke('begin', path, ok=False)
        self.assertEqual(len(self.parks_under(self.home)), 1)

    def write_legacy_record(self):
        """A record exactly as a pre-0.32.0 begin armed it: session-only key."""
        with patch.dict(os.environ, self.env, clear=True):
            r = PARK.validate_request(dict(self.request))
            home = PARK.state_home()
        park_id = PARK.digest(r['session_id'])
        path = home / ('park-' + park_id + '.json')
        PARK.atomic(path, {'version': 1, 'owner_uid': os.getuid(), 'park_id': park_id, 'request': r, 'status': 'pending', 'phase': 'armed', 'brief_ids': {}, 'created_at': PARK.stamp(), 'error': None})
        PARK.atomic(home / ('native-' + PARK.digest(r['native_session_id']) + '.json'), {'native_session_id': r['native_session_id'], 'record': str(path)})
        return str(path)

    def test_pre_032_session_keyed_record_loads_retries_and_finishes(self):
        legacy = self.write_legacy_record()
        self.assertNotIn('ordinal', self.invoke('status', legacy))
        self.assertEqual(json.loads(self.hook().stdout)['decision'], 'block')
        # begin with the same request is a retry of the legacy record, not a new ordinal.
        self.assertEqual(self.arm(), legacy)
        self.db['fail_operation'] = 'create'; self.save_db()
        self.invoke('run', legacy, ok=False)
        self.assertEqual(self.invoke('status', legacy)['status'], 'incomplete')
        self.assertEqual(self.invoke('run', legacy)['status'], 'completed')
        self.assertIn(marker_for(PARK.digest('workflow'), NEW_MARKER), self.claim_text('ticket-claim'))
        self.assertEqual(self.hook().stdout, '')
        # A later re-park of the same ticket in that session opens ordinal 1.
        self.commit('more.txt', 'resumed work\n')
        self.resume_claim('ticket-claim-2')
        self.request['ticket_claim_id'] = 'ticket-claim-2'
        second = self.arm()
        self.assertNotEqual(second, legacy)
        self.assertEqual(self.invoke('run', second)['ordinal'], 1)

    def test_record_identity_is_checked_on_load(self):
        record = self.arm()
        data = json.loads(Path(record).read_text())
        data['ordinal'] = 2
        Path(record).write_text(json.dumps(data))
        self.assertIn('ticket and ordinal', self.invoke('status', record, ok=False)['error'])

    # lane-only (0.32.0): a driver park of one lane among several.
    def add_ticket(self, ticket, cid):
        self.db['issues'][ticket] = {'id': 'issue-' + ticket, 'identifier': ticket, 'comments': [{'id': cid, 'body': ticket_body(), 'createdAt': '2026-01-01T00:00:00Z'}]}
        self.save_db()

    def lane(self, exit_state='lane-only', **fields):
        if self.refresher is None:
            self.driver()
        self.request = dict(self.request, **fields)
        self.request['driver'] = dict(self.request['driver'], exit_state=exit_state)

    def driver_updates(self):
        return [m for m in self.read_db()['mutations'] if m['operation'] == 'update' and m['variables']['id'] == 'driver-claim']

    def live_row(self, worker, ticket):
        return json.dumps({'worker_id': worker, 'session_id': 'workflow', 'ticket': ticket}) + '\n'

    def test_lane_only_completes_without_driver_release_or_refresher_stop(self):
        self.lane(); record = self.arm()
        done = self.invoke('run', record)
        self.assertEqual((done['status'], done['phase']), ('completed', 'done'))
        self.assertNotIn('refresher_quiescent', done)
        self.assertEqual(self.claim_text('driver-claim'), self.db['issues']['DOD-900']['comments'][0]['body'])
        self.assertIn('`open`', self.claim_text('driver-claim'))
        self.assertEqual(self.driver_updates(), [])
        self.assertIsNone(self.refresher.poll())
        self.assertIn('`RESUMABLE`', self.claim_text('ticket-claim'))
        self.assertEqual((len(self.briefs()), len(self.briefs('DOD-900'))), (1, 0))
        self.invoke('finish', record)  # a completed record rechecks read-only
        self.assertEqual(self.hook().stdout, '')

    def test_lane_only_is_rejected_in_manual_mode(self):
        self.request['driver'] = {'epic_id': 'DOD-900', 'claim_id': 'driver-claim', 'refresher_pid': os.getpid(), 'exit_state': 'lane-only'}
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.assertIn('manual mode is refused', self.invoke('begin', path, ok=False)['error'])
        self.assertEqual(self.parks_under(self.home), [])

    def test_lane_only_requires_tracker_identifier(self):
        self.lane(ticket_id='issue-uuid-1')
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.assertIn('tracker identifier', self.invoke('begin', path, ok=False)['error'])

    def test_lane_only_settle_check_is_ticket_scoped(self):
        self.lane()
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        # Its own unreaped worker, or one no ticket attributes, refuses arming: no record, no Stop block.
        for rows in (self.live_row('own', 'DOD-1'), json.dumps({'worker_id': 'legacy', 'session_id': 'workflow'}) + '\n'):
            self.manifest.write_text(rows)
            self.assertIn('unreaped workers', self.invoke('begin', path, ok=False)['error'])
            self.assertEqual(self.parks_under(self.home), [])
            self.assertEqual(self.hook().stdout, '')
        # A sibling lane's live worker does not block this lane's park.
        self.manifest.write_text(self.live_row('sibling', 'DOD-2'))
        record = self.arm()
        self.assertEqual(self.invoke('run', record)['status'], 'completed')

    def test_r17_a_manifest_row_that_does_not_read_refuses_arming(self):
        """Pre-PR r17 (finding 2, the reviewer's repro): the manifest's rows
        pass the one read gate whole (lane_records.gate) before any ownership
        decision. This lane's own unreaped worker whose ticket held a
        lone-surrogate escape or U+FFFD read as another lane's, so the
        lane-only settle check passed with the worker live (revert: armed,
        exit 0, no record refused). Driver Ruling 9 (pre-PR r19): a ticket
        with a lookalike letter (U+041E) passes the gate (r17 refused it
        there as a lookalike) and is refused by its own rule instead, r18's
        attribution: no tracker identifier, so never another lane's."""
        self.lane()
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        for raw in (b'{"worker_id": "own", "session_id": "workflow", "ticket": "DOD-1\\udcff"}\n',
                    '{"worker_id": "own", "session_id": "workflow", "ticket": "DOD-1\ufffd"}\n'.encode(),
                    b'{"worker_id": "own", "session_id": "workflow", "ticket": "DOD-1\xff"}\n',
                    b'{"worker_id": "own", "session_id": "workflow", "tic\\udcffket": "DOD-1"}\n'):
            with self.subTest(raw=raw):
                self.manifest.write_bytes(raw)
                error = self.invoke('begin', path, ok=False)['error']
                self.assertRegex(error, 'lone surrogate|U\\+FFFD|not UTF-8')
                self.assertEqual(self.parks_under(self.home), [])
        with self.subTest(raw='a lookalike ticket'):
            self.manifest.write_bytes('{"worker_id": "own", "session_id": "workflow", "ticket": "D\u041eD-1"}\n'.encode())
            error = self.invoke('begin', path, ok=False)['error']
            self.assertIn('does not read as a tracker identifier', error)
            self.assertEqual(self.parks_under(self.home), [])
        # Pre-PR r19 (the one id rule): a worker id holding an NBSP or a
        # zero-width space is no readable worker id (r18: ASCII whitespace).
        for worker in ('own\u00a0', 'own\u200b'):
            with self.subTest(worker=ascii(worker)):
                self.manifest.write_text(json.dumps({"worker_id": worker, "session_id": "workflow", "ticket": "DOD-1"}) + '\n')
                error = self.invoke('begin', path, ok=False)['error']
                self.assertIn('no readable worker id', error)
                self.assertEqual(self.parks_under(self.home), [])
        # control: a sibling lane's clean live row still arms
        self.manifest.write_text(self.live_row('sibling', 'DOD-2'))
        self.assertEqual(self.arm() is not None, True)

    def test_r18_a_ticket_that_is_no_tracker_identifier_refuses_arming(self):
        """Pre-PR r18 (finding 2, the reviewer's repro): a live row is another
        lane's only when its ticket is a tracker identifier ([A-Z][A-Z0-9]*-
        [0-9]+, ASCII) other than this lane's. `DOD-1 ` and `DOD-1?` passed
        the gate and read as a sibling's, so the settle check armed with
        this lane's worker live (revert: armed); so did a sibling's spelled
        with a leading space, in lower case or with a non-ASCII digit."""
        self.lane()
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        for ticket in ('DOD-1 ', 'DOD-1?', ' DOD-2', 'DOD-2 ', 'dod-2', 'dod-1', 'DOD-\u0662', 'DOD-1\u0662', ''):
            with self.subTest(ticket=ticket):
                self.manifest.write_text(self.live_row('own', ticket))
                error = self.invoke('begin', path, ok=False)['error']
                self.assertIn('unreaped workers', error)
                self.assertEqual(self.parks_under(self.home), [])
        # control: a sibling lane's well-formed live row still arms
        self.manifest.write_text(self.live_row('sibling', 'DOD-2'))
        self.assertEqual(self.arm() is not None, True)

    def test_releasing_record_still_refuses_any_live_row(self):
        self.lane(exit_state='refresh-park')
        self.manifest.write_text(self.live_row('sibling', 'DOD-2'))
        record = self.arm()
        self.assertIn('unreaped workers: sibling', self.invoke('run', record, ok=False)['error'])
        self.assertFalse(self.read_db()['mutations'])

    def test_lane_scoped_interrupt_needs_no_refresher_stop(self):
        self.lane(); record = self.arm()
        (self.work / 'dirty').write_text('dirty')
        self.invoke('run', record, ok=False)
        self.assertEqual(self.invoke('status', record)['status'], 'incomplete')
        first = json.loads(self.hook().stdout)
        self.assertEqual(first['decision'], 'block')
        self.assertIn('leave the refresher running', first['reason'])
        self.assertNotIn('refresher-stopped', first['reason'])
        again = json.loads(self.hook(active=True).stdout)
        self.assertIn('the refresher keeps running', again['reason'])
        self.manifest.write_text(self.live_row('sibling', 'DOD-2'))
        self.invoke('interrupt', record, '--reason', 'cannot push', ok=False)  # still needs --workers-stopped
        result = self.invoke('interrupt', record, '--reason', 'cannot push', '--workers-stopped')
        self.assertEqual(result['status'], 'interrupted')
        self.assertNotIn('refresher_quiescent', result)
        self.assertIsNone(self.refresher.poll())
        self.assertEqual(self.hook().stdout, '')
        self.assertFalse(self.read_db()['mutations'])
        self.assertIn('`<open>`', self.claim_text('ticket-claim'))

    def test_n_lane_park_sequence_releases_driver_once(self):
        # Three deliver lanes on their own child branches, one driver session.
        lanes = [('DOD-1', 'ticket-claim', 'codex/park-fixture')]
        for ticket, cid in (('DOD-2', 'claim-2'), ('DOD-3', 'claim-3')):
            self.add_ticket(ticket, cid)
            self.git('checkout', '-b', 'codex/' + ticket, 'codex/park-fixture')
            self.commit(ticket + '.txt', ticket + ' work\n')
            lanes.append((ticket, cid, 'codex/' + ticket))
        self.manifest.write_text(''.join(self.live_row(t + '-w', t) + json.dumps({'worker_id': t + '-w', 'reaped': True}) + '\n' for t, _, _ in lanes))
        records = []
        for index, (ticket, cid, branch) in enumerate(lanes):
            last = index == len(lanes) - 1
            self.git('checkout', branch)
            self.lane(exit_state='refresh-park' if last else 'lane-only', ticket_id=ticket, ticket_claim_id=cid, branch=branch)
            records.append(self.arm())
            done = self.invoke('run', records[-1])
            if not last:
                self.assertEqual(done['status'], 'completed')
                self.assertEqual(self.driver_updates(), [])
                self.assertIsNone(self.refresher.poll())
                self.assertEqual(self.hook().stdout, '')  # nothing pending across the turn boundary
        self.assertEqual(done['phase'], 'awaiting-refresher-stop')
        self.stop_refresher()
        self.assertEqual(self.invoke('finish', records[-1], '--refresher-stopped')['status'], 'completed')
        self.assertEqual(len(self.driver_updates()), 1)
        self.assertIn('`refresh-park`', self.claim_text('driver-claim'))
        self.assertEqual(self.hook().stdout, '')
        self.assertEqual(len(set(records)), 3)
        for ticket, cid, branch in lanes:
            self.assertIn('`RESUMABLE`', self.claim_text(cid))
            self.assertEqual(len(self.briefs(ticket)), 1)
        self.assertEqual(len(self.briefs('DOD-900')), 1)

    def mature_lanes(self):
        """Two mature worktrees on one shared epic branch, each with its own artifact."""
        self.epic = self.work
        self.git('branch', '-m', 'codex/epic')
        self.git('push', 'origin', 'HEAD:refs/heads/codex/epic')
        self.add_ticket('DOD-2', 'claim-2')
        trees = {}
        for ticket in ('DOD-1', 'DOD-2'):
            tree = self.root / ('mature-' + ticket)
            self.git('worktree', 'add', '-b', 'codex/mature-' + ticket, str(tree), 'HEAD', cwd=self.epic)
            trees[ticket] = tree
        return trees

    def mature_request(self, ticket, cid, tree):
        self.lane(worktree=str(tree), source_branch='codex/mature-' + ticket, branch='codex/epic', ticket_id=ticket, ticket_claim_id=cid, seam='spec-reviewing')

    def epic_head(self):
        return self.git('ls-remote', 'origin', 'refs/heads/codex/epic').split()[0]

    def test_shared_epic_branch_mature_lanes_park_in_sequence(self):
        trees = self.mature_lanes()
        self.commit('spec-1.md', 'spec one\n', cwd=trees['DOD-1'])
        self.commit('spec-2.md', 'spec two\n', cwd=trees['DOD-2'])
        self.mature_request('DOD-1', 'ticket-claim', trees['DOD-1'])
        first = self.invoke('run', self.arm())
        self.assertEqual((first['status'], self.epic_head()), ('completed', first['sha']))
        # Driver setup before the next begin: rebase the lane onto the moved epic head.
        self.git('fetch', 'origin', cwd=trees['DOD-2'])
        self.git('rebase', 'origin/codex/epic', cwd=trees['DOD-2'])
        self.mature_request('DOD-2', 'claim-2', trees['DOD-2'])
        second = self.invoke('run', self.arm())
        self.assertEqual((second['status'], self.epic_head()), ('completed', second['sha']))
        self.git('merge-base', '--is-ancestor', first['sha'], second['sha'], cwd=self.epic)
        self.assertEqual(self.driver_updates(), [])
        self.assertEqual(self.hook().stdout, '')

    def test_aborted_rebase_leaves_stale_anchor_park_incomplete(self):
        trees = self.mature_lanes()
        self.commit('artifact.txt', 'lane one edit\n', cwd=trees['DOD-1'])
        stale = self.commit('artifact.txt', 'lane two edit\n', cwd=trees['DOD-2'])
        self.mature_request('DOD-1', 'ticket-claim', trees['DOD-1'])
        self.assertEqual(self.invoke('run', self.arm())['status'], 'completed')
        driver_before = self.claim_text('driver-claim')
        # The driver's rebase conflicts: a concurrency fault. Abort it and park the later lane.
        self.git('fetch', 'origin', cwd=trees['DOD-2'])
        rebase = subprocess.run(['git', 'rebase', 'origin/codex/epic'], cwd=trees['DOD-2'], text=True, capture_output=True)
        self.assertNotEqual(rebase.returncode, 0)
        self.git('rebase', '--abort', cwd=trees['DOD-2'])
        self.assertEqual((self.git('rev-parse', 'HEAD', cwd=trees['DOD-2']), self.git('status', '--porcelain', cwd=trees['DOD-2'])), (stale, ''))
        self.mature_request('DOD-2', 'claim-2', trees['DOD-2'])
        record = self.arm()
        self.assertIn('git failed', self.invoke('run', record, ok=False)['error'])  # the non-fast-forward push is refused
        self.assertEqual(self.invoke('status', record)['status'], 'incomplete')
        self.assertEqual(json.loads(self.hook().stdout)['decision'], 'block')
        self.invoke('run', record, ok=False)  # one same-turn retry still fails
        result = self.invoke('interrupt', record, '--reason', 'stale epic anchor after aborted rebase', '--workers-stopped')
        self.assertEqual(result['status'], 'interrupted')
        self.assertEqual(self.hook().stdout, '')
        self.assertEqual(self.claim_text('driver-claim'), driver_before)
        self.assertEqual(self.driver_updates(), [])
        self.assertIn('`<open>`', self.claim_text('claim-2'))
        self.assertIsNone(self.refresher.poll())
        self.assertNotEqual(self.epic_head(), stale)

    # KPR-797 § 11: the cause, the lane, the surface and a checked seam.
    def refused(self, fragment, **changes):
        request = dict(self.request, **changes)
        for key in [k for k, v in changes.items() if v is None]:
            request.pop(key)
        with self.assertRaises(PARK.ParkError) as caught:
            PARK.validate_request(request)
        self.assertIn(fragment, str(caught.exception))

    def accepted(self, **changes):
        request = dict(self.request, **changes)
        for key in [k for k, v in changes.items() if v is None]:
            request.pop(key)
        return PARK.validate_request(request)

    def test_request_cause_lane_surface_and_seam_are_checked(self):
        # cause: the closed set, required on every non-releasing request.
        for cause in LR.CAUSES:
            self.assertEqual(self.accepted(cause=cause)['cause'], cause)
        self.refused('cause must be one of', cause=None)
        self.refused('cause must be one of', cause='Stalled')
        self.refused('cause must be one of', cause='tired')
        # seam: every deliver checkpoint and mature state, countable or not, plus none.
        for seam in LR.SEAMS:
            self.assertEqual(self.accepted(seam=seam)['seam'], seam)
        for seam in ('verify-to-pr', 'KPR-796 done (merged, register 1d39c0d9)', 'quality-gating', 'Verifying'):
            self.refused('seam must be one of', seam=seam)
        # lane: optional, from its closed set; surface: optional, one line.
        for lane in ('deliver', 'mature', 'between-lanes'):
            self.assertEqual(self.accepted(lane=lane)['lane'], lane)
        self.assertNotIn('lane', self.accepted())
        self.refused('lane must be one of', lane='deliver-ticket')
        self.assertEqual(self.accepted(surface='src/a/** · Shared files: none')['surface'], 'src/a/** · Shared files: none')
        self.refused('single line', surface='src/a/**\nsrc/b/**')
        self.refused('single line', surface='`src/a/**`')
        self.refused('single line', cause='')
        # A refused request arms nothing.
        self.request['seam'] = 'verify-to-pr'
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.assertIn('seam must be one of', self.invoke('begin', path, ok=False)['error'])
        self.assertEqual(self.parks_under(self.home), [])

    def test_driver_cause_defaults_only_on_a_releasing_record(self):
        self.driver()
        del self.request['cause']
        for exit_state, cause in (('parked', 'park'), ('refresh-park', 'refresh'), ('bloat-handoff', 'bloat')):
            self.request['driver'] = dict(self.request['driver'], exit_state=exit_state)
            self.assertEqual(PARK.validate_request(self.request)['cause'], cause)
        self.request['driver'] = dict(self.request['driver'], exit_state='refresh-park')
        self.assertEqual(self.accepted(cause='bloat')['cause'], 'bloat')  # a named cause is kept
        self.request['driver'] = dict(self.request['driver'], exit_state='lane-only')
        self.refused('cause must be one of')
        self.assertEqual(self.accepted(cause='lowered')['cause'], 'lowered')

    def test_driver_mode_reads_an_empty_driver_object_by_its_shape(self):
        # Pre-PR r11 (class E, present wrong shape): a driver-mode request whose
        # driver object is empty is refused at validation, never passed by
        # truthiness (revert: `if driver:` skipped every driver field check,
        # so `{}` armed and failed later on a missing key).
        self.driver()
        self.request['cause'] = 'park'
        self.refused('driver requires epic_id, claim_id, refresher_pid, exit_state', driver={})
        self.refused('driver mode requires a driver object', driver=[])

    def brief_node(self):
        (brief,) = self.briefs()
        return brief

    def test_brief_writes_cause_lane_surface_and_seam_ahead_of_the_narrative(self):
        self.request.update(cause='capacity', lane='deliver', surface='src/a/** · Shared files: none', seam='implementing')
        self.arm(); self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        body = self.brief_node()['body']
        head, narrative = body.split('\n\n' + self.request['brief'])[0], self.request['brief']
        for line in ('- Cause: `capacity`', '- Ticket / lane: `DOD-1 / deliver`',
                     '- Predicted surface: `src/a/** · Shared files: none`', '- Last completed seam: `implementing`'):
            self.assertIn(line, head)
        self.assertTrue(body.endswith(narrative))

    def test_brief_round_trip_reaches_the_counter_selection_and_adoption(self):
        # The narrative carries no template line, so every read below comes from
        # the writer's fields, never the legacy body fallback.
        self.assertNotRegex(self.request['brief'], r'Cause:|Ticket / lane:|Predicted surface:|Last completed seam:')
        claim = self.db['issues']['DOD-1']['comments'][0]
        claim['body'] = claim['body'].replace('- Session run id:', '- Action: `deliver-ticket`\n- Session run id:')
        self.save_db()
        self.request.update(cause='stalled', lane='deliver', surface='src/a/** · Shared files: none', seam='implementing')
        self.arm(); self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        nodes = self.read_db()['issues']['DOD-1']['comments']
        brief = LR.brief_of(self.brief_node())
        self.assertEqual((brief['cause'], brief['seam'], brief['run'], brief['lane']),
                         ('stalled', 'implementing', 'workflow', 'DOD-1 / deliver'))
        # The counter (claim.sh attempts): a stalled park that crossed no seam is charged.
        attempts = LR.attempts_of(nodes)
        self.assertEqual([(r['exit'], r['cause'], r['effect']) for r in attempts['rows']], [('RESUMABLE', 'stalled', 'charged')])
        self.assertEqual((attempts['streak'], attempts['next']), (1, 2))
        # select's resume surface and adopt's lane read the same brief.
        self.assertEqual(ES.brief_surface(nodes, 'deliver'), {'patterns': ['src/a/**'], 'shared': False, 'names': []})
        self.assertIsNone(ES.brief_surface(nodes, 'mature'))  # pre-PR r4: another lane's brief is no surface
        self.assertEqual(ES.lane_surface({'id': 'DOD-1', 'nodes': nodes}, 'deliver', 'resume', {}),
                         {'patterns': ['src/a/**'], 'shared': False, 'names': []})
        self.assertEqual(ES.brief_lane(brief['lane']), 'deliver')
        trail = lambda lane: [k for k, *_ in ES.adopt_of(nodes, [], lane, 'workflow', '2025-01-01T00:00:00Z')[2]]
        self.assertIn('brief', trail('deliver'))
        self.assertNotIn('brief', trail('mature'))

    def test_brief_without_lane_reads_unreadable_and_joins_both_trails(self):
        self.request.update(seam='none', cause='refresh')
        self.arm(); self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        nodes = self.read_db()['issues']['DOD-1']['comments']
        brief = LR.brief_of(self.brief_node())
        self.assertIsNone(ES.brief_lane(brief['lane']))
        self.assertEqual((brief['cause'], brief['seam']), ('refresh', 'none'))
        for lane in ('deliver', 'mature'):
            self.assertIsNone(ES.brief_surface(nodes, lane))
        for lane in ('deliver', 'mature'):
            self.assertIn('brief', [k for k, *_ in ES.adopt_of(nodes, [], lane, 'workflow', '2025-01-01T00:00:00Z')[2]])

    def test_legacy_brief_and_record_still_load(self):
        # A brief carrying the legacy `quality-gating` seam loads; that seam is not countable.
        legacy = {'id': 'old', 'createdAt': '2025-01-01T00:00:00Z',
                  'body': '# Continuation Brief\n\n- Session run id: `old-run`\n- Last completed seam: `quality-gating`\n\nnarrative'}
        brief = LR.brief_of(legacy)
        self.assertEqual((brief['seam'], brief['cause'], brief['run']), (None, None, 'old-run'))
        self.assertFalse(LR.countable('quality-gating'))
        # A record armed before this change (no cause, a free-text seam) still loads and finishes.
        self.arm()
        data = json.loads(Path(self.record).read_text())
        del data['request']['cause']
        data['request']['seam'] = 'quality-gating'
        Path(self.record).write_text(json.dumps(data))
        self.assertEqual(self.invoke('status', self.record)['request']['seam'], 'quality-gating')
        self.assertEqual(self.invoke('run', self.record)['status'], 'completed')
        body = self.brief_node()['body']
        self.assertIn('- Last completed seam: `quality-gating`', body)
        self.assertNotIn('- Cause:', body)

    # KPR-797 § 11 N-lane order: a releasing record is refused while another
    # open claim of its run on the epic's children is unbound.
    def child_claim(self, ticket, cid, session='workflow', state='<open>', action='deliver-ticket', created='2026-01-02T00:00:00Z'):
        issue = self.db['issues'].setdefault(ticket, {'id': 'issue-' + ticket, 'identifier': ticket, 'comments': []})
        body = ticket_body(session, state).replace('- Session run id:', '- Action: `' + action + '`\n- Session run id:')
        issue['comments'].append({'id': cid, 'body': body, 'createdAt': created})
        self.db['issues']['DOD-900'].setdefault('children', [])
        if ticket not in self.db['issues']['DOD-900']['children']:
            self.db['issues']['DOD-900']['children'].append(ticket)
        self.save_db()

    def releasing_begin(self, ok):
        self.lane(exit_state='refresh-park')
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        before = self.parks_under(self.home)
        result = self.invoke('begin', path, ok=ok)
        if not ok:
            self.assertEqual(self.parks_under(self.home), before)
            self.assertFalse(self.read_db()['mutations'])
        return result

    def interrupted_lane(self, ticket, cid):
        """A park-incomplete lane: its lane-only record interrupted, its claim still open."""
        if self.refresher is None:
            self.driver()
        saved = dict(self.request)
        self.lane(exit_state='lane-only', ticket_id=ticket, ticket_claim_id=cid)
        path = self.root / 'lane.json'; path.write_text(json.dumps(self.request))
        record = self.invoke('begin', path)['record']
        self.invoke('interrupt', record, '--reason', 'cannot push', '--workers-stopped')
        self.request = saved
        return record

    def test_releasing_park_order_table(self):
        # <label>, <sibling claims (ticket, cid, session, state, action, created)>, <interrupted lanes>, <refused claim or None>
        cases = [
            ('no other child', [], [], None),
            ('foreign open claim', [('DOD-2', 'c2', 'other-run', '<open>', 'deliver-ticket', '2026-01-02T00:00:00Z')], [], None),
            ('own closed claim', [('DOD-2', 'c2', 'workflow', 'RESUMABLE', 'deliver-ticket', '2026-01-02T00:00:00Z')], [], None),
            ('own open lane claim, unbound', [('DOD-2', 'c2', 'workflow', '<open>', 'mature-ticket', '2026-01-02T00:00:00Z')], [], 'c2'),
            ('own open lane claim, interrupted lane-only', [('DOD-2', 'c2', 'workflow', '<open>', 'deliver-ticket', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], None),
            ('own open merge-child claim', [('DOD-2', 'c2', 'workflow', '<open>', 'merge-child', '2026-01-02T00:00:00Z')], [], 'c2'),
            ('own open coherence-review claim', [('DOD-2', 'c2', 'workflow', '<open>', 'coherence-review', '2026-01-02T00:00:00Z')], [], 'c2'),
            # Pre-PR r1: a lane-only record armed and interrupted against a
            # non-lane claim never binds it (revert: ids only).
            ('own open merge-child claim under an interrupted lane-only record', [('DOD-2', 'c2', 'workflow', '<open>', 'merge-child', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], 'c2'),
            ('own open submit-epic-pr claim under an interrupted lane-only record', [('DOD-2', 'c2', 'workflow', '<open>', 'submit-epic-pr', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], 'c2'),
            ('own open coherence-review claim under an interrupted lane-only record', [('DOD-2', 'c2', 'workflow', '<open>', 'coherence-review', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], 'c2'),
            ('own open off-vocabulary claim under an interrupted lane-only record', [('DOD-2', 'c2', 'workflow', '<open>', 'deliver', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], 'c2'),
            ('own open mature lane claim, interrupted lane-only', [('DOD-2', 'c2', 'workflow', '<open>', 'mature-ticket', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], None),
            ('older open claim under a newer closed one', [('DOD-2', 'c2', 'workflow', '<open>', 'deliver-ticket', '2026-01-02T00:00:00Z'),
                                                          ('DOD-2', 'c2b', 'workflow', 'completed', 'deliver-ticket', '2026-01-03T00:00:00Z')], [], None),
            ('second of two lanes unbound', [('DOD-2', 'c2', 'workflow', '<open>', 'deliver-ticket', '2026-01-02T00:00:00Z'),
                                             ('DOD-3', 'c3', 'workflow', '<open>', 'deliver-ticket', '2026-01-02T00:00:00Z')], [('DOD-2', 'c2')], 'c3'),
        ]
        for label, claims, lanes, refused in cases:
            with self.subTest(label):
                self.tearDown(); self.setUp()
                for claim in claims:
                    self.child_claim(*claim)
                self.child_claim('DOD-1', 'unused', 'other-run', 'completed', 'deliver-ticket', '2025-01-01T00:00:00Z')  # the releasing ticket is skipped
                for ticket, cid in lanes:
                    self.interrupted_lane(ticket, cid)
                if refused:
                    error = self.releasing_begin(ok=False)['error']
                    self.assertIn('open claim ' + refused, error)
                else:
                    self.assertEqual(self.releasing_begin(ok=True)['status'], 'pending')

    def test_releasing_park_refuses_on_a_completed_earlier_park_beside_a_resumed_claim(self):
        # Lane DOD-2 parked lane-only (completed, its claim released), then resumed on a new open claim.
        self.add_ticket('DOD-2', 'claim-2')
        self.db['issues']['DOD-900']['children'] = ['DOD-1', 'DOD-2']; self.save_db()
        self.git('checkout', '-b', 'codex/DOD-2', 'codex/park-fixture')
        self.commit('DOD-2.txt', 'work\n')
        self.lane(exit_state='lane-only', ticket_id='DOD-2', ticket_claim_id='claim-2', branch='codex/DOD-2')
        self.assertEqual(self.invoke('run', self.arm())['status'], 'completed')
        self.child_claim('DOD-2', 'claim-2b', created='2026-01-05T00:00:00Z')
        self.git('checkout', 'codex/park-fixture')
        self.request.update(ticket_id='DOD-1', ticket_claim_id='ticket-claim', branch='codex/park-fixture')
        mutations = len(self.read_db()['mutations'])
        self.lane(exit_state='refresh-park')
        path = self.root / 'request.json'; path.write_text(json.dumps(self.request))
        self.assertIn('open claim claim-2b on DOD-2', self.invoke('begin', path, ok=False)['error'])
        self.assertEqual(len(self.read_db()['mutations']), mutations)
        # Closing the resumed lane's claim first lets the release begin.
        claim = next(c for c in self.db['issues']['DOD-2']['comments'] if c['id'] == 'claim-2b')
        claim['body'] = claim['body'].replace('`<open>`', '`released-no-op`', 1)
        self.save_db()
        self.assertEqual(self.invoke('begin', path)['status'], 'pending')

    def test_releasing_park_refuses_on_a_failed_or_paged_read(self):
        self.child_claim('DOD-2', 'c2')
        self.child_claim('DOD-3', 'c3', session='other-run')
        for flag in ({'fail_read_of': 'DOD-900'}, {'fail_read_of': 'DOD-2'}, {'graphql_fail': True}):
            with self.subTest(flag):
                self.read_db(); self.db.update(flag); self.save_db()
                self.assertIn('Linear', self.releasing_begin(ok=False)['error'])
        # Paged children and comments are read to the end: the unbound claim on the last page refuses.
        self.read_db(); self.db['page_size'] = 1
        self.db['issues']['DOD-900']['children'] = ['DOD-3', 'DOD-1', 'DOD-2']; self.save_db()
        self.assertIn('open claim c2 on DOD-2', self.releasing_begin(ok=False)['error'])
        # Pre-PR r4: a page whose hasNextPage does not read is a partial read,
        # refused, never the last page (revert: the claim on a later page was
        # never read and the release began).
        for field in ('children', 'comments'):
            with self.subTest(null_has_next=field):
                self.read_db(); self.db['null_has_next'] = [field]; self.save_db()
                self.assertIn('refusing a partial read', self.releasing_begin(ok=False)['error'])
                self.read_db(); self.db.pop('null_has_next'); self.save_db()

    def test_releasing_park_reads_a_claim_as_every_claim_reader_does(self):
        # Pre-PR r4: an own open lane claim whose body opens with a blank line
        # or indentation is still a claim (the first non-empty line, as
        # epic-step.sh reads it), so it refuses the release (revert: missed).
        for prefix in ('\n', '  ', '\n\n  ', '\r\n', ' \t\r\n\t'):
            with self.subTest(prefix=prefix):
                self.tearDown(); self.setUp()
                self.child_claim('DOD-2', 'c2', action='mature-ticket')
                claim = next(c for c in self.db['issues']['DOD-2']['comments'] if c['id'] == 'c2')
                claim['body'] = prefix + claim['body']; self.save_db()
                self.assertIn('open claim c2 on DOD-2', self.releasing_begin(ok=False)['error'])
        # Pre-PR r5: lane_records.is_species, the one rule: a bold header or
        # a header below another line is no claim here, as for every reader.
        for wrap in (lambda b: '**' + b.replace('\n', '**\n', 1), lambda b: 'a note\n' + b):
            with self.subTest(wrap=wrap(' ')):
                self.tearDown(); self.setUp()
                self.child_claim('DOD-2', 'c2', action='mature-ticket')
                claim = next(c for c in self.db['issues']['DOD-2']['comments'] if c['id'] == 'c2')
                claim['body'] = wrap(claim['body']); self.save_db()
                self.releasing_begin(ok=True)

    def test_releasing_park_orders_claims_by_a_readable_time(self):
        # Pre-PR r9: a newer own open lane claim whose createdAt does not
        # read, over an older closed one, refuses the release (revert: it
        # sorted first, the closed claim read newest, and the release began
        # over an unbound active lane).
        for bad_at in ('', 'soon'):
            with self.subTest(created=bad_at):
                self.tearDown(); self.setUp()
                self.child_claim('DOD-2', 'c1', state='completed', created='2026-01-02T00:00:00Z')
                self.child_claim('DOD-2', 'c2', created=bad_at)
                self.assertIn('no readable createdAt', self.releasing_begin(ok=False)['error'])
        # ... and two readable times order as instants, never as strings: the
        # open claim half a second after the closed one is the newest (revert:
        # its `.500Z` sorted before the closed claim's `Z`).
        self.tearDown(); self.setUp()
        self.child_claim('DOD-2', 'c1', state='completed', created='2026-01-02T00:00:00Z')
        self.child_claim('DOD-2', 'c2', created='2026-01-02T00:00:00.500Z')
        self.assertIn('open claim c2 on DOD-2', self.releasing_begin(ok=False)['error'])

    def test_driver_fence_orders_by_a_readable_time(self):
        # Pre-PR r9: oldest-fresh ownership by the instant each createdAt
        # reads as. The driver claim half a second after a fresh competitor is
        # not the oldest (revert: its `.500Z` sorted before the competitor's
        # `Z`, so it kept ownership and the park ran).
        self.driver(); self.arm()
        self.db['issues']['DOD-900']['comments'][0]['createdAt'] = '2026-01-01T00:00:00.500Z'
        self.db['issues']['DOD-900']['comments'].append({'id': 'older', 'body': driver_body('older'), 'createdAt': '2026-01-01T00:00:00Z'})
        self.save_db()
        self.assertIn('oldest-fresh', self.invoke('run', self.record, ok=False)['error'])
        self.assertFalse(self.read_db()['mutations'])
        # ... and its own createdAt that does not read refuses (revert: an
        # empty one sorted first and won the fence over the older competitor).
        self.db['issues']['DOD-900']['comments'][0]['createdAt'] = ''
        self.save_db()
        self.assertIn('no readable createdAt', self.invoke('run', self.record, ok=False)['error'])
        self.assertFalse(self.read_db()['mutations'])

    def test_lane_only_begin_reads_no_claims(self):
        self.child_claim('DOD-2', 'c2')
        self.lane()
        calls = len(self.read_db()['calls'])
        self.arm()
        self.assertEqual(len(self.read_db()['calls']), calls)


class OwnTicketTests(unittest.TestCase):
    """Pre-PR r15 (class H, a lossy transform standing in for the raw value):
    the N-lane order skips the releasing lane's own ticket by ASCII case
    only. str.upper() folded U+017F (long s) into `S`, so a sibling child
    SUB-1's open claim of this run was skipped as the releaser's own when the
    request named `\u017fub-1` (revert: [] for that request). Driver Ruling 9
    (pre-PR r19) keeps this: exact ASCII matching, a non-ASCII spelling is
    another ticket."""

    def test_open_run_claims_skips_only_its_own_ticket(self):
        park = PARK.Park.__new__(PARK.Park)
        body = ticket_body('workflow', '<open>').replace('- Session run id:', '- Action: `deliver-ticket`\n- Session run id:')
        park.children = lambda epic: ['SUB-1']
        park.comments = lambda child: ('uuid-' + child, [{'id': 'c9', 'body': body, 'createdAt': '2026-01-02T00:00:00Z'}])
        for own, want in (('\u017fub-1', [('SUB-1', 'c9', 'deliver-ticket')]), ('sub-1', []), ('SUB-1', [])):
            with self.subTest(own=ascii(own)):
                park.r = {'driver': {'epic_id': 'DOD-900'}, 'ticket_id': own, 'session_id': 'workflow'}
                self.assertEqual(park.open_run_claims(), want)



class StrictReadTests(unittest.TestCase):
    """Pre-PR r16 (class H): a Linear answer and the request are read
    strictly. json.loads accepts a JSON escape naming a lone surrogate, so a
    claim or an id read with one stood for a value no writer wrote (revert:
    the answer read, the request validated); each is a failed read
    (ValueError, the CLI's exit 2) before anything is decided."""

    def test_a_linear_answer_holding_a_lone_surrogate_does_not_read(self):
        park = PARK.Park.__new__(PARK.Park)
        park.r = {'ticket_id': 'KPR-1'}
        for out in ('{"data": {"issue": {"id": "u1", "identifier": "KPR-1\\udcff"}}}',
                    '{"data": {"issue": {"id": "u1", "comments": {"nodes": [{"body": "x\\ud800"}]}}}}'):
            with self.subTest(out=out), patch.object(PARK.subprocess, 'run',
                                                     return_value=subprocess.CompletedProcess([], 0, out, '')):
                with self.assertRaises(ValueError):
                    park.gql('query', {})

    def test_a_pinned_legacy_record_still_refuses_the_park_read(self):
        """KPR-906 regression surface: clean-park does not opt in to the
        gate's legacy carve-out, so DOD-1105's cb94311f (verbatim) on a
        completed issue still fails the read (revert: the record was
        skipped and the park read on)."""
        recs = json.loads((Path(__file__).parent / 'fixtures' / 'legacy-pinned-records.json').read_text(encoding='utf-8'))
        rec = next(r for r in recs if r['id'].startswith('cb94311f'))
        out = json.dumps({'data': {'issue': {'id': 'u1', 'identifier': 'DOD-1105', 'state': {'type': 'completed'},
                                              'comments': {'nodes': [{'id': rec['id'], 'body': rec['body']}]}}}})
        park = PARK.Park.__new__(PARK.Park)
        park.r = {'ticket_id': 'DOD-1105'}
        with patch.object(PARK.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, out.encode('utf-8'), b'')):
            with self.assertRaises(ValueError):
                park.gql('query', {})

    def test_a_request_holding_a_lone_surrogate_does_not_begin(self):
        with tempfile.TemporaryDirectory() as d:
            req = Path(d) / 'request.json'
            req.write_text('{"ticket_id": "KPR-1\\udcff"}')
            with self.assertRaises(ValueError):
                PARK.begin(str(req))
            req.write_bytes(b'{"ticket_id": "KPR-1\xff"}')
            with self.assertRaises(ValueError):
                PARK.begin(str(req))


class R22FramingTests(unittest.TestCase):
    """Pre-PR r22. Finding 3 (the reviewer's repro): the dispatch manifest
    was split by str.splitlines, so a row whose result held a raw U+2028 or
    NEL (valid JSON) was cut in two and the settle check refused a settled
    lane (revert: ParkError/ValueError). Rows split at LF alone. Class 1: the
    claim field reader read LF lines (re.M) where the read gate reads every
    line break; it now reads the gate's lines. Class 2: a state home that
    does not read as a path is refused before any presence decision (revert:
    the Stop hook let a pending park stop, exit 0, beside a home holding a
    raw 0xFF byte or U+FFFD)."""

    def manifest(self, d, result):
        rows = [{'worker_id': 'w1', 'session_id': 'workflow', 'ticket': 'DOD-1'},
                {'worker_id': 'w1', 'session_id': 'workflow', 'reaped': True, 'result': result}]
        path = Path(d) / 'm.jsonl'
        path.write_text(''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in rows), encoding='utf-8')
        return path

    def test_a_raw_line_separator_inside_a_result_is_no_row_boundary(self):
        with tempfile.TemporaryDirectory() as d:
            for sep in ('\u2028', '\u2029', '\x85', '\u2028\u2028\x85'):
                with self.subTest(sep=ascii(sep)):
                    path = self.manifest(d, 'done' + sep + 'next line')
                    PARK.check_workers({'manifest': str(path), 'session_id': 'workflow'})

    def test_a_row_cut_at_lf_still_does_not_read(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'm.jsonl'
            path.write_text('{"worker_id": "w1", "session_id": "workflow", "result": "a\n b"}\n', encoding='utf-8')
            with self.assertRaises(ValueError):
                PARK.check_workers({'manifest': str(path), 'session_id': 'workflow'})

    def test_a_claim_field_after_any_line_break_is_the_gates_line(self):
        for nl in ('\n', '\r\n', '\r', '\u2028', '\x85', '\x0b'):
            with self.subTest(nl=ascii(nl)):
                body = '# Ticket Claim' + nl + nl + '- Session run id: `srid-1`' + nl + '- Exit state: `<open>`' + nl
                self.assertEqual(PARK.field(body, 'Session run id'), 'srid-1')
                out = PARK.replace_field(body, 'Exit state', 'RESUMABLE')
                self.assertEqual(out, body.replace('`<open>`', '`RESUMABLE`'))

    def hook_env(self, home):
        env = dict(scrubbed_environ(), KPR_CLEAN_PARK_HOME=home)
        env.pop('CLAUDE_CODE_SESSION_ID', None)
        return env

    def test_a_state_home_that_does_not_read_is_refused_before_any_lookup(self):
        with tempfile.TemporaryDirectory() as d:
            for bad in ('\udcff', '\ufffd'):
                home = os.path.join(d, 'state-' + bad)
                with self.subTest(home=ascii(bad)):
                    p = subprocess.run([str(SCRIPTS / 'hook-clean-park.sh')], input=json.dumps({'session_id': 'native-1'}),
                                       cwd='/', env=self.hook_env(home), text=True, capture_output=True)
                    self.assertEqual(p.returncode, 2, p.stdout + p.stderr)
                    self.assertIn('does not read as a path', p.stdout)
                    self.assertEqual(os.listdir(d), [])  # nothing created under it
            # control: a valid non-ASCII home reads (no marker: the Stop goes on)
            p = subprocess.run([str(SCRIPTS / 'hook-clean-park.sh')], input=json.dumps({'session_id': 'native-1'}),
                               cwd='/', env=self.hook_env(os.path.join(d, 'Stra\u00dfe')), text=True, capture_output=True)
            self.assertEqual((p.returncode, p.stdout), (0, ''), p.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
