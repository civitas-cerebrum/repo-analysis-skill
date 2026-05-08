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
- `no-cache` — force regeneration of Phase A even if a cached artifact exists.
- `out <path>` — also write the report to `<path>`.

Examples:
- `pr 142`
- `branch feat/billing-redesign no-cache`
- `repo-only out /tmp/repo-map.md`
- *(empty)* — analyse current uncommitted changes.

## Workflow

1. **Resolve input → diff + base SHA + repo root.**
   - If outside a git repo: print `repo-analysis: not a git repository — aborting.` and exit.
   - `pr <n>`: try `gh pr view <n> --json baseRefOid,headRefOid,title,body,files`; if `gh` unavailable, fall back to `git fetch origin pull/<n>/head` and use `git merge-base` against the default branch.
   - `branch <name>`: base SHA = `git merge-base origin/<default-branch> <name>`; diff = `git diff <base>..<name>`.
   - No args: base SHA = `git rev-parse HEAD`; diff = `git diff HEAD`.

2. **Check Phase A cache.**
   - Path: `<repo-root>/.claude/repo-analysis/<base-sha>.md`.
   - If present and `no-cache` not set: load it. If the loaded file is empty or missing the `## Architecture` heading, treat it as a cache miss and continue to step 3. Otherwise skip to step 4.
   - Else: continue to step 3.

3. **Run Phase A.**
   - Read `phase-a-prompts.md` for the four prompts.
   - Dispatch four `Agent` calls in **parallel** (single message, four tool-use blocks), each with `subagent_type=Explore`, substituting `{{REPO_ROOT}}` with the repo root.
   - Stitch outputs into the artifact format documented at the bottom of `phase-a-prompts.md`.
   - Write to `<repo-root>/.claude/repo-analysis/<base-sha>.md`.
   - Ensure `<repo-root>/.claude/repo-analysis/` is ignored by git. If `.gitignore` does not exist, create it. If it exists but lacks an entry covering this path, append `.claude/repo-analysis/` (single line). Do not commit `.gitignore` changes on the user's behalf.

4. **If `repo-only`: print the Phase A artifact and stop.** Do not continue to Phase B.

5. **Run Phase B.**
   - If diff has > 30 changed files: dispatch the large-PR slice-and-synthesise flow from `phase-b-prompts.md`. Slice by top-level directory, cap at 4 slices.
   - Otherwise: single `Agent` call with the briefing prompt from `phase-b-prompts.md`. Inputs: Phase A artifact, PR meta (title + body, or "n/a"), full diff.

6. **Render the combined report** following `output-template.md`.
   - Prepend the Phase A artifact under `## Repo Overview`. Include all four Phase A subsections (Architecture, Principal logic flows, User journeys, Design concepts), each capped at ≤ 150 words — do NOT paste the full artifact verbatim.
   - Drop empty sections entirely. No "*N/A*" placeholders.

7. **Emit.**
   - Print the report inline as the skill's terminal text.
   - If `out <path>` modifier present: also write to `<path>`.

## Operating principles

- **Anchor everything.** Every key design decision must cite a `file:line` reference or commit SHA. The Phase B prompt enforces this; trust it.
- **Don't pad.** A small PR gets a small report. Empty sections are omitted, not filled with "*nothing notable*".
- **Phase A is summary-grade.** It is a map, not documentation. Mark its age (date + base SHA) when reusing from cache.
- **Cache invalidation is automatic on base-SHA change.** Manual invalidation only via `no-cache`.
- **Parallel agents save wall-clock time, not work.** Phase A's four agents run in parallel because they look at orthogonal concerns; do not serialise them.

## Files in this skill

- `SKILL.md` — this file.
- `phase-a-prompts.md` — the four Explore prompts for repo comprehension.
- `phase-b-prompts.md` — the briefing prompt and large-PR synthesis.
- `output-template.md` — the report skeleton.
- `examples/small-pr-example.md` — worked example.

## Failure modes and recovery

- **`gh` not installed and `pr <n>` requested:** fall back to `git fetch origin pull/<n>/head` automatically; do not prompt the user.
- **Phase A agent reports a coverage gap:** accept the partial output, append a `*Coverage note:* <skipped>` line, do not retry.
- **Diff is empty (no changes):** print `repo-analysis: no changes to analyse.` (or `repo-analysis: PR #<n> has no changed files — aborting.` when invoked with `pr <n>`) and exit. Do not run Phase B.
- **Phase B finds no genuine reviewer hot spots:** emit the explicit "*None — design intent is evident from the diff and PR description.*" line — do NOT invent items to fill the section.
