#!/usr/bin/env bash
# test-deep-dive-spillover-gate.sh
#
# Synthetic tests for deep-dive-spillover-gate.sh.

set -uo pipefail

HOOK="$(dirname "$0")/deep-dive-spillover-gate.sh"
TMPDIR_BASE="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BASE"' EXIT

PASS=0; FAIL=0
expect() {
  local name="$1" expected_exit="$2" actual_exit="$3" stderr_substring="$4" actual_stderr="$5"
  if [ "$actual_exit" -eq "$expected_exit" ] && { [ -z "$stderr_substring" ] || printf '%s' "$actual_stderr" | grep -qF "$stderr_substring"; }; then
    printf '  ✓ %s\n' "$name"
    PASS=$((PASS+1))
  else
    printf '  ✗ %s\n' "$name"
    printf '    expected exit %d, got %d\n' "$expected_exit" "$actual_exit"
    [ -n "$stderr_substring" ] && printf '    expected stderr to contain: %s\n' "$stderr_substring"
    printf '    actual stderr: %s\n' "$actual_stderr"
    FAIL=$((FAIL+1))
  fi
}

# Helper: build a JSON payload for an Agent PostToolUse with given prompt + return text.
make_payload() {
  python3 - "$1" "$2" <<'PYEOF'
import json, sys
prompt, return_text = sys.argv[1], sys.argv[2]
print(json.dumps({"tool_input": {"prompt": prompt}, "tool_response": {"content": return_text}}))
PYEOF
}

# 1. No marker → no-op (hook not relevant for this dispatch)
echo "Scenario 1: non-fleet-agent dispatch"
PAYLOAD="$(make_payload 'just a normal agent dispatch' 'a long return with lots of inline findings, blah blah blah, thousands of words follow...')"
RESULT_STDERR="$(printf '%s' "$PAYLOAD" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "non-fleet dispatch is a no-op" 0 "$RC" "" "$RESULT_STDERR"

# 2. Fleet marker, valid pointer envelope, summary file exists with files-read block → allow
echo "Scenario 2: valid pointer envelope"
SUMMARY="$TMPDIR_BASE/agent-1.md"
cat > "$SUMMARY" <<'EOF'
# Agent 1 summary
Some structured findings here.
<files-read>
src/foo.ts
src/bar.ts
</files-read>
EOF
RETURN="<summary-pointer>
$SUMMARY
</summary-pointer>
Done."
PAYLOAD="$(make_payload 'FLEET_AGENT_TASK_v1: read your manifest...' "$RETURN")"
RESULT_STDERR="$(printf '%s' "$PAYLOAD" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "valid pointer envelope is allowed" 0 "$RC" "" "$RESULT_STDERR"

# 3. Fleet marker, no pointer block → deny
echo "Scenario 3: missing pointer block"
RETURN="Here are my findings: lots of text inline, no pointer at all..."
PAYLOAD="$(make_payload 'FLEET_AGENT_TASK_v1' "$RETURN")"
RESULT_STDERR="$(printf '%s' "$PAYLOAD" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "missing pointer block is denied" 2 "$RC" "missing <summary-pointer>" "$RESULT_STDERR"

# 4. Fleet marker, pointer block but huge inline text alongside → deny (spill threshold)
echo "Scenario 4: inline findings beside pointer"
SUMMARY="$TMPDIR_BASE/agent-2.md"
cat > "$SUMMARY" <<'EOF'
# Agent 2
<files-read>
src/foo.ts
</files-read>
EOF
INLINE="$(python3 -c 'print("X" * 800)')"
RETURN="$INLINE
<summary-pointer>
$SUMMARY
</summary-pointer>"
PAYLOAD="$(make_payload 'FLEET_AGENT_TASK_v1' "$RETURN")"
RESULT_STDERR="$(printf '%s' "$PAYLOAD" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "inline findings beside pointer denied" 2 "$RC" "Inline findings are not allowed" "$RESULT_STDERR"

# 5. Fleet marker, pointer to non-existent file → deny
echo "Scenario 5: pointer to missing file"
RETURN="<summary-pointer>
$TMPDIR_BASE/does-not-exist.md
</summary-pointer>"
PAYLOAD="$(make_payload 'FLEET_AGENT_TASK_v1' "$RETURN")"
RESULT_STDERR="$(printf '%s' "$PAYLOAD" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "pointer to missing file denied" 2 "$RC" "summary file does not exist" "$RESULT_STDERR"

# 6. Fleet marker, pointer to file missing files-read block → deny
echo "Scenario 6: summary file missing <files-read>"
SUMMARY="$TMPDIR_BASE/agent-3.md"
cat > "$SUMMARY" <<'EOF'
# Agent 3
Just some content, no files-read block.
EOF
RETURN="<summary-pointer>
$SUMMARY
</summary-pointer>"
PAYLOAD="$(make_payload 'FLEET_AGENT_TASK_v1' "$RETURN")"
RESULT_STDERR="$(printf '%s' "$PAYLOAD" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "summary missing files-read denied" 2 "$RC" "missing the <files-read>" "$RESULT_STDERR"

echo ""
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
