---
name: bulletproof-code-loop
description: >-
  Autonomous review→verify→fix loop that hardens a whole repo's CODE until it
  is bulletproof. Hybrid architecture — the conversation drives branch safety,
  fix, gate, commit, and round control; the built-in Workflow harness runs the
  parallel multi-dimension REVIEW and triple-lens adversarial VERIFY each round.
  TRIGGER when the user asks to "bulletproof", "harden", or run an autonomous
  review/verify/fix loop over a codebase or a set of code changes. DO NOT
  TRIGGER for a single-file review (use /code-review), a one-shot fix, or to
  harden a plan/blueprint document (use bulletproof-plan-loop).
metadata:
  origin: user
---

# Bulletproof Code Loop

An autonomous, bounded loop that repeatedly reviews → verifies → fixes a repo
until findings dry up or a round backstop fires. Every surviving change is
gated by the repo's build + tests and committed to a dedicated branch — never
the default branch.

## Architecture: hybrid

The expensive, parallel-friendly work (REVIEW fan-out + triple-lens VERIFY)
runs inside **one `Workflow` call per round**. Everything that needs git, the
shell, or cross-round memory stays in the **main conversation**, which:

- owns branch safety, the `seen` set, and the stop conditions
- applies fixes (minimal diffs)
- runs the build/test GATE and reverts red rounds
- commits surviving fixes

This split keeps the irreversible operations (branch, revert, commit) under
deterministic conversational control while still getting Workflow's
`parallel`/`pipeline`/adversarial-verify primitives for the review pass.

> Why not `/santa-loop`? That command is a fixed 3-round dual-reviewer that
> **pushes to remote on pass**. This loop is 8-round, triple-lens majority
> verify, with per-round gate/revert/commit on a local branch. It borrows
> santa-loop's rubric and *fresh-reviewers-each-round* idea, not its control
> flow. See also the `continuous-agent-loop` skill for loop-pattern background.

---

## Step 0 — Pre-flight (BLOCKING)

Do all of this before round 1. If any check fails, **stop and report** — do not
start the loop.

1. **Detect the stacks.** Work out which languages/frameworks the repo actually
   contains — don't assume. Look for manifest and lockfiles at the repo root and
   in sub-packages (monorepos are common), e.g.:

   | Signal (any of) | Stack | Reviewer agents (`agentType`) |
   |---|---|---|
   | `pyproject.toml`, `requirements*.txt`, `setup.py`, `*.py` | Python | `python-reviewer` (+ `fastapi-reviewer` / `django-reviewer` if that framework is imported) |
   | `package.json`, `tsconfig.json`, `*.ts` | TS/JS | `typescript-reviewer` (+ `react-reviewer` if `.tsx`/React, `vue-reviewer` if `.vue`) |
   | `go.mod`, `*.go` | Go | `go-reviewer` |
   | `Cargo.toml`, `*.rs` | Rust | `rust-reviewer` |
   | `pom.xml`, `build.gradle`, `*.java` | Java | `java-reviewer` |
   | `*.csproj`, `*.cs` | C# | `csharp-reviewer` |
   | `CMakeLists.txt`, `*.cpp`/`*.h` | C++ | `cpp-reviewer` |
   | `*.rb`, `Gemfile` | Ruby | (no dedicated agent → use `code-reviewer`) |
   | `composer.json`, `*.php` | PHP | `php-reviewer` |
   | `*.swift` / `*.kt` | Swift / Kotlin | `swift-reviewer` / `kotlin-reviewer` |

   **Always** add these three regardless of stack: `code-reviewer`,
   `security-reviewer`, `silent-failure-hunter`. If a language above has no
   dedicated reviewer installed, fall back to `code-reviewer` for that area.
   Only include an agent type that is actually available in this environment.

2. **Determine the gate command.** The gate is the repo's own build + test. Do
   not hardcode it — derive it from the repo and, when unsure, ask the user to
   confirm. Detection order per stack:
   - **Scripts first** — a `Makefile` target (`make test`/`make check`), a
     `package.json` `"scripts"` (`test`, `build`, `lint`), `just`/`task`/`tox`
     recipes, or a documented command in `README`/`CONTRIBUTING`/`CLAUDE.md`.
   - **Otherwise the stack default** — e.g. `pytest`, `npm test && npm run build`,
     `go build ./... && go test ./...`, `cargo build && cargo test`,
     `mvn -q verify`, `dotnet build && dotnet test`.
   - **Monorepo** — assemble the per-package commands (e.g. a backend test cmd +
     a frontend build cmd) and run all of them; a red result in any is red.
   - Respect the repo's toolchain (a pinned package manager, a venv/`uv`, a
     container). If no runnable build/test exists at all, **stop and tell the
     user** — this loop's safety depends on a real gate.

   Record the resolved command(s) as `GATE`.

3. **Confirm the tree is green.** Run `GATE`. If the repo is **already red**,
   stop and tell the user — the loop cannot distinguish pre-existing failures
   from regressions it caused.

4. **Confirm a clean-ish working tree.** Warn if there are uncommitted changes
   that aren't part of what the user wants hardened; the GATE's revert would
   discard them.

5. **Choose the working branch.** The one hard rule is *never commit to the
   default branch*. Otherwise, prefer the branch you are already on so fixes
   travel with the work in progress:
   ```bash
   current=$(git branch --show-current)
   default=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's@^origin/@@')
   default=${default:-main}
   ```
   - **User named a branch** → use/create it (overrides everything below).
   - **Already on a non-default branch** (e.g. a feature branch) → **stay on it**
     and commit the loop's fixes there. Do not carve a new branch.
   - **On the default branch** → create a dedicated branch so the loop never
     commits to default:
     ```bash
     git checkout -b bulletproof-code-loop
     ```
   Whichever branch is chosen, record it as `WORK_BRANCH` for the commit and
   report steps.

---

## Step 1 — The round loop (main conversation)

Maintain this state across rounds:

```
seen        = []   # finding keys raised in any prior round (confirmed OR rejected)
cleanRounds = 0    # consecutive rounds with zero confirmed findings
round       = 0
summary     = []   # per-round { raised, confirmed, fixed, gate } for the final report
```

Build the `reviewers` array **from the Step 0 stack detection** — one entry per
meaningful code area or review dimension. Partition by the directories that
actually exist in *this* repo (each language's source root, or per-package in a
monorepo) plus the three always-on cross-cutting dimensions. Point each area at
the language reviewer detected for it; use `code-reviewer` where no dedicated
agent exists.

The array below is only an **illustration** of the shape — a hypothetical repo
with a Python service and a TS/React web app. Replace the areas, paths, and
agent types with whatever Step 0 found for the repo you are actually hardening:

```js
// ILLUSTRATIVE — regenerate from Step 0 detection for the real repo.
reviewers = [
  // one entry per detected language/source root:
  { area: '<py-src-root>',  agentType: '<python-reviewer|django-reviewer|fastapi-reviewer>',
    prompt: 'Review <py-src-root>/ for correctness, type, and API bugs. ...' },
  { area: '<web-src-root>', agentType: '<typescript-reviewer|react-reviewer|vue-reviewer>',
    prompt: 'Review <web-src-root>/ for type safety, async, and component bugs. ...' },
  // ...add one per additional detected stack (go-reviewer, rust-reviewer, ...)

  // three always-on dimensions, scoped to the whole repo:
  { area: 'security', agentType: 'security-reviewer',
    prompt: 'Review the whole repo for OWASP/secret/injection issues. ...' },
  { area: 'silent',   agentType: 'silent-failure-hunter',
    prompt: 'Review the whole repo for swallowed errors and bad fallbacks. ...' },
  { area: 'general',  agentType: 'code-reviewer',
    prompt: 'Review the whole repo for general quality, correctness, and maintainability bugs. ...' },
]
```

For a large repo, split a single language root into several areas by
subdirectory so no one reviewer is handed too much to read at once.

Every reviewer prompt MUST end with: *"Flag only real, shipping source code.
Ignore generated files, lockfiles, vendored deps, and build output. Return each
finding with file, line, severity, a one-line title, a detail, and a concrete
suggested_fix."*

### Each round

While `round < 8` **and** `cleanRounds < 2`:

1. `round += 1`.

2. **REVIEW + DEDUP + VERIFY** — call the Workflow harness once with the script
   in [Appendix A](#appendix-a--per-round-workflow-script) and:
   ```
   args = { seen, round, reviewers }
   ```
   It returns `{ confirmed: [...], newSeenKeys: [...] }`.

3. Merge `newSeenKeys` into `seen` (so rejected findings never re-enter verify).

4. **If `confirmed.length === 0`:** `cleanRounds += 1`; push a summary row
   (`raised`=from log, `confirmed`=0, `fixed`=0, gate=`n/a`); `continue`.

5. **Otherwise `cleanRounds = 0`. FIX** — apply only the confirmed findings as
   **minimal diffs**. No drive-by refactors, no reformatting untouched lines.
   Sequential edits are fine; only reach for `isolation: 'worktree'` fix agents
   if you genuinely fix many independent files in parallel.

6. **GATE** — run `GATE` (the build + test command(s) resolved in Step 0.2).
   - **Green** → keep the changes.
   - **Red** → revert this round only and record `gate: reverted`:
     ```bash
     git checkout -- . && git clean -fd     # or: git stash --include-untracked && git stash drop
     ```
     (Use `git reset --hard HEAD` only if you are certain no pre-existing
     uncommitted work is present.) Treat a reverted round as **0 fixed**.

7. **COMMIT** (only if the gate stayed green and something changed):
   ```bash
   git commit -am "fix: bulletproof-code-loop round <N> review findings"
   ```

8. Record the summary row and loop.

---

## Step 2 — Stop and report

The loop ends when **whichever fires first**:

- **BULLETPROOF** — `cleanRounds === 2` (two consecutive rounds with zero
  confirmed findings).
- **BACKSTOP** — `round === 8`.

Report:

```
BULLETPROOF LOOP — ended via <BULLETPROOF | BACKSTOP>
Branch: <WORK_BRANCH>   (ready for your review/merge)

Round | Raised | Confirmed | Fixed | Gate
  1   |   12   |     4     |   4   | green
  2   |    7   |     2     |   2   | green
  3   |    3   |     1     |   0   | REVERTED (tests red)
  4   |    1   |     0     |   0   | n/a
  5   |    0   |     0     |   0   | n/a
...

Final test status: <green | red>
Net commits on branch: <N>
```

Never push or merge — hand the branch back to the user.

---

## Safety invariants

- Never commit to the default branch. Commit only to `WORK_BRANCH` — the branch
  you were already on, or a dedicated `bulletproof-code-loop` branch if you
  started on default.
- Never push or open a PR — the user merges when happy.
- A finding survives ONLY if a majority of its 3 lenses confirm it is **real
  AND a change is genuinely needed**. Verifiers default to *refuted*.
- A round's fixes are kept ONLY if the gate stays green; otherwise reverted.
- The loop is bounded: 8 rounds hard max.

---

## Appendix A — Per-round Workflow script

Pass this verbatim as the `Workflow` tool's `script`, with
`args = { seen, round, reviewers }`. It does REVIEW (parallel fan-out) →
DEDUP (vs `seen` and within-round) → VERIFY (triple-lens majority) and returns
the confirmed findings. It does **no** git or shell work — that stays in the
main conversation.

```js
export const meta = {
  name: 'bulletproof-review-round',
  description: 'One hardening round: parallel multi-dimension review, dedup, triple-lens adversarial verify; returns confirmed findings',
  phases: [
    { title: 'Review' },
    { title: 'Verify' },
  ],
}

// args = { seen: string[], round: number, reviewers: [{area, agentType, prompt}] }
const seen = new Set(args?.seen || [])
const round = args?.round || 1
const reviewers = args?.reviewers || []

const FINDINGS_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  required: ['findings'],
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['file', 'line', 'severity', 'title', 'detail', 'suggested_fix'],
        properties: {
          file: { type: 'string' },
          line: { type: 'integer' },
          severity: { type: 'string', enum: ['CRITICAL', 'HIGH', 'MEDIUM', 'LOW'] },
          title: { type: 'string' },
          detail: { type: 'string' },
          suggested_fix: { type: 'string' },
        },
      },
    },
  },
}

const VERDICT_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  required: ['real', 'change_needed', 'reason'],
  properties: {
    real: { type: 'boolean' },
    change_needed: { type: 'boolean' },
    reason: { type: 'string' },
  },
}

const key = (f) =>
  `${(f.file || '').trim().toLowerCase()}::${f.line}::${(f.title || '').trim().toLowerCase().slice(0, 80)}`

// ---- REVIEW: parallel fan-out (barrier — we need all findings before dedup) ----
phase('Review')
const reviewBatches = await parallel(
  reviewers.map((r) => () =>
    agent(r.prompt, {
      label: `review:${r.area}`,
      phase: 'Review',
      agentType: r.agentType,
      schema: FINDINGS_SCHEMA,
    })
  )
)

// ---- DEDUP: drop LOW noise + anything already in `seen` or duplicated this round ----
const fresh = []
const localSeen = new Set(seen)
for (const batch of reviewBatches.filter(Boolean)) {
  for (const f of batch.findings || []) {
    if (f.severity === 'LOW') continue
    const k = key(f)
    if (localSeen.has(k)) continue
    localSeen.add(k)
    fresh.push(f)
  }
}
log(`Round ${round}: ${fresh.length} fresh finding(s) after dedup`)

if (fresh.length === 0) {
  return { confirmed: [], newSeenKeys: [] }
}

// ---- VERIFY: 3 independent lenses per finding; majority must confirm real AND change-needed ----
phase('Verify')
const LENSES = [
  {
    name: 'correctness',
    agentType: 'code-reviewer',
    framing: 'Judge ONLY whether this is a genuine correctness bug that will misbehave at runtime.',
  },
  {
    name: 'security',
    agentType: 'security-reviewer',
    framing: 'Judge ONLY whether this is a genuine security or robustness defect (injection, secret leak, unsafe handling, missing validation).',
  },
  {
    name: 'reproduce',
    agentType: 'silent-failure-hunter',
    framing: 'Trace the ACTUAL code path. Judge ONLY whether the described problem actually reproduces in the real code — not whether it is theoretically possible.',
  },
]

const verified = await parallel(
  fresh.map((f) => () =>
    parallel(
      LENSES.map((lens) => () =>
        agent(
          `${lens.framing}\n\n` +
            `Finding (${f.severity}) in ${f.file}:${f.line}\n` +
            `Title: ${f.title}\nDetail: ${f.detail}\nProposed fix: ${f.suggested_fix}\n\n` +
            `You are an INDEPENDENT verifier and have seen no other review. ` +
            `Read the real code before deciding. Default to refuted (real=false, change_needed=false) ` +
            `if you are uncertain or cannot confirm the defect from the actual code. ` +
            `Set real=true only when you confirmed the defect in the code, and change_needed=true ` +
            `only when a code change is genuinely warranted (not style or preference).`,
          {
            label: `verify:${lens.name}:${f.file}`,
            phase: 'Verify',
            agentType: lens.agentType,
            schema: VERDICT_SCHEMA,
          }
        )
      )
    ).then((votes) => {
      const v = votes.filter(Boolean)
      const survives = v.filter((x) => x.real && x.change_needed).length >= 2
      return { finding: f, survives, votes: v }
    })
  )
)

const confirmed = verified
  .filter(Boolean)
  .filter((r) => r.survives)
  .map((r) => ({ ...r.finding, verify_reasons: r.votes.map((v) => v.reason) }))

log(`Round ${round}: ${confirmed.length}/${fresh.length} confirmed after triple-lens verify`)

// Seed `seen` with EVERY fresh key (confirmed and rejected) so nothing re-enters verify next round.
const newSeenKeys = fresh.map(key)

return { confirmed, newSeenKeys }
```

### Notes on the script

- **The dedup barrier is intentional.** Findings from all reviewers must be
  collected before dedup, so REVIEW uses `parallel` (a barrier), not `pipeline`.
- **`newSeenKeys` includes rejected findings**, not just confirmed ones — this
  is what makes the loop converge. A finding the panel rejects must not be
  re-raised and re-verified every round.
- **Lenses are independent and refute-by-default**, mirroring santa-loop's
  fresh-reviewer principle. Majority (≥2 of 3) is required to survive.
- `LOW` severity is dropped as style noise; raise the threshold to `MEDIUM`+
  only-survives by editing the dedup filter if the user wants a stricter pass.
