# repo-analysis

A Claude Code skill that produces a structured **design briefing** for any pull request — anchored in a reusable map of the repo's architecture, logic flows, user journeys, and design concepts.

The skill is for *design comprehension*. It is distinct from:
- `/review` — correctness and code-review feedback.
- `/security-review` — vulnerabilities.

## Install

Drop the skill files into a directory Claude Code reads as a skill (e.g., a plugin under `~/.claude/plugins/...` or a project-local `.claude/skills/repo-analysis/` directory). Required files:

- `SKILL.md`
- `phase-a-prompts.md`
- `phase-b-prompts.md`
- `output-template.md`

## Usage

Invoke the skill with one of these `args` strings:

| args | Behaviour |
|---|---|
| `pr 142` | Fetch PR #142 (via `gh` or `git`) and brief it. |
| `branch feat/foo` | Diff `feat/foo` against the default branch and brief it. |
| *(empty)* | Brief the current uncommitted changes. |
| `repo-only` | Emit only the repo-comprehension artifact (no PR briefing). |
| `no-cache` (modifier) | Force regeneration of the comprehension artifact. |
| `out <path>` (modifier) | Also write the report to `<path>`. |

Every body section (not `## In a Nutshell`) carries `*Intuition: …*` italic sub-bullets under each item — a plain analogy or mental-model framing, no `file:line` anchors. Long lists (≥ 8 items) get one grouped intuition blockquote instead. See SKILL.md "Intuitive block" for the full rule.

Modifiers compose: `branch feat/foo no-cache out /tmp/brief.md`.

## How it works

Two phases:

1. **Phase A — Repo comprehension** runs four parallel `Explore` subagents (architecture / flows / journeys / design concepts) and writes the result to `.claude/repo-analysis/<base-sha>.md`. Cached and reused across PRs against the same base.
2. **Phase B — PR briefing** consumes the Phase A artifact plus the PR diff and produces the briefing (in a nutshell, PR summary, key design decisions, connections, impact, reviewer hot spots).

## Design and rationale

See `docs/superpowers/specs/2026-05-08-repo-analysis-skill-design.md` for the full design.
