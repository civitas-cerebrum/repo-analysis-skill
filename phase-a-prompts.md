# Phase A — Repo Comprehension Prompts

Phase A dispatches four `Agent` calls in parallel, all with `subagent_type=Explore`. Each prompt below is self-contained: copy it verbatim into the `prompt` field of the corresponding `Agent` invocation, substituting `{{REPO_ROOT}}` with the absolute path of the repo being analysed.

Each agent has a hard size budget. If the agent reports it cannot fit within budget, accept the truncated output and add a `*Coverage note:* <what was skipped>` line — do not retry with a larger budget.

---

## Agent 1 of 4 — Architecture

```
Map the architecture of the repo at {{REPO_ROOT}}. Report under 250 words.

Cover:
- Top-level structure: what each top-level directory contains, in one line each.
- Layering: which layers exist (e.g., transport → application → domain → infra) and whether the codebase enforces them.
- Module boundaries: where the seams are; what depends on what.
- Frameworks and libraries that shape the architecture (web framework, ORM, message bus, etc.) — name them and how they are used.
- One sentence on whether the structure is monolith / modular monolith / multi-package / monorepo.

Do NOT include: file-by-file inventories, line counts, code-style critique, recommendations.

Cite at least one `file:line` anchor per layer or module boundary so a reader can jump in.

Output a markdown section ready to drop under "**Architecture:**" in a larger document. No outer headings.
```

---

## Agent 2 of 4 — Logic Flows

```
Identify the 3–5 dominant logic flows in the repo at {{REPO_ROOT}}. Report under 300 words.

A "logic flow" is the *internal* traversal a request/command/event takes after it enters the system. Focus on what the system does between the entry point and the side effect, not on the entry point itself (User Journeys covers entry points). For example: given the entry point "POST /orders", the logic flow is "OrderController.create → OrderService.place → OrderRepository.save → OutboxPublisher → orders.placed event" — start at the first internal handler, not at the HTTP verb.

For each flow:
- Give it a short name (≤ 5 words).
- List the trace: 4–8 steps, each `Component.method` form when methods are obvious, otherwise `Component`.
- Cite at least one `file:line` anchor per flow so a reader can jump in.
- One sentence on the flow's purpose.

Pick flows by frequency / centrality, not novelty. The goal is to give a reviewer a map of what the system mostly does.

Do NOT include: surface-level descriptions (covered by User Journeys), architecture-layer commentary (covered by Architecture), or glossary terms (covered by Design Concepts).

Output a markdown section ready to drop under "**Principal logic flows:**" in a larger document. No outer headings.
```

---

## Agent 3 of 4 — User Journeys

```
Catalogue the principal user journeys / entry points in the repo at {{REPO_ROOT}}. Report under 250 words.

Entry points include: HTTP routes, CLI commands, message-queue consumers, scheduled jobs, UI screens, gRPC endpoints, public SDK surfaces — whichever this repo has.

For each significant entry point:
- Name (e.g., "POST /orders", "civctl plan apply").
- Who triggers it (end user, internal service, scheduler, etc.).
- Downstream effects (one line: what changes in the world when this fires).
- A `file:line` anchor for where it is registered.

Group by surface type. Skip trivial ones (health checks, debug endpoints).

If a surface type does not exist in this repo, omit it — do not pad.

Do NOT include internal call traces (covered by Logic Flows). For each entry point, describe the surface and the externally observable effect — not the internal sequence.

Output a markdown section ready to drop under "**User journeys:**" in a larger document. No outer headings.
```

---

## Agent 4 of 4 — Design Concepts Glossary

```
Build a glossary of recurring design concepts in the repo at {{REPO_ROOT}}. Report under 200 words.

A "design concept" is a domain or structural term with non-obvious meaning that a new contributor needs to know to read the code. Examples: "tenant", "command bus", "outbox", "writer-side projection", "policy", "envelope".

For each term:
- The term in **bold**.
- One sentence defining it as it is used in *this* repo (not the textbook definition).
- One `file:line` anchor where the term is canonically defined or used.

Aim for 6–12 terms. Skip well-known programming concepts (class, function, repository pattern). Skip terms that are only mentioned once.

If the repo has fewer than 6 non-obvious terms, list only what exists — do not pad.

Output a markdown section ready to drop under "**Design concepts:**" in a larger document. No outer headings.
```

---

## Stitching

After all four agents return, SKILL.md assembles the Phase A artifact in this order:

Substitute each `<Agent N output>` placeholder below with the corresponding agent's prose. The agent's output is plain markdown content (no headings); the `## ` heading shown is supplied here at stitch time.

```
# Repo Comprehension — <repo name> @ <base-sha>
*Generated <date>. This is a map, not documentation; coverage is summary-grade.*

## Architecture
<Agent 1 output>

## Principal logic flows
<Agent 2 output>

## User journeys
<Agent 3 output>

## Design concepts
<Agent 4 output>
```

The artifact is written to `<repo-root>/.claude/repo-analysis/<base-sha>.md`.
