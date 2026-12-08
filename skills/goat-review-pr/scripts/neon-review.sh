#!/usr/bin/env bash
#
# neon-review.sh — runs the Gemini Neon leg of the GOAT PR review.
#
# Gemini Neon runs through the Antigravity CLI (`agy`), not the gemini CLI.
# The skill calls this single, reviewed script instead of invoking agy
# directly.
#
# Usage:
#   neon-review.sh <output-file> <review-pack-file> [prompt]
#
#   <output-file>       Path to write the review (stdout+stderr) to. Required.
#   <review-pack-file>  Path to the review pack markdown file. agy is told to
#                       read it, and its directory is added to the workspace
#                       with --add-dir. Passing the path instead of inlining
#                       the content keeps large packs under the argv limit.
#   [prompt]            Instructions to append after the read instruction.
#                       Defaults to a generic review request.
#
# Environment:
#   GOAT_NEON_MODEL     agy model id. Default: gemini-4-neon-medium.
#                       List options with `agy models`.
#
# Runs synchronously and writes everything to <output-file>; the caller is
# expected to background the invocation (run_in_background: true). Run it
# from the repo root so agy can read source files for context.

set -uo pipefail

usage="usage: neon-review.sh <output-file> <review-pack-file> [prompt]"

OUT="${1:-}"
if [[ -z "$OUT" ]]; then
  echo "$usage" >&2
  exit 2
fi

PACK_FILE="${2:-}"
if [[ -z "$PACK_FILE" ]]; then
  echo "$usage" >&2
  exit 2
fi

if [[ ! -r "$PACK_FILE" ]]; then
  echo "review pack not readable: $PACK_FILE" > "$OUT"
  touch "${OUT}.done"
  exit 1
fi

MODEL="${GOAT_NEON_MODEL:-gemini-4-neon-medium}"
INSTRUCTIONS="${3:-Review the pull request in the review pack. Report at most 7 findings.}"
PACK_DIR=$(cd "$(dirname "$PACK_FILE")" && pwd)
PACK_ABS="$PACK_DIR/$(basename "$PACK_FILE")"

PROMPT="You are reviewing a pull request. Read the review pack at ${PACK_ABS} first. It contains the PR metadata, work item, changed-file list, and the complete diff against the PR's true base branch. Do NOT run git diff, git status, or git log, and do NOT compute your own diff. Do NOT modify any files. Read source files in the current repository only when you need context beyond the diff.

${INSTRUCTIONS}"

if ! command -v agy >/dev/null 2>&1; then
  echo "agy CLI not found on PATH; skipping Gemini Neon review." > "$OUT"
  touch "${OUT}.done"
  exit 127
fi

# --model           Gemini Neon (override with GOAT_NEON_MODEL)
# --dangerously-skip-permissions
#                   approve every tool call, like Codex (danger-full-access)
#                   and the old Gemini leg (-y). Headless agy cannot prompt,
#                   and a tool call that needs a prompt ends the WHOLE run
#                   with no review, so an allow-list is too fragile.
# --sandbox         the guard instead: no network, no writes outside the
#                   workspace
# --add-dir         lets agy read the review pack outside the repo (e.g. /tmp)
# --print-timeout   self-terminate before the skill's 15-minute deadline
# -p                run headless with the given prompt
# The tr filter strips NUL and other control bytes. If they reach model
# context as a tool result, the session wedges with 400s on every request.
agy --model "$MODEL" --dangerously-skip-permissions --sandbox \
  --add-dir "$PACK_DIR" --print-timeout 14m \
  -p "$PROMPT" 2>&1 | LC_ALL=C tr -d '\000-\010\013-\037\177' > "$OUT"
status=$?

if [[ $status -ne 0 ]]; then
  echo "" >> "$OUT"
  echo "agy exited with status $status" >> "$OUT"
fi

# Completion marker for wait-for-files.sh. $OUT exists (empty) from launch, so
# the waiter needs a file that appears only when Neon is actually done.
touch "${OUT}.done"

exit $status
