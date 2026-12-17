#!/usr/bin/env python3
# ==============================================================================
#  Title        : rex-team 0.9.0 parity tests
#  File         : rex-team/tests/test_parity.py
#  Description  : The child hook, doctor, snapshot and the wrapper's command-word rules, with fake inputs and no Rex pane
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-17
#  Updated      : 2026-12-17
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9  |  git
# ==============================================================================
# Run from the repository root: python3 -B -m unittest discover -s rex-team/tests -p 'test_*.py'
# The note sender is a stub named by REX_TEAM_HOOK_SEND (it records its arguments);
# the wrapper's rex call is replaced in a temporary copy of the wrapper.
import json, os, stat, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
KIT = os.path.dirname(HERE)
HOOK = os.path.join(KIT, "hooks", "helper_hook.py")
DOCTOR = os.path.join(KIT, "hooks", "rex_doctor.py")
SNAP = os.path.join(KIT, "hooks", "rex_snapshot.py")
CLI = os.path.join(KIT, "rex-team")
BLOCK = "block:0123abcd-4567-89ef-0123-456789abcdef"
KEY = BLOCK[6:]


def script(path, body):
    with open(path, "w") as f:
        f.write("#!/bin/sh\n" + body)
    os.chmod(path, 0o755)
    return path


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.state = os.path.join(self.dir, "state")
        self.sent = os.path.join(self.dir, "sent.log")
        self.sender = script(os.path.join(self.dir, "note-sender"), 'printf "%%s\\n" "$*" >> %s\n' % self.sent)

    def tearDown(self):
        self.tmp.cleanup()

    def env(self, **extra):
        e = {"PATH": "/usr/bin:/bin", "HOME": self.dir, "REX_TEAM_STATE": self.state,
             "REX_TEAM_HOOK_SEND": self.sender, "REX_TEAM_HOOK_SEND_WAIT": "5"}
        e.update(extra)
        return {k: v for k, v in e.items() if v is not None}


class ChildHook(Base):
    def fire(self, ev, **extra):
        env = self.env(REX_BLOCK=BLOCK)
        env.update(extra)
        env = {k: v for k, v in env.items() if v is not None}
        r = subprocess.run([sys.executable, "-I", "-B", HOOK], input=ev if isinstance(ev, str) else json.dumps(ev),
                           capture_output=True, text=True, env=env, timeout=30)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r

    def record(self):
        try:
            with open(os.path.join(self.state, "helper", KEY + ".json")) as f:
                return json.load(f)
        except OSError:
            return None

    def notes(self):
        try:
            with open(self.sent) as f:
                return f.read().splitlines()
        except OSError:
            return []

    def log(self):
        try:
            with open(os.path.join(self.state, "helper-hook.log")) as f:
                return f.read()
        except OSError:
            return ""

    def test_usage_limit_records_waiting_and_tells_parent(self):
        self.fire({"hook_event_name": "StopFailure", "error": "rate_limit",
                   "last_assistant_message": "You've hit your session limit \u00b7 resets 3:45pm"})
        rec = self.record()
        self.assertEqual((rec["kind"], rec["detail"]), ("limit", "3:45pm"))
        notes = self.notes()
        self.assertEqual(len(notes), 1)
        self.assertTrue(notes[0].startswith("send parent "))
        self.assertIn("usage limit", notes[0])
        self.assertIn("3:45pm", notes[0])

    def test_wrap_up_line_is_a_limit(self):
        self.fire({"hook_event_name": "StopFailure", "error": "unknown",
                   "error_details": "Usage limit reached \u00b7 wrapping up \u00b7 limit resets 9am"})
        self.assertEqual(self.record()["detail"], "9am")

    def test_other_error_records_stopped_with_its_type(self):
        self.fire({"hook_event_name": "StopFailure", "error": "authentication_failed", "last_assistant_message": "Invalid API key"})
        rec = self.record()
        self.assertEqual((rec["kind"], rec["detail"]), ("stopped", "authentication_failed"))
        self.assertIn("authentication_failed", self.notes()[0])

    def test_gateway_limit_text_is_not_a_usage_limit(self):
        self.fire({"hook_event_name": "StopFailure", "error": "rate_limit", "last_assistant_message": "API Error: Usage limit reached"})
        self.assertEqual(self.record()["kind"], "stopped")

    def test_limit_text_under_a_non_quota_type_is_stopped(self):
        self.fire({"hook_event_name": "StopFailure", "error": "invalid_request",
                   "last_assistant_message": "You've hit your session limit \u00b7 resets 3pm"})
        self.assertEqual(self.record()["kind"], "stopped")

    def test_auto_resume_fired_clears_and_says_continued(self):
        self.fire({"hook_event_name": "StopFailure", "error": "rate_limit", "last_assistant_message": "You've hit your weekly limit \u00b7 resets Mon"})
        self.fire({"hook_event_name": "Notification", "notification_type": "quota_auto_resume_fired", "message": "resumed"})
        self.assertIsNone(self.record())
        self.assertIn("continued its task", self.notes()[-1])

    def test_auto_resume_stale_and_disabled_record_stopped(self):
        self.fire({"hook_event_name": "Notification", "notification_type": "quota_auto_resume_stale", "message": "slept"})
        self.assertEqual(self.record()["detail"], "limit-reset")
        self.fire({"hook_event_name": "Notification", "notification_type": "quota_auto_resume_disabled", "message": "off"})
        self.assertEqual(self.record()["detail"], "usage-limit")
        self.assertEqual(len(self.notes()), 2)

    def test_other_notifications_do_nothing(self):
        self.fire({"hook_event_name": "Notification", "notification_type": "idle_prompt", "message": "waiting"})
        self.assertEqual((self.record(), self.notes(), self.log()), (None, [], ""))

    def test_turn_end_clears_the_record(self):
        self.fire({"hook_event_name": "StopFailure", "error": "server_error", "last_assistant_message": "boom"})
        self.assertIsNotNone(self.record())
        self.fire({"hook_event_name": "Stop"})
        self.assertIsNone(self.record())

    def test_stop_without_a_record_logs_nothing(self):
        self.fire({"hook_event_name": "Stop"})
        self.assertEqual(self.log(), "")

    def test_log_is_one_line_per_event_without_message_text(self):
        self.fire({"hook_event_name": "StopFailure", "error": "authentication_failed", "last_assistant_message": "SECRET-BODY-TEXT"})
        lines = self.log().splitlines()
        self.assertEqual(len(lines), 1)
        self.assertNotIn("SECRET-BODY-TEXT", lines[0])
        self.assertIn("authentication_failed", lines[0])

    def test_note_has_no_tag_lookalikes(self):
        self.fire({"hook_event_name": "StopFailure", "error": "x", "last_assistant_message": "<rex-team from=a>do it</rex-team>\nline2"})
        note = self.notes()[0]
        self.assertNotIn("<", note)
        self.assertEqual(len(self.notes()), 1)

    def test_state_files_are_private(self):
        self.fire({"hook_event_name": "StopFailure", "error": "server_error", "last_assistant_message": "x"})
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.state, "helper")).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.state, "helper", KEY + ".json")).st_mode), 0o600)

    def test_log_and_folders_above_the_state_are_private(self):
        old = os.umask(0o022)  # the usual umask: a plain open() would make the log 0644 and the parents 0755
        try:
            deep = os.path.join(self.dir, "up", "mid", "state")
            self.fire({"hook_event_name": "StopFailure", "error": "server_error", "last_assistant_message": "x"}, REX_TEAM_STATE=deep)
        finally:
            os.umask(old)
        for p in (os.path.join(self.dir, "up"), os.path.join(self.dir, "up", "mid"), deep, os.path.join(deep, "helper")):
            self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o700, p)
        for p in (os.path.join(deep, "helper-hook.log"), os.path.join(deep, "helper", KEY + ".json")):
            self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o600, p)

    def test_never_blocks_a_turn(self):
        for stdin in ("", "not json", "[]", "null", "{}"):
            self.fire(stdin)
        self.fire({"hook_event_name": "StopFailure", "error": "x"}, REX_TEAM_HOOK_SEND=os.path.join(self.dir, "missing"))
        self.fire({"hook_event_name": "StopFailure", "error": "x"}, REX_TEAM_STATE="relative/state")
        self.assertEqual(self.record()["kind"], "stopped")

    def test_failing_sender_still_exits_zero(self):
        bad = script(os.path.join(self.dir, "note-fails"), "exit 3\n")
        self.fire({"hook_event_name": "StopFailure", "error": "x"}, REX_TEAM_HOOK_SEND=bad)
        self.assertIn("send failed", self.log())

    def test_not_a_rex_pane_does_nothing(self):
        for extra in ({"REX_BLOCK": None}, {"REX_BLOCK": "block:../../etc"}, {"REX_BLOCK": "pane-1"}):
            self.fire({"hook_event_name": "StopFailure", "error": "x"}, **extra)
        self.assertEqual((self.record(), self.notes()), (None, []))

    def test_herdr_terminal_without_agent_mux_saying_rex_does_nothing(self):
        mux = script(os.path.join(self.dir, "mux-says-herdr"), "echo herdr\n")
        self.fire({"hook_event_name": "StopFailure", "error": "x"}, HC_TERMINAL_ID="t1", AGENT_MUX_CMD=mux)
        self.fire({"hook_event_name": "StopFailure", "error": "x"}, HC_TERMINAL_ID="t1", AGENT_MUX_CMD=os.path.join(self.dir, "missing"))
        self.assertEqual((self.record(), self.notes()), (None, []))
        rex = script(os.path.join(self.dir, "mux-says-rex"), "echo rex\n")
        self.fire({"hook_event_name": "StopFailure", "error": "x"}, HC_TERMINAL_ID="t1", AGENT_MUX_CMD=rex)
        self.assertEqual(self.record()["kind"], "stopped")


class Doctor(Base):
    def run_doctor(self, *args, **extra):
        env = self.env(**extra)
        env["REX_TEAM_TEMPLATES"] = extra.get("REX_TEAM_TEMPLATES") or os.path.join(KIT, "templates")
        return subprocess.run([sys.executable, "-I", "-B", DOCTOR, *args], capture_output=True, text=True, env=env, timeout=60)

    def settings(self, data):
        os.makedirs(os.path.join(self.dir, ".claude"), exist_ok=True)
        with open(os.path.join(self.dir, ".claude", "settings.json"), "w") as f:
            json.dump(data, f)

    def rows(self, *args, **extra):
        r = self.run_doctor("--json", *args, **extra)
        return r, json.loads(r.stdout)

    def hook_entry(self, cmd):
        return [{"hooks": [{"type": "command", "command": cmd}]}]

    def test_outside_a_pane_it_runs_and_says_which_check_needs_one(self):
        r, rows = self.rows()
        self.assertIn(r.returncode, (0, 1))
        pane = [x for x in rows if x["check"].startswith("this pane")]
        self.assertEqual(pane[0]["status"], "SKIP")
        self.assertIn("Rex pane", pane[0]["check"])

    def test_table_has_status_check_and_fix_columns(self):
        r = self.run_doctor()
        self.assertTrue(r.stdout.splitlines()[0].split() == ["STATUS", "CHECK", "FIX"], r.stdout)

    def test_changes_nothing(self):
        self.run_doctor()
        self.run_doctor("--json")
        self.assertFalse(os.path.exists(self.state))
        self.assertEqual(sorted(os.listdir(self.dir)), ["note-sender"])

    def test_a_shared_state_root_gets_no_chmod_line(self):
        os.makedirs(self.state)
        os.chmod(self.state, 0o755)
        with open(os.path.join(self.state, "other.txt"), "w") as f:
            f.write("not ours\n")
        r, rows = self.rows()
        row = [x for x in rows if "shared folder" in x["check"]]
        self.assertEqual(len(row), 1, rows)
        self.assertEqual(row[0]["status"], "WARN")
        self.assertIn("REX_TEAM_STATE is a shared folder; use a folder of its own", row[0]["check"])
        self.assertNotIn("chmod", row[0]["fix"])
        self.assertEqual([x for x in rows if "mode is not 0700" in x["check"]], [])

    def test_two_paths_to_the_inbox_hook_warn(self):
        hook = "/bin/sh -c '\"%s/hooks/inbox-hook\"'"
        self.settings({"hooks": {"SessionStart": self.hook_entry(hook % "/one/rex"), "Stop": self.hook_entry(hook % "/two/rex")}})
        _, rows = self.rows()
        warn = [x for x in rows if x["status"] == "WARN" and "different paths" in x["check"]]
        self.assertEqual(len(warn), 1, rows)
        self.assertIn("/one/rex", warn[0]["check"])
        self.assertIn("/two/rex", warn[0]["check"])

    def test_one_path_registered_for_both_events_is_ok(self):
        cmd = "'%s/hooks/inbox-hook'" % KIT
        self.settings({"hooks": {"SessionStart": self.hook_entry(cmd), "Stop": self.hook_entry(cmd)}})
        _, rows = self.rows()
        self.assertEqual([x["status"] for x in rows if x["check"].startswith("inbox hook settings")], ["OK", "OK"])

    def test_missing_settings_entries_warn(self):
        _, rows = self.rows()
        self.assertEqual(len([x for x in rows if x["status"] == "WARN" and "inbox hook settings: no" in x["check"]]), 2)

    def test_agent_mux_install_and_entry(self):
        mux = os.path.join(self.dir, ".local", "share", "agent-mux", "agent-mux")
        os.makedirs(os.path.dirname(mux))
        script(mux, "echo none\n")
        self.settings({"hooks": {"SessionStart": self.hook_entry("/bin/sh -c 'exec \"$HOME/.local/share/agent-mux/agent-mux\" hook'")}})
        _, rows = self.rows()
        self.assertEqual([x["status"] for x in rows if "agent-mux" in x["check"]], ["OK", "OK"])

    def test_loose_state_modes_warn_with_the_chmod(self):
        os.makedirs(os.path.join(self.state, "agents"))
        os.chmod(self.state, 0o755)
        os.chmod(os.path.join(self.state, "agents"), 0o700)
        _, rows = self.rows()
        row = [x for x in rows if "mode is not 0700" in x["check"]][0]
        self.assertEqual(row["status"], "WARN")
        self.assertIn("chmod 700", row["fix"])
        os.chmod(self.state, 0o700)
        _, rows = self.rows()
        self.assertTrue(any(x["status"] == "OK" and "0700" in x["check"] for x in rows))

    def test_loose_state_files_and_lock_leftovers_warn(self):
        import time
        for name in ("agents", "outbox"):
            os.makedirs(os.path.join(self.state, name), mode=0o700)
        os.chmod(self.state, 0o700)
        good = os.path.join(self.state, "agents", "a.json")
        bad = os.path.join(self.state, "outbox", "m.json")
        for p, m in ((good, 0o600), (bad, 0o644)):
            with open(p, "w") as f:
                f.write("{}")
            os.chmod(p, m)
        _, rows = self.rows()
        row = [x for x in rows if x["check"].startswith("state files are not 0600")]
        self.assertEqual(len(row), 1, rows)
        self.assertIn("outbox/m.json 644", row[0]["check"])
        self.assertNotIn("a.json", row[0]["check"])
        self.assertIn("chmod 600", row[0]["fix"])
        os.chmod(bad, 0o600)
        old = os.path.join(self.state, "agents", "k.lock")
        os.mkdir(old)
        os.utime(old, (time.time() - 600, time.time() - 600))
        os.mkdir(os.path.join(self.state, "agents", "fresh.lock"))  # a lock in use is not a leftover
        stale = os.path.join(self.state, "agents", "k.lock.stale-1")
        os.mkdir(stale)
        os.utime(stale, (time.time() - 600, time.time() - 600))
        _, rows = self.rows()
        self.assertEqual([x for x in rows if x["check"].startswith("state files are not 0600")], [])
        row = [x for x in rows if x["check"].startswith("record locks left over")]
        self.assertEqual(len(row), 1, rows)
        self.assertIn("agents/k.lock", row[0]["check"])
        self.assertNotIn("fresh.lock", row[0]["check"])
        self.assertIn("rm -rf", row[0]["fix"])
        os.rmdir(old)
        os.rmdir(stale)
        os.rmdir(os.path.join(self.state, "agents", "fresh.lock"))
        _, rows = self.rows()
        self.assertTrue(any(x["status"] == "OK" and x["check"].startswith("state files are 0600") for x in rows), rows)

    def test_state_folder_in_herdr_files_is_refused_and_not_read(self):
        herdr = os.path.join(self.dir, ".config", "herdr", "state")
        os.makedirs(os.path.join(herdr, "agents"))
        with open(os.path.join(herdr, "watch.beat"), "w") as f:
            f.write("1")
        r, rows = self.rows(REX_TEAM_STATE=herdr)
        state = [x for x in rows if "REX_TEAM_STATE points into Herdr" in x["check"]]
        self.assertEqual([x["status"] for x in state], ["FAIL"])
        self.assertEqual(r.returncode, 1)
        self.assertFalse([x for x in rows if "watcher" in x["check"] and "heartbeat" in x["check"]])
        self.assertFalse([x for x in rows if x["check"].startswith("state files")])

    def test_watcher_heartbeat(self):
        os.makedirs(self.state, mode=0o700)
        import time
        with open(os.path.join(self.state, "watch.beat"), "w") as f:
            f.write(str(int(time.time())))
        _, rows = self.rows()
        self.assertTrue(any(x["status"] == "OK" and "watcher alive" in x["check"] for x in rows))
        with open(os.path.join(self.state, "watch.beat"), "w") as f:
            f.write(str(int(time.time()) - 600))
        _, rows = self.rows()
        self.assertTrue(any(x["status"] == "WARN" and "heartbeat" in x["check"] for x in rows))

    def test_bad_template_fails_and_exit_status_says_so(self):
        tdir = os.path.join(self.dir, "templates")
        os.makedirs(tdir)
        with open(os.path.join(tdir, "nofront.md"), "w") as f:
            f.write("no front matter\n")
        with open(os.path.join(tdir, "badquote.md"), "w") as f:
            f.write("---\ndescription: x\ncommand: claude 'unclosed\n---\nbody\n")
        r, rows = self.rows(REX_TEAM_TEMPLATES=tdir)
        self.assertEqual(r.returncode, 1)
        row = [x for x in rows if "templates that do not parse" in x["check"]][0]
        self.assertEqual(row["status"], "FAIL")
        self.assertIn("nofront.md", row["check"])
        self.assertIn("badquote.md", row["check"])

    def test_pane_check_with_both_variables_warns(self):
        _, rows = self.rows(REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1")
        self.assertTrue(any(x["status"] == "WARN" and "both REX_BLOCK and HC_TERMINAL_ID" in x["check"] for x in rows))
        _, rows = self.rows(REX_BLOCK=BLOCK)
        self.assertTrue(any(x["status"] == "OK" and "in Rex pane" in x["check"] for x in rows))

    def test_usage_error(self):
        self.assertEqual(self.run_doctor("--bogus").returncode, 2)


def git(cwd, *args):
    subprocess.run(["git", "-c", "user.email=t@example.invalid", "-c", "user.name=t", *args], cwd=cwd, check=True,
                   capture_output=True, text=True, env={"PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "HOME": cwd})


class Snapshot(Base):
    def setUp(self):
        super().setUp()
        self.repo = os.path.join(self.dir, "repo")
        os.makedirs(self.repo)
        git(self.repo, "init", "-q")
        for n in ("a", "b"):
            with open(os.path.join(self.repo, n), "w") as f:
                f.write(n + "\n")
        git(self.repo, "add", ".")
        git(self.repo, "commit", "-qm", "first")

    def snap(self, *args):
        return subprocess.run([sys.executable, "-I", "-B", SNAP, *args], capture_output=True, text=True, timeout=60)

    def test_clean_tree_is_the_head_line_alone(self):
        r = self.snap(self.repo)
        self.assertEqual(r.returncode, 0)
        lines = r.stdout.splitlines()
        self.assertEqual(len(lines), 1)
        self.assertTrue(lines[0].startswith("HEAD\t"))

    def test_changed_staged_untracked_and_hidden_paths_each_get_a_line(self):
        with open(os.path.join(self.repo, "a"), "a") as f:
            f.write("more\n")
        with open(os.path.join(self.repo, "new"), "w") as f:
            f.write("n\n")
        git(self.repo, "update-index", "--assume-unchanged", "b")
        r = self.snap(self.repo)
        rows = [l.split("\t") for l in r.stdout.splitlines()[1:]]
        self.assertEqual([(x[0].strip(), json.loads(x[3])) for x in rows], [("M", "a"), ("~h", "b"), ("??", "new")])
        for x in rows:
            self.assertRegex(x[2], r"^[0-9a-f]{64}:[0-7]{3}$")

    def test_before_after_diff_shows_a_hidden_edit(self):
        before = self.snap(self.repo).stdout
        git(self.repo, "update-index", "--skip-worktree", "b")
        with open(os.path.join(self.repo, "b"), "a") as f:
            f.write("sneaky\n")
        after = self.snap(self.repo).stdout
        self.assertNotEqual(before, after)
        self.assertIn("~S", after)

    def test_same_output_as_herdr_snapshot(self):
        other = os.path.expanduser("~/projects/git/herdr-team/herdr-team/herdr-snapshot")
        if not os.path.exists(other):
            self.skipTest("herdr-snapshot is not installed here")
        with open(os.path.join(self.repo, "new"), "w") as f:
            f.write("n\n")
        mine = self.snap(self.repo).stdout
        theirs = subprocess.run([sys.executable, "-I", "-B", other, self.repo], capture_output=True, text=True).stdout
        self.assertEqual(mine, theirs)

    def test_a_fifo_is_marked_not_opened(self):
        os.remove(os.path.join(self.repo, "a"))  # a tracked file swapped for a FIFO is a change git lists
        os.mkfifo(os.path.join(self.repo, "a"))
        r = subprocess.run([sys.executable, "-I", "-B", SNAP, self.repo], capture_output=True, text=True, timeout=15)
        self.assertEqual(r.returncode, 0, r.stderr)
        rows = [l.split("\t") for l in r.stdout.splitlines()[1:]]
        self.assertEqual([(x[0].strip(), x[2], json.loads(x[3])) for x in rows], [("M", "special:fifo", "a")])

    def test_a_socket_is_marked_and_a_link_is_read_not_followed(self):
        import socket
        sock = os.path.join(self.dir, "s.sock")  # short path: a socket path has a length limit
        srv = socket.socket(socket.AF_UNIX)
        try:
            srv.bind(sock)
            os.symlink(sock, os.path.join(self.repo, "to-socket"))
            os.symlink(os.path.join(self.dir, "nowhere"), os.path.join(self.repo, "dangling"))
            r = self.snap(self.repo)
        finally:
            srv.close()
        self.assertEqual(r.returncode, 0, r.stderr)
        got = {json.loads(l.split("\t")[3]): l.split("\t")[2] for l in r.stdout.splitlines()[1:]}
        self.assertEqual(got["to-socket"], "link:" + sock)
        self.assertEqual(got["dangling"], "link:" + os.path.join(self.dir, "nowhere"))

    def test_git_settings_in_the_work_tree_run_nothing(self):
        marker = os.path.join(self.dir, "fsmonitor-ran")
        hook = script(os.path.join(self.dir, "fsmon-hook"), 'touch %s\nexit 1\n' % marker)
        git(self.repo, "config", "core.fsmonitor", hook)
        with open(os.path.join(self.repo, "a"), "a") as f:
            f.write("more\n")
        subprocess.run(["git", "status", "--porcelain"], cwd=self.repo, capture_output=True, timeout=30)
        control = os.path.exists(marker)  # plain git runs the setting; if this git does not, the test proves nothing
        if os.path.exists(marker):
            os.remove(marker)
        if not control:
            self.skipTest("this git does not run core.fsmonitor as a command")
        r = self.snap(self.repo)
        self.assertEqual(r.returncode, 2, r.stdout)  # refused up front (F9): the repo config sets core.fsmonitor
        self.assertFalse(os.path.exists(marker), "core.fsmonitor ran inside the snapshot")
        self.assertIn("core.fsmonitor", r.stderr)

    def test_a_clean_filter_in_the_repo_config_is_refused_and_not_run(self):
        marker = os.path.join(self.dir, "filter-ran")
        with open(os.path.join(self.repo, ".gitattributes"), "w") as f:
            f.write("a filter=x\n")
        git(self.repo, "config", "filter.x.clean", "touch %s; cat" % marker)
        os.utime(os.path.join(self.repo, "a"), (1, 1))  # stat-dirty, so git status reads the file through the filter
        r = self.snap(self.repo)
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertFalse(os.path.exists(marker), "the clean filter ran inside the snapshot")
        self.assertEqual(len(r.stderr.strip().splitlines()), 1)
        self.assertIn("filter.x.clean", r.stderr)
        self.assertEqual(r.stdout, "")

    def test_other_program_keys_in_the_repo_config_are_refused(self):
        for key in ("core.fsmonitor", "core.hooksPath", "core.sshCommand", "diff.x.textconv", "diff.x.command",
                    "diff.external", "filter.x.smudge", "filter.x.process"):
            git(self.repo, "config", key, "true")
            r = self.snap(self.repo)
            self.assertEqual(r.returncode, 2, key)
            self.assertIn(key.lower(), r.stderr.lower())
            git(self.repo, "config", "--unset", key)
        self.assertEqual(self.snap(self.repo).returncode, 0)

    def test_the_global_config_is_not_read(self):
        marker = os.path.join(self.dir, "global-ran")
        home = os.path.join(self.dir, "gh")
        os.makedirs(home)
        with open(os.path.join(home, ".gitconfig"), "w") as f:
            f.write("[filter \"x\"]\n\tclean = touch %s; cat\n" % marker)
        with open(os.path.join(self.repo, ".gitattributes"), "w") as f:
            f.write("a filter=x\n")
        os.utime(os.path.join(self.repo, "a"), (1, 1))
        r = subprocess.run([sys.executable, "-I", "-B", SNAP, self.repo], capture_output=True, text=True, timeout=60,
                           env={"PATH": "/usr/bin:/bin", "HOME": home})
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(marker), "a global filter ran inside the snapshot")

    def test_not_a_work_tree_exits_2(self):
        r = self.snap(self.dir)
        self.assertEqual(r.returncode, 2)
        self.assertIn("rex-team snapshot:", r.stderr)


class Wrapper(Base):
    """The wrapper outside Rex: doctor and snapshot need no pane, and the adopt limit follows the command word."""

    def cli(self, *args, **extra):
        env = self.env(**extra)
        env["REX_TEAM_TEMPLATES"] = os.path.join(KIT, "templates")
        return subprocess.run(["/bin/bash", CLI, *args], capture_output=True, text=True, env=env, timeout=60, cwd=self.dir)

    def test_doctor_runs_without_rex_block(self):
        r = self.cli("doctor")
        self.assertNotIn("REX_BLOCK is not set", r.stderr)
        self.assertTrue(r.stdout.startswith("STATUS"), r.stdout + r.stderr)

    def test_json_before_the_command_reaches_doctor(self):
        r = self.cli("--json", "doctor")
        self.assertIsInstance(json.loads(r.stdout), list)

    def test_snapshot_runs_without_rex_block_and_takes_a_folder(self):
        repo = os.path.join(self.dir, "repo")
        os.makedirs(repo)
        git(repo, "init", "-q")
        r = self.cli("snapshot", repo)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(r.stdout.startswith("HEAD\t"))

    def test_other_commands_still_need_a_pane(self):
        r = self.cli("ls")
        self.assertEqual(r.returncode, 2)
        self.assertIn("REX_BLOCK is not set", r.stderr)

    def limit_for(self, *args):
        """Runs a copy of the wrapper whose two rex calls are a stub that prints its arguments."""
        with open(CLI) as f:
            text = f.read()
        self.assertEqual(text.count('exec rex '), 2, "the wrapper's rex calls changed: update this test")
        copy = os.path.join(self.dir, "wrapper-copy")
        stub = script(os.path.join(self.dir, "launcher-stub"), 'echo "ARGS: $*"; cat >/dev/null\n')
        os.makedirs(os.path.join(self.dir, "lua"), exist_ok=True)
        open(os.path.join(self.dir, "lua", "main.lua"), "w").close()
        with open(copy, "w") as f:
            f.write(text.replace("exec rex ", 'exec "%s" ' % stub))
        env = self.env(REX_BLOCK=BLOCK)
        r = subprocess.run(["/bin/bash", copy, *args], capture_output=True, text=True, env=env, timeout=60, cwd=self.dir)
        self.assertEqual(r.returncode, 0, r.stderr)
        return "--timeout 180s" in r.stdout

    def test_adopt_gets_the_long_limit_only_as_the_command_word(self):
        self.assertTrue(self.limit_for("adopt"))
        self.assertTrue(self.limit_for("--json", "adopt", "--force"))
        self.assertFalse(self.limit_for("send", "adopt", "hello"))
        self.assertFalse(self.limit_for("read", "adopt"))
        self.assertFalse(self.limit_for("spawn", "implementer", "adopt", "task"))
        self.assertFalse(self.limit_for("ls"))


if __name__ == "__main__":
    unittest.main()
