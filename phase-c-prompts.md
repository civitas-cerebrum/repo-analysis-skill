# Phase C — Deep-Dive Prompts (Fleet Pattern)

Phase C is the **rigorous-discovery mode** of repo-analysis. Where Phase A samples a repo to produce a map, Phase C reads files exhaustively to produce a coverage-guaranteed deep dive.

Two scope variants for the fleet pipeline:
- **Scoped:** `deep-dive <slug>` — exhaustive read of files under one stream/axis.
- **Full:** `deep-dive` — exhaustive read of every (filtered) file in the repo.

A third variant uses a different prompt:
- **Diff walk:** `deep-dive --files` — file-by-file walkthrough of a PR/branch diff. See `file-walk-prompt` at the bottom; it does not use the fleet.

The fleet pipeline guarantees that every file in scope is Read by exactly one agent, that every agent reports findings as a structured summary file (not inline text in its return), and that the synthesis output cannot be written until coverage is verified by the `deep-dive-fleet-coverage-gate.sh` hook.

## Pipeline overview

1. **Census + plan** — parent runs `scripts/plan-fleet.py --repo-root <ROOT> [--scope <PATH>...] --out <PLAN>`. The plan is a JSON file naming N agents and the file manifest assigned to each, sized to fit roughly equal byte budgets.
2. **Per-agent exhaustive read** — parent dispatches N Explore agents in parallel, each given its manifest from the plan and the **fleet-agent prompt** below. Each agent Reads every file in its manifest, writes a structured summary to `<repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>/agent-<n>.md`, and returns a pointer envelope.
3. **Hook-enforced coverage** — the `deep-dive-spillover-gate.sh` PostToolUse:Agent hook denies any fleet-agent return that contains inline findings instead of a pointer.
4. **Synthesis** — parent dispatches one synthesis agent given the list of summary file paths (and the Phase A reference). It produces the final structured deep-dive output.
5. **Write gate** — the `deep-dive-fleet-coverage-gate.sh` PreToolUse:Write hook denies the synthesis output write unless every file in the fleet plan appears in some agent summary's `<files-read>` block.

The skill substitutes these placeholders before dispatch:
- `{{REPO_ROOT}}` — absolute repo path
- `{{AGENT_ID}}` — `agent-1`, `agent-2`, etc.
- `{{AGENT_MANIFEST}}` — newline-separated repo-relative paths the agent must Read
- `{{SUMMARY_PATH}}` — absolute path the agent must Write
- `{{SCOPE_LABEL}}` — short descriptor for the agent (the slug, or "full repo")
- `{{PHASE_A_REFERENCE}}` — relevant Phase A snippet (so the agent doesn't re-derive)

---

## Fleet-agent prompt (used for each of N agents)

```
FLEET_AGENT_TASK_v1

You are one fleet agent in a Phase C deep-dive of {{REPO_ROOT}}. Your job is to Read every file in your manifest exhaustively, then write a structured summary to a designated file. You return ONLY a pointer envelope — never inline findings.

## Your manifest ({{AGENT_ID}}, scope: {{SCOPE_LABEL}})
You MUST Read every one of these files. Skipping any will cause the deep-dive synthesis write to be denied by `deep-dive-fleet-coverage-gate.sh`.

{{AGENT_MANIFEST}}

## Phase A reference (already established — do NOT re-derive)
{{PHASE_A_REFERENCE}}

## What to do

1. **Read each file in your manifest in order.** Use the Read tool. For files > 500 lines, read in segments — but read the whole file. If a file is empty or trivially small (e.g., a one-line config), record that fact in the summary; don't skip it.

2. **Write a single summary file at this exact path:** `{{SUMMARY_PATH}}`. The format is:

   ```
   # {{AGENT_ID}} — {{SCOPE_LABEL}}

   ## Per-file notes
   For each file in your manifest (in manifest order), one paragraph (3–8 sentences) covering:
   - What the file contains and what role it plays.
   - Important named symbols (functions, classes, exported types) — name them with line numbers.
   - Notable design choices, invariants, or oddities.
   - Connections to other files (by path) when non-obvious.

   Group adjacent files in the same module under a brief subheading if it tightens the read.

   ## Cross-file observations
   3–8 bullets of patterns, repeated idioms, or architecturally significant relationships you noticed *across* the files in your manifest. This is your synthesis input — keep it factual, anchor with `file:line` where applicable.

   ## Open questions / signals for synthesis
   1–5 bullets calling out things you saw that probably matter to the overall picture but you can't fully resolve from your manifest alone (e.g., "this controller calls `Repository.commit()` but the repository is in another agent's manifest"). The synthesis agent will reconcile these.

   ## Files read
   <files-read>
   path/from/manifest/file1
   path/from/manifest/file2
   ...
   </files-read>

   List every file you actually Read, repo-relative, deduplicated. Must include EVERY file in your manifest. May include extra files you Read for context (out-of-scope reads are allowed but not required).

   IMPORTANT: do NOT put the literal `<files-read>` or `</files-read>` tags inside any heading text. The fleet-coverage gate scans for `^<files-read>` at the start of a line; tags inside a heading will trip the regex.
   ```

3. **Return ONLY a pointer envelope.** Your final return text to the orchestrator must be EXACTLY of this shape (and total ≤ 600 characters):

   ```
   <summary-pointer>
   {{SUMMARY_PATH}}
   </summary-pointer>
   {{AGENT_ID}}: <N> files read, summary written.
   ```

   Do NOT paste the summary contents into your return. Do NOT add prose explaining your work. The `deep-dive-spillover-gate.sh` PostToolUse hook will deny returns that exceed the spill threshold or omit the pointer block.

## Operating principles

- Anchor with `file:line` everywhere claims are made.
- Don't speculate. If a file references a symbol you don't have access to, say so and add a bullet to "Open questions".
- Don't recommend changes. This is comprehension, not review.
- Don't re-derive Phase A. Build on it.
- The hook chain is unforgiving by design. The combination of the spillover gate and the fleet-coverage gate makes "I'll just skip this file" mechanically impossible. Don't fight the gates — they exist because Phase A's earlier failure mode was confidently summarising directories nobody actually read.
```

---

## Synthesis prompt (one agent, after all fleet agents return)

```
You are the synthesis agent for a Phase C deep-dive of {{REPO_ROOT}} ({{SCOPE_LABEL}}). Each fleet agent has Read its assigned files and written a summary. Your job is to Read all those summaries and produce the final deep-dive output.

## Inputs
- Fleet plan: {{PLAN_PATH}}
- Agent summary files (Read these — do NOT re-explore the source):
{{AGENT_SUMMARY_PATHS}}
- Phase A reference (already established): {{PHASE_A_REFERENCE}}

## What to produce

A single markdown document under {{SCOPE_LABEL}} of total ≤ 2500 words. Lead with `## In a Nutshell` (3–5 bullets, ≤ 80 words): what this scope does in one breath, the load-bearing seams, and the most consequential invariant or failure mode. Write the nutshell LAST, place it FIRST. No `file:line` anchors in the nutshell — the body carries them.

Then the body. Structure depends on scope:

**Scoped deep-dive (`deep-dive <slug>`):** use the seven-section structure: **Purpose · Surface · Internals · State · Invariants · Failure modes · Where to look**. Default rough split: Purpose 100 / Surface 200 / Internals 600 / State 300 / Invariants 300 / Failure modes 500 / Where to look 500. Cite `file:line` everywhere; the agent summaries already carry these — propagate them.

**Full deep-dive (`deep-dive`):** organise by first-class axis from Phase A. For each axis: 200–400 words covering Purpose, Internals (key seams), Invariants, and a "Where to look" reading list. End with a 200-word "Cross-axis synthesis" naming the recurring patterns and the load-bearing seams across axes.

{{INTUITIVE_BLOCK}}

For both shapes:
- Read the agent summaries; do not Read source files (the fleet has already done that).
- Reconcile cross-references: if agent-A's "Open questions" mention symbols owned by agent-B's files, resolve from agent-B's summary.
- Don't recommend changes. Comprehension, not review.
- Don't dump every per-file note; synthesise. The summaries are the substrate, not the output.

## Output

Write your final synthesis to {{SYNTHESIS_OUTPUT_PATH}}. The `deep-dive-fleet-coverage-gate.sh` hook will validate that every file in the fleet plan was covered by some agent's `<files-read>` block before allowing this write.

Return a one-line confirmation to the orchestrator: `synthesis written to <path> (<N> words)`. Do not return the body.
```

---

## File-walk (for `deep-dive --files`)

This variant does NOT use the fleet pipeline. It walks the diff of a PR/branch invocation file by file.

```
You are walking a diff file-by-file for the repo at {{REPO_ROOT}}. Report under 1200 words for this group.

## Files in scope
{{FILE_GROUP}}

## Phase A reference (already established — do NOT re-derive)
{{PHASE_A_REFERENCE}}

For each file in scope, produce a section. If a file has > 150 changed lines, group its changes into 2–4 logical hunks and treat each hunk as its own subsection. Use this structure verbatim:

### `<file path>`
**What changed.** Bullet list of concrete changes — added X, removed Y, renamed Z, refactored W. One bullet per logical change.

**Why.** 2–4 sentences. Read the change in context. Anchor to PR description, commit message, or referenced issue when present. If unclear, say "*rationale unclear from diff alone — calling caller / surrounding code suggests <inference>*."

**Connections.** Other files this change touches *non-obviously*. Each with a `file:line` anchor. Skip the obvious.

**Side effects.** New state, new external calls, new failure modes, performance shifts, breaking changes. Skip if purely internal refactor.

End with one **Cross-file synthesis** paragraph (≤ 150 words) — the "if you only read one paragraph" summary.

Operating principles:
- The reader has the diff in another window. Don't paste code; describe.
- Be specific. "Refactored error handling" is bad. "Replaced try/catch around `db.commit()` with explicit Result return" is good.
- Cite `file:line` for every non-trivial connection.
- Flag scope creep: if a file looks like it shouldn't be in this PR, say so.

Output a single markdown section. Do NOT include outer headings.
```

---

## Output framing in the combined report

The skill assembles Phase C output as:

```markdown
## Deep dive — <slug or "full repo">
<synthesis output>
```

The synthesis writes to `<repo-root>/.claude/repo-analysis/deep-dive/<base-sha>__<slug>.md`. Per-agent summaries live at `<repo-root>/.claude/repo-analysis/deep-dive/<base-sha>__<slug>/agent-<n>.md` and are kept around as the audit trail behind the synthesis.

For `deep-dive --files`:
```markdown
## Deep dive — files (<group 1>)
<file-walk output>
```
