#!/bin/bash
set -euo pipefail

input=$(cat)
state=$(jq -r '.agent_state // "idle"' <<<"$input" 2>/dev/null || echo "idle")
title=$(jq -r '.conversation_title // empty' <<<"$input" 2>/dev/null || true)
cwd=$(jq -r '.workspace.current_dir // empty' <<<"$input" 2>/dev/null || true)

if [ -n "$title" ]; then
  label="$title"
elif [ -n "$cwd" ]; then
  label="agy: $(basename "$cwd")"
else
  label="agy"
fi

case "${state,,}" in
  idle|ready)
    printf '◎ %s\n' "$label"
    ;;
  *)
    printf '* %s\n' "$label"
    ;;
esac
