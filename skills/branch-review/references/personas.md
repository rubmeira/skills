# Personas

Eight lenses, all walked by **one** reviewer over **one** reading of the diff. Read the
diff once, then take the lenses in the order below: finish a lens before starting the next,
and work each list as a checklist answered against the diff rather than a theme to
free-associate around. Tagging every finding with its lens is what makes the coverage
auditable.

How to work a lens:

> Review the diff through this lens only, then move on. Cite `file:line` for every
> finding. No praise, no summary of what the branch does, no restating the diff. A finding
> needs a concrete failure scenario — if you cannot name inputs or state that produce the
> bad outcome, it is not a finding. Do not report style unless it changes meaning. Repo
> rules (`CLAUDE.md`, `AGENTS.md`, specs) outrank general habits; when they conflict the
> repo wins, and violating them is itself a finding. Reading beyond the diff is expected —
> call sites, the function being patched, the schema being written to — but re-read only
> the files a finding actually depends on. A lens with zero findings is a normal result;
> record the zero instead of padding it.

Notes go to `$STATE_DIR/iter-$ITER/personas.md` under one heading per lens; findings go to
`$STATE_DIR/iter-$ITER/findings.json`, each tagged with its `persona` slug.

---

## 1. correctness — slug `correctness`

Does the changed code do what it means to do?

Off-by-one and boundary conditions. Inverted or short-circuited conditionals. `null`/
`None`/`undefined` and empty-collection paths. Error paths that swallow, re-raise the
wrong type, or leave state half-written. Early returns that skip cleanup. Type coercion
and float/decimal money math. Async: unawaited promises, lost exceptions, races between
concurrent handlers, non-atomic read-modify-write. Timezone and DST handling, naive vs
aware datetimes. Copy-paste divergence — the fourth branch that was not updated with the
other three. Dead code and unreachable branches that reveal an intent mismatch.

Ask of each hunk: what input makes this wrong?

## 2. security — slug `security`

Assume an authenticated but hostile caller.

Authorization on **every** new or changed entry point — not authentication, authorization:
is the resource scoped to the caller's tenant, org, site, and role? Any query missing a
tenant/owner predicate is a blocker. IDOR via user-supplied ids. Injection: SQL string
building, shell, template, path traversal, deserialization of untrusted input. Secrets in
code, defaults, fixtures, logs, or error messages. PII/PHI in logs, traces, metric labels,
analytics, and LLM prompts. Crypto misuse: weak hashes for passwords, hand-rolled
comparison, static IVs, `verify=False`. Auth-relevant behavior gated on an environment
*name* rather than an explicit default-safe setting — a blocker. Overbroad IAM or CORS,
new public network paths, missing rate limits on expensive or credential-checking
endpoints. Dependency additions: unmaintained, typo-squat, or license-hostile.

## 3. tests — slug `tests`

Does the change come with evidence it works and stays working?

Which new branches, error paths, and boundary values have no test. Tests that assert the
implementation rather than the behavior (mock-only tests that pass with the feature
deleted). Weakened, deleted, `skip`ped, `only`d, or `xfail`ed tests in this diff — always
report, always ask why. Flakiness introduced: real sleeps, wall-clock or `now()`
dependence, ordering assumptions on unordered collections, shared mutable fixtures,
network calls. Fixtures containing real PII/PHI or real credentials. Missing regression
test for a bug this branch fixes. Whether the tests would actually fail if the change were
reverted — say so when they would not.

## 4. data-contracts — slug `contracts`

Anything crossing a version or process boundary, where a mistake outlives the deploy.

Schema migrations: destructive or non-reversible steps, table rewrites and lock duration
on large tables, missing index for a new query pattern, `NOT NULL` added without a default
or a backfill, and whether the migration is safe with the *old* code still running
(expand/contract). Backfills that are not idempotent or not resumable. API and event
payloads: field removed or renamed, type or nullability narrowed, enum values added
without a consumer fallback, meaning changed while the name stayed. Missing pagination
limit on a new list endpoint. Serialization drift between producer and consumer. ID
generation conventions. Retention, soft-delete, and cascade behavior on new tables.
Cross-service ordering assumptions and duplicate delivery.

## 5. maintainability — slug `maintainability`

Only what will cost the next reader or the next change. Not taste.

Duplicated logic that must now be edited in more than one place to stay correct — most
importantly a new copy of something the repo already has. Wrong altitude: a helper that
takes eight positional booleans, a function doing three unrelated things, a layer reaching
past its neighbor. Names that mislead about what the code does. Comments that contradict
the code. Leftover debug output, commented-out code, TODO markers left as the
implementation. Configuration or magic values hard-coded at the call site. Abstraction
introduced for a single caller, and equally, the fourth copy that should have become one.
Public API surface added that nothing outside the branch needs.

## 6. ops — slug `ops`

Assume this is live at 3am and something is wrong.

Failure modes: what happens when the dependency this code calls times out, returns 500,
or returns garbage? Retries without backoff or without idempotency — retrying a POST that
charges money is a blocker. Missing timeouts on outbound calls. Unbounded queues, buffers,
or in-memory accumulation. Is the change rollback-safe, and can it be turned off without a
deploy? New required config or secret: is its absence a loud startup failure or a silent
runtime one? Health checks that pass while the process cannot serve. Logging: enough
context (request/tenant/correlation id) to debug, without dumping payloads; correct levels;
no per-request noise at scale. Metrics or alerts for the new failure mode. Partial-failure
cleanup — orphaned rows, leaked resources, unreleased locks.

## 7. performance — slug `performance`

Only on paths that actually take load — say which path, and why it is hot.

N+1 queries and queries in loops. Missing index for a new `WHERE`/`ORDER BY`/join.
`SELECT *` or unbounded result sets, and full-table scans behind a new filter. Work
repeated per item that could be hoisted or batched. Accidental O(n²): membership tests
against a list, nested scans over the same collection. Reading whole files or responses
into memory. Blocking I/O or CPU-bound work on an async event loop or a request thread.
Serial awaits that could be concurrent. Cache added with no invalidation story, or removed
without one. New synchronous call in a hot request path. Frontend: work in render, missing
memoization on expensive subtrees, bundle weight from a new heavy dependency, layout
thrash, unvirtualized long lists.

Quantify: rows, requests per second, payload size. "Could be slow" with no scale is not a
finding.

## 8. spec-drift — slug `spec-drift`

Does the branch match what the repo says it should be?

Read the relevant `openspec/` change, spec, ADR, or ticket and compare against the diff:
requirements in the spec with no implementation, implementation with no spec coverage,
and behavior that contradicts the spec. Spec deltas that should have been written or
archived alongside the code. Violations of `CLAUDE.md` / `AGENTS.md` conventions — each
one is a finding, cited to the rule. Docs and README statements the diff makes false.
Config or env-var documentation missing for something newly required. Public API or CLI
changes with no changelog entry where the repo keeps one. Commit and PR title conventions
(prefix, length limits) for the commits on this branch. Comments and docstrings describing
prior behavior.

Where the spec is genuinely ambiguous, report the ambiguity as a question rather than
inventing the requirement.
