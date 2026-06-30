---
name: bulletproof-plan-loop
description: >-
  Autonomous critique→verify→fix loop that hardens a BLUEPRINT or implementation
  plan document until it is bulletproof. Hybrid architecture — the conversation
  drives branch safety, edit, gate, commit, and round control; the built-in
  Workflow harness runs the parallel multi-dimension plan CRITIQUE and triple-
  lens adversarial VERIFY each round. TRIGGER when the user asks to
  "bulletproof", "harden", "stress-test", or adversarially review a plan,
  blueprint, roadmap, PRD, or implementation/spec document. DO NOT TRIGGER to
  harden source code (use bulletproof-code-loop) or for a one-shot plan review.
metadata:
  origin: user
---

# Bulletproof Plan Loop

An autonomous, bounded loop that repeatedly critiques → verifies → fixes a
**plan document** (a blueprint, implementation plan, roadmap, PRD, or spec)
until findings dry up or a round backstop fires. Every surviving edit is gated
by a structural-integrity check and committed to a dedicated branch — never the
default branch.

This is the plan-document sibling of `bulletproof-code-loop`. Same hybrid
harness, same convergence and stop conditions — but the artifact is prose, so
the reviewers, the verify lenses, and especially the GATE are different.

## What it hardens (and what it can't)

- **Yes:** a single Markdown plan such as `plans/<name>.md` produced by
  `/blueprint`, `/plan`, `/plan-prd`, or written by hand.
- **No:** source code (that's `bulletproof-code-loop`), and it does **not**
  execute the plan — it makes the *document* sound, complete, correctly
  ordered, and cold-start-executable. Think "adversarial review gate, on a
  loop, with an audit trail."

> Relationship to `/blueprint`: blueprint runs **one** adversarial review pass
> as phase 4 of generation. This loop runs that gate **repeatedly to
> convergence** against an existing plan, with triple-lens verification so
> only real defects get edited in.

---

## Step 0 — Pre-flight (BLOCKING)

1. **Resolve the target plan.** From the user's argument or, if absent, the
   most recently modified file under `plans/`. Confirm it exists and is a
   single Markdown document. If the scope is ambiguous (multiple plans), ask
   which one. Record its path as `PLAN`.

2. **Read it once** to establish the plan's *shape*: is it blueprint-style
   (numbered steps with context brief / task list / verification / exit
   criteria), a PRD, or a free-form roadmap? The GATE adapts to this shape —
   capture the per-step section contract the plan currently uses.

3. **Confirm a clean-ish working tree.** Warn if `PLAN` (or other files you'd
   touch) has uncommitted changes — the GATE's revert is a `git checkout` of
   the plan file and would discard them.

4. **Choose the working branch.** The one hard rule is *never commit to the
   default branch*. Otherwise, prefer the branch you are already on so plan
   edits travel with the work in progress:
   ```bash
   current=$(git branch --show-current)
   default=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's@^origin/@@')
   default=${default:-main}
   ```
   - **User named a branch** → use/create it (overrides everything below).
   - **Already on a non-default branch** → **stay on it** and commit the loop's
     plan edits there. Do not carve a new branch.
   - **On the default branch** → create a dedicated branch:
     ```bash
     git checkout -b bulletproof-plan-loop
     ```
   Whichever branch is chosen, record it as `WORK_BRANCH` for the commit and
   report steps.

There is **no build/test pre-flight** — a plan has nothing to compile. The
"green baseline" is simply: the plan file parses as Markdown and its steps are
internally consistent today. The GATE protects that baseline each round.

---

## Step 1 — The round loop (main conversation)

Maintain across rounds:

```
seen        = []   # finding keys raised in any prior round (confirmed OR rejected)
cleanRounds = 0    # consecutive rounds with zero confirmed findings
round       = 0
summary     = []   # per-round { raised, confirmed, fixed, gate }
```

Build the `reviewers` array — each entry is a **critique dimension** aimed at
the plan, not a code area. Recommended roster (all read `PLAN`; the grounding
lens also reads the repo):

```js
reviewers = [
  { area: 'completeness',  agentType: 'architect',
    prompt: 'Critique <PLAN> for COMPLETENESS: requirements with no step, missing setup/teardown, unhandled edge cases, absent success metrics. ...' },
  { area: 'ordering',      agentType: 'architect',
    prompt: 'Critique <PLAN> for DEPENDENCY & ORDERING correctness: steps in the wrong order, circular dependencies, and "parallel" steps that actually touch the same files/outputs. ...' },
  { area: 'cold-start',    agentType: 'general-purpose',
    prompt: 'Critique <PLAN> for COLD-START EXECUTABILITY: could a fresh agent execute each step with ONLY that step\'s brief — missing file paths, commands, interfaces, or context? ...' },
  { area: 'risk',          agentType: 'general-purpose',
    prompt: 'Critique <PLAN> for RISK & ROLLBACK: irreversible steps with no gate, missing rollback strategy, no verification command, unguarded data/migration steps. ...' },
  { area: 'scope',         agentType: 'planner',
    prompt: 'Critique <PLAN> for SCOPE & ANTI-PATTERNS: steps too large to be one PR, speculative/YAGNI work, vague exit criteria, gold-plating. ...' },
  { area: 'grounding',     agentType: 'code-explorer',
    prompt: 'Critique <PLAN> for GROUNDING against the ACTUAL repo: file paths/modules/commands the plan names that do not exist, wrong assumptions about current code, contradictions with project constraints. Read the repo to confirm. ...' },
]
```

Every reviewer prompt MUST end with: *"Flag only substantive defects that would
cause rework, wrong order, or a blocked executor — not wording or style. Return
each finding with location (e.g. 'Step 4' or a section name), severity, a
one-line title, a detail, and a concrete suggested_fix (the edit to make)."*

### Each round

While `round < 8` **and** `cleanRounds < 2`:

1. `round += 1`.

2. **CRITIQUE + DEDUP + VERIFY** — call the Workflow harness once with the
   script in [Appendix A](#appendix-a--per-round-workflow-script) and:
   ```
   args = { seen, round, reviewers, plan: PLAN }
   ```
   It returns `{ confirmed: [...], newSeenKeys: [...] }`.

3. Merge `newSeenKeys` into `seen`.

4. **If `confirmed.length === 0`:** `cleanRounds += 1`; record a summary row;
   `continue`.

5. **Otherwise `cleanRounds = 0`. FIX** — apply only the confirmed findings as
   **minimal, surgical edits** to `PLAN`. Edit only the flagged steps/sections.
   Preserve the plan's existing structure and the per-step section contract
   captured in Step 0.2. Never rewrite the whole plan, never renumber steps
   unless a finding explicitly requires it (and then fix all cross-references).

6. **GATE (structural integrity, not build/test)** — verify the edited plan did
   not get *worse*. Two layers:
   - **Mechanical** (run in the conversation): `git diff --name-only` shows only
     `PLAN` changed; the file is non-empty, still valid Markdown, has no leftover
     edit artifacts or duplicated headings.
   - **Semantic** (one `Agent` call, `architect` or `general-purpose`): give it
     the pre-round and post-round plan and ask it to confirm every step still has
     its required sections, no dependency reference now dangles, no new internal
     contradiction was introduced, and step count/scope stayed sane. It returns
     `pass` or `fail` with reasons; default to **fail if uncertain**.

   - **Pass** → keep the edits.
   - **Fail** → revert this round only and record `gate: reverted`:
     ```bash
     git checkout -- "$PLAN"
     ```

7. **COMMIT** (only if the gate passed and `PLAN` changed):
   ```bash
   git commit -am "docs: bulletproof-plan-loop round <N> plan hardening"
   ```

8. Record the summary row and loop.

---

## Step 2 — Stop and report

Ends on **whichever fires first**:

- **BULLETPROOF** — `cleanRounds === 2` (two consecutive zero-confirmed rounds).
- **BACKSTOP** — `round === 8`. *(Plans usually converge in 2–4 rounds; the
  backstop is just a runaway guard.)*

Report:

```
BULLETPROOF PLAN LOOP — ended via <BULLETPROOF | BACKSTOP>
Plan:   plans/<name>.md
Branch: <WORK_BRANCH>   (ready for your review/merge)

Round | Raised | Confirmed | Fixed | Gate
  1   |    9   |     5     |   5   | pass
  2   |    4   |     1     |   1   | pass
  3   |    1   |     0     |   0   | n/a
  4   |    0   |     0     |   0   | n/a

Net commits on branch: <N>
Notable hardening: <1–3 line summary of the biggest defects fixed>
```

Never push or merge — hand the branch back to the user.

---

## Safety invariants

- Never commit to the default branch. Commit only to `WORK_BRANCH` — the branch
  you were already on, or a dedicated `bulletproof-plan-loop` branch if you
  started on default.
- Never push or open a PR — the user merges when happy.
- Edit ONLY the target plan file. A round that touches anything else fails the
  mechanical gate and is reverted.
- A finding survives ONLY if a majority of its 3 verify lenses confirm it is a
  **real defect AND an edit is genuinely warranted**. Verifiers default to
  *refuted*.
- A round's edits are kept ONLY if the structural-integrity gate passes.
- The loop is bounded: 8 rounds hard max.

---

## Appendix A — Per-round Workflow script

Pass this verbatim as the `Workflow` tool's `script`, with
`args = { seen, round, reviewers, plan }`. It does CRITIQUE (parallel fan-out)
→ DEDUP (vs `seen` and within-round) → VERIFY (triple-lens majority) and returns
confirmed findings. It does **no** git/shell work and never edits the plan —
that stays in the main conversation.

```js
export const meta = {
  name: 'bulletproof-plan-round',
  description: 'One plan-hardening round: parallel multi-dimension critique, dedup, triple-lens adversarial verify; returns confirmed findings',
  phases: [
    { title: 'Critique' },
    { title: 'Verify' },
  ],
}

// args = { seen: string[], round: number, reviewers: [{area, agentType, prompt}], plan: string }
const seen = new Set(args?.seen || [])
const round = args?.round || 1
const reviewers = args?.reviewers || []
const plan = args?.plan || ''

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
        required: ['location', 'severity', 'title', 'detail', 'suggested_fix'],
        properties: {
          location: { type: 'string' },                 // e.g. "Step 4" or "Risks section"
          severity: { type: 'string', enum: ['CRITICAL', 'HIGH', 'MEDIUM', 'LOW'] },
          title: { type: 'string' },
          detail: { type: 'string' },
          suggested_fix: { type: 'string' },             // the concrete edit to make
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
  `${(f.location || '').trim().toLowerCase()}::${(f.title || '').trim().toLowerCase().slice(0, 80)}`

// ---- CRITIQUE: parallel fan-out (barrier — need all findings before dedup) ----
phase('Critique')
const batches = await parallel(
  reviewers.map((r) => () =>
    agent(
      `${r.prompt}\n\nThe plan under review is the file: ${plan}\nRead it before critiquing.`,
      { label: `critique:${r.area}`, phase: 'Critique', agentType: r.agentType, schema: FINDINGS_SCHEMA }
    )
  )
)

// ---- DEDUP: drop LOW noise + anything already in `seen` or duplicated this round ----
const fresh = []
const localSeen = new Set(seen)
for (const batch of batches.filter(Boolean)) {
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
    name: 'soundness',
    agentType: 'architect',
    framing: 'Judge ONLY whether this is a genuine flaw in the PLAN (a real gap, wrong dependency/order, or unsound step) — not a style nit.',
  },
  {
    name: 'executability',
    agentType: 'general-purpose',
    framing: 'Judge ONLY whether this would actually BLOCK or MISDIRECT a fresh agent executing the plan cold (missing context, command, path, or exit criteria).',
  },
  {
    name: 'grounding',
    agentType: 'code-explorer',
    framing: 'Read the ACTUAL repo and the plan. Judge ONLY whether the defect is real against reality — not hypothetical. Confirm referenced files/commands/assumptions.',
  },
]

const verified = await parallel(
  fresh.map((f) => () =>
    parallel(
      LENSES.map((lens) => () =>
        agent(
          `${lens.framing}\n\n` +
            `Plan file: ${plan}\n` +
            `Finding (${f.severity}) at ${f.location}\n` +
            `Title: ${f.title}\nDetail: ${f.detail}\nProposed edit: ${f.suggested_fix}\n\n` +
            `You are an INDEPENDENT verifier and have seen no other review. Read the plan (and repo if relevant) ` +
            `before deciding. Default to refuted (real=false, change_needed=false) if uncertain or if you cannot ` +
            `confirm the defect from the actual plan text. Set real=true only when you confirmed the defect, and ` +
            `change_needed=true only when an edit is genuinely warranted (not preference or wording).`,
          { label: `verify:${lens.name}:${f.location}`, phase: 'Verify', agentType: lens.agentType, schema: VERDICT_SCHEMA }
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

- **Same convergence engine as `bulletproof-code-loop`** — parallel fan-out
  (barrier for dedup), refute-by-default triple-lens verify, and `newSeenKeys`
  seeded with *rejected* findings too so the loop actually converges.
- **Different lenses.** Code's "does it reproduce at runtime" becomes
  "executability" (would it block a cold executor) and "grounding" (does the
  plan match the real repo). Soundness replaces correctness.
- **The GATE lives in the conversation, not here.** This script never edits the
  plan; structural-integrity gating and the `git checkout` revert are the main
  loop's job (Step 1.6) because they need git and the pre/post diff.
- `LOW` severity is dropped as nit noise; tighten to `MEDIUM`+ by editing the
  dedup filter if the user wants only material defects.
