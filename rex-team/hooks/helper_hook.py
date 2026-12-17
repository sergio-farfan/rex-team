#!/usr/bin/env python3
# ==============================================================================
#  Title        : rex-team child hook
#  File         : rex-team/hooks/helper_hook.py
#  Description  : Claude Code hook for rex-team children: reports API errors and usage-limit waits to the parent, and records them for ls and wait
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-17
#  Updated      : 2026-12-17
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9
# ==============================================================================
# Loaded by rex-team children only, through the --settings file that "rex-team
# spawn" writes (lua/rexteam/spawn.lua, hooks_text). Does nothing unless
# $REX_BLOCK names a pane (and, with $HC_TERMINAL_ID also set, unless agent-mux
# says this session runs in Rex). The port of herdr-team's herdr-helper-hook.py
# 1.1.0; the parent hears through "rex-team send parent" and the state is a file
# instead of a label:  <state>/helper/<pane>.json  {"kind", "detail", "at"}.
#   StopFailure   the turn ended on an API error. A claude.ai usage limit, as
#                 Claude Code renders it ("You've hit your session limit · resets
#                 3:45pm", or "Usage limit reached · wrapping up · limit resets
#                 3:45pm"), read from each text field on its own and only under an
#                 error type that can be a quota (rate_limit, server_error,
#                 unknown), records kind "limit" with the reset time and tells the
#                 parent. A gateway's own limit text ("API Error: Usage limit
#                 reached") is not one. Any other error records kind "stopped"
#                 with the error type and tells the parent.
#   Notification  quota_auto_resume_fired clears the record and tells the parent
#                 the child continued; _stale and _disabled record "stopped"
#                 (limit-reset, usage-limit) and tell the parent it needs a
#                 follow-up.
#   Stop          a normal turn end: clears the record.
# rex-team ls and wait read the record: "waiting for a usage limit (resets ...)"
# does not end a wait as blocked; "stopped: <error>" does (exit 4).
# Never blocks a turn: every failure is swallowed and the exit code is 0. One
# line per event (time, pane, event, type, outcome; never message text) goes to
# <state>/helper-hook.log. REX_TEAM_HOOK_SEND names the command that sends a note
# (default: ../rex-team next to this folder; tests use a stub);
# REX_TEAM_HOOK_SEND_WAIT is how long to wait for it (default 8 s).
# Docs: https://code.claude.com/docs/en/hooks (StopFailure, Notification; checked
# 16 December 2026).
import json, os, re, subprocess, sys, time, unicodedata

LIMIT_RE = re.compile(r"^\s*(?:(?:API Error:\s*)?You(?:'|\u2019)ve hit your (?:session|weekly|opus|sonnet) limit\b"
                      r"|Usage limit reached \u00b7 wrapping up\b)", re.I)
QUOTA_TYPES = {"rate_limit", "server_error", "unknown"}
KEY = re.compile(r"\A[0-9A-Fa-f-]{1,64}\Z")
HERE = os.path.dirname(os.path.abspath(__file__))


def state_dir():
    st = os.environ.get("REX_TEAM_STATE") or os.path.join(os.path.expanduser("~"), ".local", "state", "rex-team")
    return st if os.path.isabs(st) else None


def clean(text):
    """Drops the control (Cc) and invisible format (Cf) characters."""
    return "".join(c for c in str(text or "") if unicodedata.category(c) not in ("Cc", "Cf"))


def one_line(text, limit=300):
    """One line of plain text: no control or invisible characters, no angle brackets (no tag look-alikes)."""
    text = clean(re.sub(r"[\x00-\x1f\x7f-\x9f]+", " ", str(text or ""))).replace("<", "(").replace(">", ")")
    return re.sub(r"\s+", " ", text).strip()[:limit]


def make_private_dirs(path):
    """Makes the folder and the missing ones above it, each 0700 (os.makedirs' mode reaches the last one only)."""
    missing = []
    while path and not os.path.isdir(path):
        missing.append(path)
        parent = os.path.dirname(path)
        if parent == path:
            break
        path = parent
    for p in reversed(missing):
        try:
            os.mkdir(p, 0o700)
        except FileExistsError:
            pass


def log(state, *parts):
    try:
        path = os.path.join(state, "helper-hook.log")
        make_private_dirs(state)
        if os.path.exists(path) and os.path.getsize(path) > 256 * 1024:
            os.replace(path, path + ".1")
        fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)  # a new file is 0600 whatever the umask
        with os.fdopen(fd, "a") as f:
            f.write(" ".join([time.strftime("%Y-%m-%dT%H:%M:%S")] + [one_line(p, 120) for p in parts]) + "\n")
    except OSError:
        pass


def send_wait():
    try:
        return float(os.environ.get("REX_TEAM_HOOK_SEND_WAIT", "8"))
    except ValueError:
        return 8.0


def record_path(state, key):
    return os.path.join(state, "helper", key + ".json")


def write_record(state, key, kind, detail):
    """The child's state for ls and wait; kind None removes it. Returns what was done."""
    path = record_path(state, key)
    try:
        if kind is None:
            if os.path.exists(path):
                os.remove(path)
                return "cleared"
            return "nothing to clear"
        make_private_dirs(os.path.dirname(path))
        tmp = "%s.%d.tmp" % (path, os.getpid())
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump({"kind": kind, "detail": detail, "at": int(time.time())}, f)
        os.replace(tmp, path)
        return "recorded " + kind
    except OSError:
        return "record failed"


def send(text):
    cmd = os.environ.get("REX_TEAM_HOOK_SEND") or os.path.join(os.path.dirname(HERE), "rex-team")
    try:
        p = subprocess.Popen([cmd, "send", "parent", text], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError:
        return "send failed"
    try:
        return "sent" if p.wait(timeout=send_wait()) == 0 else "send failed"
    except subprocess.TimeoutExpired:
        return "send pending"  # left running: a send waits while the parent is mid-turn


def usage_limit(text):
    """The reset text of a claude.ai usage limit ("3:45pm") in one field, "" when it is not one."""
    text = str(text or "")
    if not LIMIT_RE.search(text):
        return ""
    m = re.search(r"\bresets?\s+(?:at\s+)?([^\u00b7|\n]{1,40})", text, re.I)
    return one_line(m.group(1), 40).rstrip(" .") if m else "unknown"


def in_rex():
    """True when this hook should act: a Rex pane, and not a Herdr one."""
    block = os.environ.get("REX_BLOCK", "")
    if not block.startswith("block:") or not KEY.match(block[6:]):
        return False
    if os.environ.get("HC_TERMINAL_ID"):
        mux = os.environ.get("AGENT_MUX_CMD") or os.path.expanduser("~/.local/share/agent-mux/agent-mux")
        try:
            r = subprocess.run([mux, "--quiet"], capture_output=True, text=True, timeout=6, stdin=subprocess.DEVNULL)
            return r.returncode == 0 and r.stdout.strip() == "rex"
        except (OSError, subprocess.SubprocessError):
            return False
    return True


def handle(ev, state, key):
    """Does one event; returns the log parts (after the pane)."""
    event = ev.get("hook_event_name") or "-"
    me = "pane " + key[-6:]
    if event == "StopFailure":
        error = one_line(ev.get("error") or "unknown", 40)
        shown = one_line(ev.get("last_assistant_message") or ev.get("error_details") or "", 200)
        reset = ""
        if (ev.get("error") or "unknown") in QUOTA_TYPES:
            reset = usage_limit(ev.get("last_assistant_message")) or usage_limit(ev.get("error_details"))
        if reset:
            out = write_record(state, key, "limit", reset)
            when = ("it resets at %s" % reset) if reset != "unknown" else "its reset time is not shown"
            msg = ("%s hit a usage limit (%s); %s. In an interactive claude.ai session Claude Code usually waits "
                   "and continues the task on its own, and a note follows when it does. For a reset more than "
                   "24 hours away, or with automatic continue off, it opens a menu instead and shows as blocked: "
                   "that goes to the operator. Do not relaunch it before the reset. If no note says it continued "
                   "after the reset, read its screen first (rex-team read): when it waits for Enter, send one "
                   "follow-up, rex-team send <name> \"Continue the task.\"." % (me, shown or error, when))
            return [event, error, "limit", out, send(msg)]
        out = write_record(state, key, "stopped", error)
        msg = ("%s stopped on an API error: %s%s. It cannot report by itself. Read its screen (rex-team read), "
               "then fix and relaunch it, or tell the operator." % (me, error, (" (%s)" % shown) if shown else ""))
        return [event, error, "stopped", out, send(msg)]
    if event == "Notification":
        kind = ev.get("notification_type") or ""
        if not kind.startswith("quota_auto_resume_"):
            return None
        text = one_line(ev.get("message"), 200)
        if kind == "quota_auto_resume_fired":
            out = write_record(state, key, None, "")
            msg = "%s continued its task after the usage limit." % me
        elif kind == "quota_auto_resume_stale":
            out = write_record(state, key, "stopped", "limit-reset")
            msg = ("%s: the usage limit reset while this computer slept, so Claude Code waits for Enter instead "
                   "of continuing. Read its screen (rex-team read); when it waits for Enter, one follow-up "
                   "continues it: rex-team send <name> \"Continue the task.\"" % me)
        else:
            out = write_record(state, key, "stopped", "usage-limit")
            msg = ("%s stopped waiting for the usage limit without continuing its task%s. Read its screen "
                   "(rex-team read); send a follow-up after the reset, or tell the operator." % (me, (" (%s)" % text) if text else ""))
        return [event, kind, out, send(msg)]
    if event == "Stop":
        if os.path.exists(record_path(state, key)):
            return [event, "clear", write_record(state, key, None, "")]
    return None


def main():
    if not in_rex():
        return
    state = state_dir()
    if not state:
        return
    try:
        ev = json.load(sys.stdin)
    except ValueError:
        return
    if not isinstance(ev, dict):
        return
    key = os.environ["REX_BLOCK"][6:]
    parts = handle(ev, state, key)
    if parts:
        log(state, key[-6:], *parts)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # a hook must never fail the child's turn
        try:
            log(state_dir() or "/nonexistent", "-", "error", type(e).__name__)
        except Exception:
            pass
    sys.exit(0)
