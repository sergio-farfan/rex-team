# Code review rules (rex-team 0.6.0, from herdr-team 2.3, 6 December 2026)

Read by every reviewer child before it reviews, and by the session that owns the change. Shipped with rex-team as `~/bin/rex/review-rules.md`; the reviewer templates read it when neither the task nor the repository names other rules. The same rules as [herdr-team](https://github.com/sergio-farfan/herdr-team) 2.3. Adapted from "How the Claude Code team does code review" (claude.dev blog): a review converges in a few rounds, old bugs are told apart from new ones, every finding gets an answer, and every miss improves a layer. A repository's `REVIEW.md` (at `git rev-parse --show-toplevel`) adds rules for that repository.

## How much review a change gets

Size the review to the risk. The session that owns the change picks the tier from **impact** (the higher of what the change touches and what the diff does) and **size and complexity**, and names it in the brief. Small: under about 80 changed lines and one concern. Large or complex: more files or lines, or concurrency, persisted state, a new design or a migration.

| Impact | Small | Large or complex |
|---|---|---|
| Low: docs, text, templates without logic, local tools with a backup, scratch scripts, offline tests | **Tier 0**: tests plus your own read of the diff | **Tier 1**: one reviewer at medium |
| Shared, not production: tooling others use, read-only scripts, CI | **Tier 1**: one reviewer at medium | **Tier 2**: one reviewer at high |
| Production, security, credentials, access rules, deploys, dependency bumps, a hard rule's guard | **Tier 2**: one reviewer at high | **Tier 2**; **Tier 3** (the large-tier reviewer plus a second model family) only for a production change over about 300 changed lines, or when the user asks |

- One reviewer per change by default. A cheaper second-family helper may be the one reviewer at tier 0 or 1 (check each of its findings); it is not added as an extra voice on higher tiers.
- When unsure between two rows, take the higher one.
- The effort in the table is the reviewer's effort: when a reviewer template carries another, launch the reviewer directly at the tier's effort, keeping the template's read-only flags.
- The final whole-branch review (reviewer-final) is done by the session itself when every task was tier 0 or 1 and the whole diff is under about 300 lines.

## Reviewer

1. **Severity.** Blocker: cannot be applied or run safely as written. Major: applied or run, it does real damage (the repository's `REVIEW.md` says what that is there); breaking a hard rule of the project is at least major. Minor: wrong but contained. Nit: style or wording.
   **Calibration.** A major needs a concrete path to real damage where the change actually runs (production, shared systems, data loss, a broken gate) and a reproduction or exact steps. A race or edge case in a single-user local tool is minor unless reproduced. A major raised again without new evidence does not reopen a round.
2. **Origin.** *New*: on a line the diff adds or changes, or behaviour the change newly triggers. *Pre-existing*: outside the diff (`git blame` confirms where available). The diff is the change against its base, in every round. A bug class with any instance on the diff is new; list its other instances under it as "also at". Pre-existing findings go in their own section; the verdict rests on the new ones.
3. **Bug class.** On finding a bug, search the scope for the same pattern and report every instance in one finding. When the pattern comes from a shared template or library, name it, so the fix lands at the source.
4. **Evidence.** Each finding cites file:line and its evidence: the code, a command with its output, or an official-doc quote. A behaviour claim cites the line that does it. A blocker or major also states its blast radius: what breaks, for whom, and whether it can be undone. Do not rerun tests, linters or mutations whose output the brief names; reproduce only a finding you would rate blocker or major. At the end of the time box, report what you have and name what you did not cover.
5. **Nits.** At most five per review, the ones that matter most.
6. **Findings file.** First line: `Counts: blocker N, major N, minor N, nit N; new N, pre-existing N`, or `Nothing needs fixing.` Then one entry per finding: ID, severity, origin, file:line, what is wrong, evidence, fix. Last, the verdict: changes needed while a new blocker or major is open; approve with nits when only minor or nit remain; approve otherwise.
7. **Re-review (round 2 and later).** Cover the diff since the previous round and the lines the fixes touch, and check the author's claims table. A blocker or major the author closed without a code change stays open until you agree: agree when the stated reason holds against the code, otherwise quote the line that contradicts it; a reason that cites a decision outside the code (the user, a ticket) closes it only when that source is named. Any other closed finding stays closed; a wrong fix is a new finding on the fix.

## The session that owns the change

1. **Brief.** Name these rules and the repository's `REVIEW.md` in every review task, as a path the reviewer can read. Codex and OpenCode reviewers may not read your skills folder: copy this file into the folder they can read (a folder of the review's own) and give that path. Before the launch, run the tests, linters and mutations yourself, save their output and name the files in the brief; give the scope, the task text and a time box (15 minutes by default), never your conclusion.
2. **Disposition.** What a reviewer says it did not cover is not reviewed: review it yourself, send a follow-up, or name it to the user before the commit. Answer every finding in a table: ID, severity, origin, round, disposition: `fixed in this change (<path or version>)`, `wrong: <reason>`, `intentional: <reason>`, `doesn't matter: <reason>`, or, for a minor or nit only, `deferred: <where it is tracked or who decides>`. Commit only when every finding has one and each blocker or major closed without a fix has the reviewer's agreement or the user's OK.
3. **Rounds.** A re-review is due whenever a blocker or major was fixed or closed (minor and nit fixes need none, and neither does a fix under about 15 lines that a test pins: red on the old code, green on the new). It goes to the same reviewer as a follow-up (`rex-team send`) naming the round, the diff range since the last round, a new findings file (`<name>-r2.md`) and the table, labelled *claims to check*. IDs continue across rounds. The count belongs to the change: a replacement reviewer continues it. Two rounds by default, three at most, and every pass counts (a round 4b is a round). A third round only when a blocker or major from round 2 was fixed and the fix is over about 15 lines or not pinned by a test; otherwise open items go to the user after round 2. When a change under about 200 lines has used about an hour of reviewer time, stop and take the open items to the user with your recommendation for each.
4. **Final review.** The whole-branch review before merge has the whole branch as its range, so it is a new reviewer and its own count from round 1.
5. **Report.** Tell the user every blocker or major closed without a code change, and keep the findings with the table where the repository's `REVIEW.md` says records go (the results folder otherwise).

## Misses

When a later review, a revert or an incident shows that a problem got through, name the **layer** that should have caught it: the author's own checks (tests, dry run, plan), the reviewer, the repository's `REVIEW.md`, a hook or linter, or the user's own gate. Write it into the lesson and, in the same task, change that layer: a `REVIEW.md` line, a test, a hook rule, a `CLAUDE.md` line or a skill step.
