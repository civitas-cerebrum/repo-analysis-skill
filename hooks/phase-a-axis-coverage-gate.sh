#!/usr/bin/env bash
# phase-a-axis-coverage-gate.sh
#
# PreToolUse:Write gate for the repo-analysis skill.
#
# Denies writes of a Phase A artifact at <repo-root>/.claude/repo-analysis/<sha>.md
# unless every first-class axis declared in the shape-note sidecar has at least
# one corresponding entry in the read-manifest sidecar.
#
# Sidecars (parent skill writes them in steps 2.5 and 3.7):
#   <repo-root>/.claude/repo-analysis/.shape-note-<sha>.json
#       schema: { "axes": ["src/", "skills/", "hooks/", "scripts/postinstall.js", "docker-compose.yml"] }
#   <repo-root>/.claude/repo-analysis/.read-manifest-<sha>.json
#       schema: { "reads": ["src/index.ts", "skills/onboarding/SKILL.md", ...] }
#
# Hook contract: receive tool call as JSON on stdin; respond by exiting 0 to allow,
# exiting 2 with stderr message to deny.
#
# Registration in ~/.claude/settings.json (PreToolUse → Write):
#   { "matcher": "Write",
#     "hooks": [ { "type": "command",
#                  "command": "/Users/<you>/.claude/skills/repo-analysis/hooks/phase-a-axis-coverage-gate.sh" } ] }

set -uo pipefail

# --- read tool input from stdin ---
TOOL_INPUT="$(cat)"

# --- extract file_path; allow if not a Write tool or no path ---
FILE_PATH="$(printf '%s' "$TOOL_INPUT" | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("tool_input",{}).get("file_path",""))
except: print("")
')"

# Skip non-Phase-A artifacts. Pattern: <repo-root>/.claude/repo-analysis/<40-hex-sha>.md
# Deep-dive sub-files (deep-dive/...) and sidecars (.shape-note-*, .read-manifest-*) are excluded.
SHA_REGEX='^.*/\.claude/repo-analysis/[0-9a-f]{40}\.md$'
if ! [[ "$FILE_PATH" =~ $SHA_REGEX ]]; then
  exit 0
fi

# --- derive repo-root and base-sha from the artifact path ---
ARTIFACT_DIR="${FILE_PATH%/*}"                                  # <repo-root>/.claude/repo-analysis
REPO_ROOT="${ARTIFACT_DIR%/.claude/repo-analysis}"              # <repo-root>
BASE_SHA="${FILE_PATH##*/}"; BASE_SHA="${BASE_SHA%.md}"         # <40-hex-sha>

SHAPE_NOTE="$ARTIFACT_DIR/.shape-note-$BASE_SHA.json"
READ_MANIFEST="$ARTIFACT_DIR/.read-manifest-$BASE_SHA.json"

# --- validate sidecars exist ---
if [ ! -f "$SHAPE_NOTE" ]; then
  printf 'phase-a-axis-coverage-gate: missing shape-note sidecar at %s — parent must write it in step 2.5 before attempting artifact write.\n' "$SHAPE_NOTE" >&2
  exit 2
fi
if [ ! -f "$READ_MANIFEST" ]; then
  printf 'phase-a-axis-coverage-gate: missing read-manifest sidecar at %s — parent must accumulate it from agent <files-explored> trailers in step 3.7.\n' "$READ_MANIFEST" >&2
  exit 2
fi

# --- validate every axis has at least one read under it ---
MISSING="$(python3 - "$SHAPE_NOTE" "$READ_MANIFEST" <<'PYEOF'
import json, sys, posixpath
shape = json.load(open(sys.argv[1]))
manifest = json.load(open(sys.argv[2]))
axes = shape.get("axes", [])
reads = manifest.get("reads", [])
missing = []
for axis in axes:
    a = axis.rstrip("/")
    # An axis is covered if it is itself read (single-file axis like docker-compose.yml)
    # or any read path is under it (directory axis).
    covered = any(r == a or r.startswith(a + "/") for r in reads)
    if not covered:
        missing.append(axis)
print(",".join(missing))
PYEOF
)"

if [ -n "$MISSING" ]; then
  printf 'phase-a-axis-coverage-gate: BLOCKED — Phase A artifact write denied.\n' >&2
  printf '\n' >&2
  printf 'The following first-class axes have ZERO reads recorded in the read-manifest:\n' >&2
  IFS=','; for a in $MISSING; do printf '  - %s\n' "$a" >&2; done; unset IFS
  printf '\n' >&2
  printf 'This means Phase A produced opinions about axes nobody actually looked at —\n' >&2
  printf 'the original failure mode this gate exists to prevent.\n' >&2
  printf '\n' >&2
  printf 'Fix: dispatch follow-up Explore agents to read at least one file under each\n' >&2
  printf 'missing axis, append their <files-explored> trailers to the manifest, then\n' >&2
  printf 'retry the artifact write. Or invoke `repo-analysis no-cache` to redo Phase A.\n' >&2
  exit 2
fi

exit 0
