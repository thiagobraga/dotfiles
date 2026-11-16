#!/bin/bash
# statusline.sh - Claude-style minimalist statusline for Antigravity

set -euo pipefail
INPUT_JSON=$(cat)

# ─── ANSI Helpers ────────────────────────────────────────────────────────────
R="\033[0m"
B="\033[1m"
C_CYAN="\033[36m"
C_GREEN="\033[32m"
C_RED="\033[31m"
C_YELLOW="\033[33m"
C_GRAY="\033[90m"
C_WHITE="\033[97m"
C_PINK="\033[38;5;204m"

# ─── Parse JSON ──────────────────────────────────────────────────────────────
{
  read -r USED_PCT
  read -r SUBAGENTS
  read -r MODEL_ID
  read -r MODEL_NAME
  read -r CWD
  read -r GEMINI_5H
  read -r GEMINI_WK
  read -r TP_5H
  read -r TP_WK
  read -r ARGON_5H
  read -r ARGON_WK
  read -r GEMINI_5H_RESET
  read -r GEMINI_WK_RESET
  read -r TP_5H_RESET
  read -r TP_WK_RESET
  read -r ARGON_5H_RESET
  read -r ARGON_WK_RESET
  read -r PLAN_TIER || true
  read -r CYCLE_MODE || true
} <<< "$(
  echo "$INPUT_JSON" | jq -r '
    def q_rem(keys): (
      [keys[] as $k | .quota[$k] | select(. != null and .remaining_fraction != null) | .remaining_fraction][0]
      | if . != null then ((. * 1000 | round) / 10) else -1 end
    );
    def q_rst(keys): (
      [keys[] as $k | .quota[$k] | select(. != null and .reset_in_seconds != null) | .reset_in_seconds][0] // -1
    );
    (.context_window.used_percentage // 0),
    (if .subagents | type == "array" then (.subagents | length) else 0 end),
    (.model.id // ""),
    (.model.display_name // ""),
    (.cwd // ""),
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
    q_rst(["gemini-argon-wtu-weekly", "gemini-argon-weekly", "argon-weekly"]),
    (.plan_tier // ""),
    (.cycle_mode // "")
  ' 2>/dev/null || printf "0\n0\n\n\n\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n\n\n"
)"



MODEL_DISP="${MODEL_NAME:-$MODEL_ID}"
[ -z "$MODEL_DISP" ] && MODEL_DISP="Unknown Model"

# Git branch logic
run_with_timeout() {
  if command -v timeout &>/dev/null; then
    timeout 1s "$@"
  else
    "$@"
  fi
}

GIT_DIR="${CWD:-.}"
VCS_BRANCH=$(run_with_timeout git -C "$GIT_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
VCS_DIRTY="false"
if [ -n "$VCS_BRANCH" ]; then
  if run_with_timeout git -C "$GIT_DIR" status --porcelain 2>/dev/null | grep -q .; then
    VCS_DIRTY="true"
  fi
fi

DIR_NAME=$(basename "$GIT_DIR")
[ -z "$DIR_NAME" ] || [ "$DIR_NAME" = "." ] && DIR_NAME="~"

if [ -n "$VCS_BRANCH" ]; then
  if [ "$VCS_DIRTY" = "true" ]; then
    BRANCH_STR="${C_GREEN}(${VCS_BRANCH}${C_RED}*${C_GREEN})${R}"
  else
    BRANCH_STR="${C_GREEN}(${VCS_BRANCH})${R}"
  fi
  DIR_BRANCH="${C_CYAN}${DIR_NAME} ${BRANCH_STR}"
else
  DIR_BRANCH="${C_CYAN}${DIR_NAME}${R}"
fi

# Context usage
PCT_FMT=$(LC_NUMERIC=C printf "%.0f" "$USED_PCT")
CTX_STR="✍️  ${C_GREEN}${PCT_FMT}%${R}"

# Line 1
LINE1="${C_CYAN}${MODEL_DISP}${R} ${C_GRAY}|${R} ${CTX_STR} ${C_GRAY}|${R} ${DIR_BRANCH}"

format_time() {
  local sec=$1
  if [ -z "$sec" ] || [ "$sec" -le 0 ]; then
    echo -n ""
    return
  fi
  local days=$((sec / 86400))
  local rem=$((sec % 86400))
  local hours=$((rem / 3600))
  rem=$((rem % 3600))
  local mins=$((rem / 60))

  if [ "$days" -gt 0 ]; then
    if [ "$hours" -gt 0 ]; then echo -n "${days}d ${hours}h"
    else echo -n "${days}d"
    fi
  elif [ "$hours" -gt 0 ]; then
    if [ "$mins" -gt 0 ]; then echo -n "${hours}h ${mins}m"
    else echo -n "${hours}h"
    fi
  elif [ "$mins" -gt 0 ]; then
    echo -n "${mins}m"
  else
    echo -n "<1m"
  fi
}

make_dots_and_pct() {
  local rem_pct=$1
  if [ "$rem_pct" = "-1" ] || [ -z "$rem_pct" ]; then
    echo -n "${C_GRAY}○○○○○○○○○○${R}   0%"
    return
  fi

  local rem_int=${rem_pct%.*}
  rem_int=${rem_int:-0}

  local used_int=$(( 100 - rem_int ))
  [ "$used_int" -lt 0 ] && used_int=0
  [ "$used_int" -gt 100 ] && used_int=100

  local color="$C_GREEN"
  if [ "$used_int" -ge 90 ]; then
    color="$C_RED"
  elif [ "$used_int" -ge 70 ]; then
    color="$C_YELLOW"
  fi

  local filled=$((used_int / 10))
  [ "$filled" -gt 10 ] && filled=10

  local bar=""
  for ((i=0; i<10; i++)); do
    if [ "$i" -lt "$filled" ]; then
      bar="${bar}${color}●${R}"
    else
      bar="${bar}${color}○${R}"
    fi
  done

  printf "%s %s%4s%s" "$bar" "$color" "${used_int}%" "$R"
}

format_reset_time() {
  local sec=$1
  if [ -z "$sec" ] || [ "$sec" -le 0 ]; then
    echo ""
  else
    if date --version &>/dev/null; then
      date -d "@$(( $(date +%s) + sec ))" "+%-H:%M" 2>/dev/null || format_time "$sec"
    else
      format_time "$sec"
    fi
  fi
}

format_reset_time_weekly() {
  local sec=$1
  if [ -z "$sec" ] || [ "$sec" -le 0 ]; then
    echo ""
  else
    if date --version &>/dev/null; then
      date -d "@$(( $(date +%s) + sec ))" "+%d/%m %-H:%M" 2>/dev/null || format_time "$sec"
    else
      format_time "$sec"
    fi
  fi
}

# Strip ANSI escape codes for width calculation
strip_ansi() {
  echo -e "$1" | sed 's/\x1b\[[0-9;]*m//g'
}

# Build a single quota cell: "label  ●●●●○○○○○○  NN% time"
# Outputs the ANSI-colored string
make_cell() {
  local label="$1" q_val="$2" reset_sec="$3" reset_fn="$4"
  if [ "$q_val" = "-1" ] || [ -z "$q_val" ]; then
    echo ""
    return
  fi
  local rst=""
  rst=$($reset_fn "$reset_sec")
  [ -n "$rst" ] && rst=" ${rst}"
  local dots
  dots=$(make_dots_and_pct "$q_val")
  printf "%s  %s${C_GRAY}%s${R}" "$label" "$dots" "$rst"
}

COL_WIDTH=35  # fixed left-column width so "weekly" aligns across rows

# Pad a colored string to a visible width
pad_to() {
  local str="$1" target_w="$2"
  local visible
  visible=$(strip_ansi "$str")
  local cur_w=${#visible}
  local pad=$((target_w - cur_w))
  [ "$pad" -lt 0 ] && pad=0
  printf "%s%*s" "$str" "$pad" ""
}

has_quota_val() {
  [ -n "$1" ] && [ "$1" != "-1" ]
}

# Build one row: "<group> 5h  ...        weekly  ..." (or "<group>        weekly  ..." when 5h is absent)
make_group_row() {
  local group_name="$1" label_5h="$2" val_5h="$3" rst_5h="$4" val_wk="$5" rst_wk="$6"

  if ! has_quota_val "$val_5h" && ! has_quota_val "$val_wk"; then
    return
  fi

  local left_cell="$group_name"
  if has_quota_val "$val_5h"; then
    left_cell=$(make_cell "$label_5h" "$val_5h" "$rst_5h" "format_reset_time")
  fi

  local right_cell=""
  if has_quota_val "$val_wk"; then
    right_cell=$(make_cell "weekly" "$val_wk" "$rst_wk" "format_reset_time_weekly")
  fi

  if [ -n "$right_cell" ]; then
    printf "%s%s" "$(pad_to "$left_cell" "$COL_WIDTH")" "$right_cell"
  else
    printf "%s" "$left_cell"
  fi
}

QUOTA_LINES=()
for row in \
  "$(make_group_row "gemini" "gemini 5h" "$GEMINI_5H" "$GEMINI_5H_RESET" "$GEMINI_WK" "$GEMINI_WK_RESET")" \
  "$(make_group_row "claude" "claude 5h" "$TP_5H" "$TP_5H_RESET" "$TP_WK" "$TP_WK_RESET")" \
  "$(make_group_row "argon"  "argon  5h" "$ARGON_5H" "$ARGON_5H_RESET" "$ARGON_WK" "$ARGON_WK_RESET")"
do
  [ -n "$row" ] && QUOTA_LINES+=("$row")
done

case "$CYCLE_MODE" in
  "plan")
    MODE_TEXT="Plan mode: research & plan only"
    MODE_ICON="⏸"
    MODE_COLOR="\033[38;5;37m"   # Teal
    ;;
  "accept-edits")
    MODE_TEXT="Accept-edits mode: file edits auto-approved"
    MODE_ICON="▶▶"
    MODE_COLOR="\033[31m"  # Red (matches C_RED)
    ;;
  "bypass-permissions")
    MODE_TEXT="Bypass permissions mode: full auto"
    MODE_ICON="▶▶"
    MODE_COLOR="\033[38;5;204m"  # Pink
    ;;
  "auto")
    MODE_TEXT="Auto mode"
    MODE_ICON="▶▶"
    MODE_COLOR="\033[38;5;220m"  # Yellow
    ;;
  "default"|"")
    MODE_TEXT="Default mode"
    MODE_ICON="⏸"
    MODE_COLOR="\033[38;5;243m"  # Grey
    ;;
  *)
    MODE_TEXT="Mode: $CYCLE_MODE"
    MODE_ICON="▶▶"
    MODE_COLOR="\033[38;5;220m"  # Yellow fallback
    ;;
esac

LINE4="${MODE_COLOR}${MODE_ICON} ${MODE_TEXT}${R} ${C_GRAY}(shift+tab to cycle)${R}"

echo -e "$LINE1"
if [ "${#QUOTA_LINES[@]}" -gt 0 ]; then
  for row in "${QUOTA_LINES[@]}"; do
    echo -e "$row"
  done
fi
echo -e "$LINE4"
