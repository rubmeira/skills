---
name: branch-review
description: >
  Pre-PR review of an entire branch against its base (default origin/main), applying eight
  review lenses (correctness, security, tests, data contracts, maintainability, ops,
  performance, spec/docs drift) in a single low-cost pass: one subagent reads the diff once
  and walks every lens over it. Keeps findings state in a directory outside the
  repo so the review can be re-run after fixes and report what is fixed, still open,
  regressed, or new. Accepts a free-text steer to focus the panel. Use when the user says
  "review the branch", "review before PR", "pre-PR review", "branch review", "re-run the
  review", "/branch-review", or asks whether a branch is ready to open a pull request.
  Not for reviewing a single file or an already-open GitHub PR by number.
version: 1
---

# Branch review

Review a whole branch against its base before a PR exists. Eight lenses for coverage, one
agent call for cost, state on disk so it can be iterated.

Three ideas carry the whole skill:

1. **The diff is the branch, not the working tree.** Base is `merge-base <base-ref> HEAD`.
2. **One agent, one pass, eight lenses.** A single subagent reads the diff **once** and
   walks every persona checklist over it. The diff is never sent twice and never enters the
   main thread — that is the whole cost model of this skill.
3. **State lives outside the repo.** A re-run knows what it said last time, so the second
   report is about *deltas*, not a re-listing.

## Step 1 — bootstrap state

```bash
~/.claude/skills/branch-review/scripts/br-state.sh init [base-ref] ["free-text steer"]
```

Defaults to `origin/main`, falls back to `main` when there is no remote ref. It prints
`STATE_DIR`, `ITER`, `BASE_SHA`, `HEAD_SHA`, `PREV_HEAD_SHA`, `OPEN_FINDINGS`, and creates
`$STATE_DIR/iter-$ITER/`. Everything below writes under `$STATE_DIR` — never into the repo.

The steer is appended to `guidance.md` and **accumulates**: every steer from every
iteration is in force unless the user retracts one. Pass the user's sentences verbatim.

Refuse to continue and say so if `git status --porcelain` is dirty in a way that changes
the reviewed code (uncommitted edits to tracked files under review). The branch a
reviewer sees must be the branch the PR will contain. Untracked scratch files are fine.

## Step 2 — size the diff, do not read it

The main thread reads **only** the shape of the change, never the diff body:

```bash
git log --oneline "$BASE_SHA..HEAD"
git diff --stat "$BASE_SHA..HEAD"
git diff --name-status "$PREV_HEAD_SHA..HEAD"   # iter > 1: what changed since last review
```

The reviewer fetches the diff itself. Do not run `git diff` without `--stat` in the main
thread, and do not paste diff text into the reviewer's prompt — that is the same content
billed twice.

## Step 3 — run the panel: one agent, one call

Spawn **one** subagent with the `Agent` tool (`code-reviewer`, or `general-purpose` if
unavailable). It runs every persona in its own single context. Do not spawn one agent per
persona — that re-sends the diff eight times.

Its prompt is short by design — pointers, not payload:

- Read `~/.claude/skills/branch-review/references/personas.md` and apply **all eight**
  lenses (unless the steer narrows scope), in the listed order, to the same diff.
- Repo, branch, `$BASE_SHA`, `$PREV_HEAD_SHA`, `$STATE_DIR`, `$ITER`, the `--stat` output.
- Get the diff with `git diff "$BASE_SHA..HEAD"` — once — and re-read only the specific
  files a finding depends on.
- Read the repo's own rules directly: `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING.md`, and the
  relevant `openspec/`/`specs/` change. Repo conventions outrank this skill's generic
  advice. Report violations of them as findings.
- The accumulated steer (`br-state.sh guidance`) and, on iteration > 1, the open findings
  (`br-state.sh findings open`).
- Write per-lens notes to `$STATE_DIR/iter-$ITER/personas.md` and the finding JSON to
  `$STATE_DIR/iter-$ITER/findings.json`. **Return only** a compact list of findings
  (schema below) plus one line per prior finding's outcome — no diff quotes, no narration,
  no summary of what the branch does.

One context sees every lens, so the lenses are not independent — a bias in the reviewer is
a bias everywhere. Two guards, both cheap: run the lenses in order and finish one before
starting the next, and treat every checklist as a checklist — each item gets a yes/no over
the diff, so a quiet lens is a lens that was actually walked, not one that got skipped
after the first few findings.

If the diff is too large for one context, split by directory and reuse the same single
agent per chunk (sequential `SendMessage`, not parallel spawns), then say in the report
which paths each pass covered. A silently truncated diff is a review claiming coverage it
does not have.

## Step 4 — verify before reporting

Verification happens inside the reviewer, not as extra agents: before returning a finding
it must open the cited `file:line` and confirm the failure scenario follows from what is
written there. Anything that does not survive is dropped rather than downgraded.

Each survivor is labeled `CONFIRMED` (traced in code) or `PLAUSIBLE` (reasoned, not
proven), and duplicates across lenses are merged — same root cause at the same location is
one finding, recording the union of lenses that flagged it.

The main thread spot-checks rather than re-reviews: open the cited lines for the
`blocker`/`high` findings only, and drop any that the code does not support. Cheap, and it
catches the failure mode that matters — a fabricated blocker.

## Step 5 — reconcile with prior iterations

For iteration > 1, every prior open finding gets exactly one outcome:

| Status | Meaning |
| --- | --- |
| `fixed` | Code now handles it. Cite the commit or hunk that fixed it. |
| `open` | Still present, unchanged. |
| `partial` | Addressed at the cited site, same defect remains elsewhere. |
| `regressed` | Was fixed in an earlier iteration, present again. |
| `wontfix` | User declined it. Never re-raise; keep it listed once, muted. |
| `stale` | Code it pointed at is gone. |

Record via `br-state.sh resolve <id> <status> ["note"]`, new ones via
`br-state.sh add '<json>'`. Finding IDs are stable across iterations — never renumber.

Deduplicate new findings against **all** seen findings including `wontfix` and `fixed`,
not just currently-open ones. Otherwise a declined finding returns every run.

## Step 6 — report

Format: `references/report.md`. Write it to `$STATE_DIR/iter-$ITER/report.md` and copy to
`$STATE_DIR/latest-report.md`, then give the user the ranked findings inline plus the
verdict. State the verdict plainly:

- **Ready** — no blocker or high findings open.
- **Ready with follow-ups** — only medium and below open; list them, they can ship as issues.
- **Not ready** — one or more blocker/high open. Name them and stop.

Never soften a blocker into a suggestion to make a branch look ready.

## Finding schema

```json
{
  "id": "sec-tenant-scope-01",
  "persona": "security",
  "severity": "blocker|high|medium|low|nit",
  "verdict": "CONFIRMED|PLAUSIBLE",
  "file": "apps/api/src/routes/patients.py",
  "line": 142,
  "title": "≤60 chars, the claim alone",
  "detail": "One or two sentences: the defect.",
  "scenario": "Concrete input/state → wrong output, leak, or crash.",
  "fix": "Smallest correct change.",
  "status": "open"
}
```

Severity is about consequence, not effort. Cross-tenant data exposure, auth bypass, data
loss, PHI in logs, and money/billing miscalculation are `blocker` — style is `nit`, and
there is nothing in between them.

## Iterating

Re-run the same command after fixes. The tool keeps the state directory, bumps `ITER`,
and the next report leads with what moved. New steers refine focus; they never erase the
open findings from earlier iterations.

Purge a branch's state with `br-state.sh reset` (confirm with the user first — it discards
the `wontfix` decisions too).
