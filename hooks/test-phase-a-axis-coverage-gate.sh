#!/usr/bin/env bash
# test-phase-a-axis-coverage-gate.sh
#
# Synthetic test for phase-a-axis-coverage-gate.sh.
# Runs four scenarios against the hook:
#   1. Non-Phase-A path → MUST exit 0 (allow, hook is irrelevant)
#   2. Phase A path, no sidecars → MUST exit 2 (deny: missing shape note)
#   3. Phase A path, sidecars present, every axis covered → MUST exit 0 (allow)
#   4. Phase A path, sidecars present, one axis uncovered → MUST exit 2 (deny: lists axis)

set -uo pipefail

HOOK="$(dirname "$0")/phase-a-axis-coverage-gate.sh"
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

# Scenario 1: non-Phase-A path → allow
echo "Scenario 1: non-Phase-A path"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"/tmp/some-other-file.md"}}' | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "non-Phase-A path is allowed" 0 "$RC" "" "$RESULT_STDERR"

# Scenario 2: Phase A path, no sidecars → deny
echo "Scenario 2: Phase A path, no sidecars"
REPO="$TMPDIR_BASE/repo2"
mkdir -p "$REPO/.claude/repo-analysis"
SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
ARTIFACT="$REPO/.claude/repo-analysis/$SHA.md"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "missing sidecars are denied" 2 "$RC" "missing shape-note sidecar" "$RESULT_STDERR"

# Scenario 3: Phase A path, sidecars present, every axis covered → allow
echo "Scenario 3: full coverage"
REPO="$TMPDIR_BASE/repo3"
mkdir -p "$REPO/.claude/repo-analysis"
SHA="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
ARTIFACT="$REPO/.claude/repo-analysis/$SHA.md"
cat > "$REPO/.claude/repo-analysis/.shape-note-$SHA.json" <<'EOF'
{"axes": ["src/", "skills/", "hooks/", "docker-compose.yml"]}
EOF
cat > "$REPO/.claude/repo-analysis/.read-manifest-$SHA.json" <<'EOF'
{"reads": ["src/index.ts", "src/util/foo.ts", "skills/onboarding/SKILL.md", "hooks/some-guard.sh", "docker-compose.yml"]}
EOF
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "full coverage is allowed" 0 "$RC" "" "$RESULT_STDERR"

# Scenario 4: Phase A path, sidecars present, one axis uncovered → deny
echo "Scenario 4: one axis uncovered"
REPO="$TMPDIR_BASE/repo4"
mkdir -p "$REPO/.claude/repo-analysis"
SHA="cccccccccccccccccccccccccccccccccccccccc"
ARTIFACT="$REPO/.claude/repo-analysis/$SHA.md"
cat > "$REPO/.claude/repo-analysis/.shape-note-$SHA.json" <<'EOF'
{"axes": ["src/", "skills/", "hooks/", "docker-compose.yml"]}
EOF
# Note: NO reads under `hooks/`
cat > "$REPO/.claude/repo-analysis/.read-manifest-$SHA.json" <<'EOF'
{"reads": ["src/index.ts", "skills/onboarding/SKILL.md", "docker-compose.yml"]}
EOF
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "uncovered axis is denied" 2 "$RC" "hooks/" "$RESULT_STDERR"

# Scenario 5: single-file axis covered exactly → allow
echo "Scenario 5: single-file axis covered exactly"
REPO="$TMPDIR_BASE/repo5"
mkdir -p "$REPO/.claude/repo-analysis"
SHA="dddddddddddddddddddddddddddddddddddddddd"
ARTIFACT="$REPO/.claude/repo-analysis/$SHA.md"
cat > "$REPO/.claude/repo-analysis/.shape-note-$SHA.json" <<'EOF'
{"axes": ["scripts/postinstall.js"]}
EOF
cat > "$REPO/.claude/repo-analysis/.read-manifest-$SHA.json" <<'EOF'
{"reads": ["scripts/postinstall.js"]}
EOF
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "single-file axis exact match is allowed" 0 "$RC" "" "$RESULT_STDERR"

echo ""
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
