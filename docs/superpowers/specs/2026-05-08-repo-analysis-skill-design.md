# Repo-Analysis Skill — Design Spec

**Date:** 2026-05-08
**Status:** Draft for review
**Repo:** `civitas-cerebrum/repo-analysis-skill`

## Problem

Pull-request review and onboarding both require understanding *how a change fits into the architecture*, *what design decisions were made*, and *what is impacted*. Diffs alone don't surface intent or connections; reviewers re-derive context per PR, and new contributors lack a map of the repo's logic flows. Existing review skills (`/review`, `/security-review`) target correctness and vulnerabilities — there is no skill focused on *design comprehension*.

## Goal

Produce, on demand, a structured **design briefing** for a pull request that:

1. Identifies the repo's architecture, principal logic flows, and user journeys (cached, reusable).
2. For a given PR, highlights key design decisions, connects changes to existing flows, and analyses impact.
3. Surfaces the parts of the change whose rationale is not obvious from the diff, so reviewers know what to scrutinize.

A reviewer should reach a working understanding of the PR's design intent in under two minutes of reading.

## Non-Goals

- Not a correctness, bug-finding, style, or security review (those exist as separate skills).
- Does not propose code changes; it explains the PR.
- Does not replace the PR description — it complements it with structural insight.
- No automatic invocation. Skill is user-triggered.

## Architecture

### Two-phase pipeline

**Phase A — Repo comprehension** (cacheable, reused across PRs against the same base commit):

- **Architecture map** — top-level structure, module boundaries, layering, framework conventions in use.
- **Logic flows** — end-to-end traces of dominant operations (e.g., request → handler → service → store).
- **User journeys** — principal entry points (HTTP routes, CLI commands, UI flows, event handlers) and their downstream effects.
- **Design-concept glossary** — domain terms and structural semantics that recur (e.g., "tenant", "command bus", "writer-side projection").

**Phase B — PR design briefing** (consumes Phase A):

- **One-line PR summary** — what the change fundamentally does, in plain language.
- **Key Design Decisions** — each decision + rationale (inferred from diff and recent commits) + plausible alternatives that were not taken.
- **Connections** — which Phase-A flows/journeys/concepts the change touches.
- **Impact Analysis** — blast radius across components, journeys, and external contracts (APIs, schemas, events).
- **Reviewer Hot Spots** — locations where rationale is not obvious from the diff and warrants reviewer attention.

### Execution model

- **Phase A** dispatches parallel `Agent` subagents (`subagent_type=Explore`) — one per concern (architecture, flows, journeys, concepts). Wall-clock cost is roughly that of one agent. Each agent reports a bounded-size summary; the skill stitches the four into the cached artifact.
- **Phase B** runs targeted exploration: only the files the diff touches plus their direct dependents. Single sequential pass; subagents only when the PR is large (>30 changed files).

### Caching

- Phase A output is written to `.claude/repo-analysis/<base-commit-sha>.md` in the analysed repo.
- Reused when a PR's base SHA matches a cached artifact.
- Invalidated on base-SHA change. Manual override via `--no-cache`.
- Cache is per-repo (not global) so that artifacts travel with the working tree.

## Inputs

The skill is invoked via the `Skill` tool with an `args` string. Recognised arg forms:

- **`pr <n>`** — fetch PR via `gh pr view <n>` (falls back to `git fetch origin pull/<n>/head` if `gh` is unavailable).
- **`branch <name>`** — diff the named branch against the repo's default branch.
- *(no args)* — use uncommitted changes in the working tree.
- **`repo-only`** (modifier) — skip Phase B and emit only the Phase A artifact (useful for onboarding).
- **`no-cache`** (modifier) — force Phase A regeneration even if a cached artifact exists for the base SHA.
- **`out <path>`** (modifier) — also write the report to `<path>` on disk.

Modifiers compose with input forms (e.g., `branch feat/foo no-cache out /tmp/report.md`).

## Output

A single markdown report.

- Returned inline as the skill's terminal text.
- Optionally written to a user-supplied path via the `out <path>` modifier.
- Sections are *scaled to PR size* — small PRs get short reports rather than boilerplate. Empty sections are omitted entirely; the skill does not pad.

### Output template (sections, in order)

1. **Repo Overview** *(from Phase A; abbreviated when cached and unchanged)*
2. **PR Summary** — one to two sentences.
3. **Key Design Decisions** — bulleted, each with rationale + alternatives.
4. **Connections** — bulleted mappings to Phase-A flows/journeys/concepts.
5. **Impact Analysis** — blast radius table or bulleted list.
6. **Reviewer Hot Spots** — explicit "look here" pointers with file:line references.

## Skill structure on disk

```
repo-analysis-skill/
├── SKILL.md                    # frontmatter + workflow; entry point
├── phase-a-prompts.md          # Explore-agent prompts for repo comprehension
├── phase-b-prompts.md          # Explore-agent prompts for PR analysis
├── output-template.md          # markdown report skeleton
├── docs/
│   └── superpowers/specs/
│       └── 2026-05-08-repo-analysis-skill-design.md   # this file
└── examples/
    └── small-pr-example.md     # worked example for self-verification
```

## Workflow inside SKILL.md

1. Resolve input (PR number / branch / uncommitted) → produce a diff and base SHA.
2. Check cache for Phase A artifact at `.claude/repo-analysis/<base-sha>.md`.
3. If absent or `--no-cache`: dispatch four parallel Explore agents using `phase-a-prompts.md`; assemble artifact; write to cache.
4. If `--repo-only`: emit Phase A artifact and exit.
5. Run Phase B against the diff + Phase A artifact using `phase-b-prompts.md`.
6. Render the combined report from `output-template.md`, dropping empty sections.
7. Print inline; if `--out` supplied, also write to disk.

## Boundaries with adjacent skills

| Skill | Focus | Overlap with this skill |
|---|---|---|
| `/review` | correctness, code-review feedback | none — different output |
| `/security-review` | vulnerabilities | none — different output |
| `superpowers:requesting-code-review` | review workflow orchestration | this skill is one of the things a reviewer might run; not part of orchestration |

## Success criteria

- A reviewer reading the briefing reaches a working mental model of the PR in under two minutes for PRs of <500 changed lines.
- Phase A artifact remains useful (no manual edit needed) for at least one week on a repo of moderate churn.
- Token cost on a typical 200-LOC PR with a cached Phase A is roughly the cost of one Explore-agent invocation.
- The "Reviewer Hot Spots" section, when non-empty, points to genuine non-obvious rationale rather than restating diff content. Validated by spot-checking on a handful of real PRs during implementation.

## Risks and mitigations

- **Phase A drift**: cached artifact becomes stale as the repo evolves. *Mitigation:* invalidate on base-SHA change; mark age in the artifact header.
- **Hallucinated rationale**: the skill could invent design decisions. *Mitigation:* every decision item must cite a file:line reference or a commit SHA; items without anchors are dropped.
- **Cost on large repos**: Phase A on huge monorepos may exceed budget. *Mitigation:* Explore-agent prompts include hard size budgets and "stop when you've seen enough" instructions; the artifact is summary-grade, not exhaustive.
- **Repo-only mode used for onboarding may overstate coverage**: callers may treat the artifact as comprehensive. *Mitigation:* the artifact header explicitly states it is a *map*, not documentation; lists known omissions.

## Open decisions deferred to implementation plan

- Skill name as it appears in `SKILL.md` frontmatter (e.g., `repo-analysis`, `pr-design-brief`) — chosen during plan stage with a brief naming check.
- Exact prompt text for the four Phase-A Explore agents — drafted during implementation with iteration on a real repo.
- Whether to embed a small graph (Graphviz) in the architecture-map section, or stay text-only — text-only by default, revisit after first real-world run.
- Behaviour when invoked outside a git repo — likely a clear error message; confirmed during implementation.
