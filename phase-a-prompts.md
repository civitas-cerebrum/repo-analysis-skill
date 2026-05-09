# Phase A — Repo Comprehension Prompts

Phase A dispatches four `Agent` calls in parallel, all with `subagent_type=Explore`. Each prompt below is self-contained: copy it verbatim into the `prompt` field of the corresponding `Agent` invocation, substituting `{{REPO_ROOT}}` with the absolute path of the repo being analysed, `{{SHAPE_NOTE}}` with the shape note produced in SKILL.md step 2.5, and `{{INTUITIVE_BLOCK}}` with the intuitive block from SKILL.md "Intuitive block".

Each agent has a hard size budget. If the agent reports it cannot fit within budget, accept the truncated output and add a `*Coverage note:* <what was skipped>` line — do not retry with a larger budget.

## Files-explored trailer (mandatory for every agent)

Every Phase A prompt below ends with a non-negotiable instruction to emit a `<files-explored>...</files-explored>` block AFTER the section content. The block lists every file the agent actually Read while producing its section, one repo-relative path per line, deduplicated. The parent skill strips this block before stitching the artifact and uses it to populate the read-manifest sidecar that the `phase-a-axis-coverage-gate.sh` hook validates. Agents that skip a first-class axis entirely will be caught by the gate and the artifact write will be denied — this is the anti-assumption guarantee. Underreporting (claiming you didn't read what you did read) silently passes; overreporting (claiming you read what you didn't) is dishonest and prohibited.

## Why the shape note matters

The four prompts default to service-shaped vocabulary (controllers, ORMs, message buses) because that's the modal repo. But many repos aren't services: SDKs/libraries, CLIs, **Claude Code skill suites with hook gates**, MCP servers, build toolchains, agent harnesses, monorepos containing several of the above. Without an upfront shape signal, agents reduce non-service axes (e.g., `skills/`, `hooks/`, `agents/`, `prompts/`, `.claude/`) to one-line inventory entries and miss the actual product. The `{{SHAPE_NOTE}}` block tells each agent which top-level axes are first-class for *this* repo and must get dedicated treatment.

---

## Agent 1 of 4 — Architecture

```
Map the architecture of the repo at {{REPO_ROOT}}. Report under 300 words.

## Repo shape (already detected)
{{SHAPE_NOTE}}

Cover:
- Top-level structure: what each top-level directory contains, in one line each.
- Layering: which layers exist (e.g., transport → application → domain → infra) and whether the codebase enforces them.
- Module boundaries: where the seams are; what depends on what.
- Frameworks and libraries that shape the architecture — cast widely. Name web frameworks/ORMs/message buses for services; build/test/runtime libraries for SDKs; **agentic harnesses (Claude Code skill suites, hooks/tool-call gates, MCP servers, agent SDKs) when present** — and describe their role.
- One sentence on shape: monolith / modular monolith / multi-package / monorepo / **library / CLI / agent harness / hybrid (e.g., a runtime library that also ships an agent harness for consumers)**.

**First-class axes beyond `src/`:** Any top-level directory called out as architecturally significant in the shape note above gets its own paragraph in the Module Boundaries section — not a one-line inventory entry. This includes, when present: `skills/`, `hooks/`, `agents/`, `prompts/`, `.claude/`, `mcp/`, `pipelines/`, plus pipeline/workflow-named dirs. The same applies to `docker-compose.yml`/`Dockerfile` when they define test infrastructure rather than deployment.

Do NOT include: file-by-file inventories, line counts, code-style critique, recommendations.

Cite at least one `file:line` anchor per layer or module boundary so a reader can jump in.

Output a markdown section ready to drop under "**Architecture:**" in a larger document. No outer headings.

{{INTUITIVE_BLOCK}}

**Required trailer (the parent strips this; do NOT skip it).** After your section content, append exactly:

<files-explored>
path/relative/to/repo/file1
path/relative/to/repo/file2
...
</files-explored>

List every repo-relative path you Read while producing the section above, deduplicated. Do NOT list files you didn't actually Read (overreporting is dishonest). Underreporting will cause the artifact write to be denied if it leaves any first-class axis with zero reads.
```

---

## Agent 2 of 4 — Logic Flows

```
Identify the 3–5 dominant logic flows in the repo at {{REPO_ROOT}}. Report under 300 words.

## Repo shape (already detected)
{{SHAPE_NOTE}}

A "logic flow" is the *internal* traversal that follows an entry point — a request, command, event, **skill invocation, or hook fire**. Focus on what the system does between the entry point and the side effect, not on the entry point itself (User Journeys covers entry points).

Pick examples appropriate to the repo's shape:
- **Service repo:** "POST /orders → OrderController.create → OrderService.place → OrderRepository.save → OutboxPublisher → orders.placed event" — start at the first internal handler.
- **Agent harness / skill suite:** "user invokes /onboarding → cascade detector classifies level → journey-mapping subagent → coverage-expansion orchestrator → bug-discovery probes → work-summary-deck" — treat parent-skill-to-subagent dispatch as a flow when orchestration is the primary work product.
- **Tool-call gate system:** "tool call → matching hook (PreToolUse) → guard logic → allow / deny / transform" — name representative gates.
- **Library:** the canonical user call path through the public API down to the lowest-level primitive.

For each flow:
- Give it a short name (≤ 5 words).
- List the trace: 4–8 steps, each `Component.method` form when methods are obvious, otherwise `Component` or skill/hook name.
- Cite at least one `file:line` anchor per flow so a reader can jump in.
- One sentence on the flow's purpose.

Pick flows by frequency / centrality, not novelty. If the repo's primary product is agent automation, orchestration flows ARE the dominant flows — don't relegate them to Design Concepts.

Do NOT include: surface-level descriptions (covered by User Journeys), architecture-layer commentary (covered by Architecture), or glossary terms (covered by Design Concepts).

Output a markdown section ready to drop under "**Principal logic flows:**" in a larger document. No outer headings.

{{INTUITIVE_BLOCK}}

**Required trailer (the parent strips this; do NOT skip it).** After your section content, append exactly:

<files-explored>
path/relative/to/repo/file1
path/relative/to/repo/file2
...
</files-explored>

List every repo-relative path you Read while producing the section above, deduplicated. Do NOT list files you didn't actually Read. Underreporting will cause the artifact write to be denied if any first-class axis ends up with zero reads.
```

---

## Agent 3 of 4 — User Journeys

```
Catalogue the principal user journeys / entry points in the repo at {{REPO_ROOT}}. Report under 300 words.

## Repo shape (already detected)
{{SHAPE_NOTE}}

Entry points include any externally-triggered surface this repo exposes:
- HTTP routes, gRPC endpoints, GraphQL operations
- CLI commands, TUI surfaces
- Message-queue consumers, scheduled jobs, event handlers
- UI screens / views
- Public SDK / library surfaces (exported functions, classes, fixtures)
- **Claude Code skill invocations** (user-typed `/skill-name` or auto-routed by parent skill)
- **Hook fires** (PreToolUse, PostToolUse, SessionStart, etc.) — when hooks are first-class user-visible behaviour
- **MCP tool registrations** — when the repo exposes tools to other agents
- **Agent dispatch surfaces** — when the repo exposes itself as a callable subagent

For each significant entry point:
- Name (e.g., "POST /orders", "civctl plan apply", "/onboarding skill", "PreToolUse:Bash hook `commit-message-gate`").
- Who triggers it (end user, internal service, scheduler, parent skill, agent runtime, etc.).
- Downstream effects (one line: what changes in the world when this fires).
- A `file:line` anchor for where it is registered (route table, command registry, `SKILL.md` frontmatter, hook script, etc.).

Group by surface type. For Claude Code skill repos, list every user-facing skill — they are entry points equal to HTTP routes for service repos. Skip trivial ones (health checks, debug endpoints).

If a surface type does not exist in this repo, omit it — do not pad.

Do NOT include internal call traces (covered by Logic Flows). For each entry point, describe the surface and the externally observable effect — not the internal sequence.

Output a markdown section ready to drop under "**User journeys:**" in a larger document. No outer headings.

{{INTUITIVE_BLOCK}}

**Required trailer (the parent strips this; do NOT skip it).** After your section content, append exactly:

<files-explored>
path/relative/to/repo/file1
path/relative/to/repo/file2
...
</files-explored>

List every repo-relative path you Read while producing the section above, deduplicated. Do NOT list files you didn't actually Read. Underreporting will cause the artifact write to be denied if any first-class axis ends up with zero reads.
```

---

## Agent 4 of 4 — Design Concepts Glossary

```
Build a glossary of recurring design concepts in the repo at {{REPO_ROOT}}. Report under 250 words.

## Repo shape (already detected)
{{SHAPE_NOTE}}

A "design concept" is a domain or structural term with non-obvious meaning that a new contributor needs to know to read the code. Examples by repo shape:
- **Domain/service:** "tenant", "command bus", "outbox", "writer-side projection", "policy", "envelope".
- **Agent harness / skill suite:** "**sentinel**" (marker comment in generated files, e.g. `<!-- skill:generated -->`, that prevents accidental hand-editing), "**phase gate**" (workflow stage transition guard), "**evidence bundle**" (immutable artifact set from one run), "**cascade detector**" (level-based bootstrap routing), "**coverage ledger / state file**" (resumable workflow state file, often `*-state.json`), "**subagent dispatch discipline**" (rules about who can call which skill), "**return schema**" (standard payload shape from subagents), "**handover artifact**" (cross-PR or cross-session continuity file).
- **Tool-call gate system:** "**guard**" (PreToolUse hook that allows/denies), "**sentinel**" (line-1 marker preserved across edits), "**ratchet**" (gate that only loosens after passing a test, never tightens silently).
- **Build/release toolchain:** "**postinstall wiring**" (auto-installation of consumer-side config), "**publish artifact**" (shipped npm files vs source-only).

For each term:
- The term in **bold**.
- One sentence defining it as it is used in *this* repo (not the textbook definition).
- One `file:line` anchor where the term is canonically defined or used.

Aim for 6–12 terms. Skip well-known programming concepts (class, function, repository pattern). Skip terms that are only mentioned once. Pick examples from the lists above only when the repo actually uses them — don't invent terms.

If the repo has fewer than 6 non-obvious terms, list only what exists — do not pad.

Output a markdown section ready to drop under "**Design concepts:**" in a larger document. No outer headings.

{{INTUITIVE_BLOCK}}

**Required trailer (the parent strips this; do NOT skip it).** After your section content, append exactly:

<files-explored>
path/relative/to/repo/file1
path/relative/to/repo/file2
...
</files-explored>

List every repo-relative path you Read while producing the section above, deduplicated. Do NOT list files you didn't actually Read. Underreporting will cause the artifact write to be denied if any first-class axis ends up with zero reads.
```

---

## Stitching

After all four agents return, SKILL.md assembles the Phase A artifact in this order:

Substitute each `<Agent N output>` placeholder below with the corresponding agent's prose. The agent's output is plain markdown content (no headings); the `## ` heading shown is supplied here at stitch time.

The orchestrator (NOT one of the four agents) writes the `## In a Nutshell` block AFTER reading all four agent outputs — it is a synthesis of them, not a fifth agent. 3–5 bullets, ≤ 80 words: shape (one phrase from the shape note), the dominant flow or journey by name, the defining design concept, and one "where to look first" pointer. No `file:line` anchors in the nutshell; the four sections carry them. Skip the nutshell only if the four sections together are under ~150 words (very small repos).

```
# Repo Comprehension — <repo name> @ <base-sha>
*Generated <date>. This is a map, not documentation; coverage is summary-grade.*

## In a Nutshell
<orchestrator-written, 3–5 bullets, ≤ 80 words>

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
