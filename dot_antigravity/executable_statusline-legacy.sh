#!/bin/bash

# Antigravity CLI statusline (matches Claude Code statusline style).
#
#   Gemini 4 Neon ◑ medium user@example.com · ctx 12% · planner (main*)
#
#   gemini 5h  ●●●○○○○○○○  32% ⟳ 14:20    weekly  ●○○○○○○○○○  10% ⟳ 05/11 20:02
#   claude 5h  ○○○○○○○○○○   0%            weekly  ○○○○○○○○○○   0%
#   ▶▶ Accept-edits mode: file edits auto-approved (shift+tab to cycle)

set -f

# Settings
# ==============================================================
readonly BAR_WIDTH=10
readonly COL_WIDTH=37
readonly QUOTA_DIR="${XDG_RUNTIME_DIR:-$HOME/.cache}/ai-usage-bar"

# Colors (truecolor, matching ~/.claude/statusline.sh)
# ==============================================================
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

# Helpers
# ==============================================================
escape_text() {
  printf '%s' "${1//\\/\\\\}"
}

round() {
  local n=${1:-0} int frac=0
  int=${n%%.*}
  int=${int:-0}
  [[ $n == *.* ]] && frac=${n#*.}
  ((${frac:0:1} >= 5)) && ((int++))
  printf '%s' "$int"
}

color_for_pct() {
  local pct=$1
  ((pct >= 90)) && { printf '%s' "$red"; return; }
  ((pct >= 70)) && { printf '%s' "$yellow"; return; }
  ((pct >= 50)) && { printf '%s' "$orange"; return; }
  printf '%s' "$green"
}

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

  printf '%s' "${bar_color}${filled_str}${dim}${empty_str}${reset}"
}

format_reset() {
  local sec=$1 style=$2 fmt out epoch now
  [[ -z $sec || $sec == -1 ]] && return
  ((sec <= 0)) && return

  case "$style" in
    time)     fmt='%H:%M' ;;
    datetime) fmt='%d/%m %H:%M' ;;
    *)        fmt='%b %-d' ;;
  esac

  printf -v now '%(%s)T' -1
  epoch=$((now + sec))

  out=$(date -j -r "$epoch" +"$fmt" 2>/dev/null) ||
    out=$(date -d "@$epoch" +"$fmt" 2>/dev/null) || return

  printf '%s' "${out,,}"
}

strip_ansi() {
  printf '%b' "$1" | sed 's/\x1b\[[0-9;]*m//g'
}

pad_to() {
  local str=$1 target_w=$2 visible cur_w pad
  visible=$(strip_ansi "$str")
  cur_w=${#visible}
  pad=$((target_w - cur_w))
  ((pad < 0)) && pad=0
  printf '%s%*s' "$str" "$pad" ""
}

# Input parsing
# ==============================================================
load_stdin_fields() {
  local IFS=$'\x1f'

  read -r model_id model_name effort email cwd pct_used cycle_mode \
    gemini_5h gemini_wk tp_5h tp_wk argon_5h argon_wk \
    gemini_5h_rst gemini_wk_rst tp_5h_rst tp_wk_rst argon_5h_rst argon_wk_rst \
    <<<"$(jq -r '
      def q_rem(keys): (
        [keys[] as $k | .quota[$k] | select(. != null and .remaining_fraction != null) | .remaining_fraction][0]
        | if . != null then ((. * 1000 | round) / 10) else -1 end
      );
      def q_rst(keys): (
        [keys[] as $k | .quota[$k] | select(. != null and .reset_in_seconds != null) | .reset_in_seconds][0] // -1
      );
      [
        (.model.id // ""),
        (.model.display_name // ""),
        (.model.effort // ""),
        (.email // ""),
        (.cwd // ""),
        (.context_window.used_percentage // 0 | floor),
        (.cycle_mode // ""),
        q_rem(["gemini-5h"]),
        q_rem(["gemini-weekly"]),
        q_rem(["3p-5h"]),
        q_rem(["3p-weekly"]),
        q_rem(["gemini-argon-wtu-5h", "gemini-argon-5h", "argon-5h"]),
        q_rem(["gemini-argon-wtu-weekly", "gemini-argon-weekly", "argon-weekly"]),
        q_rst(["gemini-5h"]),
        q_rst(["gemini-weekly"]),
        q_rst(["3p-5h"]),
        q_rst(["3p-weekly"]),
        q_rst(["gemini-argon-wtu-5h", "gemini-argon-5h", "argon-5h"]),
        q_rst(["gemini-argon-wtu-weekly", "gemini-argon-weekly", "argon-weekly"])
      ] | map(. // "" | tostring) | join("\u001f")
    ' <<<"$input" 2>/dev/null)"

  model_name=${model_name:-${model_id:-Antigravity}}
  pct_used=${pct_used:-0}

  # Avoid "Gemini 4 Neon (Medium) ◑ medium" duplication when effort is present
  if [[ -n $effort ]]; then
    model_name=$(sed -E 's/ \((Low|Medium|High|XHigh|Max)\)$//i' <<<"$model_name")
  fi
}

# Saves this account's quota so ai-usage-bar reads it instead of calling the
# API. reset_in_seconds becomes an absolute resets_at because the file outlives
# the moment it was written.
save_quota() {
  local account file tmp

  account=$(basename "${AGY_GEMINI_DIR:-$HOME/.gemini}")
  file="${QUOTA_DIR}/antigravity-${account#.}.json"

  mkdir -p "$QUOTA_DIR" 2>/dev/null || return
  tmp=$(mktemp "${file}.XXXXXX" 2>/dev/null) || return

  if jq -e '
      select((.quota // {}) | length > 0)
      | (now | floor) as $now
      | {
          email: (.email // null),
          updated_at: $now,
          quota: (.quota | map_values(
            . + {resets_at: (if .reset_in_seconds then $now + (.reset_in_seconds | floor) else null end)}
          ))
        }' <<<"$input" >"$tmp" 2>/dev/null; then
    mv -f "$tmp" "$file"
  else
    rm -f "$tmp"
  fi
}

load_project() {
  local status line oid=""

  [[ -z $cwd || $cwd == null ]] && cwd=$PWD
  dirname=$(basename "$cwd")
  [[ -z $dirname || $dirname == "." ]] && dirname="~"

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

  [[ $git_branch == "(detached)" ]] && git_branch=${oid:0:7}
}

# Rendering
# ==============================================================
render_effort() {
  [[ -z $effort ]] && return
  case "$effort" in
    high | xhigh | max) printf '%s' " ${magenta}● $(escape_text "$effort")${reset}" ;;
    low)                printf '%s' " ${dim}◔ $(escape_text "$effort")${reset}" ;;
    *)                  printf '%s' " ${dim}◑ $(escape_text "$effort")${reset}" ;;
  esac
}

render_header() {
  local header

  header="${blue}$(escape_text "$model_name")${reset}$(render_effort)"
  [[ -n $email ]] && header+=" ${dim}$(escape_text "$email")${reset}"
  header+="${sep}${dim}ctx${reset} $(color_for_pct "$pct_used")${pct_used}%${reset}"
  header+="${sep}${cyan}$(escape_text "$dirname")${reset}"

  [[ -n $git_branch ]] &&
    header+=" ${green}($(escape_text "$git_branch")${red}${git_dirty}${green})${reset}"

  printf '%s' "$header"
}

has_quota_val() {
  [[ -n $1 && $1 != -1 ]]
}

render_quota_cell() {
  local label=$1 rem_pct=$2 reset_sec=$3 style=$4
  local rem_int used_int when cell

  rem_int=$(round "$rem_pct")
  used_int=$((100 - rem_int))
  ((used_int < 0)) && used_int=0
  ((used_int > 100)) && used_int=100

  cell="${white}${label}${reset}  $(build_bar "$used_int" "$BAR_WIDTH")"
  cell+=" $(color_for_pct "$used_int")$(printf '%3d' "$used_int")%${reset}"

  when=$(format_reset "$reset_sec" "$style")
  [[ -n $when ]] && cell+=" ${dim}⟳${reset} ${white}${when}${reset}"

  printf '%s' "$cell"
}

render_group_row() {
  local group=$1 label_5h=$2 val_5h=$3 rst_5h=$4 val_wk=$5 rst_wk=$6
  local left_cell right_cell=""

  if ! has_quota_val "$val_5h" && ! has_quota_val "$val_wk"; then
    return
  fi

  if has_quota_val "$val_5h"; then
    left_cell=$(render_quota_cell "$label_5h" "$val_5h" "$rst_5h" time)
  else
    left_cell="${white}${group}${reset}"
  fi

  if has_quota_val "$val_wk"; then
    right_cell=$(render_quota_cell "weekly" "$val_wk" "$rst_wk" datetime)
  fi

  if [[ -n $right_cell ]]; then
    printf '%s%s' "$(pad_to "$left_cell" "$COL_WIDTH")" "$right_cell"
  else
    printf '%s' "$left_cell"
  fi
}

render_rates() {
  local rows=() row IFS=$'\n'

  for row in \
    "$(render_group_row "gemini" "gemini 5h" "$gemini_5h" "$gemini_5h_rst" "$gemini_wk" "$gemini_wk_rst")" \
    "$(render_group_row "claude" "claude 5h" "$tp_5h" "$tp_5h_rst" "$tp_wk" "$tp_wk_rst")" \
    "$(render_group_row "argon"  "argon  5h" "$argon_5h" "$argon_5h_rst" "$argon_wk" "$argon_wk_rst")"
  do
    [[ -n $row ]] && rows+=("$row")
  done

  printf '%s' "${rows[*]}"
}

render_mode() {
  local mode_text mode_icon mode_color

  case "$cycle_mode" in
    plan)
      mode_text="Plan mode: research & plan only"
      mode_icon="⏸"
      mode_color="$cyan"
      ;;
    accept-edits)
      mode_text="Accept-edits mode: file edits auto-approved"
      mode_icon="▶▶"
      mode_color="$red"
      ;;
    bypass-permissions)
      mode_text="Bypass permissions mode: full auto"
      mode_icon="▶▶"
      mode_color="$magenta"
      ;;
    auto)
      mode_text="Auto mode"
      mode_icon="▶▶"
      mode_color="$yellow"
      ;;
    default | "")
      mode_text="Default mode"
      mode_icon="⏸"
      mode_color="$dim"
      ;;
    *)
      mode_text="Mode: $cycle_mode"
      mode_icon="▶▶"
      mode_color="$yellow"
      ;;
  esac

  printf '%s' "${mode_color}${mode_icon} ${mode_text}${reset} ${dim}(shift+tab to cycle)${reset}"
}

main() {
  local rates

  input=$(cat)
  [[ -z $input ]] && { printf "Antigravity"; return 0; }

  load_stdin_fields
  save_quota
  load_project
  rates=$(render_rates)

  printf '%b' "$(render_header)"
  [[ -n $rates ]] && printf '\n%b' "$rates"
  printf '\n%b' "$(render_mode)"
}

main
exit 0
