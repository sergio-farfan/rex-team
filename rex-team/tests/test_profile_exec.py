#!/usr/bin/env python3
# ==============================================================================
#  Title        : profile launcher tests
#  File         : rex-team/tests/test_profile_exec.py
#  Description  : bin/profile-exec with a stand-in keychain command (fake-security)
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-17
#  Updated      : 2026-12-17
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9
# ==============================================================================
# Needs no Rex pane and no keychain: REX_TEAM_SECURITY names fake-security.
import os, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
LAUNCHER = os.path.join(os.path.dirname(HERE), "bin", "profile-exec")
TOKEN = "tok-S3cret-123"


class ProfileExec(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.log = os.path.join(self.tmp.name, "calls")
        self.fake = os.path.join(self.tmp.name, "fake-security")
        with open(self.fake, "w") as f:
            f.write('#!/bin/bash\necho "$*" >> "%s"\n'
                    '[ "$1" = find-generic-password ] && [ "$2" = -s ] && [ "$3" = known ] && [ "$4" = -w ] '
                    '&& { echo "%s"; exit 0; }\nexit 44\n' % (self.log, TOKEN))
        os.chmod(self.fake, 0o755)

    def run_launcher(self, *args, **env):
        e = {"PATH": os.environ["PATH"], "REX_TEAM_SECURITY": self.fake}
        e.update(env)
        return subprocess.run([LAUNCHER, *args], capture_output=True, text=True, env=e, timeout=20)

    def test_keychain_token_reaches_the_program_environment_only(self):
        r = self.run_launcher("keychain", "known", "sh", "-c", 'printf "%s|%s" "$ANTHROPIC_AUTH_TOKEN" "$*"', "x", "arg1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout, TOKEN + "|arg1")
        # the keychain command got the service name, not a token, and the token is in no argument
        with open(self.log) as f:
            self.assertEqual(f.read().strip(), "find-generic-password -s known -w")

    def test_token_is_not_on_any_command_line(self):
        r = self.run_launcher("keychain", "known", "sh", "-c", 'ps -ww -o args= -p $$ -p $PPID; echo ok')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn(TOKEN, r.stdout)
        self.assertNotIn(TOKEN, r.stderr)

    def test_missing_keychain_item_stops_without_starting_the_program(self):
        r = self.run_launcher("keychain", "unknown", "sh", "-c", "echo STARTED")
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn("STARTED", r.stdout)
        self.assertIn("no keychain item for service unknown", r.stderr)

    def test_env_source(self):
        r = self.run_launcher("env", "MY_GPU_TOKEN", "sh", "-c", 'printf "%s" "$ANTHROPIC_AUTH_TOKEN"', MY_GPU_TOKEN="from-env-1")
        self.assertEqual((r.returncode, r.stdout), (0, "from-env-1"), r.stderr)

    def test_env_source_unset_or_empty_stops(self):
        for env in ({}, {"MY_GPU_TOKEN": ""}):
            r = self.run_launcher("env", "MY_GPU_TOKEN", "sh", "-c", "echo STARTED", **env)
            self.assertNotEqual(r.returncode, 0)
            self.assertNotIn("STARTED", r.stdout)
            self.assertIn("not set or is empty", r.stderr)

    def test_env_token_replaces_a_placeholder_from_the_profile(self):
        r = self.run_launcher("env", "T", "sh", "-c", 'printf "%s" "$ANTHROPIC_AUTH_TOKEN"', T="real", ANTHROPIC_AUTH_TOKEN="not-needed")
        self.assertEqual(r.stdout, "real")

    def test_bad_names_and_usage(self):
        for args in (("keychain", "a b", "true"), ("keychain", "-s", "true"), ("env", "A-B", "true"), ("other", "x", "true"), ("env", "X")):
            r = self.run_launcher(*args, X="v")
            self.assertNotEqual(r.returncode, 0, args)
        self.assertFalse(os.path.exists(self.log))


if __name__ == "__main__":
    unittest.main()
