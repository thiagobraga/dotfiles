#!/bin/bash

# Claude Code statusline.
#
# Claude Code pipes a JSON document to stdin on every refresh; this script
# turns it into a two-part display:
#
#   Opus 5.5 ● high · ctx 12% · scripts (main*)       <- header
#                                                     <- blank line
#   current ●●●○○○○○○○  32% ⟳ 14:20                   <- 5h rate limit
#   weekly  ●○○○○○○○○○  10% ⟳ 05/11 20:02             <- 7d rate limit
#   extra   ●○○○○○○○○○  $1.20/$50.00 ⟳ dec 1          <- extra usage
#
# Header:
#   model + effort level · context window used
#   project dir (git branch, "*" when dirty)
#
# Rate rows (percent bar colored green/orange/yellow/red by usage):
#   current  5-hour window, reset shown as HH:MM
#   weekly   7-day window,  reset shown as DD/MM HH:MM
#   extra    monthly extra-usage credits, only when enabled
#
# Rate limits come from stdin when available. The OAuth usage API supplies
# the "extra" row and, when stdin has no rate limits, the other two rows:
#   - stdin has rates: usage API called once per session (extra only)
#   - stdin has none:  usage API cached CACHE_FALLBACK_AGE seconds
# A failed call is retried after CACHE_RETRY_AGE seconds.

set -f

# Settings
# ==============================================================
# Tunables shared by every function below.

readonly CACHE_DIR="${XDG_RUNTIME_DIR:-$HOME/.cache}/claude"
readonly CFG_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
readonly CACHE_FALLBACK_FILE="${CACHE_DIR}/statusline-usage-cache-$(basename "$CFG_DIR").json"
readonly CACHE_FALLBACK_AGE=60
readonly CACHE_RETRY_AGE=60
readonly CACHE_STALE_DAYS=1
readonly QUOTA_DIR="${XDG_RUNTIME_DIR:-$HOME/.cache}/ai-usage-bar"
readonly BAR_WIDTH=10
readonly DEFAULT_CONTEXT_SIZE=200000

# Colors
# ==============================================================
# Truecolor escapes, expanded by printf when the line is printed.

blue='\033[38;2;0;153;255m'
orange='\033[38;2;255;176;85m'
green='\033[38;2;0;175;80m'
cyan='\033[38;2;86;182;194m'
red='\033[38;2;255;85;85m'
yellow='\033[38;2;230;200;0m'
white='\033[38;2;220;220;220m'
magenta='\033[38;2;180;140;255m'
dim='\033[2m'
reset='\033[0m'

sep=" ${dim}·${reset} "

# Input helpers
# ==============================================================
# Read many JSON fields with a single jq call.

# jq_fields
# --------------------------------------------------------------
# jq_fields <json> <expr, expr, ...>
# Prints the values joined by the ASCII unit separator, so empty values
# survive `IFS=$'\x1f' read`. Prints nothing when <json> is not valid.
jq_fields() {
  jq -r "[$2] | map(. // \"\" | tostring) | join(\"\u001f\")" <<<"$1" 2>/dev/null
}

# Display helpers
# ==============================================================
# Formatting shared by the header and the rate rows: text, colors, bars
# and dates.

# escape_text
# --------------------------------------------------------------
# Output goes through printf "%b", so backslashes in dynamic text (dir,
# branch, model) must be doubled or they would be read as escapes.
escape_text() {
  printf '%s' "${1//\\/\\\\}"
}

# round
# --------------------------------------------------------------
# Rounds a non-negative decimal ("32.4" -> 32, "0.5" -> 1) without forking.
round() {
  local n=${1:-0} int frac=0

  int=${n%%.*}
  int=${int:-0}
  [[ $n == *.* ]] && frac=${n#*.}
  ((${frac:0:1} >= 5)) && ((int++))

  printf '%s' "$int"
}

# color_for_pct
# --------------------------------------------------------------
# Usage color: green < 50 <= orange < 70 <= yellow < 90 <= red.
color_for_pct() {
  local pct=$1

  ((pct >= 90)) && { printf "$red"; return; }
  ((pct >= 70)) && { printf "$yellow"; return; }
  ((pct >= 50)) && { printf "$orange"; return; }
  printf "$green"
}

# build_bar
# --------------------------------------------------------------
# Bar "●●●○○○○○○○": filled dots in usage color, empty dots dimmed.
build_bar() {
  local pct=$1 width=$2 i filled empty bar_color
  local filled_str="" empty_str=""

  ((pct < 0)) && pct=0
  ((pct > 100)) && pct=100

  filled=$((pct * width / 100))
  empty=$((width - filled))
  bar_color=$(color_for_pct "$pct")

  for ((i = 0; i < filled; i++)); do filled_str+="●"; done
  for ((i = 0; i < empty; i++)); do empty_str+="○"; done

  printf "${bar_color}${filled_str}${dim}${empty_str}${reset}"
}

# format_epoch_time
# --------------------------------------------------------------
# Epoch -> text. Styles: time "14:20", datetime "05/11 20:02", date "nov 5".
format_epoch_time() {
  local epoch=$1 style=$2 fmt out

  [[ -z $epoch || $epoch == null || $epoch == 0 ]] && return

  case "$style" in
    time)     fmt='%H:%M' ;;
    datetime) fmt='%d/%m %H:%M' ;;
    *)        fmt='%b %-d' ;;
  esac

  # BSD date first (macOS), GNU date otherwise.
  out=$(date -j -r "$epoch" +"$fmt" 2>/dev/null) ||
    out=$(date -d "@$epoch" +"$fmt" 2>/dev/null)

  printf '%s' "${out,,}"
}

# iso_to_epoch
# --------------------------------------------------------------
# ISO-8601 -> epoch seconds. Fails on empty/null (GNU date treats "" as today).
iso_to_epoch() {
  local iso=$1 epoch stripped tz=()

  [[ -z $iso || $iso == null ]] && return 1

  epoch=$(date -d "$iso" +%s 2>/dev/null) && { echo "$epoch"; return 0; }

  # BSD date cannot parse offsets: strip them, force UTC when zero-offset.
  stripped="${iso%%.*}"
  stripped="${stripped%%Z}"
  stripped="${stripped%%+*}"
  stripped="${stripped%%-[0-9][0-9]:[0-9][0-9]}"
  [[ $iso == *Z* || $iso == *+00:00* || $iso == *-00:00* ]] && tz=(TZ=UTC)

  epoch=$(env "${tz[@]}" date -j -f "%Y-%m-%dT%H:%M:%S" "$stripped" +%s 2>/dev/null) ||
    epoch=$(env "${tz[@]}" date -d "${stripped/T/ }" +%s 2>/dev/null)

  [[ -n $epoch ]] || return 1
  echo "$epoch"
}

# Quota snapshot
# ==============================================================

# save_rate_limits
# --------------------------------------------------------------
# Saves stdin's rate limits per account so ai-usage-bar reads them instead of
# calling the usage API. resets_at stays an epoch, so the file does not age.
save_rate_limits() {
  local account file tmp

  account=$(basename "$CFG_DIR")
  file="${QUOTA_DIR}/claude-${account#.}.json"

  mkdir -p "$QUOTA_DIR" 2>/dev/null || return
  tmp=$(mktemp "${file}.XXXXXX" 2>/dev/null) || return

  if jq -e '
      select(.rate_limits.five_hour != null or .rate_limits.seven_day != null)
      | {updated_at: (now | floor), rate_limits: (.rate_limits | {five_hour, seven_day})}
    ' <<<"$input" >"$tmp" 2>/dev/null; then
    mv -f "$tmp" "$file"
  else
    rm -f "$tmp"
  fi
}

# Header data
# ==============================================================
# Loads what the header line shows: model, effort, context, project and git.

# load_stdin_fields
# --------------------------------------------------------------
# Every stdin field the script needs, extracted by a single jq call.
# Context % is Claude's own figure, else computed from the token counts.
load_stdin_fields() {
  local IFS=$'\x1f'

  read -r model_name effort cwd pct_used session_id \
    five_hour_pct five_hour_reset_epoch seven_day_pct seven_day_reset_epoch \
    <<<"$(jq_fields "$input" '
      (.model.display_name // "Claude"),
      .effort.level,
      .cwd,
      (.context_window as $c
        | ($c.used_percentage
           // (([$c.current_usage.input_tokens,
                 $c.current_usage.cache_creation_input_tokens,
                 $c.current_usage.cache_read_input_tokens] | map(. // 0) | add)
               * 100 / (($c.context_window_size // 0)
                        | if . == 0 then '"$DEFAULT_CONTEXT_SIZE"' else . end))
           // 0)
        | floor),
      (.session_id // "default"),
      .rate_limits.five_hour.used_percentage,
      .rate_limits.five_hour.resets_at,
      .rate_limits.seven_day.used_percentage,
      .rate_limits.seven_day.resets_at')"

  # Defaults for when stdin was empty or not valid JSON.
  model_name=${model_name:-Claude}
  pct_used=${pct_used:-0}
  session_id=${session_id:-default}

  [[ -n $five_hour_pct ]] && five_hour_pct=$(round "$five_hour_pct")
  [[ -n $seven_day_pct ]] && seven_day_pct=$(round "$seven_day_pct")
}

# resolve_effort
# --------------------------------------------------------------
# Header "● high": falls back to the user's configured effort level.
resolve_effort() {
  [[ -n $effort ]] && return

  effort=$(jq -r '.effortLevel // "default"' "$CFG_DIR/settings.json" 2>/dev/null)
}

# load_project
# --------------------------------------------------------------
# Header "scripts (main*)": project dir, git branch and dirty marker.
# One `git status` gives branch, detached HEAD and dirty state.
load_project() {
  local status line oid=""

  [[ -z $cwd || $cwd == null ]] && cwd=$PWD
  dirname=$(basename "$cwd")

  git_branch=""
  git_dirty=""
  status=$(git -C "$cwd" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null) || return

  while IFS= read -r line; do
    case "$line" in
      "# branch.oid "*)  oid=${line#"# branch.oid "} ;;
      "# branch.head "*) git_branch=${line#"# branch.head "} ;;
      "#"*)              ;;
      *)                 git_dirty="*"; break ;;
    esac
  done <<<"$status"

  # Detached HEAD (rebase, bisect, tag): show the short commit hash.
  [[ $git_branch == "(detached)" ]] && git_branch=${oid:0:7}
}

# Usage API: OAuth token
# ==============================================================
# Finds the OAuth token used to call the usage API. Each source prints the
# token or nothing; find_oauth_token tries them in priority order.

# token_from_env
# --------------------------------------------------------------
token_from_env() {
  printf '%s' "${CLAUDE_CODE_OAUTH_TOKEN:-}"
}

# token_from_keychain
# --------------------------------------------------------------
# macOS keychain.
token_from_keychain() {
  local blob

  command -v security >/dev/null 2>&1 || return
  blob=$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null)
  jq -r '.claudeAiOauth.accessToken // empty' <<<"$blob" 2>/dev/null
}

# token_from_file
# --------------------------------------------------------------
# ~/.claude/.credentials.json
token_from_file() {
  local creds_file="${CFG_DIR}/.credentials.json"

  [[ -f $creds_file ]] || return
  jq -r '.claudeAiOauth.accessToken // empty' "$creds_file" 2>/dev/null
}

# token_from_secret_tool
# --------------------------------------------------------------
# libsecret (GNOME keyring).
token_from_secret_tool() {
  local blob

  command -v secret-tool >/dev/null 2>&1 || return
  blob=$(timeout 2 secret-tool lookup service "Claude Code-credentials" 2>/dev/null)
  jq -r '.claudeAiOauth.accessToken // empty' <<<"$blob" 2>/dev/null
}

# find_oauth_token
# --------------------------------------------------------------
# First token found wins, in priority order.
find_oauth_token() {
  local finder token

  for finder in token_from_env token_from_keychain token_from_file token_from_secret_tool; do
    token=$($finder)
    [[ -n $token && $token != null ]] && { printf '%s' "$token"; return 0; }
  done

  return 1
}

# Usage API: fetch and cache
# ==============================================================
# $cache_file / $cache_max_age (0 = never expires) are set by
# load_rate_limits. An empty cache file marks a failed fetch.

# cache_is_fresh
# --------------------------------------------------------------
cache_is_fresh() {
  local limit=$cache_max_age mtime now

  [[ -f $cache_file ]] || return 1
  [[ -s $cache_file ]] || limit=$CACHE_RETRY_AGE
  ((limit == 0)) && return 0

  mtime=$(stat -c %Y "$cache_file" 2>/dev/null || stat -f %m "$cache_file" 2>/dev/null)
  printf -v now '%(%s)T' -1
  ((now - mtime < limit))
}

# request_usage
# --------------------------------------------------------------
# Prints the usage JSON on success; fails on missing token or bad response.
request_usage() {
  local token response

  token=$(find_oauth_token) || return 1

  response=$(curl -s --max-time 5 \
    -H "Accept: application/json" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $token" \
    -H "anthropic-beta: oauth-2025-04-20" \
    -H "User-Agent: claude-code/2.1.34" \
    "https://api.anthropic.com/api/oauth/usage" 2>/dev/null)

  jq -e '.five_hour' <<<"$response" >/dev/null 2>&1 || return 1
  printf '%s' "$response"
}

# write_cache
# --------------------------------------------------------------
# Atomic write (temp file + mv) so concurrent sessions never read half a
# file. Also drops per-session caches of old sessions.
write_cache() {
  local tmp

  tmp=$(mktemp "$CACHE_DIR/.tmp.XXXXXX") || return
  printf '%s\n' "$1" >"$tmp" && mv -f "$tmp" "$cache_file"

  find "$CACHE_DIR" -name 'extra-*.json' -mtime +"$CACHE_STALE_DAYS" -delete 2>/dev/null
}

# fetch_usage
# --------------------------------------------------------------
# Fresh cache, else API (then cached), else stale cache.
fetch_usage() {
  local response

  cache_is_fresh && { cat "$cache_file"; return; }

  mkdir -p -m 700 "$CACHE_DIR"

  if response=$(request_usage); then
    write_cache "$response"
    printf '%s' "$response"
    return
  fi

  # Failed: touch the cache so the next retry waits CACHE_RETRY_AGE (no
  # stall on every refresh), and serve whatever stale data it holds.
  touch "$cache_file"
  cat "$cache_file" 2>/dev/null
}

# Rate limits
# ==============================================================
# Loads current (5h), weekly (7d) and extra usage. Stdin wins; the usage
# API fills in when stdin has no rate_limits.

# load_usage_fields
# --------------------------------------------------------------
# Parses the usage JSON (see fetch_usage): extra flag always, and the 5h/7d
# rates only when stdin did not provide them.
load_usage_fields() {
  local IFS=$'\x1f' fields u5 r5 u7 r7

  fields=$(jq_fields "$usage_data" '
    .five_hour.utilization, .five_hour.resets_at,
    .seven_day.utilization, .seven_day.resets_at,
    .extra_usage.is_enabled')
  [[ -n $fields ]] || return

  read -r u5 r5 u7 r7 extra_enabled <<<"$fields"
  [[ -n $five_hour_pct ]] && return

  five_hour_pct=$(round "$u5")
  five_hour_reset_epoch=$(iso_to_epoch "$r5")
  seven_day_pct=$(round "$u7")
  seven_day_reset_epoch=$(iso_to_epoch "$r7")
}

# load_rate_limits
# --------------------------------------------------------------
# With stdin rates, the API only feeds "extra" (credits change rarely), so
# it is called once per session. Without them it also feeds the 5h/7d rows,
# so it is refreshed every CACHE_FALLBACK_AGE seconds.
load_rate_limits() {
  extra_enabled="false"

  if [[ -n $five_hour_pct ]]; then
    cache_file="${CACHE_DIR}/extra-${session_id}.json"
    cache_max_age=0
  else
    cache_file=$CACHE_FALLBACK_FILE
    cache_max_age=$CACHE_FALLBACK_AGE
  fi

  usage_data=$(fetch_usage)
  load_usage_fields
}

# Rendering: header
# ==============================================================
# Builds the first line: model, effort, context, project and git.

# render_effort
# --------------------------------------------------------------
# Effort marker next to the model: "● high", "◔ low", "◑ default".
render_effort() {
  case "$effort" in
    high | xhigh | max) printf '%s' "${magenta}● $(escape_text "$effort")${reset}" ;;
    low)                printf '%s' "${dim}◔ $(escape_text "$effort")${reset}" ;;
    *)                  printf '%s' "${dim}◑ $(escape_text "$effort")${reset}" ;;
  esac
}

# render_header
# --------------------------------------------------------------
# "Opus 5.5 ● high · ctx 12% · scripts (main*)"
render_header() {
  local header account

  account=$(jq -r '.oauthAccount.emailAddress // empty' \
    "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.claude.json" 2>/dev/null)

  header="${blue}$(escape_text "$model_name")${reset} $(render_effort)"
  [[ -n $account ]] && header+=" ${dim}$(escape_text "$account")${reset}"
  header+="${sep}${dim}ctx${reset} $(color_for_pct "$pct_used")${pct_used}%${reset}"
  header+="${sep}${cyan}$(escape_text "$dirname")${reset}"

  [[ -n $git_branch ]] &&
    header+=" ${green}($(escape_text "$git_branch")${red}${git_dirty}${green})${reset}"

  printf '%s' "$header"
}

# Rendering: rate rows
# ==============================================================
# Builds the lines under the header: current, weekly and extra.

# render_rate_row
# --------------------------------------------------------------
# "<label>  ●●●○○○○○○○  32% ⟳ <reset time>"
render_rate_row() {
  local label=$1 pct=$2 reset_epoch=$3 style=$4 when row

  row="${white}$(printf '%-7s' "$label")${reset} $(build_bar "$pct" "$BAR_WIDTH")"
  row+=" $(color_for_pct "$pct")$(printf '%3d' "$pct")%${reset}"

  when=$(format_epoch_time "$reset_epoch" "$style")
  [[ -n $when ]] && row+=" ${dim}⟳${reset} ${white}${when}${reset}"

  printf '%s' "$row"
}

# next_month_start
# --------------------------------------------------------------
# First day of next month, e.g. "dec 1" (BSD date first, GNU otherwise).
next_month_start() {
  local out

  out=$(date -v+1m -v1d +"%b %-d" 2>/dev/null) ||
    out=$(date -d "$(date +%Y-%m-01) +1 month" +"%b %-d" 2>/dev/null)

  printf '%s' "${out,,}"
}

# render_extra_row
# --------------------------------------------------------------
# "extra   ●○○○○○○○○○ $1.20/$50.00 ⟳ dec 1"
render_extra_row() {
  local IFS=' ' pct used limit

  read -r pct used limit < <(
    jq -r '[(.extra_usage.utilization // 0),
            ((.extra_usage.used_credits // 0) / 100),
            ((.extra_usage.monthly_limit // 0) / 100)] | join(" ")' <<<"$usage_data" |
      awk '{printf "%.0f %.2f %.2f", $1, $2, $3}')

  printf '%s' "${white}$(printf '%-7s' extra)${reset} $(build_bar "$pct" "$BAR_WIDTH")"
  printf '%s' " $(color_for_pct "$pct")\$${used}${dim}/${reset}${white}\$${limit}${reset}"
  printf '%s' " ${dim}⟳${reset} ${white}$(next_month_start)${reset}"
}

# render_rates
# --------------------------------------------------------------
# Rows present depend on available data, joined by newlines.
render_rates() {
  local rows=() IFS=$'\n'

  [[ -n $five_hour_pct ]] &&
    rows+=("$(render_rate_row current "$five_hour_pct" "$five_hour_reset_epoch" time)")
  [[ -n $seven_day_pct ]] &&
    rows+=("$(render_rate_row weekly "$seven_day_pct" "$seven_day_reset_epoch" datetime)")
  [[ $extra_enabled == true ]] &&
    rows+=("$(render_extra_row)")

  printf '%s' "${rows[*]}"
}

# Main
# ==============================================================
# Reads stdin, loads every piece of data, then prints header and rate rows.

# main
# --------------------------------------------------------------
main() {
  local rates

  input=$(cat)
  [[ -z $input ]] && { printf "Claude"; return 0; }

  load_stdin_fields
  save_rate_limits
  resolve_effort
  load_project
  load_rate_limits

  rates=$(render_rates)

  printf "%b" "$(render_header)"
  [[ -n $rates ]] && printf "\n\n%b" "$rates"
}

main
exit 0
