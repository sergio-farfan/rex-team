# snapshot (the diff gate)

Covered by: `rex-team/tests/test_parity.py` (class `Snapshot`: clean tree, staged, untracked, hidden paths, special files, refused git config); `rex-team/tests/e2e.sh` `snapshot-of-this-repo` (section 17b, passed in a pane on 2026-12-21).
Only a live drive shows: that the installed wrapper reaches it; nothing else, the tests cover the behaviour.

## Sub-features
- `snapshot [DIR]`: one line per changed, staged, untracked or hidden path with a checksum.
- Refuses (exit 2) a non-repository and a repository whose config would run a program.

## How a user reaches it
The command, before a child starts and after its report.

## Driving it
```sh
git init -q "$EV/work/snap"; echo one >"$EV/work/snap/a.txt"
$RT snapshot "$EV/work/snap" >"$EV/work/snap.before"
rec sh -c "$RT snapshot '$EV/work/snap' | diff '$EV/work/snap.before' -"   # no output, exit 0
echo two >>"$EV/work/snap/a.txt"
rec sh -c "$RT snapshot '$EV/work/snap' | diff '$EV/work/snap.before' -"   # the a.txt line differs, exit 1
rec $RT snapshot "$EV"                                                     # not a work tree: exit 2
```
Ran on 2026-12-21 with those results.

## Gotchas
- Use a new folder for `git init`; do not remove an old one to reuse the name.
- The exit code in the pipe is `diff`'s, not snapshot's.
- Outside a repository the message is git's own ("--local can only be used inside a git repository").
