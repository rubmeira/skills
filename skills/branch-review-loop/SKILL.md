---
name: branch-review-loop
description: >
  Run /branch-review, fix the findings it returns, and re-run the review, repeating until
  the review reports a Ready verdict (no blocker or high findings open). Drives the
  branch-review skill's own state directory, so each pass reports deltas rather than
  re-listing. Use when the user says "branch review loop", "/branch-review-loop", "review
  and fix until ready", "keep reviewing until it passes", "fix the review findings and
  review again", or asks to get a branch to a ready-for-PR state unattended. Not for a
  single review pass with no fixes (use branch-review) and not for an already-open GitHub
  PR by number.
version: 1
---

# Branch review loop

`branch-review` says what is wrong. This skill closes the loop: review → fix → review,
until the verdict is Ready or the loop is out of headroom.

The point of the loop is that fixes are *reviewed by the next iteration*, not
self-approved by whoever wrote them. Never declare readiness from your own fix pass —
readiness is a verdict `branch-review` produces, and only after a clean re-run.

## Arguments

Free-text. All optional, all appear in the same string:

- a base ref (`main`, `origin/develop`) — passed to `branch-review` unchanged
- `max=<N>` — hard iteration cap. Default 5.
- `fix=<severity>` — lowest severity to fix. Default `medium`. `fix=high` fixes only
  blocker/high; `fix=all` fixes down to nits.
- anything else — a steer, passed verbatim to `branch-review` as its free-text steer.

## Stop conditions

Stop and report as soon as **any** holds:

1. **Ready** — zero open `blocker`/`high`, and zero open findings at or above `fix=`.
   The success exit. Report the verdict and the muted/deferred remainder.
2. **Cap reached** — `max=` iterations done. Report what is still open. Do not keep going.
3. **No progress** — an iteration fixed nothing that the next review confirmed fixed
   (`fixed` count 0 while findings remain open). Two consecutive no-progress rounds ends
   the loop: something is wrong with the fixes, not with the count of attempts.
4. **Regression thrash** — the same finding id goes `fixed` then `regressed` twice. Stop
   and surface it; a fix that keeps undoing itself needs a human decision.
5. **Blocked finding** — a finding cannot be fixed without a decision that is the user's
   (product behavior, a spec change, dropping a feature, touching a frozen area). Stop,
   state the finding and the decision needed, and use `AskUserQuestion`.

Never lower a severity, mark a finding `wontfix`, or narrow the steer to reach condition 1.
Only the user marks `wontfix`.

## Loop body

Each iteration is four steps. Do them in order; do not start a fix before the review
returns.

### 1. Review

Invoke the `branch-review` skill via the `Skill` tool, passing the base ref and the steer.
It manages its own state directory — do not duplicate that state here. On iteration > 1 it
bumps `ITER` itself and leads with deltas.

The main thread must not read the diff body at any point in the loop — the reviewer reads
it once per iteration, inside its own context. That is the whole cost model, and a loop
multiplies whatever the per-iteration cost is.

### 2. Select

From the returned findings take the ones with `status: open|partial|regressed` at or above
`fix=`, ranked blocker → high → medium, `CONFIRMED` before `PLAUSIBLE`.

Drop nothing silently. Anything below `fix=` stays open and appears in the final report as
a deferred follow-up.

### 3. Fix

Group the selected findings by file, then delegate with the `Agent` tool — one `executor`
per non-overlapping group, in parallel; findings touching the same file go to the same
agent. Give each agent the finding's id, `file:line`, scenario, and proposed fix, plus the
instruction to read the repo's `CLAUDE.md`/`AGENTS.md` and relevant `openspec/` change and
follow those over the finding's suggested fix where they conflict.

Rules for the fix pass:

- **Fix the defect, not the finding text.** The reviewer's `fix` field is a suggestion. If
  the real fix is elsewhere or larger, do that and say so.
- **A test-shaped finding gets a test**, not a comment claiming the case is covered.
- **Scope discipline.** No refactors, renames, or drive-by cleanups that no finding asked
  for. Every hunk traces to a finding id. Unrelated changes make the next diff bigger and
  the next review more expensive for nothing.
- **No placeholders.** A `TODO`, a `skip`ped test, or a stub is not a fix — it is stop
  condition 5.
- If a finding turns out to be wrong, do not edit code to satisfy it. Record it and report
  it as disputed with the evidence; the next review sees the argument.

Then run the repo's checks (this repo: `mise run api:test`, plus the lint task if the diff
touches its scope) with `run_in_background`. A failing suite is part of the loop, not a
separate errand: fix it before the next review.

### 4. Commit

`branch-review` refuses to run against a dirty tree, so each fix round must land as
commits before the next review. Delegate to `git-master`, or commit directly: one commit
per coherent group, Conventional Commits prefix, ≤72 chars, and the finding ids in the
body (`Fixes review findings: sec-tenant-scope-01, corr-null-visit-02`). Never `git push`
and never open the PR — the loop ends at a ready branch, not a published one.

Then go back to step 1.

## Reporting

Say one line per iteration as it completes, so the user can interrupt:

```
iter 2 — 1 blocker, 3 high, 2 medium open → fixing 4 · iter 3 — fixed 4, new 1 medium
```

At the end, give:

- the final verdict, in `branch-review`'s own words — **Ready**, **Ready with
  follow-ups**, or **Not ready**
- iterations used, and which stop condition ended the loop
- what is still open, with ids and severities, and for each: deferred by `fix=`, disputed,
  or blocked on a user decision
- commits added by the loop, oldest first
- test/lint status from the last round, with the failing line if any

If the loop ended on conditions 2–5, say **Not ready** plainly and name what is left. A
loop that ran out of iterations is not a ready branch, and reporting it as one is the only
way this skill can actually fail.
