#!/usr/bin/env python3
# ==============================================================================
#  Title        : rex-team inbox hook for Claude Code
#  File         : rex-team/hooks/inbox_hook.py
#  Description  : Hands rex-team messages to the Claude Code session of a Rex
#                 pane as hook output, so that nothing is typed into its
#                 terminal. The launcher next to this file starts it from the
#                 SessionStart and Stop hooks (and, for rex-team children,
#                 after a tool call) as an "asyncRewake" command hook. It
#                 waits on the pane's inbox folder; when a message for its
#                 Claude Code process is there it prints it and ends with
#                 status 2, which wakes the session. Every other way out is
#                 status 0.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-04
#  Updated      : 2026-12-17 (0.9.0: more wrapper tags)
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9, macOS
# ==============================================================================
# Files, under <state>/inbox/ (state: REX_TEAM_STATE or ~/.local/state/rex-team):
#   <pane>/reg.json           the Claude Code process this pane's hook serves
#                             (pid and start time) and its waiter
#   <pane>/reg.lock           held (flock) for a moment by a hook that reads,
#                             decides on and writes reg.json
#   <pane>/waiter.lock        held (flock) by the one waiter of the pane
#   <pane>/<time>-<n>.msg     a message rex-team left for a Claude Code process
#                             (for_pid, for_born): JSON fields, never finished text
#   <pane>/<...>.claimed-W    a message the waiter W is handing over
#   <pane>/<...>.handed-C-W   a message the waiter W handed to the Claude Code
#                             process C; removed when a turn of the process the
#                             file names ends after W has ended
#   <pane>/<...>.swept-P      a message process P is writing to undelivered.log
#   <pane>/<...>.bad          a file that was refused (see undelivered.log)
#   <pane>.beat, <pane>.pid   the waiter's heartbeat and process id, each with
#                             the Claude Code process it serves
# reg.json, reg.lock, waiter.lock and the folder are never removed.
# A start time is what "TZ=UTC0 LC_ALL=C ps -o lstart= -p PID" prints, its
# words joined by single spaces.
import fcntl
import json
import os
import re
import select
import signal
import stat
import subprocess
import sys
import time

MAX_TEXT = 4000    # bytes of one message's text (rexteam.util MAX_MESSAGE)
MAX_FILE = 32768   # bytes of one inbox file
BUDGET = 9000      # characters handed over at once: Claude Code cuts hook output at 10,000
BEAT = 5           # seconds between two heartbeats
HERDR = ("/bin/herdr", "/.config/herdr", "/.local/state/herdr", "/.codex")
NAME = re.compile(r"\A[A-Za-z0-9_-]{1,200}\Z")   # a rex-team name or a short pane id
KEY = re.compile(r"\A[0-9A-Fa-f-]{1,64}\Z")     # a pane's id, as in REX_BLOCK
PID_MAX = 2147483647                             # process ids are 1 to this
NUM = re.compile(r"\A[0-9]{1,10}\Z")            # a process id in a file name
CLAIMED = re.compile(r"\A(.+)\.claimed-([0-9]+)\Z")
HANDED = re.compile(r"\A(.+)\.handed-([0-9]+)-([0-9]+)\Z")
SWEPT = re.compile(r"\A(.+)\.swept-([0-9]+)\Z")
# what the sweep takes: a message, a claim, a hand-over, each perhaps being swept
SWEEPABLE = re.compile(r"\A(.+)\.(msg|claimed-([0-9]+)|handed-([0-9]+)-([0-9]+))(?:\.swept-([0-9]+))?\Z")
SWEEP_AGE = 10     # seconds (by ctime) a file must have been as it is before the sweep takes it
SWEEP_MAX = 500    # files one sweep writes down at most
LEFT = "left in the inbox of a Claude Code session that has ended"
LOST = "handed to a Claude Code session that ended before its turn ended, so it may not have been shown"
WRITE_S = 10       # seconds a hand-over may take to write its text
CHECK_EVERY = 12   # heartbeats between two looks at the Claude Code process's start time
GONE = object()    # what born_of says of a process that is not there
NOTES = ("blocked", "error", "ended", "closed")  # what the watcher notes
# Text that imitates a tag a receiving agent gives authority to. Matched as
# rexteam.message does (tests/vectors/forged.json holds the cases both must
# agree on): the fullwidth and small forms of ASCII signs are read as those
# signs (U+FF01 to U+FF5E, and U+FE63, U+FE64, U+FE65 as "-", "<", ">"), a
# list of other signs that look like "<", ">" and "[" is read as those, each
# run of other non-ASCII characters becomes one mark, and the result is
# matched in lower case. A mark may stand anywhere inside a tag: between two
# letters of a word, where it counts as nothing (a zero-width character), and
# where the pattern has white space, where it counts as that (a no-break
# space); a mark may also stand for the hyphen of a word. Not covered: letters
# of another script that look like Latin ones, and look-alike signs that are
# not in the list.
FORMS = dict((c, c - 0xFEE0) for c in range(0xFF01, 0xFF5F))
FORMS.update({0xFE63: ord("-"), 0xFE64: ord("<"), 0xFE65: ord(">")})
# other signs that look like "<", ">" and "["; the list is not complete and cannot be
FORMS.update(dict.fromkeys((0x2039, 0x3008, 0x27E8, 0x2329, 0x276C, 0x276E, 0x2770, 0x02C2, 0x1438, 0x16B2), ord("<")))
FORMS.update(dict.fromkeys((0x203A, 0x3009, 0x27E9, 0x232A, 0x276D, 0x276F, 0x2771, 0x02C3, 0x1433), ord(">")))
FORMS.update(dict.fromkeys((0x27E6, 0x301A, 0x2045), ord("[")))
ASCII_WS = " \t\r\n\f\v"
MARK = "\x01"     # not in a text: envelope() has removed the control characters


def _word(w):
    """A word with an optional mark between every two of its characters; its
    hyphen may be a mark (U+2010, U+2011, U+2212 and the like)."""
    return (MARK + "?").join("[-" + MARK + "]" if c == "-" else re.escape(c) for c in w)


_GAP = "[" + ASCII_WS + MARK + "]"
_OPEN = "<" + _GAP + "*/?" + _GAP + "*"
TAGS = tuple((re.compile(p), what) for p, what in (
    (_OPEN + _word("rex-team"), "a rex-team tag"),
    (_OPEN + _word("hc") + "[" + ASCII_WS + ">/" + MARK + "]", "an hc tag"),
    (_OPEN + _word("hc") + r"\Z", "an hc tag"),
    (_OPEN + _word("system-reminder"), "a system-reminder tag"),
    # the other wrappers a Claude Code session gives authority to
    (_OPEN + _word("task-notification"), "a task-notification tag"),
    (_OPEN + _word("command-name"), "a command-name tag"),
    (_OPEN + _word("command-message"), "a command-message tag"),
    (_OPEN + _word("command-args"), "a command-args tag"),
    (_OPEN + _word("local-command-stdout"), "a local-command-stdout tag"),
    (_OPEN + _word("local-command-stderr"), "a local-command-stderr tag"),
    (_OPEN + _word("user-prompt-submit-hook"), "a user-prompt-submit-hook tag"),
    (r"\[" + _GAP + "*" + _word("agent") + _GAP + "+" + _word("message") + _GAP + "+" + _word("from"), "a herdr-msg line"),
))
DEBUG = os.environ.get("REX_TEAM_HOOK_DEBUG") == "1"
SIGNALS = (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)


def inside_herdr(path):
    # as written and with links followed; macOS volumes do not tell upper from lower case
    home = os.path.expanduser("~")
    for p in (os.path.normpath(path), os.path.realpath(path)):
        for h in (home, os.path.realpath(home)):
            for bad in HERDR:
                if p.lower().startswith((h + bad).lower()):
                    return True
    return False


def stamp():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def open_plain(path, flags, mode=0o600):
    """Open a file that must be a plain file of this user. A link is not
    followed, and a FIFO put in its place does not hold the hook up."""
    fd = os.open(path, flags | os.O_NOFOLLOW | os.O_NONBLOCK, mode)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            raise OSError("not a plain file of this user: " + path)
    except BaseException:
        os.close(fd)
        raise
    return fd


def read_json(path, limit=MAX_FILE):
    """The JSON object in a plain file, or None (whatever the file holds)."""
    try:
        with os.fdopen(open_plain(path, os.O_RDONLY), "rb") as f:
            d = json.loads(f.read(limit + 1).decode("utf-8"))
        return d if isinstance(d, dict) else None
    except Exception:  # deep nesting raises RecursionError
        return None


def pid_ok(v):
    """A process id as rex-team writes one: an integer from 1 to PID_MAX."""
    return type(v) is int and 1 <= v <= PID_MAX


def num_ok(s):
    """A process id in a file name: 1 to 10 digits, 1 to PID_MAX."""
    return bool(NUM.match(s)) and 1 <= int(s) <= PID_MAX


class Pane:
    def __init__(self, state, key):
        self.state, self.key = state, key
        self.root = os.path.join(state, "inbox")
        self.box = os.path.join(self.root, key)
        self.beat_path = os.path.join(self.root, key + ".beat")
        self.pid_path = os.path.join(self.root, key + ".pid")
        self.reg_path = os.path.join(self.box, "reg.json")

    def append(self, name, line):
        fd = open_plain(os.path.join(self.state, name), os.O_WRONLY | os.O_APPEND | os.O_CREAT)
        with os.fdopen(fd, "w") as f:
            f.write(line + "\n")

    def log(self, what):
        try:
            path = os.path.join(self.state, "inbox.log")
            try:
                if os.lstat(path).st_size > 512 * 1024:
                    os.replace(path, path + ".1")
            except OSError:
                pass
            self.append("inbox.log", "%s %s %d %s" % (stamp(), self.key[-6:], os.getpid(), what))
        except OSError:
            pass

    def write(self, path, text):
        tmp = "%s.%d.tmp" % (path, os.getpid())
        try:
            os.unlink(tmp)  # a leftover of an earlier process with this id
        except OSError:
            pass
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(text)
        os.replace(tmp, path)

    def reg(self):
        return read_json(self.reg_path, 4096)

    def quiet(self):
        # no waiter: the files that say one is there go first
        for p in (self.beat_path, self.pid_path):
            try:
                os.unlink(p)
            except OSError:
                pass

    def undelivered(self, entry):
        try:
            self.append("undelivered.log", json.dumps(dict(entry, at=stamp())))
            return True
        except Exception:
            return False


def alive(pid):
    """False only when there is no such process."""
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except Exception:
        return True  # it exists and is someone else's, or it cannot be told: not "ended"


def ps_env():
    return dict(os.environ, LC_ALL="C", TZ="UTC0")


def born_of(pid):
    """The start time of a process: the string when it is there, GONE when it
    is not (ps prints nothing and the system knows no such process), None when
    that cannot be learned (ps failed or took too long). None is never read as
    GONE. REX_TEAM_TEST_PS_UNKNOWN (process ids, with commas) makes the answer
    None for those processes: tests/run-hook.sh sets it, to see what the hook
    does when ps fails; None only ever makes the hook leave things as they are."""
    if not pid_ok(pid):
        return None
    if str(pid) in os.environ.get("REX_TEAM_TEST_PS_UNKNOWN", "").split(","):
        return None
    try:
        r = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True, timeout=10,
                           env=ps_env())
        out = " ".join(r.stdout.split())
    except Exception:
        return None
    if out:
        return out if r.returncode == 0 else None
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return GONE
    except Exception:
        return None
    return None  # ps said nothing of a process that is there


def ended(pid, born):
    """True when the process pid started at born is no longer there: gone, or
    its id now belongs to a process started at another time. False when it is
    there or that cannot be learned."""
    now = born_of(pid)
    return now is GONE or (isinstance(now, str) and now != born)


def fate(d, claude, born, memo):
    """Whose message an inbox file's fields are: "this" (the process claude,
    started at born), "ended" (a process that is no longer there, an earlier
    one with the id of claude included), "there" (another live process) or
    "unknown". memo keeps one answer per process id for one pass."""
    pid, was = d["for_pid"], d["for_born"]
    if pid == claude:
        return "this" if was == born else "ended"
    if pid not in memo:
        memo[pid] = born_of(pid)
    now = memo[pid]
    if now is None:
        return "unknown"
    if now is GONE or now != was:
        return "ended"
    return "there"


def ancestors():
    """This process's parents, nearest first, as (pid, the last part of its
    argv0, its start time as ps prints it)."""
    env = ps_env()
    out = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True, timeout=10, env=env).stdout
    parents = {}
    for line in out.splitlines():
        p = line.split()
        if len(p) == 2 and p[0].isdigit() and p[1].isdigit():
            parents[int(p[0])] = int(p[1])
    chain, pid, seen = [], os.getppid(), set()
    while pid > 1 and pid not in seen:
        seen.add(pid)
        chain.append(pid)
        pid = parents.get(pid, 0)
    if not chain:
        return []
    # the command lines of these few processes only; nothing of them is kept but the first word
    out = subprocess.run(["ps", "-ww", "-o", "pid=,lstart=,args=", "-p", ",".join(str(p) for p in chain)],
                         capture_output=True, text=True, timeout=10, env=env).stdout
    names = {}
    for line in out.splitlines():
        p = line.split(None, 6)  # pid, five words of start time, the command line
        if len(p) == 7 and p[0].isdigit():
            names[int(p[0])] = (os.path.basename(p[6].split()[0]).lstrip("-"), " ".join(p[1:6]))
    return [(p,) + names.get(p, ("", "")) for p in chain]


def forged(text):
    """What the text imitates, or None (rexteam.message.check does the same)."""
    marked = re.sub(r"[^\x00-\x7f]+", MARK, text.translate(FORMS)).lower()
    for pattern, what in TAGS:
        if pattern.search(marked):
            return what
    return None


def envelope(d):
    """The text for one inbox file's fields, or None and why it is refused.
    Nothing is repaired: a field that is not as rex-team writes it refuses the file."""
    if not isinstance(d, dict) or d.get("v") != 1:
        return None, "not a rex-team inbox file"
    text = d.get("text")
    if not isinstance(text, str):
        return None, "it has no text"
    text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", text).strip(ASCII_WS)  # a no-break space is not empty
    if not text:
        return None, "the message is empty"
    try:
        size = len(text.encode("utf-8"))
    except UnicodeError:
        return None, "the text is not valid Unicode"
    if size > MAX_TEXT:
        return None, "the message is longer than %d bytes" % MAX_TEXT
    what = forged(text)
    if what:
        return None, "the message imitates " + what

    def name(field):
        v = d.get(field)
        return v if isinstance(v, str) and NAME.match(v) else None

    if d.get("kind") == "message":
        if not name("from") or not name("pane"):
            return None, "its sender is not a rex-team name"
        out = '<rex-team from="%s" pane="%s">\n%s\n</rex-team>' % (d["from"], d["pane"], text)
    elif d.get("kind") == "note":
        if d.get("note") not in NOTES or not name("child"):
            return None, "it is not a note the watcher writes"
        out = '<rex-team note="%s" child="%s">\n%s\n</rex-team>' % (d["note"], d["child"], text)
    else:
        return None, "neither a message nor a note"
    if len(out) > BUDGET - 200:
        return None, "it is longer than one hand-over"
    return out, None


def read_message(pane, path):
    """(fields, text) of an inbox file, or (None, why)."""
    try:
        if os.lstat(path).st_size > MAX_FILE:
            return None, "larger than %d bytes" % MAX_FILE
        d = read_json(path)
        if d is None:
            return None, "it cannot be read as a rex-team file of this user"
        if str(d.get("to", "")).lower() != ("block:" + pane.key).lower():
            return None, "it is not addressed to this pane"
        if not pid_ok(d.get("for_pid")) or not isinstance(d.get("for_born"), str):
            return None, "it names no Claude Code process"
        text, why = envelope(d)
    except Exception as e:  # whatever a file holds, it never stops the waiter
        return None, "it cannot be read (%s)" % type(e).__name__
    if text is None:
        return None, why
    return d, text


def set_aside(pane, path, why):
    """A refused file: written down, then kept as .bad ("rex-team ls" counts
    those files itself, so it is seen even when the log cannot be written)."""
    pane.undelivered({"why": "a damaged file in the inbox was set aside: " + str(why), "file": path + ".bad"})
    try:
        os.replace(path, path + ".bad")
    except OSError:
        pass
    pane.log("set aside %s: %s" % (os.path.basename(path), why))


def write_down(pane, path, d, text, why):
    """A message that will not be shown is written to the undelivered log;
    only then does its file go. The file is first renamed to <name>.swept-<own
    pid>: of two processes that want to write it down, only the one whose
    rename works does. When the log cannot be written the file gets its name
    back. True when it was written down."""
    name = os.path.basename(path)
    m = SWEPT.match(name)
    took = os.path.join(os.path.dirname(path), "%s.swept-%d" % (m.group(1) if m else name, os.getpid()))
    try:
        os.rename(path, took)
    except OSError:
        return False  # another process has it, or it is gone
    if pane.undelivered({"to": d.get("to_name") or "block:" + pane.key, "from": d.get("from") or "watcher",
                         "kind": d.get("kind"), "why": why, "body": text}):
        try:
            os.unlink(took)
        except OSError:
            pass
        return True
    try:
        os.rename(took, path)
    except OSError:
        pass
    return False


def clear_shown(pane, claude, born, before):
    """A turn of this process has ended (its Stop hook runs): a message handed
    to it by a waiter that has ended since (or by this very process), before
    this hook started, has been shown, so its file goes. The process is told
    by the file's content, not by its name. Needs no lock: no other process
    removes such a file while its addressee lives."""
    try:
        names = os.listdir(pane.box)
    except OSError:
        return
    n = 0
    for name in names:
        try:
            m = HANDED.match(name)
            if not m or not num_ok(m.group(2)) or not num_ok(m.group(3)):
                continue
            path = os.path.join(pane.box, name)
            waiter = int(m.group(3))
            if waiter != os.getpid() and alive(waiter):
                continue  # its waiter may not have woken the session yet
            d, _ = read_message(pane, path)
            if d is None or d["for_pid"] != claude or d["for_born"] != born:
                continue
            if os.lstat(path).st_ctime < before:  # the rename that marked it handed
                os.unlink(path)
                n += 1
        except Exception:
            pass
    if n:
        pane.log("a turn ended: %d hand-over(s) confirmed" % n)


def settle(pane, claude, born, event, source):
    """What earlier hand-overs left in the folder (run by the waiter that
    holds the pane's lock).
    - claimed (by an earlier waiter, whatever its id: this run has claimed
      nothing yet): back to .msg. Only the holder of the lock claims, and the
      lock is free only once its holder has ended, so that waiter is gone and
      its output was not seen to be written (a message may be shown twice,
      never lost);
    - handed to this process, whose conversation was then cleared before a
      turn ended: it may not have been shown, so it is written down (a turn
      end clears the others, see clear_shown);
    - handed to a process that is no longer there (an earlier one with this
      id included): written down. One for another live process stays.
    A number in a name that is not a process id sets the file aside."""
    try:
        names = sorted(os.listdir(pane.box))
    except OSError:
        return
    memo = {}
    for name in names:
        try:
            path = os.path.join(pane.box, name)
            mc, mh = CLAIMED.match(name), HANDED.match(name)
            if not mc and not mh:
                continue
            if not all(num_ok(s) for s in ((mc or mh).groups()[1:])):
                set_aside(pane, path, "a number in its name is not a process id")
                continue
            if mc:
                # also one that carries this process's own id: this run has
                # claimed nothing yet, so it is an earlier process's
                os.rename(path, os.path.join(pane.box, mc.group(1) + ".msg"))
                continue
            d, text = read_message(pane, path)
            if d is None:
                set_aside(pane, path, text)
                continue
            whose = fate(d, claude, born, memo)
            if whose == "this" and event == "SessionStart" and source == "clear":
                write_down(pane, path, d, text, "handed to a Claude Code session that was cleared before its turn ended, so it may not have been shown")
            elif whose == "ended":
                write_down(pane, path, d, text, LOST)
        except Exception:
            pass


def collect(pane, claude, born):
    """This process's waiting messages, oldest first, as (path, text), as many
    as fit one hand-over. A file for a Claude Code process that is no longer
    there is written down; one for another live process, or one whose process
    cannot be told, is left alone."""
    try:
        names = sorted(n for n in os.listdir(pane.box) if n.endswith(".msg"))
    except OSError:
        return []
    batch, size, memo = [], 0, {}
    for name in names:
        try:
            path = os.path.join(pane.box, name)
            d, text = read_message(pane, path)
            if d is None:
                if os.path.lexists(path):  # a sender may have taken its file back meanwhile
                    set_aside(pane, path, text)
                continue
            whose = fate(d, claude, born, memo)
            if whose != "this":
                if whose == "ended":
                    write_down(pane, path, d, text, "left for a Claude Code session that has ended")
                continue
            if batch and size + len(text) + 1 > BUDGET - 200:
                break
            batch.append((path, text))
            size += len(text) + 1
        except Exception:
            pass
    return batch


def write_all(fd, data, limit):
    """Write all of data to fd without ever blocking on it; TimeoutError when
    that takes longer than limit seconds (a reader that stopped reading)."""
    until = time.monotonic() + limit
    os.set_blocking(fd, False)
    while len(data):
        left = until - time.monotonic()
        if left <= 0:
            raise TimeoutError("the output was not read within %d s" % limit)
        _, ready, _ = select.select([], [fd], [], min(left, 1.0))
        if not ready:
            continue
        try:
            data = data[os.write(fd, data):]
        except BlockingIOError:
            time.sleep(0.05)


def hand_over(pane, claude, batch):
    """Claim the files, write their text as this hook's output, and only then
    mark them handed and wake the session (status 2). When the output cannot
    be written within WRITE_S seconds the files go back and the hook ends with
    status 0. Returns only when a sender took every file back first."""
    signal.pthread_sigmask(signal.SIG_BLOCK, SIGNALS)
    taken = []
    for path, text in batch:
        base = path[:-len(".msg")]
        claimed = "%s.claimed-%d" % (base, os.getpid())
        try:
            os.rename(path, claimed)
            taken.append((claimed, base, text))
        except OSError:
            pass
    if not taken:
        signal.pthread_sigmask(signal.SIG_UNBLOCK, SIGNALS)
        return
    pane.quiet()
    try:
        head = "rex-team: %d message%s for this pane, delivered by its inbox hook (this is not an error)." % (
            len(taken), "" if len(taken) == 1 else "s")
        write_all(2, memoryview((head + "\n" + "\n".join(t[2] for t in taken) + "\n").encode("utf-8")), WRITE_S)
    except BaseException as e:
        for claimed, base, _ in taken:
            try:
                os.rename(claimed, base + ".msg")
            except OSError:
                pass
        pane.log("the hand-over could not be written (%s): %d message(s) stay in the inbox" % (type(e).__name__, len(taken)))
        os._exit(0)
    # the log line first: nothing but the renames stands between "written"
    # and the status that wakes the session
    pane.log("handed over %d message(s), %d characters" % (len(taken), sum(len(t[2]) for t in taken)))
    for claimed, base, _ in taken:
        try:
            os.rename(claimed, "%s.handed-%d-%d" % (base, claude, os.getpid()))
        except OSError:
            pass
    os._exit(2)


def sweep(state):
    """For "rex-team ls" (lua/main.lua starts a python3 that loads this file
    and calls this; it is not run as a hook). Writes down and removes the inbox files whose Claude
    Code process is no longer there, file by file, and counts the .bad files.
    Takes a .msg, .claimed-W, .handed-C-W or .swept-P file only when it is a
    plain file of this user, has been as it is for SWEEP_AGE seconds (by
    ctime), and holds a message the hook accepts whose process is gone or has
    another start time; never one whose waiter W or sweeper P is alive. A file
    is renamed to .swept-<own pid> before it is written down (see write_down),
    so two sweeps at once write each file once. Takes no lock, and never
    touches reg.json, reg.lock, waiter.lock, a .bad file or a folder.
    Returns (written down, .bad files)."""
    swept = bad = 0
    root = os.path.join(state, "inbox")
    try:
        if not os.path.isabs(state) or inside_herdr(state) or inside_herdr(root) or not stat.S_ISDIR(os.lstat(root).st_mode):
            return 0, 0
        keys = sorted(os.listdir(root))
    except Exception:
        return 0, 0
    memo = {}
    for key in keys:
        try:
            box = os.path.join(root, key)
            if not KEY.match(key) or not stat.S_ISDIR(os.lstat(box).st_mode):
                continue
            names = sorted(os.listdir(box))
        except Exception:
            continue
        pane = Pane(state, key)
        for name in names:
            try:
                if name.endswith(".bad"):
                    bad += 1
                    continue
                m = SWEEPABLE.match(name)
                if not m or swept >= SWEEP_MAX:
                    continue
                if not all(num_ok(s) for s in m.groups()[2:] if s is not None):
                    continue  # the hook sets such a file aside
                by, claim = m.group(6), m.group(3)
                if by is not None and (int(by) == os.getpid() or alive(int(by))):
                    continue  # another sweep is writing it down
                if claim is not None and alive(int(claim)):
                    continue  # a waiter is handing it over
                path = os.path.join(box, name)
                st = os.lstat(path)
                if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or time.time() - st.st_ctime < SWEEP_AGE:
                    continue
                d, text = read_message(pane, path)
                if d is None or fate(d, None, None, memo) != "ended":
                    continue
                if write_down(pane, path, d, text, LOST if m.group(4) is not None else LEFT):
                    swept += 1
            except Exception:
                pass
    return swept, bad


def main():
    started = time.time()
    m = re.match(r"^block:([0-9A-Fa-f-]{1,64})$", os.environ.get("REX_BLOCK", ""))
    if not m or os.environ.get("HC_TERMINAL_ID") or os.environ.get("REX_TEAM_NO_INBOX") == "1":
        return
    key = m.group(1)
    home = os.path.expanduser("~")
    state = os.environ.get("REX_TEAM_STATE") or os.path.join(home, ".local", "state", "rex-team")
    if not os.path.isabs(state):
        return  # a relative folder would be another one for every pane
    pane = Pane(state, key)
    for part in (state, pane.root, pane.box):
        if inside_herdr(part):
            return
    if os.path.islink(pane.root) or os.path.islink(pane.box):
        return  # the hook opens no link, and a linked folder is none of its own
    # Only an interactive session gets a waiter: a one-shot run ("claude -p",
    # entry point "sdk-cli", not attended) waits for its hooks to end, and a
    # waiter would hold it up for good. Both marks must say so. A Claude Code
    # that does not say how it runs gets none, and that is written down.
    entry = os.environ.get("CLAUDE_CODE_ENTRYPOINT")
    if entry != "cli" or os.environ.get("CLAUDE_CODE_SESSION_ATTENDED") != "1":
        if entry is None and os.path.isdir(state):
            pane.log("no waiter: this Claude Code does not say how it runs (CLAUDE_CODE_ENTRYPOINT is not set)")
        return
    event = {}
    if not sys.stdin.isatty():
        try:
            event = json.loads(sys.stdin.read(1 << 20) or "{}")
        except ValueError:
            event = {}
    if not isinstance(event, dict):
        event = {}
    try:
        os.fstat(2)  # the hand-over is written there: without it there is nothing to wait for
    except OSError:
        return
    name = str(event.get("hook_event_name") or (sys.argv[1] if len(sys.argv) > 1 else "?"))
    chain = ancestors()
    found = [(pid, born) for pid, prog, born in chain if prog == "claude"]
    if DEBUG:
        os.makedirs(state, exist_ok=True)
        pane.log("debug %s source=%s stop_hook_active=%s session=%s chain=%s transcript=%s" % (
            name, event.get("source"), event.get("stop_hook_active"), str(event.get("session_id"))[:8],
            ",".join("%s:%d" % (prog, pid) for pid, prog, _ in chain), event.get("transcript_path")))
    if len(found) != 1:
        return  # no Claude Code above this hook, or one inside another: not this pane's session
    claude, born = found[0]
    told = os.environ.get("CLAUDE_PID")  # set by Claude Code 2.1.214 and later for its hooks
    if not born or (told and told != str(claude)):
        return  # the process found by name is not the one that started this hook
    os.makedirs(pane.box, mode=0o700, exist_ok=True)
    for d in (pane.root, pane.box):
        if os.path.islink(d):
            return
        try:
            if os.lstat(d).st_uid == os.getuid():
                os.chmod(d, 0o700)
        except OSError:
            pass

    if name == "Stop":
        clear_shown(pane, claude, born, started)

    lock = open_plain(os.path.join(pane.box, "waiter.lock"), os.O_RDWR | os.O_CREAT)

    def take():
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return True
        except OSError:
            return False

    def mine(reg):
        return bool(reg) and reg.get("pid") == claude and reg.get("born") == born

    def register():
        pane.write(pane.reg_path, json.dumps({
            "v": 1, "pid": claude, "born": born, "waiter": os.getpid(), "session": event.get("session_id"),
            "event": name, "at": int(time.time())}))

    def may_register(reg):
        # The pane's inbox belongs to one Claude Code process. This run takes
        # it over only from its own process or from one that is no longer there
        # (gone, or its id is now another program's: the start time differs);
        # never from another live one, which a session elsewhere with an
        # inherited REX_BLOCK would be, and not when that cannot be told.
        pid = reg.get("pid") if reg else None
        was = reg.get("born") if reg else None
        if not pid_ok(pid) or not isinstance(was, str) or not was:
            return True  # none, or none the hook writes
        if pid == claude and was == born:
            return True
        now = born_of(pid)
        if now is None:
            pane.log("%s: the start time of the Claude Code process %d, which this pane's inbox belongs to, cannot be learned; process %d gets no waiter" % (name, pid, claude))
            return False
        if now is GONE or now != was:
            return True
        pane.log("%s: this pane's inbox belongs to the Claude Code process %d, which is alive; process %d gets no waiter" % (name, pid, claude))
        return False

    def under_reg_lock(step):
        # reg.json is read, decided on and written only under reg.lock (never
        # removed), held for that moment alone. Returns step(), or False when
        # the lock was not had within about 2 seconds.
        fd = open_plain(os.path.join(pane.box, "reg.lock"), os.O_RDWR | os.O_CREAT)
        try:
            until = time.time() + 2
            while True:
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except OSError:
                    if time.time() > until:
                        pane.log("%s: the pane's registration stayed locked by another hook, giving up" % name)
                        return False
                    time.sleep(0.05)
            return step()
        finally:
            os.close(fd)

    def renew():
        # this process's session has started anew (after /clear, a compaction,
        # a resume): the new waiter's id in the registration tells its old
        # waiter to leave
        if mine(pane.reg()):
            register()
            return True
        return False

    def publish():
        if may_register(pane.reg()):
            register()
            return True
        return False

    reg = pane.reg()
    if not may_register(reg):
        return
    if not take():
        if mine(reg) and name != "SessionStart":
            if DEBUG:
                pane.log("debug %s: this session's waiter %s is there, leaving" % (name, reg.get("waiter")))
            return
        # The registration is written after losing the waiter lock only when it
        # is this process's own. The waiter of a process that is no longer
        # there leaves by itself (it looks at its process's start time).
        if mine(reg) and not under_reg_lock(renew):
            return
        until = time.time() + BEAT + 3
        while not take():
            if time.time() > until:
                pane.log("%s: the pane's earlier waiter did not leave, giving up" % name)
                return
            time.sleep(0.2)
    if not under_reg_lock(publish):
        return
    settle(pane, claude, born, name, event.get("source"))

    def leave(why):
        reg = pane.reg()
        if reg and reg.get("waiter") == os.getpid():
            pane.quiet()
        if DEBUG:
            pane.log("debug waiter leaves: " + why)
        os._exit(0)

    def on_signal(signum, _frame):
        leave("signal %d" % signum)

    for s in SIGNALS:
        signal.signal(s, on_signal)

    kq = None
    try:
        dirfd = os.open(pane.box, os.O_RDONLY)
        kq = select.kqueue()
        kq.control([select.kevent(dirfd, filter=select.KQ_FILTER_VNODE,
                                  flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR,
                                  fflags=select.KQ_NOTE_WRITE | select.KQ_NOTE_EXTEND | select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME)], 0, 0)
    except (AttributeError, OSError):
        kq = None
    pane.log("%s: waiting for Claude Code %d%s" % (name, claude, "" if kq else " (polling)"))
    last, beats = 0.0, 0
    while True:
        if not alive(claude):
            leave("its Claude Code process ended")
        if beats >= CHECK_EVERY:
            beats = 0
            if ended(claude, born):  # its id is now another program's; "cannot be told" changes nothing
                leave("its Claude Code process ended")
        reg = pane.reg()
        if not mine(reg) or reg.get("waiter") != os.getpid():
            leave("another waiter took over")
        batch = collect(pane, claude, born)
        if batch:
            hand_over(pane, claude, batch)
        now = time.time()
        if now - last >= BEAT:
            # the heartbeat and the waiter's pid, each with the process they are for
            pane.write(pane.beat_path, "%d %d" % (int(now), claude))
            pane.write(pane.pid_path, "%d %d\n" % (os.getpid(), claude))
            last = now
            beats += 1
        wait = max(0.2, BEAT - (time.time() - last))
        if kq is not None:
            try:
                kq.control(None, 4, wait)
            except OSError:
                time.sleep(1.0)
        else:
            time.sleep(min(wait, 1.0))


if __name__ == "__main__":
    try:
        main()
    except BaseException:  # nothing but a hand-over may end with status 2
        pass
    os._exit(0)
