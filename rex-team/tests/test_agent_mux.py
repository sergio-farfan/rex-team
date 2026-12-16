#!/usr/bin/env python3
# ==============================================================================
#  Title        : agent-mux tests
#  File         : tests/test_agent_mux.py (rex-team/tests/test_agent_mux.py in rex-team: the same file)
#  Description  : Unit tests for agent-mux: Herdr only, Rex only, both, neither, headless, hook output
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 1.0.0
#  Created      : 2026-12-16
#  Updated      : 2026-12-16
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/herdr-team and https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9
# ==============================================================================
# Standard library only. hc and rex-team are replaced by small stubs written to a
# temporary folder (AGENT_MUX_HC, AGENT_MUX_REX_TEAM); each stub logs its calls.
# The test process is an ancestor of the agent-mux process it starts, so a stub hc
# that names the test's own pid stands for "this terminal runs the session".
import json, os, subprocess, tempfile, time, unittest


def find_agent_mux():
    d = os.path.dirname(os.path.abspath(__file__))
    for _ in range(4):
        for sub in ("herdr-team", "rex-team"):
            p = os.path.join(d, sub, "agent-mux")
            if os.path.isfile(p):
                return p
        d = os.path.dirname(d)
    raise RuntimeError("agent-mux not found above " + __file__)


MUX = find_agent_mux()
BLOCK = "block:0123abcd-4567-89ef-0123-456789abcdef"


class AgentMux(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.log = os.path.join(self.dir, "calls.log")
        self.hc = os.path.join(self.dir, "fake-hc-mux")
        self.rex = os.path.join(self.dir, "fake-rex-team")
        self.set_hc(pid=os.getpid())
        self.set_rex(0)

    def tearDown(self):
        self.tmp.cleanup()

    def set_hc(self, pid=None, fail=False, fg=None):
        info = {"address": "t9", "pid": pid, "foreground": {"pid": fg}}
        body = "exit 1" if fail else "cat <<'EOF'\n%s\nEOF" % json.dumps(info)
        self._stub(self.hc, 'echo "hc $*" >> %s\n%s\n' % (self.log, body))

    def set_rex(self, code):
        self._stub(self.rex, 'echo "rex-team $*" >> %s\nexit %d\n' % (self.log, code))

    def _stub(self, path, body):
        with open(path, "w") as f:
            f.write("#!/bin/sh\n" + body)
        os.chmod(path, 0o755)

    def run_mux(self, *args, env=None, stdin=""):
        e = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": self.dir,
             "AGENT_MUX_HC": self.hc, "AGENT_MUX_REX_TEAM": self.rex}
        e.update(env or {})
        return subprocess.run([MUX] + list(args), env=e, capture_output=True, text=True,
                              input=stdin, timeout=30)

    def calls(self):
        try:
            with open(self.log) as f:
                return f.read().splitlines()
        except OSError:
            return []

    def answer(self, env):
        r = self.run_mux("--json", env=env)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    # --- the four cases -------------------------------------------------------
    def test_neither(self):
        a = self.answer({})
        self.assertEqual(a["multiplexer"], "none")
        self.assertIn("neither", a["why"])
        self.assertEqual(self.calls(), [])

    def test_herdr_only_verified(self):
        self.assertEqual(self.answer({"HC_TERMINAL_ID": "t9"})["multiplexer"], "herdr")
        self.assertEqual(self.calls(), ["hc get t9 --json"])

    def test_herdr_foreground_pid_counts(self):
        self.set_hc(pid=999999, fg=os.getpid())
        self.assertEqual(self.answer({"HC_TERMINAL_ID": "t9"})["multiplexer"], "herdr")

    def test_herdr_ancestry_over_several_hops(self):
        e = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": self.dir, "HC_TERMINAL_ID": "t9",
             "AGENT_MUX_HC": self.hc, "AGENT_MUX_REX_TEAM": self.rex}
        r = subprocess.run(["/bin/sh", "-c", '/bin/sh -c "\\"$0\\" --quiet; :" "$0"; :', MUX],
                           env=e, capture_output=True, text=True, timeout=30)
        self.assertEqual(r.stdout, "herdr\n", r.stderr)

    def test_herdr_retries_once_after_a_failure(self):
        flag = os.path.join(self.dir, "failed-once")
        info = json.dumps({"pid": os.getpid()})
        self._stub(self.hc, 'echo "hc $*" >> %s\nif [ ! -e %s ]; then : > %s; exit 1; fi\necho \'%s\'\n'
                   % (self.log, flag, flag, info))
        self.assertEqual(self.answer({"HC_TERMINAL_ID": "t9"})["multiplexer"], "herdr")
        self.assertEqual(len(self.calls()), 2)

    def test_herdr_hung_hc_is_bounded(self):
        self._stub(self.hc, "sleep 6")
        t0 = time.time()
        a = self.answer({"HC_TERMINAL_ID": "t9"})
        self.assertLess(time.time() - t0, 6)
        self.assertEqual(a["multiplexer"], "none")
        self.assertIn("did not answer", a["why"])

    def test_herdr_inherited_variable(self):
        self.set_hc(pid=999999, fg=999998)
        a = self.answer({"HC_TERMINAL_ID": "t9"})
        self.assertEqual(a["multiplexer"], "none")
        self.assertIn("does not run in that terminal", a["why"])

    def test_herdr_unknown_terminal(self):
        self.set_hc(fail=True)
        a = self.answer({"HC_TERMINAL_ID": "t9"})
        self.assertEqual(a["multiplexer"], "none")
        self.assertIn("hc has no terminal", a["why"])

    def test_herdr_bad_id_never_calls_hc(self):
        a = self.answer({"HC_TERMINAL_ID": "t9; rm -rf /"})
        self.assertEqual(a["multiplexer"], "none")
        self.assertEqual(self.calls(), [])

    def test_herdr_without_hc(self):
        r = self.run_mux("--json", env={"HC_TERMINAL_ID": "t9", "AGENT_MUX_HC": "/nonexistent",
                                        "PATH": "/usr/bin:/bin"})
        self.assertEqual(json.loads(r.stdout)["multiplexer"], "none")

    def test_rex_only_verified(self):
        self.assertEqual(self.answer({"REX_BLOCK": BLOCK})["multiplexer"], "rex")
        self.assertEqual(self.calls(), ["rex-team whoami --quiet"])

    def test_rex_check_fails(self):
        self.set_rex(1)
        a = self.answer({"REX_BLOCK": BLOCK})
        self.assertEqual(a["multiplexer"], "none")
        self.assertIn("does not run in that Rex pane", a["why"])

    def test_rex_bad_id_never_calls_rex_team(self):
        self.assertEqual(self.answer({"REX_BLOCK": "block:../x"})["multiplexer"], "none")
        self.assertEqual(self.calls(), [])

    def test_both_verified(self):
        a = self.answer({"HC_TERMINAL_ID": "t9", "REX_BLOCK": BLOCK})
        self.assertEqual(a["multiplexer"], "both")

    def test_both_set_only_herdr_verified(self):
        self.set_rex(1)
        self.assertEqual(self.answer({"HC_TERMINAL_ID": "t9", "REX_BLOCK": BLOCK})["multiplexer"], "herdr")

    def test_both_set_only_rex_verified(self):
        self.set_hc(pid=999999, fg=999998)
        self.assertEqual(self.answer({"HC_TERMINAL_ID": "t9", "REX_BLOCK": BLOCK})["multiplexer"], "rex")

    # --- output forms ---------------------------------------------------------
    def test_quiet_and_usage(self):
        r = self.run_mux("--quiet", env={"REX_BLOCK": BLOCK})
        self.assertEqual(r.stdout, "rex\n")
        self.assertEqual(self.run_mux("--bogus").returncode, 2)
        self.assertIn("agent-mux 1.", self.run_mux("--version").stdout)

    # --- the SessionStart hook ------------------------------------------------
    def test_hook_interactive_writes_line_and_env_file(self):
        env_file = os.path.join(self.dir, "env.sh")
        r = self.run_mux("hook", env={"HC_TERMINAL_ID": "t9", "CLAUDE_CODE_ENTRYPOINT": "cli",
                                      "CLAUDE_ENV_FILE": env_file}, stdin='{"source": "startup"}')
        self.assertEqual(r.returncode, 0)
        self.assertTrue(r.stdout.startswith("Multiplexer: herdr ("), r.stdout)
        self.assertEqual(len(r.stdout.splitlines()), 1)
        with open(env_file) as f:
            self.assertEqual(f.read(), "export AGENT_MUX=herdr\n")

    def test_hook_both_says_ask(self):
        r = self.run_mux("hook", env={"HC_TERMINAL_ID": "t9", "REX_BLOCK": BLOCK,
                                      "CLAUDE_CODE_ENTRYPOINT": "cli"})
        self.assertIn("Multiplexer: both", r.stdout)
        self.assertIn("Ask the operator", r.stdout)

    def test_hook_headless_is_silent(self):
        env_file = os.path.join(self.dir, "env.sh")
        for entry in ("sdk-cli", ""):
            r = self.run_mux("hook", env={"HC_TERMINAL_ID": "t9", "REX_BLOCK": BLOCK,
                                          "CLAUDE_CODE_ENTRYPOINT": entry, "CLAUDE_ENV_FILE": env_file})
            self.assertEqual((r.returncode, r.stdout), (0, ""))
        self.assertFalse(os.path.exists(env_file))
        self.assertEqual(self.calls(), [])

    def test_hook_none_with_a_variable_says_check_again(self):
        self.set_hc(fail=True)
        r = self.run_mux("hook", env={"HC_TERMINAL_ID": "t9", "CLAUDE_CODE_ENTRYPOINT": "cli"})
        self.assertIn("Multiplexer: none", r.stdout)
        self.assertIn("run the agent-mux command again", r.stdout)

    def test_hook_survives_unwritable_env_file(self):
        r = self.run_mux("hook", env={"CLAUDE_CODE_ENTRYPOINT": "cli",
                                      "CLAUDE_ENV_FILE": os.path.join(self.dir, "no", "such", "file")})
        self.assertEqual(r.returncode, 0)
        self.assertIn("Multiplexer: none", r.stdout)


if __name__ == "__main__":
    unittest.main()
