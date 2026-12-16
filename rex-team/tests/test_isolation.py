#!/usr/bin/env python3
# ==============================================================================
#  Title        : Rex/Herdr isolation tests
#  File         : rex-team/tests/test_isolation.py
#  Description  : The inbox hook launcher and the CLI with REX_BLOCK only, HC_TERMINAL_ID only, both, neither, headless
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 1.0.0
#  Created      : 2026-12-16
#  Updated      : 2026-12-16
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9
# ==============================================================================
# Run from the repository root: python3 -m unittest discover -s rex-team/tests -p 'test_*.py'
# Needs no Rex pane. The inbox hook launcher is copied to a temporary folder next to a
# stand-in inbox_hook.py that only records that it ran and whether HC_TERMINAL_ID
# reached it; agent-mux is a stub named by AGENT_MUX_CMD.
import os, shutil, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
KIT = os.path.dirname(HERE)
LAUNCHER = os.path.join(KIT, "hooks", "inbox-hook")
CLI = os.path.join(KIT, "rex-team")
BLOCK = "block:0123abcd-4567-89ef-0123-456789abcdef"
LIVE = {"CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CODE_SESSION_ATTENDED": "1"}


class InboxLauncher(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        os.makedirs(os.path.join(self.dir, "kit", "hooks"))
        self.hook = os.path.join(self.dir, "kit", "hooks", "inbox-hook")
        shutil.copy(LAUNCHER, self.hook)
        self.mark = os.path.join(self.dir, "ran")
        with open(os.path.join(self.dir, "kit", "hooks", "inbox_hook.py"), "w") as f:
            f.write("import os\nopen(%r, 'w').write('HC=' + os.environ.get('HC_TERMINAL_ID', '-'))\n" % self.mark)

    def tearDown(self):
        self.tmp.cleanup()

    def mux(self, answer, path=None):
        p = path or os.path.join(self.dir, "mux-" + answer)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write("#!/bin/sh\necho called >> %s\necho %s\n" % (os.path.join(self.dir, "mux.log"), answer))
        os.chmod(p, 0o755)
        return p

    def mux_called(self):
        return os.path.exists(os.path.join(self.dir, "mux.log"))

    def run_hook(self, env):
        e = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": self.dir,
             "AGENT_MUX_CMD": os.path.join(self.dir, "missing")}
        e.update(env)
        e = {k: v for k, v in e.items() if v is not None}
        if os.path.exists(self.mark):
            os.remove(self.mark)
        r = subprocess.run(["/bin/bash", self.hook], input="{}", capture_output=True, text=True, env=e, timeout=30)
        try:
            with open(self.mark) as f:
                return r.returncode, f.read()
        except OSError:
            return r.returncode, None

    def test_rex_only_runs(self):
        self.assertEqual(self.run_hook(dict(LIVE, REX_BLOCK=BLOCK)), (0, "HC=-"))

    def test_herdr_only_never_runs(self):
        self.assertEqual(self.run_hook(dict(LIVE, HC_TERMINAL_ID="t1")), (0, None))

    def test_neither_never_runs(self):
        self.assertEqual(self.run_hook(dict(LIVE)), (0, None))

    def test_headless_never_runs(self):
        env = dict(REX_BLOCK=BLOCK, CLAUDE_CODE_ENTRYPOINT="sdk-cli", CLAUDE_CODE_SESSION_ATTENDED="0")
        self.assertEqual(self.run_hook(env), (0, None))

    def test_both_set_runs_only_when_agent_mux_says_rex(self):
        base = dict(LIVE, REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1")
        self.assertEqual(self.run_hook(dict(base, AGENT_MUX_CMD=self.mux("rex"))), (0, "HC=-"))
        for answer in ("herdr", "both", "none"):
            self.assertEqual(self.run_hook(dict(base, AGENT_MUX_CMD=self.mux(answer))), (0, None), answer)

    def test_kit_copy_is_the_fallback(self):
        self.mux("rex", os.path.join(self.dir, "kit", "agent-mux"))
        env = dict(LIVE, REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1", AGENT_MUX_CMD=None)
        self.assertEqual(self.run_hook(env), (0, "HC=-"))

    def test_installed_copy_wins_over_the_kit_copy(self):
        self.mux("herdr", os.path.join(self.dir, "kit", "agent-mux"))
        self.mux("rex", os.path.join(self.dir, ".local", "share", "agent-mux", "agent-mux"))
        env = dict(LIVE, REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1", AGENT_MUX_CMD=None)
        self.assertEqual(self.run_hook(env), (0, "HC=-"))

    def test_cheap_exits_come_before_agent_mux(self):
        mux = self.mux("rex")
        base = dict(REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1", AGENT_MUX_CMD=mux)
        self.assertEqual(self.run_hook(dict(base, CLAUDE_CODE_ENTRYPOINT="sdk-cli")), (0, None))
        self.assertEqual(self.run_hook(dict(base, REX_TEAM_NO_INBOX="1", **LIVE)), (0, None))
        self.assertFalse(self.mux_called())

    def test_both_set_without_agent_mux_never_runs(self):
        self.assertEqual(self.run_hook(dict(LIVE, REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1")), (0, None))


class SharedHookCommand(unittest.TestCase):
    # The exact command herdr-team's setup registers (herdr-team tests/test_isolation.py,
    # MUXCMD): it must stay byte for byte the same so Claude Code runs it once.
    MUXCMD = ("/bin/sh -c 'f=\"$HOME/.local/share/agent-mux/agent-mux\"; [ -x \"$f\" ] || exit 0; "
              "exec \"$f\" hook'")

    def test_hooks_command_matches_herdr_team(self):
        with open(os.path.join(KIT, "lua", "main.lua")) as f:
            self.assertIn("local AGENT_MUX_HOOK = [[" + self.MUXCMD + "]]", f.read())


class CliWarning(unittest.TestCase):
    """The CLI says when Herdr's variable is also set. rex is kept off PATH, so the
    command stops right after the checks this test is about (no Rex is reached)."""

    def run_cli(self, *args, **env):
        e = {"PATH": "/usr/bin:/bin", "HOME": tempfile.gettempdir()}
        e.update(env)
        return subprocess.run([CLI, *args], capture_output=True, text=True, env=e, timeout=30)

    def test_warns_when_both_set(self):
        r = self.run_cli("whoami", REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1")
        self.assertIn("HC_TERMINAL_ID is also set", r.stderr)

    def test_other_commands_do_not_warn(self):
        r = self.run_cli("ls", REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1")
        self.assertNotIn("HC_TERMINAL_ID is also set", r.stderr)

    def test_quiet_does_not_warn(self):
        r = self.run_cli("whoami", "--quiet", REX_BLOCK=BLOCK, HC_TERMINAL_ID="t1")
        self.assertNotIn("HC_TERMINAL_ID is also set", r.stderr)

    def test_no_warning_in_rex_only(self):
        r = self.run_cli("whoami", REX_BLOCK=BLOCK)
        self.assertNotIn("HC_TERMINAL_ID", r.stderr)

    def test_refuses_outside_rex(self):
        r = self.run_cli("whoami", HC_TERMINAL_ID="t1")
        self.assertEqual(r.returncode, 2)
        self.assertIn("REX_BLOCK is not set", r.stderr)


if __name__ == "__main__":
    unittest.main()
