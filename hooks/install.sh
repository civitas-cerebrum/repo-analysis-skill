#!/usr/bin/env bash
# install.sh — register the repo-analysis skill's hooks in ~/.claude/settings.json.
#
# Idempotent: if a hook is already registered, it's left alone.
# Reversible: pass --uninstall to remove the registrations this script adds.
#
# What it registers:
#   PreToolUse:Write  → phase-a-axis-coverage-gate.sh
#                       deep-dive-fleet-coverage-gate.sh
#   PostToolUse:Agent → deep-dive-spillover-gate.sh
#
# Run after pulling new versions of the skill to pick up new hooks.

set -uo pipefail

HOOKS_DIR="$(cd "$(dirname "$0")" && pwd)"
SETTINGS="$HOME/.claude/settings.json"
ACTION="${1:-install}"

# --- the hooks we manage (path : event : matcher) ---
HOOK_DEFS=(
  "$HOOKS_DIR/phase-a-axis-coverage-gate.sh|PreToolUse|Write"
  "$HOOKS_DIR/deep-dive-fleet-coverage-gate.sh|PreToolUse|Write"
  "$HOOKS_DIR/deep-dive-spillover-gate.sh|PostToolUse|Agent"
)

# --- ensure settings file exists ---
if [ ! -f "$SETTINGS" ]; then
  mkdir -p "$(dirname "$SETTINGS")"
  printf '{}\n' > "$SETTINGS"
fi

# --- backup before mutating ---
cp "$SETTINGS" "$SETTINGS.bak.$(date +%s)"

# --- apply via python (jq isn't guaranteed) ---
python3 - "$SETTINGS" "$ACTION" "${HOOK_DEFS[@]}" <<'PYEOF'
import json, sys, os

settings_path, action, *defs = sys.argv[1:]

with open(settings_path) as f:
    try:
        settings = json.load(f)
    except json.JSONDecodeError:
        print(f"ERROR: {settings_path} is not valid JSON. Restore from backup.", file=sys.stderr)
        sys.exit(1)

settings.setdefault("hooks", {})
hooks = settings["hooks"]

# Group definitions by event for tidier settings layout
by_event = {}
for d in defs:
    cmd, event, matcher = d.split("|")
    by_event.setdefault(event, []).append((matcher, cmd))

added, removed, kept = [], [], []

for event, entries in by_event.items():
    hooks.setdefault(event, [])
    event_hooks = hooks[event]

    for matcher, cmd in entries:
        # Find an existing matcher block, or create one.
        block = next((b for b in event_hooks if b.get("matcher") == matcher), None)
        if block is None:
            if action == "install":
                block = {"matcher": matcher, "hooks": []}
                event_hooks.append(block)
            else:
                continue  # nothing to remove
        block.setdefault("hooks", [])

        existing = next((h for h in block["hooks"] if h.get("type") == "command" and h.get("command") == cmd), None)
        if action == "install":
            if existing is None:
                block["hooks"].append({"type": "command", "command": cmd})
                added.append(f"{event}:{matcher} -> {os.path.basename(cmd)}")
            else:
                kept.append(f"{event}:{matcher} -> {os.path.basename(cmd)}")
        elif action == "--uninstall" or action == "uninstall":
            if existing is not None:
                block["hooks"].remove(existing)
                removed.append(f"{event}:{matcher} -> {os.path.basename(cmd)}")
            # Drop empty blocks.
            if not block["hooks"]:
                event_hooks.remove(block)

    # Drop empty event arrays so settings stays tidy.
    if not event_hooks:
        del hooks[event]

if not hooks:
    del settings["hooks"]

with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")

if action == "install":
    print(f"installed:")
    for x in added: print(f"  + {x}")
    if kept:
        print(f"already present:")
        for x in kept: print(f"  = {x}")
else:
    print(f"removed:")
    for x in removed: print(f"  - {x}")

PYEOF

PYEXIT=$?
echo "settings: $SETTINGS"
echo "backup:   $SETTINGS.bak.*"
exit $PYEXIT
