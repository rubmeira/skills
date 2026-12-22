# Report format

Written to `$STATE_DIR/iter-$ITER/report.md`, copied to `$STATE_DIR/latest-report.md`,
and given to the user inline (findings + verdict; skip the coverage table inline unless
asked).

Rank strictly by severity, then by `CONFIRMED` before `PLAUSIBLE`. No section for things
that went well.

```markdown
# Branch review — <branch> vs <base-ref> — iteration <N>

<base-sha short>..<head-sha short> · <X> files, +<A>/-<B> · <M> commits
Steer: <accumulated guidance, or "none">

## Verdict

**Not ready** — 1 blocker, 2 high open.

## Since last iteration        <!-- iteration > 1 only; omit on iteration 1 -->

fixed 4 · open 3 · partial 1 · regressed 1 · new 2 · wontfix 1

- `sec-tenant-scope-01` **regressed** — tenant predicate dropped again in 9f2c1ab.
- `corr-null-visit-02` fixed — guard added at services/visits.py:88.
- `test-billing-cov-03` partial — happy path covered, threshold boundary still untested.

## Findings

### 🔴 blocker

**`sec-tenant-scope-01`** · security · CONFIRMED · `apps/api/src/routes/patients.py:142`
List query has no tenant predicate, so any authenticated caller reads every tenant's rows.
*Scenario:* clinician in tenant B calls `GET /patients?site_id=<site in tenant A>` and
receives tenant A patients.
*Fix:* scope the query to `current_user.tenant_id` and 404 on a foreign `site_id`.

### 🟠 high
...

### 🟡 medium
...

### 🔵 low / nit

One line each: `` `id` · persona · `file:line` — claim. Fix. ``

## Muted

`perf-index-scan-07` — wontfix (iteration 2): table stays under 10k rows.

## Coverage

| Lens | Findings | Notes |
| --- | --- | --- |
| correctness | 3 | |
| security | 2 | |
| tests | 1 | |
| contracts | 0 | no migrations in diff |
| maintainability | 2 | |
| ops | 1 | |
| performance | 0 | |
| spec-drift | 1 | openspec/changes/add-billing-run |

Diff paths not reviewed: none.
```

## Rules

- Severity emoji: 🔴 blocker · 🟠 high · 🟡 medium · 🔵 low · ⚪ nit.
- Every finding carries an id, a `file:line`, a scenario, and a fix. Missing any of those
  means it was not verified — do not publish it.
- `PLAUSIBLE` findings are labeled as such in the report. Never present reasoning as a
  traced fact.
- Say explicitly when a diff path or a lens was skipped, and why. Silent truncation reads
  as full coverage. A lens with zero findings is coverage; a lens that was never walked is
  not — do not report them the same way.
- Zero findings is a legitimate report. Write the verdict and the coverage table, add
  nothing else.
