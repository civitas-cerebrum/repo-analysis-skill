#!/usr/bin/env bash
# deep-dive-spillover-gate.sh
#
# PostToolUse:Agent gate for the repo-analysis deep-dive fleet workflow.
#
# Exhaustive deep-dive subagents are dispatched to read their assigned files
# and write a structured summary file, returning ONLY a tiny pointer envelope.
# This gate denies returns that dump findings inline instead of spilling them
# to a file.
#
# Activation marker: the parent must include the literal token
# "FLEET_AGENT_TASK_v1" in the dispatched agent's prompt. The hook is a no-op
# for any Agent dispatch that doesn't carry this marker — keeps it scoped to
# this skill only.
#
# What a valid return looks like:
#   <summary-pointer>
#   <repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>/agent-<n>.md
#   </summary-pointer>
#
# Plus optional 1-2 lines of confirmation. Total return body must be ≤ 600
# chars (the gate's spill threshold) — anything longer is presumed to be
# inline findings and denied.

set -uo pipefail

TOOL_INPUT="$(cat)"

python3 - "$TOOL_INPUT" <<'PYEOF'
import json, os, re, sys

raw = sys.argv[1]
try:
    payload = json.loads(raw)
except json.JSONDecodeError:
    sys.exit(0)  # Can't parse → don't block.

ti = payload.get("tool_input", {})
tr = payload.get("tool_response", {}) or payload.get("tool_result", {}) or {}

# The dispatched agent's prompt and the agent's return text live in different
# places depending on harness version. Try a few likely locations.
prompt = ti.get("prompt") or ti.get("description") or ""
return_text = tr.get("content") or tr.get("text") or tr.get("output") or ""
if isinstance(return_text, list):
    return_text = "".join(part.get("text", "") if isinstance(part, dict) else str(part)
                          for part in return_text)
elif not isinstance(return_text, str):
    return_text = json.dumps(return_text)

# Activation marker check.
if "FLEET_AGENT_TASK_v1" not in prompt:
    sys.exit(0)  # Not a fleet agent dispatch — no-op.

# --- validate the return envelope ---
SPILL_THRESHOLD = 600  # bytes; the pointer envelope plus a confirmation line fits well under this.

# Strip the pointer block from the return so we measure only the surrounding text.
m = re.search(r"<summary-pointer>\s*(\S+)\s*</summary-pointer>", return_text)
if not m:
    print("deep-dive-spillover-gate: BLOCKED — fleet agent return missing <summary-pointer>...</summary-pointer> block.", file=sys.stderr)
    print("", file=sys.stderr)
    print("Fleet agents must spill findings to a file and return only the pointer.", file=sys.stderr)
    print("Expected return shape:", file=sys.stderr)
    print("  <summary-pointer>", file=sys.stderr)
    print("  /abs/path/to/agent-<n>.md", file=sys.stderr)
    print("  </summary-pointer>", file=sys.stderr)
    print("  (optional one-line confirmation)", file=sys.stderr)
    sys.exit(2)

summary_path = m.group(1)
non_pointer = (return_text[:m.start()] + return_text[m.end():]).strip()

if len(non_pointer) > SPILL_THRESHOLD:
    print(f"deep-dive-spillover-gate: BLOCKED — fleet agent return body is {len(non_pointer)} chars outside the pointer block (threshold {SPILL_THRESHOLD}).", file=sys.stderr)
    print("", file=sys.stderr)
    print("Inline findings are not allowed. Move all section content into the summary file at the pointer path and return only the pointer plus an optional one-line confirmation.", file=sys.stderr)
    print("", file=sys.stderr)
    print(f"First 200 chars of offending body: {non_pointer[:200]!r}", file=sys.stderr)
    sys.exit(2)

if not os.path.isfile(summary_path):
    print(f"deep-dive-spillover-gate: BLOCKED — summary file does not exist at {summary_path}", file=sys.stderr)
    print("Fleet agents must Write the summary file BEFORE returning the pointer.", file=sys.stderr)
    sys.exit(2)

# Spot-check the summary file has the structural blocks the coverage gate needs.
try:
    body = open(summary_path).read()
except OSError as e:
    print(f"deep-dive-spillover-gate: BLOCKED — cannot read summary file: {e}", file=sys.stderr)
    sys.exit(2)

if "<files-read>" not in body or "</files-read>" not in body:
    print(f"deep-dive-spillover-gate: BLOCKED — summary file at {summary_path} is missing the <files-read>...</files-read> block.", file=sys.stderr)
    print("This block is required by the deep-dive-fleet-coverage-gate.", file=sys.stderr)
    sys.exit(2)

sys.exit(0)
PYEOF
