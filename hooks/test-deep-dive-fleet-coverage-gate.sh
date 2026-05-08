#!/usr/bin/env bash
# test-deep-dive-fleet-coverage-gate.sh

set -uo pipefail

HOOK="$(dirname "$0")/deep-dive-fleet-coverage-gate.sh"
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

SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
SLUG="some-stream"
SHA_SLUG="${SHA}__${SLUG}"

setup_repo() {
  local repo="$1"
  rm -rf "$repo"
  mkdir -p "$repo/.claude/repo-analysis/deep-dive/$SHA_SLUG"
}

write_plan() {
  local repo="$1"; shift
  python3 - "$repo/.claude/repo-analysis/.fleet-plan-${SHA_SLUG}.json" "$@" <<'PYEOF'
import json, sys
out = sys.argv[1]
files = sys.argv[2:]
mid = len(files) // 2 or 1
plan = {
  "repo_root": "/tmp/fake",
  "scope": [],
  "totalBytes": sum(100 for _ in files),
  "totalFiles": len(files),
  "agents": [
    {"id": "agent-1", "files": files[:mid], "bytes": 100*len(files[:mid])},
    {"id": "agent-2", "files": files[mid:], "bytes": 100*len(files[mid:])},
  ],
  "filteredOut": [],
}
plan["agents"] = [a for a in plan["agents"] if a["files"]]
open(out, "w").write(json.dumps(plan))
PYEOF
}

write_summary() {
  local path="$1"; shift
  {
    echo "# summary"
    echo "<files-read>"
    for f in "$@"; do echo "$f"; done
    echo "</files-read>"
  } > "$path"
}

# 1. Non-deep-dive write path → no-op
echo "Scenario 1: non-deep-dive path"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"/tmp/random.md"}}' | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "non-deep-dive path is allowed" 0 "$RC" "" "$RESULT_STDERR"

# 2. Missing fleet plan → deny
echo "Scenario 2: missing fleet plan"
REPO="$TMPDIR_BASE/repo2"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "missing fleet plan denied" 2 "$RC" "missing fleet plan" "$RESULT_STDERR"

# 3. Plan present, no agent summaries → deny
echo "Scenario 3: no agent summaries"
REPO="$TMPDIR_BASE/repo3"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
write_plan "$REPO" "src/a.ts" "src/b.ts"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "no summaries denied" 2 "$RC" "no agent-*.md" "$RESULT_STDERR"

# 4. Full coverage → allow
echo "Scenario 4: full coverage"
REPO="$TMPDIR_BASE/repo4"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
write_plan "$REPO" "src/a.ts" "src/b.ts" "src/c.ts" "src/d.ts"
write_summary "$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-1.md" "src/a.ts" "src/b.ts"
write_summary "$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-2.md" "src/c.ts" "src/d.ts"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "full coverage allowed" 0 "$RC" "" "$RESULT_STDERR"

# 5. One file from manifest unread → deny, listing missing file
echo "Scenario 5: one file unread"
REPO="$TMPDIR_BASE/repo5"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
write_plan "$REPO" "src/a.ts" "src/b.ts" "src/c.ts" "src/d.ts"
write_summary "$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-1.md" "src/a.ts" "src/b.ts"
# agent-2 only Read 1 of its 2 files
write_summary "$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-2.md" "src/c.ts"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "missing file denied" 2 "$RC" "src/d.ts" "$RESULT_STDERR"

# 6. Summary missing files-read block → deny
echo "Scenario 6: summary missing files-read"
REPO="$TMPDIR_BASE/repo6"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
write_plan "$REPO" "src/a.ts"
echo "# bare summary" > "$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-1.md"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "summary missing files-read denied" 2 "$RC" "no <files-read> block" "$RESULT_STDERR"

# 7. Out-of-scope reads (extras) → still allow, surface info
echo "Scenario 7: extras allowed"
REPO="$TMPDIR_BASE/repo7"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
write_plan "$REPO" "src/a.ts" "src/b.ts"
write_summary "$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-1.md" "src/a.ts" "src/b.ts" "extra/oops.ts"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "extras allowed" 0 "$RC" "out-of-scope reads" "$RESULT_STDERR"

# 8. Summary contains a heading with literal <files-read>...</files-read> in
#    the heading TEXT, plus a real block on its own lines. With the old
#    non-greedy single-block regex, the heading would shadow the real block
#    and the gate would falsely deny. The fixed regex requires start-of-line
#    anchoring and unions all blocks, so the real list is found.
echo "Scenario 8: trap heading does not shadow real block"
REPO="$TMPDIR_BASE/repo8"
setup_repo "$REPO"
ARTIFACT="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG.md"
write_plan "$REPO" "src/a.ts" "src/b.ts"
SUMMARY="$REPO/.claude/repo-analysis/deep-dive/$SHA_SLUG/agent-1.md"
{
  echo "# trapped summary"
  echo ""
  echo "## <files-read>...</files-read> block"
  echo "<files-read>"
  echo "src/a.ts"
  echo "src/b.ts"
  echo "</files-read>"
} > "$SUMMARY"
RESULT_STDERR="$(printf '{"tool_input":{"file_path":"%s"}}' "$ARTIFACT" | "$HOOK" 2>&1 1>/dev/null)"; RC=$?
expect "trap heading does not shadow real block" 0 "$RC" "" "$RESULT_STDERR"

echo ""
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
