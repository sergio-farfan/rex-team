#!/usr/bin/env python3
# ==============================================================================
#  Title        : rex-team doctor
#  File         : rex-team/hooks/rex_doctor.py
#  Description  : Checks an install of rex-team and prints OK / WARN / FAIL / SKIP per check, with the fix; changes nothing
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-17
#  Updated      : 2026-12-17
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9
# ==============================================================================
# Run as "rex-team doctor [--json]" (the wrapper starts this file, in or outside a
# Rex pane). Read-only: it lists and reads files and never starts rex or a hook.
#   python3 and rex        python3 is 3.9 or later; a rex command is found
#   state folder           <state> and its folders have mode 0700 (the inbox hook makes
#                          its folder so; the rest follows umask unless chmodded); REX_TEAM_STATE
#                          may not point into Herdr's files (the wrapper refuses it too)
#   state files            rex-team's files in them have no group or other access (0600);
#                          no record lock (<key>.lock) or half-removed one (.lock.stale-*) is
#                          left over for more than a minute
#   inbox hook settings    ~/.claude/settings.json holds the inbox hook for SessionStart
#                          and Stop, and every entry names one path (two paths to the same
#                          hook run it twice: Claude Code runs a hook once only when the
#                          command text is identical)
#   agent-mux              installed, and registered as a SessionStart hook
#   watcher                a heartbeat in the last 20 seconds
#   templates              every template has front matter, a command and a command line
#                          that splits into words
#   this pane              needs a Rex pane (REX_BLOCK): SKIP outside one
# Exit: 0 no FAIL; 1 at least one FAIL; 2 usage.
import json, os, re, shlex, shutil, stat, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
REX_PLACES = ("~/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
              "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex")
HERDR = ("/bin/herdr", "/.config/herdr", "/.local/state/herdr", "/.codex")
STATE_FOLDERS = ("agents", "outbox", "inbox", "claude", "helper")
STATE_FILES = ("helper-hook.log", "helper-hook.log.1", "undelivered.log", "watch.beat", "watch.owner", "watch.version", "watch.pid", "watch.log")
HOOK_PATH = re.compile(r"(/[^'\"\s]*?)/hooks/inbox-hook")


def home():
    return os.environ.get("HOME") or os.path.expanduser("~")


def state_dir():
    return os.environ.get("REX_TEAM_STATE") or os.path.join(home(), ".local", "state", "rex-team")


def settings_files():
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(home(), ".claude")
    return [os.path.join(base, n) for n in ("settings.json", "settings.local.json")]


def hook_commands(event):
    """(file, command) for every command hook registered for an event in the user's settings."""
    found = []
    for path in settings_files():
        try:
            with open(path) as f:
                data = json.load(f)
        except (OSError, ValueError):
            continue
        groups = (data.get("hooks") or {}).get(event) if isinstance(data, dict) else None
        for g in groups if isinstance(groups, list) else []:
            for h in (g.get("hooks") if isinstance(g, dict) else None) or []:
                if isinstance(h, dict) and isinstance(h.get("command"), str):
                    found.append((path, h["command"]))
    return found


def check_python():
    v = sys.version_info
    if v >= (3, 9):
        return "OK", "python3 %d.%d.%d" % v[:3], ""
    return "FAIL", "python3 %d.%d is older than 3.9" % v[:2], "install Python 3.9 or later"


def check_rex():
    found = shutil.which("rex")
    if found:
        return "OK", "rex at " + found, ""
    for p in REX_PLACES:
        p = os.path.expanduser(p)
        if os.access(p, os.X_OK):
            return "WARN", "rex is not on PATH (found at %s)" % p, "put its folder on PATH: rex-team runs \"rex\""
    return "FAIL", "no rex command found", "install Rex and put its Helpers/Rex Server.rex/Contents/MacOS folder on PATH"


def inside_herdr(path):
    """As the wrapper does: as written and with links followed; macOS volumes do not tell upper from lower case."""
    for p in (os.path.normpath(path), os.path.realpath(path)):
        for h in (home(), os.path.realpath(home())):
            for bad in HERDR:
                if p.lower().startswith((h + bad).lower()):
                    return True
    return False


def refused_state():
    """The state folder as a path rex-team may read, or None when it is refused (relative, or into Herdr's files)."""
    st = state_dir()
    if not os.path.isabs(st) or any(inside_herdr(p) for p in (st, os.path.join(st, "agents"), os.path.join(st, "outbox"), os.path.join(st, "inbox"))):
        return None
    return st


def check_state():
    st = state_dir()
    if not os.path.isabs(st):
        return "FAIL", "REX_TEAM_STATE is not an absolute path (%s)" % st, "set it to an absolute folder or unset it"
    if refused_state() is None:
        return "FAIL", "REX_TEAM_STATE points into Herdr files (%s): refused, nothing was read" % st, "set it to a folder of its own, or unset it"
    if not os.path.isdir(st):
        return "OK", st + " does not exist yet (the first spawn makes it)", ""
    loose, names = [], []
    # the root's own mode is compared only when it is rex-team's: it holds the marker or agents/
    # (util.ensure_dir leaves a shared folder's mode alone, so no chmod line for it)
    ours = any(os.path.exists(os.path.join(st, m)) for m in (".keep", "agents"))
    foreign = False
    try:
        foreign = not ours and bool(os.listdir(st))
    except OSError:
        pass
    for name in ("", "agents", "outbox", "inbox", "claude", "helper"):
        if not name and not ours:
            continue
        p = os.path.join(st, name) if name else st
        try:
            mode = stat.S_IMODE(os.stat(p).st_mode)
        except OSError:
            continue
        if mode & 0o077:
            loose.append("%s %o" % (name or ".", mode))
            names.append(p)
    if foreign:
        return "WARN", "REX_TEAM_STATE is a shared folder; use a folder of its own", ""
    if loose:
        return "WARN", "mode is not 0700: " + ", ".join(loose), "chmod 700 " + " ".join(shlex.quote(p) for p in names)
    return "OK", st + " and its folders are 0700", ""


def check_state_files():
    """File modes and lock leftovers. Reads names and metadata only."""
    st = refused_state()
    if st is None or not os.path.isdir(st):
        return []
    loose, locks = [], []
    now = time.time()
    for name in STATE_FOLDERS:
        d = os.path.join(st, name)
        try:
            names = sorted(os.listdir(d))
        except OSError:
            continue
        for n in names:
            p = os.path.join(d, n)
            try:
                s = os.lstat(p)
            except OSError:
                continue
            if name == "agents" and (n.endswith(".lock") or ".lock.stale-" in n):
                if now - s.st_mtime > 60:
                    locks.append(p)
                continue
            if stat.S_ISREG(s.st_mode) and stat.S_IMODE(s.st_mode) & 0o077:
                loose.append((p, stat.S_IMODE(s.st_mode)))
    for n in STATE_FILES:
        p = os.path.join(st, n)
        try:
            s = os.lstat(p)
        except OSError:
            continue
        if stat.S_ISREG(s.st_mode) and stat.S_IMODE(s.st_mode) & 0o077:
            loose.append((p, stat.S_IMODE(s.st_mode)))
    rows = []
    if loose:
        shown = ", ".join("%s %o" % (os.path.relpath(p, st), m) for p, m in loose[:5]) + (" and %d more" % (len(loose) - 5) if len(loose) > 5 else "")
        rows.append(("WARN", "state files are not 0600: " + shown, "chmod 600 " + " ".join(shlex.quote(p) for p, _ in loose[:5])))
    if locks:
        shown = ", ".join(os.path.relpath(p, st) for p in locks[:5]) + (" and %d more" % (len(locks) - 5) if len(locks) > 5 else "")
        rows.append(("WARN", "record locks left over for more than a minute: " + shown,
                     "check no rex-team command is running, then: rm -rf " + " ".join(shlex.quote(p) for p in locks[:5])))
    if not rows:
        rows.append(("OK", "state files are 0600 and no record lock is left over", ""))
    return rows


def hook_paths(entries):
    paths = {}
    for f, cmd in entries:
        m = HOOK_PATH.search(cmd)
        if m:
            paths.setdefault(m.group(1), []).append(f)
    return paths


def check_inbox_settings():
    rows = []
    allp = {}
    for ev in ("SessionStart", "Stop"):
        entries = hook_commands(ev)
        paths = hook_paths(entries)
        for p, fs in paths.items():
            allp.setdefault(p, set()).update(fs)
        if not paths:
            rows.append(("WARN", "inbox hook settings: no %s entry" % ev,
                         "rex-team hooks prints the entries; add them to ~/.claude/settings.json (children get them per launch)"))
        else:
            rows.append(("OK", "inbox hook settings: %s -> %s" % (ev, ", ".join(sorted(paths))), ""))
    mine = ROOT
    if len(allp) > 1:
        rows.append(("WARN", "inbox hook settings: %d different paths to the inbox hook (%s); Claude Code runs a hook once only "
                     "when the command text is identical, so the hook churns" % (len(allp), ", ".join(sorted(allp))),
                     "keep one path in settings.json and use it to call rex-team (a children's launch uses %s)" % mine))
    elif allp:
        only = next(iter(allp))
        if only != mine and os.path.realpath(only) == os.path.realpath(mine):
            rows.append(("WARN", "inbox hook settings: settings.json names %s, this copy was called as %s (the same folder, two texts, so a child's hook and the global one both run)" % (only, mine),
                         "call rex-team through %s, or point settings.json at %s" % (only, mine)))
        elif only != mine:
            rows.append(("WARN", "inbox hook settings: settings.json names %s, not this copy (%s)" % (only, mine), "run rex-team hooks from the copy you use and update settings.json"))
    return rows


def check_agent_mux():
    mux = os.path.join(home(), ".local", "share", "agent-mux", "agent-mux")
    rows = []
    if os.access(mux, os.X_OK):
        rows.append(("OK", "agent-mux installed at " + mux, ""))
    else:
        rows.append(("WARN", "agent-mux is not installed (%s)" % mux,
                     "mkdir -p ~/.local/share/agent-mux && cp %s ~/.local/share/agent-mux/agent-mux && chmod +x ~/.local/share/agent-mux/agent-mux" % shlex.quote(os.path.join(ROOT, "agent-mux"))))
    reg = [c for _, c in hook_commands("SessionStart") if "agent-mux" in c]
    if reg:
        rows.append(("OK", "agent-mux SessionStart entry registered", ""))
    else:
        rows.append(("WARN", "agent-mux has no SessionStart entry in settings.json", "rex-team hooks prints it (the first SessionStart entry)"))
    return rows


def check_watcher():
    st = refused_state()
    if st is None:
        return "SKIP", "watcher: the state folder is refused (see the state check), nothing was read", "fix REX_TEAM_STATE first"
    try:
        beat = float(open(os.path.join(st, "watch.beat")).read().strip())
    except (OSError, ValueError):
        return "WARN", "no watcher heartbeat (it starts with the next rex-team command run in a pane)", "run any rex-team command in a Rex pane, for example rex-team ls"
    age = time.time() - beat
    if age < 20:
        ver = ""
        try:
            ver = open(os.path.join(st, "watch.version")).read().split()[0]
        except (OSError, IndexError):
            pass
        return "OK", "watcher alive (heartbeat %ds ago%s)" % (max(0, int(age)), (", version " + ver) if ver else ""), ""
    return "WARN", "watcher heartbeat is %ds old" % int(age), "run rex-team ls in a Rex pane: it starts a watcher when none is alive"


def check_templates():
    d = os.environ.get("REX_TEAM_TEMPLATES") or os.path.join(ROOT, "templates")
    try:
        names = sorted(n for n in os.listdir(d) if n.endswith(".md"))
    except OSError:
        return "FAIL", "template folder %s cannot be read" % d, "restore the templates folder of the clone"
    bad = []
    for n in names:
        try:
            text = open(os.path.join(d, n), encoding="utf-8").read().replace("\r\n", "\n")
        except (OSError, ValueError):
            bad.append("%s unreadable" % n)
            continue
        m = re.match(r"^---\n(.*?)\n---\n?", text, re.S)
        if not m:
            bad.append("%s has no front matter" % n)
            continue
        cmd = None
        for line in m.group(1).split("\n"):
            k = re.match(r"^([A-Za-z0-9_]+):\s*(.*)$", line)
            if k and k.group(1) == "command":
                cmd = k.group(2)
        if not cmd:
            bad.append("%s has no command" % n)
            continue
        try:
            if not shlex.split(cmd):
                bad.append("%s has an empty command" % n)
        except ValueError as e:
            bad.append("%s: %s" % (n, e))
    if bad:
        return "FAIL", "templates that do not parse: " + "; ".join(bad), "fix the front matter (description, command) of each"
    return "OK", "%d templates parse (%s)" % (len(names), d), ""


def check_pane():
    block = os.environ.get("REX_BLOCK", "")
    if not block:
        return "SKIP", "this pane: not in a Rex pane (REX_BLOCK is not set); the caller check needs one", "run rex-team doctor in a Rex pane to see it"
    if not re.match(r"^block:[0-9A-Fa-f-]{1,64}$", block):
        return "FAIL", "REX_BLOCK is not a pane id (%s)" % block[:40], "unset it or open a new Rex pane"
    if os.environ.get("HC_TERMINAL_ID"):
        return "WARN", "both REX_BLOCK and HC_TERMINAL_ID are set: one was inherited; agent-mux says which multiplexer this is", "~/.local/share/agent-mux/agent-mux"
    return "OK", "in Rex pane " + block[6:], ""


def run_checks():
    rows = []

    def add(name, r):
        if isinstance(r, tuple):
            r = [r]
        for item in r:
            rows.append((item[0], item[1], item[2]))
    add("python", check_python())
    add("rex", check_rex())
    add("state", check_state())
    add("state files", check_state_files())
    add("settings", check_inbox_settings())
    add("agent-mux", check_agent_mux())
    add("watcher", check_watcher())
    add("templates", check_templates())
    add("pane", check_pane())
    return rows


def main(argv):
    as_json = False
    for a in argv:
        if a == "--json":
            as_json = True
        else:
            sys.stderr.write("usage: rex-team doctor [--json]\n")
            return 2
    rows = run_checks()
    if as_json:
        print(json.dumps([{"status": s, "check": c, "fix": f} for s, c, f in rows], indent=2))
    else:
        w = max([len(c) for _, c, _ in rows] + [5])
        print("%-6s %-*s  %s" % ("STATUS", w, "CHECK", "FIX"))
        for s, c, f in rows:
            print("%-6s %-*s  %s" % (s, w, c, f or "-"))
    return 1 if any(s == "FAIL" for s, _, _ in rows) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
