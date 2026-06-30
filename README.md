# ai-toolbox

Personal collection of [Claude Code](https://claude.com/claude-code) skills I've
built. Each skill is a self-contained `SKILL.md` that Claude Code auto-discovers
and invokes when its trigger conditions are met.

## Skills

| Skill | What it does |
|-------|--------------|
| [`bulletproof-code-loop`](skills/bulletproof-code-loop/SKILL.md) | Autonomous review→verify→fix loop that hardens a repo's **code** until findings dry up. Parallel multi-dimension review + triple-lens adversarial verify, gated by build/tests, committed per round. |
| [`bulletproof-plan-loop`](skills/bulletproof-plan-loop/SKILL.md) | The plan-document sibling: critique→verify→fix loop that hardens a **blueprint / implementation plan / PRD** until it's bulletproof, gated by a structural-integrity check. |

Both use a **hybrid architecture** — the conversation drives branch safety, fixes,
gating, commits, and round control, while the built-in `Workflow` harness runs the
parallel review/critique and adversarial verification each round. They share one
convergence engine (dedup against a `seen` set, refute-by-default triple-lens
majority verify) and the same stop conditions:

- **BULLETPROOF** — 2 consecutive rounds with zero confirmed findings, or
- **BACKSTOP** — 8 rounds max.

Neither commits to the default branch, and neither pushes or merges — they hand a
branch back to you for review.

## Install

These are user-level Claude Code skills. Drop them into `~/.claude/skills/` so
Claude Code discovers them on its next session.

```bash
# Clone, then run the installer (symlinks each skill into ~/.claude/skills)
git clone git@github.com:lateefaf/ai-toolbox.git
cd ai-toolbox
./install.sh
```

`install.sh` symlinks (default) so updates from `git pull` flow through
automatically. Pass `--copy` to copy the files instead of symlinking.

To install manually:

```bash
ln -s "$PWD/skills/bulletproof-code-loop" ~/.claude/skills/bulletproof-code-loop
ln -s "$PWD/skills/bulletproof-plan-loop" ~/.claude/skills/bulletproof-plan-loop
```

Verify Claude Code sees them: start a session and the skills appear in the
available-skills list, invokable as `/bulletproof-code-loop` and
`/bulletproof-plan-loop`.

## Layout

```
ai-toolbox/
├── README.md
├── LICENSE
├── install.sh
└── skills/
    ├── bulletproof-code-loop/SKILL.md
    └── bulletproof-plan-loop/SKILL.md
```

## License

[MIT](LICENSE)
