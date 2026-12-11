#!/bin/bash

# Claude Code statusline: renders with coralline (vendored in ./coralline).
#
# Before rendering, stdin's rate limits are saved per account so the
# ai-usage-bar extension reads them instead of calling the usage API.
# The previous renderer is kept as statusline-legacy.sh.

here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
cfg_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
quota_dir="${XDG_RUNTIME_DIR:-$HOME/.cache}/ai-usage-bar"

input=$(cat)

save_rate_limits() {
  local account file tmp

  account=$(basename "$cfg_dir")
  file="${quota_dir}/claude-${account#.}.json"

  mkdir -p "$quota_dir" 2>/dev/null || return
  tmp=$(mktemp "${file}.XXXXXX" 2>/dev/null) || return

  # resets_at stays an epoch, so the file does not age.
  if jq -e '
      select(.rate_limits.five_hour != null or .rate_limits.seven_day != null)
      | {updated_at: (now | floor), rate_limits: (.rate_limits | {five_hour, seven_day})}
    ' <<<"$input" >"$tmp" 2>/dev/null; then
    mv -f "$tmp" "$file"
  else
    rm -f "$tmp"
  fi
}

[[ -n $input ]] && save_rate_limits

printf '%s' "$input" | exec bash "$here/coralline/statusline.sh"
