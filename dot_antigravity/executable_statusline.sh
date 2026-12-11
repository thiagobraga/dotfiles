#!/bin/bash

# Antigravity (agy) statusline: renders with coralline, which is vendored under
# ~/.claude/coralline and reads agy's payload (quota map, product "antigravity").
# coralline has no segments for two payload fields, so they are handed to
# coralline.conf through the env: .email (seg_account) and .cycle_mode
# (seg_agymode, the mode chip at the end of the context row).
# The previous renderer is kept as statusline-legacy.sh.

input=$(cat)
CORALLINE_AGY=1
CORALLINE_AGY_EMAIL=$(jq -r '.email // empty' <<<"$input" 2>/dev/null)
CORALLINE_AGY_MODE=$(jq -r '.cycle_mode // "default"' <<<"$input" 2>/dev/null)
export CORALLINE_AGY CORALLINE_AGY_EMAIL CORALLINE_AGY_MODE

printf '%s' "$input" | exec bash "$HOME/.claude/coralline/statusline.sh"
