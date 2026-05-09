---
name: repo-analysis
description: Use when reviewing a pull request or onboarding to a repo and you need a structured "design briefing" — what was decided, how it connects to existing flows, and what is impacted. Distinct from /review (correctness) and /security-review (vulnerabilities); this skill is about design comprehension. Trigger phrases include "explain this PR", "review the design of this PR", "what does this PR change architecturally", "give me a tour of this repo", "onboard me to this codebase".
---

# Repo Analysis Skill

Produces a structured **design briefing** for a pull request, anchored in a reusable map of the repo's architecture, flows, journeys, and design concepts.

## When to use

- Reviewing a PR and you want to understand the *design intent* fast.
- Onboarding to an unfamiliar repo (use `repo-only` mode).
- Considering an approach in a PR and want a connections / impact map.

## When NOT to use

- You want a correctness or bug-finding review → use `/review`.
- You want a vulnerability review → use `/security-review`.
- You want code-style feedback → not what this skill does.

## Inputs (skill `args` string)

Input forms (one of):

- `pr <n>` — fetch PR via `gh pr view <n>` (fallback: `git fetch origin pull/<n>/head`).
- `branch <name>` — diff `<name>` against the repo's default branch.
- *(no args)* — analyse uncommitted changes in the working tree.

Modifiers (any combination, in any order):

- `repo-only` — emit only the Phase A artifact; skip the PR briefing.
- `no-cache` — force regeneration of Phase A (and any addressed deep dives) even if a cached artifact exists.
- `out <path>` — also write the report to `<path>`.
- `deep-dive` — after Phase A (and Phase B if applicable), run a deep-dive agent for **every** stream/axis identified in Phase A, capped at 8.
- `deep-dive <stream-slug>` — run a deep-dive agent for one named stream/axis. The slug matches a Phase A stream name (kebab-cased) or an architectural axis (e.g., `skills-orchestration`, `coverage-expansion-loop`, `element-resolution-path`).
- `deep-dive --files` — file-by-file (or hunk-by-hunk for large files) walkthrough of a diff. Requires `pr <n>`, `branch <name>`, or uncommitted-diff input. Mutually exclusive with the other deep-dive forms in one invocation.

Examples:
- `pr 142`
- `branch feat/billing-redesign no-cache`
- `repo-only out /tmp/repo-map.md`
- `repo-only deep-dive` — Phase A overview, then a deep dive of every stream
- `repo-only deep-dive coverage-expansion-loop` — overview + one focused deep dive
- `pr 142 deep-dive --files` — PR briefing + file-by-file walk of the diff
- *(empty)* — analyse current uncommitted changes.

## Workflow

1. **Resolve input → diff + base SHA + repo root.**
   - If outside a git repo: print `repo-analysis: not a git repository — aborting.` and exit.
   - `pr <n>`: try `gh pr view <n> --json baseRefOid,headRefOid,title,body,files`; if `gh` unavailable, fall back to `git fetch origin pull/<n>/head` and use `git merge-base` against the default branch.
   - `branch <name>`: base SHA = `git merge-base origin/<default-branch> <name>`; diff = `git diff <base>..<name>`.
   - No args: base SHA = `git rev-parse HEAD`; diff = `git diff HEAD`.

2. **Check Phase A cache.**
   - Path: `<repo-root>/.claude/repo-analysis/<base-sha>.md`.
   - If present and `no-cache` not set: load it. If the loaded file is empty or missing the `## Architecture` heading, treat it as a cache miss and continue to step 2.5. Otherwise:
     - **Sidecar backfill:** if `.shape-note-<base-sha>.json` is missing alongside the artifact (e.g., the cache predates sidecar persistence), run step 2.5 to re-derive and persist the sidecar. Do NOT re-run Phase A — the cached artifact remains valid. Then skip to step 4.
     - Otherwise skip to step 4.
   - Else: continue to step 2.5.

2.5. **Detect repo shape (always, on cache miss only).**
   - Run `ls -la <repo-root>` and inspect top-level entries.
   - Inspect manifest signals: `package.json` (`files`, `bin`, `main`, dependencies), `pyproject.toml`, `go.mod`, `Cargo.toml`, `Gemfile`, `composer.json` — whichever is present.
   - Classify shape into one or more of: **service**, **library/SDK**, **CLI**, **agent harness / Claude Code skill suite**, **MCP server**, **tool-call gate system**, **build/release toolchain**, **monorepo**, **hybrid**.
   - Identify **first-class axes**: any top-level dir among `src/`, `lib/`, `app/`, `pkg/`, `cmd/`, `internal/`, `skills/`, `hooks/`, `agents/`, `prompts/`, `.claude/`, `mcp/`, `pipelines/`, plus any custom name appearing in the published `files` field. Note when `docker-compose.yml` defines test infrastructure (heuristic: image names suggest a test app, not a deployment artifact).
   - Produce a 4–8 line **shape note** containing: shape classification, list of first-class axes (one phrase each), key manifest signals (e.g., "ships skills via npm `files`"), and any test-infra docker-compose. This shape note is substituted into all four Phase A prompts as `{{SHAPE_NOTE}}`.
   - If the repo is empty or unrecognizable: emit `"repo shape: not enough signal — proceed without first-class axes."` as the shape note and continue.
   - **Persist a JSON sidecar** at `<repo-root>/.claude/repo-analysis/.shape-note-<base-sha>.json` with schema `{"axes": ["src/", "skills/", ...]}`. The axis list must contain every first-class axis path (directories end with `/`; single-file axes like `docker-compose.yml` or `scripts/postinstall.js` are listed without trailing slash). The `phase-a-axis-coverage-gate.sh` hook reads this in step 3.6.

3. **Run Phase A.**
   - Read `phase-a-prompts.md` for the four prompts.
   - Dispatch four `Agent` calls in **parallel** (single message, four tool-use blocks), each with `subagent_type=Explore`, substituting `{{REPO_ROOT}}` with the repo root, `{{SHAPE_NOTE}}` with the shape note from step 2.5, and `{{INTUITIVE_BLOCK}}` with the intuitive block (see **Intuitive block** below).
   - Each agent's prompt requires a `<files-explored>...</files-explored>` trailer (one path per line, repo-relative). Strip the trailer from each agent's output before stitching the artifact body — the trailer is for accountability, not the report.
   - Stitch the four section bodies into the artifact format documented at the bottom of `phase-a-prompts.md`.
   - **Prepend a `## In a Nutshell` block** (3–5 bullets, ≤ 80 words) before the four sections, synthesised by the orchestrator from the agent outputs — shape + dominant flow/journey + defining concept + one "where to look first" pointer. No `file:line` anchors in the nutshell. Skip when the four sections together are under ~150 words.

3.5. **Soft coverage check (advisory).**
   - Re-list the first-class axes from step 2.5. For each, search the four agent outputs for at least one mention by name.
   - Any axis with zero mentions → append `*Uncovered axes (text):* <comma-separated list>` to the artifact (after the four sections). This is for human awareness; the hard gate is step 3.6.

3.6. **Hard axis-coverage gate (write-time).**
   - Accumulate every path from every agent's `<files-explored>` trailer (deduplicated). Write `<repo-root>/.claude/repo-analysis/.read-manifest-<base-sha>.json` with schema `{"reads": ["src/index.ts", ...]}`.
   - Then attempt to write the artifact to `<repo-root>/.claude/repo-analysis/<base-sha>.md`. If the `phase-a-axis-coverage-gate.sh` hook is registered in `~/.claude/settings.json` under `PreToolUse:Write`, it will validate that every axis in `.shape-note-<base-sha>.json` is matched by at least one entry in `.read-manifest-<base-sha>.json`. On hook deny:
     - Read the diagnostic (lists the missing axes).
     - Dispatch one focused Explore agent per missing axis to read at least one file inside it (the agent's own prompt should be: "Read 1–3 of the most important files under `<axis>/` in `<repo-root>` and return a `<files-explored>` block listing them, plus one paragraph summarising what you found"). Append their paths to the manifest. Re-attempt the write.
     - Cap follow-up rounds at 2. If the gate still denies after that, abort with the diagnostic — do not write the artifact under-covered.
   - If the hook is NOT registered, perform the equivalent check yourself: read both sidecars, verify every axis has at least one read, and abort with the same diagnostic if any axis is uncovered.
   - Ensure `<repo-root>/.claude/repo-analysis/` is ignored by git. If `.gitignore` does not exist, create it. If it exists but lacks an entry covering this path, append `.claude/repo-analysis/` (single line). Do not commit `.gitignore` changes on the user's behalf.

4. **If `repo-only` and no `deep-dive`: print the Phase A artifact and stop.** If `deep-dive` is also set, jump to step 8. Otherwise continue to Phase B.

5. **Run Phase B.**
   - If diff has > 30 changed files: dispatch the large-PR slice-and-synthesise flow from `phase-b-prompts.md`. Slice by top-level directory, cap at 4 slices.
   - Otherwise: single `Agent` call with the briefing prompt from `phase-b-prompts.md`. Inputs: Phase A artifact, PR meta (title + body, or "n/a"), full diff.
   - Substitute `{{INTUITIVE_BLOCK}}` in the briefing prompt (and in the large-PR synthesis prompt) with the intuitive block (see **Intuitive block** below).

6. **Render the combined report** following `output-template.md`.
   - The PR-briefing `## In a Nutshell` (produced by Phase B) goes FIRST, immediately after the metadata blockquote and BEFORE `## Repo Overview`. Do not surface the Phase A artifact's own nutshell here — the briefing's nutshell supersedes it for PR mode (the Phase A nutshell is preserved on disk in the cached artifact).
   - Then prepend the Phase A artifact under `## Repo Overview`. Include all four Phase A subsections (Architecture, Principal logic flows, User journeys, Design concepts), each capped at ≤ 150 words — do NOT paste the full artifact verbatim.
   - Drop empty sections entirely. No "*N/A*" placeholders.

7. **Emit.**
   - Print the report inline as the skill's terminal text.
   - If `out <path>` modifier present: also write to `<path>`.
   - If `deep-dive` modifier present, continue to step 8.

8. **Phase C — deep dive (only if `deep-dive` modifier present). Fleet pipeline.**

   Phase C is the rigorous-discovery mode: every file in scope is Read by exactly one agent, findings are spilled to summary files (not orchestrator context), and the synthesis output is gated on full coverage. The pipeline is hook-enforced.

   8.1. **Determine scope and slug.**
   - `deep-dive --files`: file-walk over the diff. Requires `pr` / `branch` / uncommitted-diff input — abort with `repo-analysis: deep-dive --files requires a diff input` if used with `repo-only`. This variant does NOT use the fleet; jump to step 8.7.
   - `deep-dive <slug>`: scoped. Slug-normalise Phase A's stream/axis names (lowercase, `-` for spaces and slashes). Resolve slug to one or more repo-relative paths: prefer the matching first-class axis path from `.shape-note-<sha>.json` if the slug matches an axis; otherwise infer from Phase A's "Principal logic flows" entry (the orchestrator picks the dominant directory). If slug matches none, print the available slugs and stop Phase C (do not error out the whole run).
   - `deep-dive` alone: full-repo scope. Slug = `full`. Scope paths = empty (whole repo).

   8.2. **Cache lookup.**
   - Check `<repo-root>/.claude/repo-analysis/deep-dive/<base-sha>__<slug>.md`. If present and `no-cache` not set, load and emit it; skip the remaining sub-steps for this slug.

   8.3. **Build the fleet plan.**
   - Run `python3 <skill-dir>/scripts/plan-fleet.py --repo-root <repo-root> [--scope <path>...] --out <repo-root>/.claude/repo-analysis/.fleet-plan-<sha>__<slug>.json`. Pass `--scope` once per resolved scope path; omit for full mode.
   - The plan reports total bytes, total files (after filtering), and the per-agent manifest. If `totalFiles == 0` after filtering, abort Phase C for this slug with `repo-analysis: deep-dive scope is empty after filters`.
   - Create the agent summary directory: `<repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>/`.

   8.4. **Dispatch fleet agents in parallel.**
   - For each agent in the plan, dispatch one `Agent` call with `subagent_type=general-purpose` using the **fleet-agent prompt** from `phase-c-prompts.md`. (Explore cannot Write — fleet agents must Write a summary file before returning.) Substitute:
     - `{{REPO_ROOT}}` — repo root
     - `{{AGENT_ID}}` — `agent-1`, `agent-2`, ...
     - `{{AGENT_MANIFEST}}` — newline-separated repo-relative paths from the plan's `agents[i].files`
     - `{{SUMMARY_PATH}}` — `<repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>/agent-<i>.md`
     - `{{SCOPE_LABEL}}` — slug (or "full repo")
     - `{{PHASE_A_REFERENCE}}` — relevant Phase A snippet for the slug (or the full Phase A artifact for full-repo mode)
   - The prompt MUST contain the literal token `FLEET_AGENT_TASK_v1` (already in the template) — that's how the spillover gate recognises fleet dispatches.
   - Dispatch all agents in **one message with parallel tool-use blocks**.
   - Each agent's return must be a pointer envelope. The `deep-dive-spillover-gate.sh` PostToolUse:Agent hook denies any inline-findings return. If an agent returns malformed, redispatch with explicit instruction to follow the envelope shape; cap at 2 redispatches per agent.

   8.5. **Dispatch the synthesis agent.**
   - One `Agent` call with `subagent_type=general-purpose` using the **synthesis prompt** from `phase-c-prompts.md`. (Explore cannot Write — synthesis must Write the deep-dive output.) Substitute:
     - `{{REPO_ROOT}}`, `{{SCOPE_LABEL}}`, `{{PHASE_A_REFERENCE}}` — as above
     - `{{PLAN_PATH}}` — the fleet plan path
     - `{{AGENT_SUMMARY_PATHS}}` — newline-separated absolute paths to all `agent-<n>.md` files
     - `{{SYNTHESIS_OUTPUT_PATH}}` — `<repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>.md`
     - `{{INTUITIVE_BLOCK}}` — the intuitive block (see **Intuitive block** below).

   8.6. **Hook-enforced write of the synthesis.**
   - The synthesis agent writes to `{{SYNTHESIS_OUTPUT_PATH}}`. The `deep-dive-fleet-coverage-gate.sh` PreToolUse:Write hook validates that every file in the fleet plan appears in some agent summary's `<files-read>` block before allowing the write.
   - Only the synthesis output write at `<sha>__<slug>.md` is gated. Edits to the per-agent summary files (`<sha>__<slug>/agent-<n>.md`) are NOT gated by any hook — if a synthesis agent reports an "edit denied" on a summary file, that's a tool-precondition error (e.g., `Edit` requires a prior `Read`), not a hook denial.
   - If the gate denies: read the diagnostic (it lists missing files). For each missing file, identify the responsible agent (the one whose manifest includes it) and redispatch that agent with an explicit "you missed these files" prefix. Cap follow-up rounds at 2.
   - On success, Read the synthesis output file and emit it inline to the user.

   8.7. **`--files` variant (diff walk).**
   - For diffs with ≤ 20 changed files: one `Agent` call using the `file-walk-prompt` from `phase-c-prompts.md`. Substitute `{{FILE_GROUP}}` with the full file list and `{{PHASE_A_REFERENCE}}`.
   - For diffs with > 20 changed files: group by top-level directory, cap at 6 groups, dispatch one agent per group in parallel. Stitch outputs as separate `## Deep dive — files (<group name>)` sections.
   - File-walk does NOT go through the fleet hooks; it produces inline output that the orchestrator stitches directly. This is intentional — the diff IS the manifest.

   8.8. **Emit.**
   - Print each `## Deep dive — <slug>` section inline. The synthesis output is already on disk; the per-agent summaries are kept as the audit trail.
   - If `out <path>` is set, append the combined deep-dive output to the same out file.

## Operating principles

- **Anchor everything.** Every key design decision must cite a `file:line` reference or commit SHA. The Phase B prompt enforces this; trust it.
- **Don't pad.** A small PR gets a small report. Empty sections are omitted, not filled with "*nothing notable*".
- **Phase A is summary-grade.** It is a map, not documentation. Mark its age (date + base SHA) when reusing from cache.
- **Cache invalidation is automatic on base-SHA change.** Manual invalidation only via `no-cache`.
- **Parallel agents save wall-clock time, not work.** Phase A's four agents run in parallel because they look at orthogonal concerns; do not serialise them.

## Intuitive block

The orchestrator always substitutes `{{INTUITIVE_BLOCK}}` (in each Phase A agent prompt, the Phase B briefing prompt and large-PR synthesis prompt, and the Phase C synthesis prompt) with the block below. The block is canonical here — do not duplicate its text into the prompt files.

````
## Intuitive mode (also requested)

Under each item in your section, emit a `*Intuition: <≤15 words>.*` italic sub-bullet — a plain analogy or mental-model framing, not a paraphrase of the item. No `file:line` anchors in intuitions (the body carries them).

If your section produces a list of ≥ 8 items, emit ONE grouped intuition blockquote at the end of the section instead of per-item lines:

> *Intuition — <one-phrase grouping principle>:*
> - *<group label>: <≤12 words>.*
> - *<group label>: <≤12 words>.*

Never emit intuitions under any `## In a Nutshell` section — it is already a synthesis.
````

## Files in this skill

- `SKILL.md` — this file.
- `phase-a-prompts.md` — the four Explore prompts for repo comprehension; consumes a shape note; each prompt requires a `<files-explored>` trailer.
- `phase-b-prompts.md` — the briefing prompt and large-PR synthesis.
- `phase-c-prompts.md` — deep-dive prompts: fleet-agent prompt + synthesis prompt for the rigorous-discovery pipeline, plus file-walk prompt for `--files` mode.
- `output-template.md` — the report skeleton.
- `scripts/plan-fleet.py` — censuses files in scope (via `git ls-files`, with read-worthiness filters), bin-packs by size into N agents (default cap 8), writes a fleet plan JSON.
- `hooks/install.sh` — registers all three hooks in `~/.claude/settings.json` (idempotent; pass `--uninstall` to remove).
- `hooks/phase-a-axis-coverage-gate.sh` — PreToolUse:Write gate. Denies Phase A artifact write unless every first-class axis in `.shape-note-<sha>.json` is matched by some entry in `.read-manifest-<sha>.json`.
- `hooks/deep-dive-spillover-gate.sh` — PostToolUse:Agent gate. Denies fleet-agent returns that include inline findings instead of a `<summary-pointer>` envelope. Activated only by the `FLEET_AGENT_TASK_v1` marker in the dispatched prompt.
- `hooks/deep-dive-fleet-coverage-gate.sh` — PreToolUse:Write gate. Denies deep-dive synthesis writes unless every file in `.fleet-plan-<sha>__<slug>.json` is covered by some agent summary's `<files-read>` block.
- `hooks/test-*.sh` — synthetic test suites for each hook (5+6+7 = 18 assertions).
- `examples/small-pr-example.md` — worked example.

## Installing the hooks

Run the install script — it's idempotent and only adds the registrations this skill needs:

```sh
~/.claude/skills/repo-analysis/hooks/install.sh
```

> **Note:** `install.sh` writes to `~/.claude/settings.json`. Under default Claude Code permission rules, an agent cannot invoke this script (the harness blocks `install.sh`-style persistence operations from agent contexts). The user must run it themselves — the `! <command>` prefix in the Claude Code prompt is the convenient way. Hook registration is persistent and global across sessions, so this gate is by design.

It writes a timestamped backup of `~/.claude/settings.json` before mutating it. To remove the registrations: `install.sh --uninstall`. To verify all hooks work after install:

```sh
~/.claude/skills/repo-analysis/hooks/test-phase-a-axis-coverage-gate.sh
~/.claude/skills/repo-analysis/hooks/test-deep-dive-spillover-gate.sh
~/.claude/skills/repo-analysis/hooks/test-deep-dive-fleet-coverage-gate.sh
```

All three should print `N passed, 0 failed`.

The hooks are OPTIONAL but recommended — without them, the workflow falls back to parent-side checks (same logic, no harness enforcement). With them registered, the gates are unforgiving by design: skipping a first-class axis (Phase A) or a file in scope (Phase C) becomes mechanically impossible at the artifact-write boundary.

Each hook is no-op for any tool call outside its specific trigger pattern — they don't affect other Claude Code workflows.

## Failure modes and recovery

- **`gh` not installed and `pr <n>` requested:** fall back to `git fetch origin pull/<n>/head` automatically; do not prompt the user.
- **Phase A agent reports a coverage gap:** accept the partial output, append a `*Coverage note:* <skipped>` line, do not retry.
- **Step 2.5 cannot classify shape:** emit `"repo shape: not enough signal — proceed without first-class axes."` as the shape note and continue. The four agents will fall back to default behaviour.
- **Step 3.5 finds uncovered axes:** append `*Uncovered axes:* <list>` to the artifact (one line). Do NOT retry agents — the line tells the user where to point a follow-up `deep-dive <slug>` call.
- **Diff is empty (no changes):** print `repo-analysis: no changes to analyse.` (or `repo-analysis: PR #<n> has no changed files — aborting.` when invoked with `pr <n>`) and exit. Do not run Phase B or Phase C.
- **Phase B finds no genuine reviewer hot spots:** emit the explicit "*None — design intent is evident from the diff and PR description.*" line — do NOT invent items to fill the section.
- **`deep-dive <slug>` does not match any Phase A stream/axis:** print `repo-analysis: stream "<slug>" not found. Available: <comma-separated list>.` and stop Phase C. Do not error out the whole run — the Phase A and Phase B output already emitted is valuable.
- **`deep-dive --files` with `repo-only`:** abort with `repo-analysis: deep-dive --files requires a diff input (pr/branch/uncommitted)`.
- **`deep-dive` with > 8 streams in scope:** keep the first 8 in (Principal-logic-flows then Architecture-axes) order and emit `*Truncated:* deep dive limited to 8 streams; skipped: <list>` after the deep-dive sections.
