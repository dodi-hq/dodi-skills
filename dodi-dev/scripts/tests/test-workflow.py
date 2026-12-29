#!/usr/bin/env -S python3 -W ignore::ResourceWarning
"""The workflow scripts end to end, on real git repositories, with Linear, gh and the model CLIs faked."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(1, SCRIPTS)
import plugin_release  # noqa: E402
from fake_linear import Linear  # noqa: E402

# Answers from $REVIEWS, one word per call: APPROVED, CHANGES, LIMIT, SILENT, WRITE.
REVIEWER = """#!/usr/bin/env bash
cat >>"$FAKE/prompts"; echo "$(basename "$0") $*" >>"$FAKE/calls"
n=$(cat "$FAKE/n" 2>/dev/null || echo 0); echo $((n+1)) >"$FAKE/n"
set -- $(cat "$FAKE/reviews"); shift "$n"; word=${1:-APPROVED}
case "$word" in
  LIMIT) echo "You've hit your usage limit" >&2; exit 1;;
  SILENT) echo "I looked at it."; exit 0;;
  WRITE) echo oops >stray.txt;;
  QUOTE) echo "Settled: dodi-review kind=plan-combined verdict=changes subject=x by=y"; word=APPROVED;;
  SLOW) sleep 6; word=APPROVED;;
esac
echo "Finding text."; echo "VERDICT: $word"
"""
GH = """#!/usr/bin/env bash
echo "gh $*" >>"$FAKE/calls"
sha=${2#*commits/}; sha=${sha%%/*}  # a commit with its own answer in checks-SHA, else the one for all
case "$2" in
  *pulls\\?*state=open*) echo '[]';;
  *pulls\\?*) cat "$FAKE/pr" 2>/dev/null || echo '[]';;
  */pulls) echo '{"html_url": "https://github.test/pr/1"}';;
  */pulls/1) cat "$FAKE/view" 2>/dev/null || echo '{}';;
  */check-runs*) cat "$FAKE/checks-$sha" 2>/dev/null || cat "$FAKE/checks";;
  */status*) cat "$FAKE/statuses" 2>/dev/null || echo '{"statuses": []}';;
  *) exit 9;;
esac
"""


class Base(unittest.TestCase):
    def setUp(self):
        self.dir = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir, ignore_errors=True)
        self.linear = Linear()
        server = self.linear.serve()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        bin_ = self.path("bin")
        os.mkdir(bin_)
        for name, text in (("codex", REVIEWER), ("claude", REVIEWER), ("gh", GH)):
            with open(os.path.join(bin_, name), "w") as f:
                f.write(text)
            os.chmod(f.name, 0o755)
        os.mkdir(self.path("fake"))
        self.write("fake/reviews", "")
        identity = {"GIT_%s_%s" % (w, k): "t@t" for w in ("AUTHOR", "COMMITTER") for k in ("NAME", "EMAIL")}
        self.env = dict(os.environ, PATH=bin_ + ":" + os.environ["PATH"], DODI_LINEAR_URL=self.linear.url, LINEAR_API_KEY="k",
                        DODI_DEV_HOME=self.path("home"), FAKE=self.path("fake"), DODI_WAIT_SECONDS="20", GIT_CONFIG_GLOBAL="/dev/null", **identity)
        self.env.pop("DODI_WRITER", None)
        self.git("init", "-q", "--bare", "-b", "main", self.path("origin"), cwd=self.dir)
        self.repo = self.path("app")
        self.git("clone", "-q", self.path("origin"), self.repo, cwd=self.dir)
        self.write("app/a.txt", "one\n")
        self.commit(self.repo, "first")
        self.git("push", "-q", "origin", "HEAD:main")
        self.git("remote", "set-head", "origin", "main")

    def path(self, *p):
        return os.path.join(self.dir, *p)

    def write(self, name, text):
        os.makedirs(os.path.dirname(self.path(name)), exist_ok=True)
        with open(self.path(name), "w") as f:
            f.write(text)
        return self.path(name)

    def git(self, *a, cwd=None, code=0):
        p = subprocess.run(["git", *a], cwd=cwd or self.repo, env=self.env, capture_output=True, text=True)
        self.assertEqual(p.returncode, code, p.stderr)
        return p.stdout.strip()

    def commit(self, cwd, message):
        self.git("add", "-A", cwd=cwd)
        self.git("commit", "-qm", message, cwd=cwd)

    def do(self, script, *a, code=0, cwd=None, **env):
        p = subprocess.run([sys.executable, os.path.join(SCRIPTS, script + ".py"), *a], cwd=cwd or self.repo,
                           env=dict(self.env, **env), capture_output=True, text=True)
        self.assertEqual(p.returncode, code, "%s %s\n%s\n%s" % (script, a, p.stdout, p.stderr))
        return p.stdout + p.stderr

    def calls(self):
        return open(self.path("fake/calls")).read() if os.path.exists(self.path("fake/calls")) else ""

    def reviews(self, words):
        self.write("fake/reviews", words)
        self.write("fake/n", "0")

    def outline(self, name="o.json", **o):
        return self.write(name, json.dumps(dict({"team": "DOD"}, **o)))

    def epic(self, *tickets, approve=True):
        """DOD-1 with child tickets given as (key, complexity, blocked_by)."""
        self.do("track", "create", self.outline(issues=[dict(self.item("epic", "standard"), epic=True)]))
        if tickets:
            self.do("track", "create", self.outline(parent="DOD-1", issues=[self.item(*t) for t in tickets]))
        if approve:
            self.do("track", "approve", "DOD-1")
            self.do("epic", "start", "DOD-1")

    @staticmethod
    def item(key, complexity="simple", blocked_by=()):
        return {"key": key, "title": "Title " + key, "description": "About " + key, "complexity": complexity, "blocked_by": list(blocked_by)}

    def planned(self, ticket):
        self.do("track", "post", ticket, "plan", self.write("plan.md", "Do %s." % ticket))
        self.do("review", ticket, "plan")
        self.do("track", "stage", ticket, "planned")

    def tree(self, ticket, name="b.txt", text="two\n"):
        """A delivery worktree with one commit."""
        path = self.path(ticket.lower())
        self.git("fetch", "-q")
        self.git("worktree", "add", "-q", "-b", "ticket/" + ticket.lower(), path, "origin/epic/dod-1")
        with open(os.path.join(path, name), "w") as f:
            f.write(text)
        self.commit(path, "work")
        return path

    def name_a_branch(self):
        self.settings(merge_into="integration", full_run="full")
        self.git("push", "-q", "origin", "origin/main:refs/heads/integration")
        self.advance("integration", "i.txt", "integration\n")

    def advance(self, branch, name, text):
        """One more commit on origin's branch, straight from a scratch worktree; returns it."""
        self.git("fetch", "-q")
        path = tempfile.mkdtemp(dir=self.dir)
        self.git("worktree", "add", "-q", "--detach", path, "origin/" + branch)
        with open(os.path.join(path, name), "w") as f:
            f.write(text)
        self.commit(path, "%s: %s" % (branch, name))
        self.git("push", "-q", "origin", "HEAD:" + branch, cwd=path)
        sha = self.git("rev-parse", "HEAD", cwd=path)
        self.git("worktree", "remove", "--force", path)
        self.git("fetch", "-q")
        return sha

    def settings(self, text=None, **keys):
        return self.advance("main", ".dodi-dev.json", json.dumps(keys) if text is None else text)

    def tip(self, branch):
        return (self.git("ls-remote", "origin", "refs/heads/" + branch).split() or [""])[0]


class Named(Base):
    """A repository whose pull requests go to integration, one commit ahead of main."""

    def setUp(self):
        super().setUp()
        self.name_a_branch()

    def pull(self, base, merged=False, sha=None, state=None):
        return {"number": 1, "html_url": "u-" + base, "merged_at": "2026-01-01" if merged else None, "base": {"ref": base},
                "state": state or ("closed" if merged else "open"), "head": {"sha": sha or self.tip("epic/dod-1")}}

    def pulls(self, *found):
        self.write("fake/pr", json.dumps(found))

    def runs(self, sha=None, **found):
        """The check runs GitHub reports, for one commit or for every other."""
        rows = [{"name": n, "conclusion": c} for n, c in found.items()]
        self.write("fake/checks" + ("-" + sha if sha else ""), json.dumps({"total_count": len(rows), "check_runs": rows}))

    def finished(self, ticket, path, code=0):
        self.do("review", ticket, "code", cwd=path)
        self.do("ci", "--", "true", cwd=path)
        return self.do("land", cwd=path, code=code)


class Help(Base):
    def test_help_after_a_command_reaches_nothing(self):
        env = dict(self.env, DODI_LINEAR_URL="http://127.0.0.1:9")
        commands = {"track.py": ("create", "approve", "ready", "epics", "unblocks", "brief", "get", "post", "stage", "rate", "fix", "claim"),
                    "epic.py": ("start", "sync", "pr", "checks", "close", "target"), "lane.py": ("start", "wait", "list", "capacity", "stop"),
                    "models.py": ("pick", "write")}
        for script, names in commands.items():
            for command in names:
                for flag in ("--help", "-h"):
                    with self.subTest(script=script, command=command, flag=flag):
                        p = subprocess.run([sys.executable, os.path.join(SCRIPTS, script), command, flag], cwd=self.dir, env=env,
                                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
                        self.assertEqual((p.returncode, p.stderr), (0, ""))
                        self.assertIn("  %s %s" % (script, command), p.stdout)

    def test_ci_passes_help_to_the_command_it_runs(self):
        p = subprocess.run([sys.executable, os.path.join(SCRIPTS, "ci.py"), "--", "--help"], cwd=self.dir, env=self.env,
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
        self.assertNotEqual(p.returncode, 0)  # it went on to look for the repository
        self.assertNotIn("ci.py -- COMMAND", p.stdout)


class Filing(Base):
    def test_program_epics_children_and_links(self):
        file = self.outline(project={"name": "Rewrite", "summary": "s", "content": "c"}, issues=[
            dict(self.item("one"), epic=True), dict(self.item("two", "complex", ["one"]), epic=True)])
        self.do("track", "create", file)
        out = self.do("track", "epics", "https://linear.test/project/x-p1/overview")
        self.assertRegex(out, r"approve +DOD-1")
        self.assertRegex(out, r"blocked +DOD-2 .*by DOD-1")
        self.do("track", "approve", "DOD-1")
        self.assertRegex(self.do("track", "epics", "p1"), r"start +DOD-1")

    def test_rerun_after_a_crash_files_nothing_twice(self):
        self.epic()
        for cut in range(12):  # stop after each write in turn, then run again
            self.linear.fail_after = cut
            title = "cut%d" % cut
            file = self.outline(parent="DOD-1", issues=[self.item(title + "a"), self.item(title + "b", "simple", [title + "a"])])
            before = open(file).read()
            subprocess.run([sys.executable, SCRIPTS + "/track.py", "create", file], env=self.env, capture_output=True)
            self.linear.fail_after = None
            if cut % 2:
                self.write("o.json", before)  # even with the file's ids lost
            self.do("track", "create", file)
            made = [i["id"] for i in self.linear.issues.values() if i["title"].startswith("Title " + title + "a") or i["title"].startswith("Title " + title + "b")]
            self.assertEqual(len(made), 2, title)
            self.assertEqual(self.linear.relations.count((made[0], made[1])), 1, title)

    def test_bad_outlines_file_nothing(self):
        for issues in ([], [self.item("a", "easy")], [self.item("a", "simple", ["nope"])],
                       [self.item("a", "simple", ["b"]), self.item("b", "simple", ["a"])]):
            self.do("track", "create", self.outline(issues=issues), code=2)
        self.assertEqual(self.linear.issues, {})


class Ready(Base):
    def test_what_can_start(self):
        self.epic(("a",), ("b", "simple", ["a"]), ("c", "complex"), approve=False)
        self.do("track", "ready", "DOD-1", code=1)
        self.do("track", "approve", "DOD-1")
        out = self.do("track", "ready", "DOD-1")
        self.assertRegex(out, r"mature +DOD-2")
        self.assertRegex(out, r"blocked +DOD-3 .*by DOD-2")
        self.assertRegex(out, r"mature +DOD-4 +complex")
        self.assertIn("DOD-3", self.do("track", "unblocks", "DOD-2"))
        self.do("track", "stage", "DOD-2", "merged")
        out = self.do("track", "ready", "DOD-1")
        self.assertIn("1 of 3 merged", out)
        self.assertRegex(out, r"mature +DOD-3")

    def test_a_question_waits_for_the_ruling(self):
        self.epic(("a",))
        self.do("track", "stage", "DOD-2", "maturing")
        self.do("track", "post", "DOD-2", "question", self.write("q", "Which?"))
        self.assertRegex(self.do("track", "ready", "DOD-1"), r"needs-human +DOD-2")
        self.do("track", "post", "DOD-2", "ruling", self.write("r", "This one."))
        self.assertRegex(self.do("track", "ready", "DOD-1"), r"resume +DOD-2 .*mature")
        self.assertIn("This one.", self.do("track", "brief", "DOD-2"))

    def test_a_gap_found_while_coding_reaches_the_next_plan(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "note", self.write("n", "old note"))
        self.planned("DOD-2")
        self.do("track", "post", "DOD-2", "note", self.write("n", "The plan misses x.py."))
        out = self.do("track", "brief", "DOD-2")
        self.assertIn("misses x.py", out)
        self.assertNotIn("old note", out)

    def test_a_driven_epic_shows_as_running(self):
        self.do("track", "create", self.outline(project={"name": "P"}, issues=[dict(self.item("one"), epic=True)]))
        self.do("track", "approve", "DOD-1")
        self.do("track", "claim", "DOD-1", DODI_HOST="mac")
        self.assertRegex(self.do("track", "epics", "p1"), r"running +DOD-1 .*mac")
        note = next(c for c in self.linear.comments if c["body"].startswith("# Driver"))
        note["body"] = "# Driver\n\nDriven from `mac`, last seen 2020-01-01T00:00:00Z."
        self.assertRegex(self.do("track", "epics", "p1"), r"resume +DOD-1")

    def test_one_machine_drives(self):
        self.epic()
        self.do("track", "claim", "DOD-1", DODI_HOST="mac")
        self.do("track", "claim", "DOD-1", DODI_HOST="mac")
        self.assertIn("mac", self.do("track", "claim", "DOD-1", code=1, DODI_HOST="other"))
        self.do("track", "claim", "DOD-1", "--take-over", DODI_HOST="other")
        self.assertEqual(sum(c["body"].startswith("# Driver") for c in self.linear.comments), 1)

    def test_an_epic_stays_in_its_repository(self):
        self.epic(("a",))
        self.assertIn("/origin", self.do("track", "claim", "DOD-1"))
        self.git("init", "-q", "--bare", "-b", "main", self.path("elsewhere"), cwd=self.dir)
        other = self.path("other")
        self.git("clone", "-q", self.path("elsewhere"), other, cwd=self.dir)
        self.git("commit", "-q", "--allow-empty", "-m", "first", cwd=other)
        self.git("push", "-q", "origin", "HEAD:main", cwd=other)
        body = self.write("body", "text")
        for args in (("track", "claim", "DOD-1"), ("epic", "start", "DOD-1"), ("epic", "sync", "DOD-1"), ("epic", "pr", "DOD-1", body),
                     ("epic", "checks", "DOD-1"), ("epic", "close", "DOD-1"), ("lane", "start", "DOD-2", "mature")):
            with self.subTest(args=args):
                said = self.do(*args, code=1, cwd=other)
                self.assertIn("/elsewhere", said)
                self.assertIn("on this machine: " + self.repo, said)
        self.assertEqual(self.git("ls-remote", "--heads", "origin", cwd=other).count("refs/"), 1)
        self.assertIn("not been used on this machine", self.do("track", "claim", "DOD-1", code=1, cwd=other, DODI_DEV_HOME=self.path("new-machine")))
        # Any worktree of the right repository will do, and another spelling of its address.
        self.git("worktree", "add", "-q", "--detach", self.path("side"))
        self.git("remote", "set-url", "origin", self.path("origin") + "/")
        self.do("track", "claim", "DOD-1", cwd=self.path("side"))
        self.do("track", "claim", "DOD-1", "--take-over", cwd=other)
        self.assertIn("/elsewhere", self.do("track", "claim", "DOD-1", code=1))

    def test_an_epic_claimed_before_repositories_were_recorded(self):
        self.epic()
        self.do("track", "claim", "DOD-1")
        note = next(c for c in self.linear.comments if c["body"].startswith("# Driver"))
        note["body"] = note["body"].split("\n\nRepository:")[0]
        self.do("epic", "start", "DOD-1")
        self.do("track", "claim", "DOD-1")
        self.assertIn("Repository: `", note["body"])


class Reviews(Base):
    def test_simple_gets_one_review_and_standard_gets_two(self):
        self.epic(("a",), ("b", "standard"))
        self.planned("DOD-2")
        self.assertEqual(self.calls().count("codex exec"), 1)
        self.planned("DOD-3")
        self.assertEqual(self.calls().count("codex exec"), 3)
        prompts = open(self.path("fake/prompts")).read()
        self.assertIn("Review kind: plan-coherence", prompts)
        self.assertIn("About epic", prompts)
        self.assertIn("read-only", self.calls())

    def test_a_plan_needs_its_own_approval(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.do("track", "stage", "DOD-2", "planned", code=1)
        self.do("review", "DOD-2", "plan")
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v2"))
        self.do("track", "stage", "DOD-2", "planned", code=1)

    def test_round_limit_then_ruling(self):
        self.epic(("a",))
        self.reviews("CHANGES CHANGES CHANGES APPROVED")
        for n in range(3):
            self.do("track", "post", "DOD-2", "plan", self.write("p", "v%d" % n))
            self.do("review", "DOD-2", "plan", code=1)
            self.assertIn("unchanged", self.do("review", "DOD-2", "plan", code=1))  # asked again, no new review
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v4"))
        self.do("review", "DOD-2", "plan", code=3)
        self.assertEqual(self.calls().count("codex exec"), 3)
        self.do("track", "post", "DOD-2", "ruling", self.write("r", "go"))
        self.do("review", "DOD-2", "plan")

    def test_a_ruling_gets_the_same_text_reviewed_again(self):
        self.epic(("a",))
        self.reviews("CHANGES APPROVED")
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.do("review", "DOD-2", "plan", code=1)
        self.do("track", "post", "DOD-2", "ruling", self.write("r", "Keep it as it is."))
        self.do("review", "DOD-2", "plan")

    def test_a_quoted_marker_is_not_the_verdict(self):
        self.epic(("a",))
        self.reviews("QUOTE")
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.do("review", "DOD-2", "plan")
        self.do("track", "stage", "DOD-2", "planned")

    def test_grok_is_given_the_diff(self):
        self.epic(("a",))
        shutil.copy(self.path("bin/codex"), self.path("bin/grok"))
        self.write("home/rate-limits/openai.json", json.dumps({"at": time.time()}))
        path = self.tree("DOD-2", text="the changed line\n")
        self.do("review", "DOD-2", "code", cwd=path)
        self.assertIn("grok", self.calls())
        self.assertIn("+the changed line", self.calls())

    def test_never_the_writers_vendor(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.do("review", "DOD-2", "plan", DODI_WRITER="codex")
        self.assertNotIn("codex", self.calls())
        self.assertIn("claude --print", self.calls())

    def test_a_usage_limit_leaves_no_reviewer(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.reviews("LIMIT")
        self.do("review", "DOD-2", "plan", code=4)
        self.assertEqual(self.linear.comments[-1]["body"][:6], "# Plan")
        self.do("review", "DOD-2", "plan", "--same-vendor", "yes")

    def test_no_verdict_is_not_an_approval(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.reviews("SILENT")
        self.do("review", "DOD-2", "plan", code=4)
        self.do("track", "stage", "DOD-2", "planned", code=1)

    def test_a_reviewer_that_writes_is_not_trusted(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.reviews("WRITE")
        self.do("review", "DOD-2", "plan", code=2)
        self.do("track", "stage", "DOD-2", "planned", code=1)

    def test_a_slow_review_is_picked_up_again(self):
        self.epic(("a",))
        self.do("track", "post", "DOD-2", "plan", self.write("p", "v1"))
        self.reviews("SLOW")
        self.do("review", "DOD-2", "plan", code=10, DODI_WAIT_SECONDS="1")
        self.do("review", "DOD-2", "plan")
        self.assertEqual(self.calls().count("codex exec"), 1)


class Landing(Base):
    def ready_to_land(self, ticket, **kw):
        path = self.tree(ticket, **kw)
        self.do("review", ticket, "code", cwd=path)
        self.do("ci", "--", "true", cwd=path)
        return path

    def test_lands_as_one_commit_and_only_once(self):
        self.epic(("a",))
        path = self.ready_to_land("DOD-2")
        main = self.git("ls-remote", "origin", "main")
        self.do("land", cwd=path)
        self.do("land", cwd=path)
        self.git("fetch", "-q")
        self.assertEqual(self.git("rev-list", "--count", "origin/main..origin/epic/dod-1"), "1")
        self.assertEqual(self.git("show", "origin/epic/dod-1:b.txt"), "two")
        self.assertEqual(self.git("ls-remote", "origin", "main"), main)
        self.assertIn("1 of 1 merged", self.do("track", "ready", "DOD-1"))

    def test_needs_review_and_ci_of_this_commit(self):
        self.epic(("a",))
        path = self.tree("DOD-2")
        self.assertIn("no CI pass", self.do("land", cwd=path, code=1))
        self.do("ci", "--", "false", cwd=path, code=1)
        self.assertIn("no CI pass", self.do("land", cwd=path, code=1))
        self.do("ci", "--", "true", cwd=path)
        self.assertIn("no approved code review", self.do("land", cwd=path, code=1))
        self.do("review", "DOD-2", "code", cwd=path)
        self.write("dod-2/b.txt", "changed after review\n")
        self.do("land", cwd=path, code=1)
        self.commit(path, "more")
        self.assertIn("no CI pass", self.do("land", cwd=path, code=1))
        self.do("ci", "--", "true", cwd=path)
        self.assertIn("no approved code review", self.do("land", cwd=path, code=1))

    def test_second_lane_rebases_reruns_ci_and_keeps_its_review(self):
        self.epic(("a",), ("b",))
        first, second = self.ready_to_land("DOD-2"), self.ready_to_land("DOD-3", name="c.txt")
        self.do("land", cwd=first)
        self.do("land", cwd=second, code=5)
        self.assertIn("no CI pass", self.do("land", cwd=second, code=1))
        self.do("ci", "--", "test -f b.txt", cwd=second)
        self.do("land", cwd=second)

    def test_a_conflict_waits_and_its_fix_is_reviewed(self):
        self.epic(("a",), ("b",))
        first, second = self.ready_to_land("DOD-2"), self.ready_to_land("DOD-3", text="three\n")
        self.do("land", cwd=first)
        self.assertIn("b.txt", self.do("land", cwd=second, code=4))
        self.do("land", cwd=second, code=1)
        self.write("dod-3/b.txt", "two\nthree\n")
        self.git("add", "-A", cwd=second)
        self.git("-c", "core.editor=true", "rebase", "--continue", cwd=second)
        self.do("ci", "--", "true", cwd=second)
        self.assertIn("no approved code review", self.do("land", cwd=second, code=1))
        self.do("review", "DOD-3", "code", cwd=second)
        self.do("land", cwd=second)

    def test_indentation_needs_a_new_review(self):
        self.epic(("a",))
        path = self.tree("DOD-2", name="c.py", text="if x:\n    a()\nb()\n")
        self.do("review", "DOD-2", "code", cwd=path)
        self.write("dod-2/c.py", "if x:\n    a()\n    b()\n")
        self.commit(path, "indent")
        self.do("ci", "--", "true", cwd=path)
        self.assertIn("no approved code review", self.do("land", cwd=path, code=1))

    def test_another_machines_commits_are_not_overwritten(self):
        self.do("track", "create", self.outline(issues=[self.item("solo")]))
        self.git("worktree", "add", "-q", "-b", "ticket/dod-1", self.path("solo"), "origin/main")
        self.write("solo/s.txt", "s\n")
        self.commit(self.path("solo"), "work")
        self.git("push", "-q", "origin", "ticket/dod-1", cwd=self.path("solo"))
        other = self.path("other")
        self.git("clone", "-q", "-b", "ticket/dod-1", self.path("origin"), other, cwd=self.dir)
        self.write("other/more.txt", "more\n")
        self.commit(other, "more")
        self.git("push", "-q", cwd=other)
        self.do("review", "DOD-1", "code", cwd=self.path("solo"))
        self.do("ci", "--", "true", cwd=self.path("solo"))
        self.assertIn("does not", self.do("land", cwd=self.path("solo"), code=1))
        self.git("fetch", "-q")
        self.assertEqual(self.git("show", "origin/ticket/dod-1:more.txt"), "more")

    def test_a_ticket_without_an_epic_becomes_a_pull_request(self):
        self.do("track", "create", self.outline(issues=[self.item("solo")]))
        self.git("worktree", "add", "-q", "-b", "ticket/dod-1", self.path("solo"), "origin/main")
        self.write("solo/s.txt", "s\n")
        self.commit(self.path("solo"), "work")
        self.do("review", "DOD-1", "code", cwd=self.path("solo"))
        self.do("ci", "--", "true", cwd=self.path("solo"))
        main = self.git("ls-remote", "origin", "main")
        self.assertIn("github.test/pr/1", self.do("land", cwd=self.path("solo")))
        self.assertEqual(self.git("ls-remote", "origin", "main"), main)
        self.assertIn("stage: pr-open", self.do("track", "brief", "DOD-1"))

    def test_ci_uses_the_repositorys_selector(self):
        self.epic(("a",))
        path = self.tree("DOD-2", name=".dodi-dev.json", text='{"ci": "git diff --name-only {base}... | grep -q dodi-dev"}')
        self.assertIn("origin/epic/dod-1", self.do("ci", cwd=path))
        self.do("ci", "--", "true", cwd=path, code=1)  # no way around the selector


class Epic(Base):
    def test_sync_pr_checks_and_close(self):
        self.epic(("a",))
        body = self.write("body", "Ships a.")
        self.assertIn("still open: DOD-2", self.do("epic", "pr", "DOD-1", body, code=1))
        self.do("track", "stage", "DOD-2", "merged")
        self.write("app/m.txt", "main moved\n")
        self.commit(self.repo, "main moved")
        self.git("push", "-q", "origin", "HEAD:main")
        self.assertIn("behind", self.do("epic", "pr", "DOD-1", body, code=1))
        self.do("epic", "sync", "DOD-1")
        self.do("epic", "pr", "DOD-1", body)
        self.assertNotIn("merge", self.calls())
        head = self.git("ls-remote", "origin", "epic/dod-1").split()[0]
        pr = {"number": 1, "html_url": "u", "merged_at": None, "head": {"sha": head}, "base": {"ref": "main"}}
        self.write("fake/pr", json.dumps([pr]))
        for rows, code in (([], 10), ([{"name": "x", "conclusion": None}], 10),
                           ([{"name": "x", "conclusion": "success"}, {"name": "y", "conclusion": None}], 10),
                           ([{"name": "x", "conclusion": "failure"}, {"name": "x", "conclusion": "success"}], 1),
                           ([{"name": "x", "conclusion": "success"}], 0)):
            self.write("fake/checks", json.dumps({"total_count": len(rows), "check_runs": rows}))
            self.do("epic", "checks", "DOD-1", code=code, DODI_WAIT_SECONDS="0")
        self.write("fake/statuses", json.dumps({"statuses": [{"context": "old", "state": "failure"}]}))
        self.do("epic", "checks", "DOD-1", code=1)
        os.remove(self.path("fake/statuses"))
        self.write("fake/view", json.dumps({"mergeable_state": "dirty"}))
        self.assertIn("conflicts", self.do("epic", "checks", "DOD-1", code=1))
        os.remove(self.path("fake/view"))
        self.write("fake/checks", json.dumps({"total_count": 0, "check_runs": []}))
        self.write("home/no-checks/" + head, str(time.time() - 400))
        self.assertIn("no checks", self.do("epic", "checks", "DOD-1", code=1))
        os.remove(self.path("home/no-checks", head))
        self.write("fake/checks", json.dumps({"total_count": 1, "check_runs": [{"name": "x", "conclusion": "success"}]}))
        self.write("fake/pr", json.dumps([dict(pr, head={"sha": "older"})]))
        self.do("epic", "checks", "DOD-1", code=10, DODI_WAIT_SECONDS="0")
        self.do("epic", "close", "DOD-1", code=1)
        self.write("fake/pr", json.dumps([dict(pr, merged_at="2026-01-01")]))
        for args in (("start", "DOD-1"), ("sync", "DOD-1"), ("pr", "DOD-1", body)):  # a new driver starts from the top
            self.assertIn("already merged", self.do("epic", *args, code=1))
        self.do("epic", "close", "DOD-1")
        self.assertEqual(self.git("ls-remote", "origin", "epic/dod-1"), "")

    def landed(self, ticket, name):
        path = self.tree(ticket, name=name)
        self.do("review", ticket, "code", cwd=path)
        self.do("ci", "--", "true", cwd=path)
        return self.do("land", cwd=path)

    def merged_by_the_person(self):
        head = self.git("ls-remote", "origin", "epic/dod-1").split()[0]
        self.write("fake/pr", json.dumps([{"number": 1, "html_url": "u", "merged_at": "2026-01-01", "head": {"sha": head}, "base": {"ref": "main"}}]))

    def test_the_epic_folder_follows_the_branch(self):
        self.epic(("a",), ("b",))
        path = self.path("app-epic-DOD-1")
        self.assertEqual(self.git("branch", "--show-current", cwd=path), "epic/dod-1")
        self.assertIn("folder: " + path, self.do("epic", "start", "DOD-1", cwd=path))  # reused, from inside it
        self.assertNotIn("not updated", self.landed("DOD-2", "b.txt"))
        self.assertTrue(os.path.exists(path + "/b.txt"))
        self.write("app/m.txt", "main moved\n")
        self.commit(self.repo, "main moved")
        self.git("push", "-q", "origin", "HEAD:main")
        self.do("epic", "sync", "DOD-1", cwd=path)
        self.assertTrue(os.path.exists(path + "/m.txt"))
        self.assertFalse(os.path.exists(self.path("app-sync-DOD-1")))
        self.write("app-epic-DOD-1/mine.txt", "mine\n")
        self.assertIn("uncommitted changes", self.landed("DOD-3", "c.txt"))  # it landed all the same
        self.assertFalse(os.path.exists(path + "/c.txt"))
        self.assertEqual(open(path + "/mine.txt").read(), "mine\n")
        os.remove(path + "/mine.txt")
        self.do("epic", "start", "DOD-1")
        self.assertTrue(os.path.exists(path + "/c.txt"))
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertEqual(self.git("branch", "--show-current"), "main")

    def test_close_removes_only_a_finished_folder(self):
        self.epic()
        path = self.path("app-epic-DOD-1")
        self.merged_by_the_person()
        self.assertIn("you are in it", self.do("epic", "close", "DOD-1", cwd=path))
        self.assertTrue(os.path.exists(path))
        self.write("app-epic-DOD-1/mine.txt", "mine\n")
        self.assertIn("uncommitted changes", self.do("epic", "close", "DOD-1"))
        self.commit(path, "mine")
        self.assertIn("not on origin", self.do("epic", "close", "DOD-1"))
        self.assertEqual(self.git("log", "-1", "--format=%s", "epic/dod-1"), "mine")
        self.git("reset", "-q", "--hard", "HEAD~1", cwd=path)
        self.git("push", "-q", "origin", "--delete", "epic/dod-1")  # as GitHub can do after a merge
        self.assertIn("removed " + path, self.do("epic", "close", "DOD-1"))
        self.assertFalse(os.path.exists(path))
        self.assertEqual(self.git("branch", "--list", "epic/*"), "")

    def test_a_folder_in_the_way_is_refused(self):
        self.epic(approve=False)
        self.do("track", "approve", "DOD-1")
        self.write("app-epic-DOD-1/notes.txt", "mine\n")
        self.assertIn("in the way", self.do("epic", "start", "DOD-1", code=1))
        self.assertEqual(os.listdir(self.path("app-epic-DOD-1")), ["notes.txt"])

    def test_a_sync_conflict_is_repaired_by_a_ticket(self):
        self.epic(("a",))
        path = self.tree("DOD-2", name="a.txt", text="epic\n")
        self.do("review", "DOD-2", "code", cwd=path)
        self.do("ci", "--", "true", cwd=path)
        self.do("land", cwd=path)
        self.write("app/a.txt", "main\n")
        self.commit(self.repo, "main changed it")
        self.git("push", "-q", "origin", "HEAD:main")
        self.assertIn("a.txt", self.do("epic", "sync", "DOD-1", code=1))
        self.assertIn("DOD-3", self.do("track", "fix", "DOD-1", "Merge main", "complex", self.write("p", "Merge main, keep both.")))
        self.assertRegex(self.do("track", "ready", "DOD-1"), r"deliver +DOD-3 +complex")
        self.do("track", "fix", "DOD-1", "Merge main", "complex", self.path("p"), code=1)
        self.git("fetch", "-q")
        fix = self.path("dod-3")
        self.git("worktree", "add", "-q", "-b", "ticket/dod-3", fix, "origin/epic/dod-1")
        self.git("merge", "-q", "origin/main", cwd=fix, code=1)
        self.write("dod-3/a.txt", "epic main\n")
        self.commit(fix, "merge")
        self.do("review", "DOD-3", "code", cwd=fix)
        self.do("ci", "--", "true", cwd=fix)
        self.do("land", cwd=fix)
        self.assertIn("already in sync", self.do("epic", "sync", "DOD-1"))


class Settings(Named):
    def ask(self, name, code=0):
        p = subprocess.run([sys.executable, "-c", "import sys, json; sys.path.insert(0, sys.argv[1]); import common\n"
                            "try: print(json.dumps(getattr(common, sys.argv[2])(sys.argv[3])))\n"
                            "except common.Stop as e: print(e); sys.exit(e.code)", SCRIPTS, name, self.repo],
                           cwd=self.repo, env=self.env, capture_output=True, text=True)
        self.assertEqual(p.returncode, code, p.stdout + p.stderr)
        return p.stdout.strip() if code else json.loads(p.stdout)

    def test_a_named_branch_is_read_from_the_default_branch(self):
        self.assertEqual(self.ask("merge_branch"), "integration")
        self.write("app/.dodi-dev.json", '{"merge_into": "elsewhere"}')  # the worktree's own copy does not count
        self.assertEqual(self.ask("repo_settings"), {"merge_into": "integration", "full_run": "full"})
        self.assertEqual(self.ask("merge_branch"), "integration")

    def test_without_the_setting_it_is_the_default_branch(self):
        self.settings(ci="true")
        self.assertEqual(self.ask("repo_settings"), {"ci": "true"})
        self.assertEqual(self.ask("merge_branch"), "main")
        self.git("checkout", "-q", "--detach", "origin/main")
        self.git("rm", "-q", ".dodi-dev.json")
        self.git("commit", "-qm", "no file")
        self.git("push", "-q", "origin", "HEAD:main")
        self.assertEqual(self.ask("repo_settings"), {})
        self.assertEqual(self.ask("merge_branch"), "main")

    def test_bad_settings_are_refused(self):
        for text, why in (("{", "not JSON"), ("[]", "not a JSON object"), ('{"merge_into": 1}', "non-empty string"),
                          ('{"merge_into": ""}', "non-empty string"), ('{"merge_into": null}', "non-empty string"),
                          ('{"full_run": " "}', "non-empty string"), ('{"merge_into": "epic/dod-1"}', "epic or ticket"),
                          ('{"merge_into": "ticket/dod-1"}', "epic or ticket"), ('{"merge_into": "gone"}', "no branch gone")):
            with self.subTest(text=text):
                self.settings(text)
                self.assertIn(why, self.ask("merge_branch", code=2))


class NamedEpic(Named):
    """Epics in a repository that names a branch."""

    def setUp(self):
        super().setUp()
        self.body = self.write("body", "Ships it.")

    def test_an_epic_goes_to_the_named_branch(self):
        self.epic(("a",))
        self.assertEqual(self.tip("epic/dod-1"), self.tip("main"))  # not integration
        self.do("track", "stage", "DOD-2", "merged")
        self.assertIn("behind integration", self.do("epic", "pr", "DOD-1", self.body, code=1))
        self.assertIn("into integration or main", self.do("epic", "checks", "DOD-1", code=1))
        self.assertIn("merged integration", self.do("epic", "sync", "DOD-1"))
        self.assertEqual(self.git("show", "origin/epic/dod-1:i.txt"), "integration")
        self.do("epic", "pr", "DOD-1", self.body)
        self.assertIn("-f base=integration", self.calls())
        self.assertNotIn("-f base=main", self.calls())
        self.pulls(self.pull("integration"))
        self.assertIn("not merged", self.do("epic", "close", "DOD-1", code=1))
        self.pulls(self.pull("integration", merged=True))
        self.assertIn("already merged", self.do("epic", "sync", "DOD-1", code=1))
        self.do("epic", "close", "DOD-1")
        self.assertEqual(self.tip("epic/dod-1"), "")

    def test_an_open_pull_request_keeps_its_target(self):
        self.epic(("a",))
        self.do("track", "stage", "DOD-2", "merged")
        self.advance("main", "m.txt", "main moved\n")
        self.pulls(self.pull("other"), self.pull("main"))
        self.assertIn("merged main", self.do("epic", "sync", "DOD-1"))
        self.assertNotIn("i.txt", self.git("ls-tree", "--name-only", "origin/epic/dod-1"))
        self.pulls(self.pull("other"), self.pull("main"))
        self.runs(x="success")
        self.assertIn("green: u-main", self.do("epic", "checks", "DOD-1"))
        self.do("epic", "pr", "DOD-1", self.body)
        self.assertIn("-f base=main", self.calls())
        self.pulls(self.pull("main", merged=True))
        self.do("epic", "close", "DOD-1")

    def test_a_pull_request_into_another_branch_is_ignored(self):
        self.epic()
        self.pulls(self.pull("other", merged=True))
        self.assertIn("no pull request into integration or main", self.do("epic", "close", "DOD-1", code=1))

    def test_new_work_on_a_merged_epic_goes_to_the_named_branch(self):
        self.epic(("a",))
        self.pulls(self.pull("main", merged=True))
        self.do("epic", "start", "DOD-1")
        self.finished("DOD-2", self.tree("DOD-2"))
        self.do("epic", "sync", "DOD-1")
        self.do("epic", "pr", "DOD-1", self.body)
        self.assertIn("-f base=integration", self.calls())

    def test_a_sync_repair_lands_with_two_parents(self):
        self.epic(("a",), ("b",))
        for ticket, branch in (("DOD-2", "integration"), ("DOD-3", "main")):
            with self.subTest(branch=branch):
                self.advance("main", "m.txt", "main moved\n") if branch == "main" else None
                path = self.tree(ticket, name=ticket + ".txt")
                self.git("merge", "-q", "--no-edit", "origin/" + branch, cwd=path)
                upstream = self.tip(branch)
                self.finished(ticket, path)
                self.git("fetch", "-q")
                self.assertEqual(len(self.git("rev-list", "--parents", "-1", "origin/epic/dod-1").split()), 3)
                self.git("merge-base", "--is-ancestor", upstream, "origin/epic/dod-1")

    def test_a_ticket_without_an_epic_goes_to_the_named_branch(self):
        self.do("track", "create", self.outline(issues=[self.item("solo")]))
        self.git("worktree", "add", "-q", "-b", "ticket/dod-1", self.path("solo"), "origin/integration")
        self.write("solo/s.txt", "s\n")
        self.commit(self.path("solo"), "work")
        self.do("review", "DOD-1", "code", cwd=self.path("solo"))
        self.assertIn("git diff origin/integration...HEAD", open(self.path("fake/prompts")).read())
        self.assertIn("origin/integration", self.do("ci", "--", "echo {base}", cwd=self.path("solo")))
        self.do("land", cwd=self.path("solo"))
        self.assertIn("-f base=integration", self.calls())

    def test_the_full_run_on_a_pull_request_is_not_the_epics(self):
        self.epic()
        self.pulls(self.pull("integration"))
        for found, code, held in (({"x": "success", "full": "failure"}, 0, True), ({"x": "success", "full": None}, 0, True),
                                  ({"x": "success", "full": "success"}, 0, False), ({"x": "failure", "full": "failure"}, 1, True),
                                  ({"x": None, "full": "failure"}, 10, True), ({"full": "failure"}, 10, True)):
            with self.subTest(found=found):
                self.runs(**found)
                said = self.do("epic", "checks", "DOD-1", code=code, DODI_WAIT_SECONDS="0")
                self.assertEqual("merges into integration are held" in said, held, said)
        self.assertIn("0 of 0 checks", said)


class Target(Named):
    """What the full run last said about the named branch."""

    def setUp(self):
        super().setUp()
        self.runs()

    def test_no_verdict_is_never_green(self):
        self.runs(self.tip("integration"), full=None, other="success")
        said = self.do("epic", "target")
        self.assertIn("pull requests go to integration", said)
        self.assertIn("no verdict yet", said)
        self.assertNotIn("green", said)

    def test_the_newest_verdict_counts(self):
        first = self.tip("integration")
        self.runs(first, full="success")
        self.assertIn("green: full passed at " + first[:7], self.do("epic", "target"))
        red = self.advance("integration", "r.txt", "r\n")
        self.runs(red, full="timed_out")
        said = self.do("epic", "target", code=1)
        self.assertIn("red: full failed at " + red[:7], said)
        self.assertIn("nothing was merged since", said)
        self.assertIn('track.py fix DOD "Repair integration in origin" COMPLEXITY FILE', said)
        for result in (None, "cancelled"):  # a newer run without a verdict, beside an unrelated pass
            self.runs(self.advance("integration", "n%s.txt" % result, "n\n"), full=result, other="success")
        said = self.do("epic", "target", code=1)
        self.assertIn("red: full failed at " + red[:7], said)
        self.assertIn("integration: ncancelled.txt", said)
        self.runs(self.tip("integration"), full="success")
        self.assertIn("green", self.do("epic", "target"))

    def test_a_merged_pull_requests_own_commit_is_not_read(self):
        good = self.tip("integration")
        self.runs(good, full="success")
        self.git("checkout", "-q", "-b", "side", "origin/integration")
        self.write("app/s.txt", "s\n")
        self.commit(self.repo, "side")
        self.runs(self.git("rev-parse", "HEAD"), full="failure")
        self.git("checkout", "-q", "--detach", "origin/integration")
        self.git("merge", "-q", "--no-ff", "--no-edit", "side")
        self.git("push", "-q", "origin", "HEAD:integration")
        self.assertIn("green: full passed at " + good[:7], self.do("epic", "target"))

    def test_nothing_to_read(self):
        self.runs(self.tip("integration"), full="failure")
        self.settings(merge_into="integration")
        said = self.do("epic", "target")
        self.assertIn("go to integration", said)
        self.assertIn("no full run", said)
        self.settings(full_run="full")
        said = self.do("epic", "target")
        self.assertIn("go to main", said)
        self.assertIn("no full run", said)

    def test_one_repair_at_a_time(self):
        plan = self.write("p", "Fix it.")
        self.assertIn("DOD-1", self.do("track", "fix", "DOD", "Repair integration in origin", "simple", plan))
        self.assertIsNone(self.linear.issues["DOD-1"]["parent"])
        self.assertIn("stage: planned, complexity: simple", self.do("track", "brief", "DOD-1"))
        self.assertIn("already filed under DOD: DOD-1", self.do("track", "fix", "dod", "Repair integration in origin", "simple", plan, code=1))
        self.do("track", "stage", "DOD-1", "delivering")
        self.do("track", "fix", "DOD", "Repair integration in origin", "simple", plan, code=1)
        self.do("track", "stage", "DOD-1", "merged")
        self.assertIn("DOD-2", self.do("track", "fix", "DOD", "Repair integration in origin", "simple", plan))
        self.do("track", "fix", "NOPE", "Repair integration in origin", "simple", plan, code=2)


class Lanes(Base):
    """The lane session is faked by a script that runs the same commands a real one would."""

    def setUp(self):
        super().setUp()
        config = self.path("plugin")
        shutil.copytree(os.path.dirname(SCRIPTS), config, ignore=shutil.ignore_patterns("tests", "__pycache__"))
        file = config + "/config/workflow.json"
        rules = json.load(open(file))
        rules["machine"].update(max_load_per_cpu=1000, min_free_memory_percent=0, seconds_between_lane_starts=0)
        json.dump(rules, open(file, "w"))
        self.rules, self.rules_file, self.scripts = rules, file, config + "/scripts/"

    def lane(self, *a, code=0, **env):
        p = subprocess.run([sys.executable, self.scripts + "lane.py", *a], cwd=self.repo, env={**self.env, "DODI_LANE_WAIT_SECONDS": "60", **env},
                           capture_output=True, text=True)
        self.assertEqual(p.returncode, code, p.stdout + p.stderr)
        return p.stdout + p.stderr

    def session(self, script):
        with open(self.path("bin/claude"), "w") as f:
            f.write('#!/usr/bin/env bash\nset -e\necho "claude $*" >>"$FAKE/calls"\nS=%s\n%s\n' % (self.scripts, script) +
                    'echo \'{"type":"result","result":"done","session_id":"s","usage":{"input_tokens":5}}\'\n')

    def test_a_ticket_goes_through_both_lanes(self):
        self.epic(("a",))
        self.session('echo "the plan" >"$FAKE/p"; "$S/track.py" post DOD-2 plan "$FAKE/p" >&2; "$S/review.py" DOD-2 plan >&2; "$S/track.py" stage DOD-2 planned')
        self.lane("start", "DOD-2", "deliver", code=1)
        self.lane("start", "DOD-2", "mature")
        self.assertIn("ticket is planned", self.lane("wait", "DOD-1"))
        self.assertIn("no lane is running", self.lane("wait", "DOD-1"))
        self.assertFalse(os.path.exists(self.path("app-mature-DOD-2")))
        self.session('echo new >n.txt; git add -A; git commit -qm w; "$S/review.py" DOD-2 code >&2; "$S/ci.py" -- true >&2; "$S/land.py" >&2')
        self.lane("start", "DOD-2", "deliver")
        self.assertIn("branch and worktree removed", self.lane("wait", "DOD-1"))
        self.assertFalse(os.path.exists(self.path("app-DOD-2")))
        self.assertEqual(self.git("branch", "--list", "ticket/*"), "")
        self.assertIn("--permission-mode auto", self.calls())

    def test_a_repair_with_no_epic_goes_to_the_named_branch(self):
        self.name_a_branch()
        before = self.tip("main"), self.tip("integration")
        self.do("track", "fix", "DOD", "Repair integration in origin", "simple", self.write("p", "Fix it."))
        self.session('git rev-parse HEAD >"$FAKE/base"; echo new >n.txt; git add -A; git commit -qm w; "$S/review.py" DOD-1 code >&2; '
                     '"$S/ci.py" -- true >&2; "$S/land.py" >&2')
        self.lane("start", "DOD-1", "deliver")
        self.assertIn("ticket is pr-open", self.lane("wait", "DOD-1"))
        self.assertEqual(open(self.path("fake/base")).read().strip(), before[1])
        self.assertIn("-f base=integration", self.calls())
        self.assertEqual((self.tip("main"), self.tip("integration")), before)

    def test_unfinished_work_is_kept_and_picked_up(self):
        self.epic(("a",))
        self.planned("DOD-2")
        self.session('echo half >h.txt; exit 3')
        self.lane("start", "DOD-2", "deliver")
        self.assertIn("exit 3", self.lane("wait", "DOD-1"))
        self.assertTrue(os.path.exists(self.path("app-DOD-2/h.txt")))
        self.assertRegex(self.do("track", "ready", "DOD-1"), r"resume +DOD-2 .*deliver")
        self.session('test -f h.txt')
        self.lane("start", "DOD-2", "deliver")
        self.assertIn("exit 0", self.lane("wait", "DOD-1"))

    def test_a_lane_never_takes_over_anothers_folder(self):
        self.epic(("a",))
        self.planned("DOD-2")
        for lane, path in (("deliver", self.path("app-DOD-2")), ("mature", self.path("app-mature-DOD-2"))):
            self.git("worktree", "add", "-q", "-b", "mine/" + lane, path, "origin/main")
            self.write(path + "/mine.txt", "mine\n")
            self.do("track", "stage", "DOD-2", "planned" if lane == "deliver" else "maturing")
            self.assertIn("in the way", self.lane("start", "DOD-2", lane, code=1))
            self.assertEqual(self.git("branch", "--show-current", cwd=path), "mine/" + lane)
            self.assertTrue(os.path.exists(path + "/mine.txt"))

    def test_a_lane_stopped_in_a_rebase_is_picked_up(self):
        self.epic(("a",))
        self.planned("DOD-2")
        path = self.path("app-DOD-2")
        self.git("worktree", "add", "-q", "--no-track", "-b", "ticket/dod-2", path, "origin/epic/dod-1")
        self.write("app-DOD-2/a.txt", "ticket\n")
        self.commit(path, "ticket")
        self.write("app/a.txt", "main\n")
        self.commit(self.repo, "main")
        self.git("rebase", "-q", "main", cwd=path, code=1)
        self.session("git status | grep -q rebase")
        self.lane("start", "DOD-2", "deliver")
        self.assertIn("exit 0", self.lane("wait", "DOD-1"))

    def test_running_lanes_block_a_second_and_can_be_stopped(self):
        self.epic(("a",))
        self.session("sleep 30")
        self.lane("start", "DOD-2", "mature")
        self.assertRegex(self.do("track", "ready", "DOD-1"), r"running +DOD-2")
        self.assertIn("already", self.lane("start", "DOD-2", "mature", code=1))
        self.assertTrue(plugin_release.legs_on(self.scripts + "lane.py"))  # a release waits for this lane
        self.assertEqual(self.lane("wait", "DOD-9"), "no lane is running, and there is room to start one\n")  # another epic's driver
        self.lane("stop", "DOD-2")
        self.assertIn("stopped by the driver", self.lane("wait", "DOD-1"))

    def test_stop_ends_the_outside_writer(self):
        self.epic(("a",))
        with open(self.path("bin/codex"), "w") as f:
            f.write('#!/usr/bin/env bash\ntouch "$FAKE/began"; sleep 4; touch "$FAKE/late"\n')
        self.session('echo go | "$S/models.py" write DOD-2 plan --cli codex >&2')
        self.lane("start", "DOD-2", "mature", "--writer", "codex")
        for _ in range(100):
            if os.path.exists(self.path("fake/began")):
                break
            time.sleep(0.1)
        self.assertTrue(os.path.exists(self.path("fake/began")))
        self.lane("stop", "DOD-2")
        time.sleep(5)
        self.assertFalse(os.path.exists(self.path("fake/late")))

    def test_a_lane_continues_another_machines_work(self):
        self.epic(("a",))
        self.planned("DOD-2")
        path = self.tree("DOD-2")
        self.git("push", "-q", "origin", "ticket/dod-2")
        self.git("worktree", "remove", path)
        other = self.path("other")
        self.git("clone", "-q", "-b", "ticket/dod-2", self.path("origin"), other, cwd=self.dir)
        self.write("other/more.txt", "more\n")
        self.commit(other, "more")
        self.git("push", "-q", cwd=other)
        self.session("test -f more.txt")
        self.lane("start", "DOD-2", "deliver")
        self.assertIn("exit 0", self.lane("wait", "DOD-1"))

    def test_no_room(self):
        self.epic(("a",), ("b",), ("c", "simple", ["a"]))
        self.assertIn("waits on DOD-2", self.lane("start", "DOD-4", "mature", code=1))
        for change, reason in (({"max_load_per_cpu": -1}, "processors"), ({"min_free_memory_percent": 101}, "memory")):
            json.dump(dict(self.rules, machine=dict(self.rules["machine"], **change)), open(self.rules_file, "w"))
            self.assertIn(reason, self.lane("start", "DOD-2", "mature", code=1))
        json.dump(dict(self.rules, machine=dict(self.rules["machine"], seconds_between_lane_starts=4)), open(self.rules_file, "w"))
        self.session("sleep 20")
        self.lane("start", "DOD-2", "mature")
        began = time.time()
        self.lane("start", "DOD-3", "mature")
        self.assertGreater(time.time() - began, 3)
        self.lane("stop", "DOD-2")
        self.lane("stop", "DOD-3")

    def test_a_usage_limit_holds_new_lanes(self):
        self.epic(("a",))
        self.session("echo \"You've hit your weekly limit\" >&2; exit 1")
        self.lane("start", "DOD-2", "mature")
        self.lane("wait", "DOD-1")
        self.assertIn("usage limit", self.lane("start", "DOD-2", "mature", code=1))
        self.assertIn("none can start", self.lane("wait", "DOD-1", code=10, DODI_LANE_WAIT_SECONDS="1", DODI_WAIT_SECONDS="1"))


if __name__ == "__main__":
    if len(sys.argv) > 1:
        unittest.main(verbosity=1, warnings="ignore")
    # One process per class: the tests mostly wait on git and on faked sessions.
    names = [c.__name__ for c in (*Base.__subclasses__(), *Named.__subclasses__()) if any(n.startswith("test") for n in vars(c))]
    runs = [subprocess.Popen([sys.executable, os.path.abspath(__file__), n], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for n in names]
    for name, run in zip(names, runs):
        print("== %s\n%s" % (name, run.communicate()[0]))
    sys.exit(any(r.returncode for r in runs))
