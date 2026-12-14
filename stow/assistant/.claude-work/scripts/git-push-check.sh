#!/bin/bash
# PreToolUse: Prompt diff review before git push
# Input: JSON via stdin (includes tool_input)
# Output: Warning message to stderr (non-blocking)

input=$(cat)

# Extract bash command
if command -v jq &>/dev/null; then
  cmd=$(echo "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)
else
  cmd=$(echo "$input" | grep -oP '"command"\s*:\s*"\K[^"]+' | head -1)
fi

[ -z "$cmd" ] && exit 0

# Detect git push
if echo "$cmd" | grep -qE 'git\s+push'; then
  # Check for uncommitted changes
  if git rev-parse --is-inside-work-tree &>/dev/null; then
    unstaged=$(git diff --stat 2>/dev/null)
    staged=$(git diff --cached --stat 2>/dev/null)

    if [ -n "$unstaged" ] || [ -n "$staged" ]; then
      echo "[Hook] Uncommitted changes detected before git push:" >&2
      [ -n "$staged" ] && echo "  Staged: $(echo "$staged" | tail -1)" >&2
      [ -n "$unstaged" ] && echo "  Unstaged: $(echo "$unstaged" | tail -1)" >&2
    fi

    # Show what will be pushed
    branch=$(git branch --show-current 2>/dev/null)
    ahead=$(git rev-list --count "@{upstream}..HEAD" 2>/dev/null)
    if [ -n "$ahead" ] && [ "$ahead" -gt 0 ]; then
      echo "[Hook] $branch: pushing $ahead commit(s)" >&2
    fi
  fi
fi

exit 0
