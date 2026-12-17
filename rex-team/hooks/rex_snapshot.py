#!/usr/bin/env python3
# ==============================================================================
#  Title        : rex-team snapshot
#  File         : rex-team/hooks/rex_snapshot.py
#  Description  : Prints a snapshot of a git work tree's uncommitted state, one line per changed path, for the diff gate around a child
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-17
#  Updated      : 2026-12-17
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : Python >= 3.9  |  git
# ==============================================================================
# Run as "rex-team snapshot [DIR]" (the wrapper starts this file, in or outside a Rex
# pane). A port of herdr-team's herdr-snapshot 1.1.0: the output is the same, so a
# snapshot taken with one can be compared with one taken by the other.
# Usage: rex-team snapshot [DIR]      (DIR: any folder inside the work tree; default the current one)
#   Record it before a child starts and compare after its report:
#     rex-team snapshot "<repo root>" > "<RUNS>/<name>.before"
#     rex-team snapshot "<repo root>" | diff "<RUNS>/<name>.before" -
#   A read-only child: no difference. Any child: every changed line names a path in its scope.
# Output: a HEAD line, then one line per path git reports as changed, untracked or deleted
# (each file inside an untracked folder on its own line), sorted, tab-separated:
#   <XY status> <index entries as mode/blob/stage, or -> <the file on disk: "<sha256>:<permission bits>",
#   "missing", "dir" or "link:<target>"> <path as JSON>
# Staged and unstaged changes, mode changes (staged or on disk), edits inside untracked folders, new
# files and deletions all change the output. A tracked file hidden from git status with
# "git update-index --assume-unchanged" or "--skip-worktree" gets a line of its own with the status
# "~h", "~S" or "~s" (git's own letter from git ls-files -v: any lower-case tag means assume-unchanged,
# also with skip-worktree set too; S means skip-worktree alone), so hiding an edit shows in the
# snapshot (a sparse checkout lists every file it leaves out). The paths are filtered here, not
# passed to git, so any number of changed paths works. Not covered: files git ignores, and paths
# outside this work tree.
# Exit: 0 printed; 2 not a git work tree, or git failed, or the repository's own config sets a key that
# runs a program (filter.*.clean/smudge/process, core.fsmonitor/hooksPath/sshCommand, diff.*.textconv/command,
# diff.external, include paths): no snapshot, so the gate fails. One line names the key.
import errno, hashlib, json, os, re, stat, subprocess, sys

# git runs in a work tree the child under watch can change: its own settings must not run
# programs (core.fsmonitor, hooks) or take locks that could hold the child up. The system and
# user config files are not read either, so only the repository's own config counts, and
# that is checked first (refused()) because a clean filter or a textconv runs under git status.
GIT = ["git", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "--no-optional-locks"]
ENV = {**os.environ, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"}
# keys in the repository's config that make git run a program, or load more config
RISKY = re.compile(
    r"^(filter\..+\.(clean|smudge|process)|core\.(fsmonitor|hookspath|sshcommand)|"
    r"diff\..+\.(textconv|command)|diff\.external|include\.path|includeif\..+\.path)$", re.I)


def git(args, cwd):
    r = subprocess.run([*GIT, *args], cwd=cwd, capture_output=True, timeout=60, env=ENV)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.decode("utf-8", "replace").strip() or "git %s failed" % args[0])
    return r.stdout


def refused(where):
    """The first key in the repository's own config (and its worktree config) that runs a program, or None.
    Reads the config only: git config --list executes nothing."""
    for scope in ("--local", "--worktree"):
        r = subprocess.run(["git", "--no-optional-locks", "config", scope, "--list", "-z"], cwd=where,
                           capture_output=True, timeout=60, env=ENV)
        if r.returncode != 0:
            if scope == "--local":
                raise RuntimeError(r.stderr.decode("utf-8", "replace").strip() or "git config failed")
            continue  # no worktree config: nothing to read
        for item in r.stdout.split(b"\0"):
            key = item.split(b"\n", 1)[0].decode("utf-8", "replace")
            if RISKY.match(key):
                return key
    return None


def special(mode):
    if stat.S_ISFIFO(mode):
        return "fifo"
    if stat.S_ISSOCK(mode):
        return "socket"
    return "device"


def disk(path):
    """The file on disk as one word. Only a regular file is opened: a FIFO, socket or device (which would
    hang or block the gate) is named by a fixed marker, a link is read, not followed."""
    try:
        st = os.lstat(path)
    except OSError as e:
        if e.errno in (errno.ENOENT, errno.ENOTDIR):
            return "missing"
        raise
    if stat.S_ISLNK(st.st_mode):
        return "link:" + os.readlink(path)
    if stat.S_ISDIR(st.st_mode):  # a nested repository or submodule: its own state is not followed
        return "dir"
    if not stat.S_ISREG(st.st_mode):
        return "special:" + special(st.st_mode)
    try:  # O_NONBLOCK and O_NOFOLLOW: a file swapped for a FIFO or a link after the lstat does not hang or lead away
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | getattr(os, "O_NOFOLLOW", 0))
    except OSError as e:
        if e.errno in (errno.ENOENT, errno.ENOTDIR):
            return "missing"
        if e.errno == errno.ELOOP:
            return "link:" + os.readlink(path)
        raise
    with os.fdopen(fd, "rb") as f:
        now = os.fstat(f.fileno())
        if not stat.S_ISREG(now.st_mode):
            return "special:" + special(now.st_mode)
        h = hashlib.sha256()
        for block in iter(lambda: f.read(1 << 16), b""):
            h.update(block)
    # the permission bits too: a mode change on a file that is already changed keeps its bytes
    return "%s:%o" % (h.hexdigest(), now.st_mode & 0o777)


def main():
    where = sys.argv[1] if len(sys.argv) > 1 else "."
    if len(sys.argv) > 2 or where in ("-h", "--help"):
        print("usage: rex-team snapshot [DIR]", file=sys.stderr)
        return 2
    try:
        key = refused(where)
        if key:
            print("rex-team snapshot: refused: the repository config sets %s (git would run a program)" % key, file=sys.stderr)
            return 2
        root = git(["rev-parse", "--show-toplevel"], where).decode().strip()
        head = subprocess.run([*GIT, "rev-parse", "--verify", "-q", "HEAD"], cwd=root,
                              capture_output=True, timeout=60, env=ENV).stdout.decode().strip() or "none"
        status = git(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames"], root)
        entries = []
        for item in status.split(b"\0"):
            if len(item) > 3:
                entries.append((item[:2].decode(), item[3:].decode("utf-8", "surrogateescape")))
        # tracked files hidden from git status by update-index: lower case = assume-unchanged, S = skip-worktree
        hidden = []
        for item in git(["ls-files", "-v", "-z"], root).split(b"\0"):
            if len(item) > 2 and (item[:1].islower() or item[:1] == b"S"):
                hidden.append(("~" + item[:1].decode(), item[2:].decode("utf-8", "surrogateescape")))
        want = {p for _, p in entries} | {p for _, p in hidden}
        index = {}
        if want:
            for item in git(["ls-files", "-s", "-z"], root).split(b"\0"):
                if b"\t" in item:
                    meta, p = item.split(b"\t", 1)
                    key = p.decode("utf-8", "surrogateescape")
                    if key in want:
                        # mode, blob and stage: a staged mode change (100644 to 100755) keeps the blob
                        entry = "/".join(meta.decode().split())
                        index[key] = index[key] + "," + entry if key in index else entry
        entries += hidden
    except (OSError, subprocess.SubprocessError, RuntimeError, IndexError) as e:
        print("rex-team snapshot: %s" % e, file=sys.stderr)
        return 2
    lines = ["HEAD\t%s" % head]
    try:
        for xy, p in sorted(entries, key=lambda e: (e[1], e[0])):
            lines.append("%s\t%s\t%s\t%s" % (xy, index.get(p, "-"), disk(os.path.join(root, p)),
                                              json.dumps(p, ensure_ascii=True)))
    except OSError as e:
        print("rex-team snapshot: cannot read %s" % e, file=sys.stderr)
        return 2
    sys.stdout.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
