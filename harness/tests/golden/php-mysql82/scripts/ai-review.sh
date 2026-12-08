#!/usr/bin/env bash
# ai-review.sh — independent AI review of the changes about to be pushed (or staged).
#
# "Generator != verifier": the reviewer must be a DIFFERENT tool/model from the one that
# wrote the code. Configure it with env vars, so any two independent subscriptions work:
#
#   AI_REVIEW_TOOL    opencode (default) | claude | dsh | none
#   AI_REVIEW_MODEL   reviewer model     (default: opencode/kimi-k3.1-pro)
#   OPENCODE_BIN      path to opencode   (default: auto-detect, incl. ~/.opencode/bin/opencode)
#
# It reads .review-log.md so dismissed findings are not re-raised.
#
# Exit codes: 0 pass (or nothing to review / reviewer disabled),
#             1 blocking findings (VERDICT: FAIL),
#             2 the reviewer could not run or gave no verdict.
set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

# ---- what to review: everything since the base branch, plus uncommitted edits.
# At pre-push time the index is empty, so `git diff --cached` alone would review nothing;
# this covers the commits being pushed and any working-tree changes on top.
BASE="$(git merge-base HEAD @{upstream} 2>/dev/null \
     || git merge-base HEAD origin/main 2>/dev/null \
     || git merge-base HEAD main 2>/dev/null || true)"
DIFF=""
if [ -n "$BASE" ]; then
  DIFF="$(git diff "$BASE"...HEAD 2>/dev/null || true)"
fi
DIFF="${DIFF}
$(git diff HEAD 2>/dev/null || true)"   # staged + unstaged changes vs HEAD

if [ -z "$(printf '%s\n' "$DIFF" | sed '/^[[:space:]]*$/d')" ]; then
  echo "No changes to review."
  exit 0
fi

AI_REVIEW_TOOL="${AI_REVIEW_TOOL:-opencode}"
AI_REVIEW_MODEL="${AI_REVIEW_MODEL:-opencode/kimi-k3.1-pro}"

if [ "$AI_REVIEW_TOOL" = none ]; then
  echo "AI review is disabled (AI_REVIEW_TOOL=none)."
  exit 0
fi

REVIEW_LOG=""
if [ -f "$REPO_ROOT/.review-log.md" ]; then
  REVIEW_LOG="$(cat "$REPO_ROOT/.review-log.md")"
fi

PROMPT="You are an independent code reviewer. Review the git diff below.
Rules:
1. Consult the review log below and do NOT repeat a finding that is already dismissed there.
2. Report ONLY real defects: logic bugs, security vulnerabilities, leaked secrets, data races,
   and performance problems. Ignore style, naming and formatting.
3. If there are no real defects, write exactly 'VERDICT: PASS' and stop.
4. If there are real defects, list each one with its file and line, and write exactly
   'VERDICT: FAIL' as the last line.

Review log (dismissed findings — do not repeat):
${REVIEW_LOG:-"(none)"}

DIFF:
$DIFF"

run_opencode() {
  local bin="${OPENCODE_BIN:-}"
  if [ -z "$bin" ]; then
    bin="$(command -v opencode 2>/dev/null || true)"
    [ -z "$bin" ] && [ -x "$HOME/.opencode/bin/opencode" ] && bin="$HOME/.opencode/bin/opencode"
  fi
  if [ -z "$bin" ]; then
    echo "error: opencode not found — set OPENCODE_BIN or put opencode on PATH" >&2
    return 127
  fi
  "$bin" run -m "$AI_REVIEW_MODEL" "$PROMPT"
}

run_claude() {
  command -v claude >/dev/null 2>&1 || { echo "error: claude not found — npm i -g @anthropic-ai/claude-code" >&2; return 127; }
  claude -p --model "$AI_REVIEW_MODEL" "$PROMPT"
}

run_dsh() {
  command -v dsh >/dev/null 2>&1 || { echo "error: dsh not found" >&2; return 127; }
  # dsh headless has no --model flag: the model is set in the profile config.
  dsh --profile headless "$PROMPT"
}

echo "Running independent AI review ($AI_REVIEW_TOOL / $AI_REVIEW_MODEL)..."
case "$AI_REVIEW_TOOL" in
  opencode) RESULT="$(run_opencode)" || { echo "AI review could not run." >&2; exit 2; } ;;
  claude)   RESULT="$(run_claude)"   || { echo "AI review could not run." >&2; exit 2; } ;;
  dsh)      RESULT="$(run_dsh)"      || { echo "AI review could not run." >&2; exit 2; } ;;
  *) echo "error: unknown AI_REVIEW_TOOL '$AI_REVIEW_TOOL' (opencode|claude|dsh|none)" >&2; exit 2 ;;
esac

printf '%s\n' "$RESULT"

if printf '%s\n' "$RESULT" | grep -q "VERDICT: FAIL"; then
  echo "Review failed. Fix the findings, or record a deliberate exception in .review-log.md."
  exit 1
fi
if printf '%s\n' "$RESULT" | grep -q "VERDICT: PASS"; then
  echo "AI review passed."
  exit 0
fi
echo "No VERDICT in the review output; treating as inconclusive." >&2
exit 2
