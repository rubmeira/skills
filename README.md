# skills

Claude Code skills.

| Skill | What it does |
| --- | --- |
| [`branch-review`](skills/branch-review/SKILL.md) | Pre-PR review of a whole branch against its base: eight review lenses walked by one subagent in one pass, with findings state kept outside the repo so re-runs report what was fixed, still open, regressed, or new. |
| [`branch-review-loop`](skills/branch-review-loop/SKILL.md) | Runs `branch-review`, fixes the findings, and re-runs the review until the verdict is Ready or a stop condition hits (iteration cap, no progress, regression thrash, or a decision only the user can make). Requires `branch-review`. |

## Install

Copy a skill directory into `~/.claude/skills/`:

```bash
git clone https://github.com/rubmeira/skills.git
cp -R skills/skills/branch-review skills/skills/branch-review-loop ~/.claude/skills/
```

Then invoke it with `/branch-review` (optionally followed by a base ref and a free-text steer).

`branch-review` needs `git` and `python3`. Its state lives under
`${BRANCH_REVIEW_HOME:-${XDG_STATE_HOME:-~/.local/state}/branch-review}`.
