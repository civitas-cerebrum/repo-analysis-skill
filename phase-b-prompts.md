# Phase B — PR Design Briefing Prompts

Phase B runs after Phase A. Inputs to the prompt:
- The Phase A artifact (paste it inline under `<phase-a>`).
- The PR diff (paste under `<diff>`).
- The PR title and body if available (paste under `<pr-meta>`).

The default is a single `Agent` call with `subagent_type=Explore`. Dispatch parallel sub-agents only when the diff exceeds 30 changed files (one agent per coherent slice of the diff, then a synthesis pass).

---

## Briefing prompt

```
You are producing a "Design Briefing" for the pull request below. Follow the section structure in {{REPO_ROOT}}/output-template.md exactly.

Given:
<phase-a>
{{phase-a artifact}}
</phase-a>

<pr-meta>
{{title and body, or "n/a"}}
</pr-meta>

<diff>
{{full diff}}
</diff>

Produce these sections, in order, omitting any that have no genuine content:

1. **PR Summary** — one to two sentences in plain language. Not a re-hash of the diff; the *intent*.

2. **Key Design Decisions** — bulleted. Each item:
   - **<decision name>** — what was decided.
     *Rationale:* inferred from <file:line> or commit <sha>.
     *Alternatives considered:* one or two plausible options not taken.

   STRICT RULE: every item MUST cite a `file:line` anchor or a commit SHA. Items without an anchor are dropped silently. Better to emit 2 well-anchored decisions than 6 anchorless ones. If no items survive the anchor check, omit the section entirely.

3. **Connections** — map the change to specific items in the Phase A artifact. Cite the Phase A flow / journey / concept by its exact name. Omit this section entirely if every connection you would list reduces to `<component> → modifies/creates/deletes <file>` with no reference to a named Phase A flow, journey, or concept.

4. **Impact Analysis** — blast radius. Specific components, named journeys, external contracts (HTTP routes / schema / events / SDK surface), backwards-compatibility concerns. "Many things" is not acceptable; name them. If no component, journey, or contract is affected, omit the section entirely.

5. **Reviewer Hot Spots** — places where the rationale is NOT obvious from the diff. For each:
   - `<file:line>` — what is non-obvious + a one-line question the reviewer should put to the author.

   Quality bar: do not restate diff content. If you cannot identify a genuinely non-obvious spot, write "*None — design intent is evident from the diff and PR description.*" and STOP.

Output rules:
- Markdown only. No preamble, no closing remarks.
- Section headings exactly as in output-template.md (`## PR Summary`, `## Key Design Decisions`, etc.).
- Section count scales to PR size: a 30-line PR may produce 4 short sections; a 1000-line PR may produce all sections in full.
- Do NOT include a "Repo Overview" section — SKILL.md prepends it from the Phase A artifact.
```

---

## Large-PR mode (>30 changed files)

For diffs with >30 changed files, dispatch parallel `Agent` calls — one per coherent slice — using this slicing rule: split by top-level directory, capping at 4 slices. Then run a synthesis pass with this prompt:

```
Synthesise the following per-slice design briefings into a single briefing for the whole PR. Follow output-template.md section structure exactly. Deduplicate decisions and impacts across slices. Keep the briefing scaled to PR size — do not produce 4× the content because there were 4 slices. Use <phase-a> as the canonical reference when reconciling connection names that diverge across slices.

<phase-a>
{{phase-a artifact}}
</phase-a>

<slice-briefings>
{{concatenated slice briefings}}
</slice-briefings>
```
