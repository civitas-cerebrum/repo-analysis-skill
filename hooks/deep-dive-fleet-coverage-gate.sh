#!/usr/bin/env bash
# deep-dive-fleet-coverage-gate.sh
#
# PreToolUse:Write gate for the deep-dive synthesis output.
#
# When a fleet plan exists for a deep-dive at <sha>__<slug>, this hook denies
# the synthesis output write unless EVERY file listed in any agent's manifest
# inside the fleet plan also appears in some agent summary file's
# <files-read>...</files-read> block.
#
# Triggers on Write to any of:
#   <repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>.md
#
# Reads:
#   <repo-root>/.claude/repo-analysis/.fleet-plan-<sha>__<slug>.json
#   <repo-root>/.claude/repo-analysis/deep-dive/<sha>__<slug>/agent-*.md

set -uo pipefail

TOOL_INPUT="$(cat)"

FILE_PATH="$(printf '%s' "$TOOL_INPUT" | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("tool_input",{}).get("file_path",""))
except: print("")
')"

# Match: <repo-root>/.claude/repo-analysis/deep-dive/<40hex>__<slug>.md
DD_REGEX='^.*/\.claude/repo-analysis/deep-dive/[0-9a-f]{40}__[A-Za-z0-9_.-]+\.md$'
if ! [[ "$FILE_PATH" =~ $DD_REGEX ]]; then
  exit 0
fi

# Derive sha__slug, repo root, sidecar paths.
ARTIFACT_DIR="${FILE_PATH%/*}"                         # .../deep-dive
RA_DIR="${ARTIFACT_DIR%/deep-dive}"                    # .../repo-analysis
REPO_ROOT="${RA_DIR%/.claude/repo-analysis}"
ARTIFACT_NAME="${FILE_PATH##*/}"
SHA_SLUG="${ARTIFACT_NAME%.md}"

PLAN="$RA_DIR/.fleet-plan-${SHA_SLUG}.json"
AGENT_DIR="$RA_DIR/deep-dive/$SHA_SLUG"

if [ ! -f "$PLAN" ]; then
  printf 'deep-dive-fleet-coverage-gate: BLOCKED — missing fleet plan at %s.\n' "$PLAN" >&2
  printf '\nThe parent must run scripts/plan-fleet.py before dispatching deep-dive agents and writing the synthesis.\n' >&2
  exit 2
fi
if [ ! -d "$AGENT_DIR" ]; then
  printf 'deep-dive-fleet-coverage-gate: BLOCKED — agent summary directory missing: %s\n' "$AGENT_DIR" >&2
  printf '\nNo agent has produced a summary yet. Dispatch fleet agents first.\n' >&2
  exit 2
fi

python3 - "$PLAN" "$AGENT_DIR" <<'PYEOF'
import json, os, re, sys, glob

plan_path, agent_dir = sys.argv[1], sys.argv[2]
plan = json.load(open(plan_path))
manifest_files = set()
for agent in plan.get("agents", []):
    for f in agent.get("files", []):
        manifest_files.add(f)

if not manifest_files:
    print("deep-dive-fleet-coverage-gate: WARN — fleet plan has no files. Allowing write.", file=sys.stderr)
    sys.exit(0)

read_set = set()
agent_summaries = sorted(glob.glob(os.path.join(agent_dir, "agent-*.md")))
if not agent_summaries:
    print(f"deep-dive-fleet-coverage-gate: BLOCKED — no agent-*.md summary files found in {agent_dir}", file=sys.stderr)
    sys.exit(2)

for sp in agent_summaries:
    body = open(sp).read()
    # Anchored, multi-block: only match when both tags start at column 0,
    # and union the contents of every block. This avoids false matches on
    # heading text like "## <files-read>...</files-read>".
    blocks = re.findall(r"^<files-read>[ \t]*\n(.*?)^</files-read>", body, re.DOTALL | re.MULTILINE)
    if not blocks:
        print(f"deep-dive-fleet-coverage-gate: BLOCKED — summary {os.path.basename(sp)} has no <files-read> block.", file=sys.stderr)
        sys.exit(2)
    for inner in blocks:
        for line in inner.splitlines():
            line = line.strip()
            if line and not line.startswith("#"):
                read_set.add(line)

missing = sorted(manifest_files - read_set)
extra   = sorted(read_set - manifest_files)

if missing:
    print(f"deep-dive-fleet-coverage-gate: BLOCKED — {len(missing)} files in the fleet plan have NO read recorded in any agent summary:", file=sys.stderr)
    for f in missing[:20]:
        print(f"  - {f}", file=sys.stderr)
    if len(missing) > 20:
        print(f"  ... and {len(missing) - 20} more.", file=sys.stderr)
    print("", file=sys.stderr)
    print("Every file in the manifest must be Read by exactly one fleet agent and listed in that agent's <files-read> block.", file=sys.stderr)
    print("Re-dispatch the responsible agent(s) with the missing files, or rebuild the fleet plan.", file=sys.stderr)
    sys.exit(2)

# Extras are just informational — agents may legitimately read more than their manifest (e.g., to chase a reference).
if extra:
    # Don't block; surface as info on stderr so the orchestrator can log it.
    print(f"deep-dive-fleet-coverage-gate: info — {len(extra)} files were Read but were not in any manifest (out-of-scope reads, allowed).", file=sys.stderr)

sys.exit(0)
PYEOF
