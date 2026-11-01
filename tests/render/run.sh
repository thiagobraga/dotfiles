#!/usr/bin/env bash
# Template render matrix tests.
#
# Renders every *.tmpl with chezmoi's execute-template across a matrix of
# environment data (server/desktop, full/minimal, ubuntu/non-ubuntu, WSL,
# windows) and checks that:
#   - templates render without leaving {{ markers behind
#   - scripts render non-empty exactly for the environments they guard
#   - rendered bash scripts pass `bash -n`
#   - rendered zsh config passes `zsh -n`
#
# Add new scripts to the expectation table in renders_nonempty() below.
set -euo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RO_SRC="$(dirname "$TESTS")"
source "$TESTS/lib/common.sh"

# chezmoi and find need to traverse the whole tree; the read-only mount can
# contain unreadable paths (e.g. .remember), so work on a private copy
# (copy_repo drops .git and .remember).
SRC="${TMPDIR:-/tmp}/render-src"
copy_repo "$RO_SRC" "$SRC"

OUT="${TMPDIR:-/tmp}/render-out"
rm -rf "$OUT"
mkdir -p "$OUT"

CELLS=(server-minimal server-full desktop-minimal desktop-full wsl-minimal wsl-full linux-non-ubuntu windows)

cell_data() {
  case "$1" in
    server-minimal)   echo '{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":false,"isDesktop":false,"isServer":true,"isFull":false,"hasAVX":true,"isDisabled":true}' ;;
    server-full)      echo '{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":false,"isDesktop":false,"isServer":true,"isFull":true,"hasAVX":true,"isDisabled":false}' ;;
    desktop-minimal)  echo '{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":false,"isDesktop":true,"isServer":false,"isFull":false,"hasAVX":true,"isDisabled":true}' ;;
    desktop-full)     echo '{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":false,"isDesktop":true,"isServer":false,"isFull":true,"hasAVX":true,"isDisabled":false}' ;;
    wsl-minimal)      echo '{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":true,"isDesktop":false,"isServer":false,"isFull":false,"hasAVX":true,"isDisabled":true}' ;;
    wsl-full)         echo '{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":true,"isDesktop":false,"isServer":false,"isFull":true,"hasAVX":true,"isDisabled":true}' ;;
    linux-non-ubuntu) echo '{"isLinux":true,"isWindows":false,"isUbuntu":false,"isWsl":false,"isDesktop":false,"isServer":true,"isFull":true,"hasAVX":true,"isDisabled":true}' ;;
    windows)          echo '{"isLinux":false,"isWindows":true,"isUbuntu":false,"isWsl":false,"isDesktop":false,"isServer":false,"isFull":false,"hasAVX":false,"isDisabled":true}' ;;
    *) echo "unknown cell: $1" >&2; exit 2 ;;
  esac
}

# renders_nonempty <cell> <template key>; 0=expect content, 1=expect empty, 2=unknown
# Template keys are repository paths with the .tmpl suffix removed.
renders_nonempty() {
  local cell="$1" key="$2"
  case "$key" in
    # No template guard: rendered everywhere, including the windows cell.
    run_before_00-chezmoi-env.sh|dot_AGENTS.md|dot_claude/CLAUDE.md|dot_zshrc|Documents/PowerShell/Microsoft.PowerShell_profile.ps1)
      return 0 ;;
    # {{ if .isLinux }}
    run_before_01-sudoers.sh|run_before_05-locale.sh|run_before_15-apt-update.sh|run_before_25-chsh-zsh.sh|run_before_26-oh-my-zsh.sh|run_before_27-oh-my-zsh-plugins.sh|run_before_28-oh-my-zsh-themes.sh)
      case "$cell" in server-*|desktop-*|wsl-*|linux-non-ubuntu) return 0 ;; *) return 1 ;; esac ;;
    # {{ if .isUbuntu }}
    run_before_10-apt-mirrors.sh|run_before_20-apt-install.sh)
      case "$cell" in server-*|desktop-*|wsl-*) return 0 ;; *) return 1 ;; esac ;;
    # {{ if and .isLinux .isFull }}
    run_before_30-nvm.sh|run_before_33-npm-packages.sh|run_before_40-rust.sh|run_before_41-rust-crates.sh|run_before_45-python.sh|run_before_55-docker.sh)
      case "$cell" in server-full|desktop-full|wsl-full|linux-non-ubuntu) return 0 ;; *) return 1 ;; esac ;;
    # {{ if and .isLinux .isFull (not .isDisabled) }}  (disabled is the default)
    run_before_50-ai-related.sh|run_before_60-self-hosting.sh)
      case "$cell" in server-full|desktop-full) return 0 ;; *) return 1 ;; esac ;;
    # {{ if and .isLinux .isDesktop }}
    run_before_65-default-apps.sh|run_before_70-gnome-customizations.sh)
      case "$cell" in desktop-*) return 0 ;; *) return 1 ;; esac ;;
    # {{ if and .isLinux .isDesktop .isFull }}
    run_before_21-apt-install-desktop.sh|run_before_22-nerd-font-install.sh|run_before_71-gnome-extensions.sh)
      case "$cell" in desktop-full) return 0 ;; *) return 1 ;; esac ;;
    *) return 2 ;;
  esac
}

# chezmoi skips a script when its rendered content is whitespace-only. The
# guarded templates therefore wrap their shebang inside the guard, so a
# non-matching environment renders to just "\n". body() mirrors that rule by
# stripping the shebang line and all whitespace.
body() { sed '1{/^#!.*$/d}' "$1" | tr -d '[:space:]'; }

mapfile -t TMPLS < <(cd "$SRC" && find . -name '*.tmpl' \
  -not -path './.git/*' -not -path './.remember/*' -not -path './tests/*' | sort)

WINDOWS_PS1='.chezmoiscripts/run_onchange_70-windows.ps1.tmpl'

for cell in "${CELLS[@]}"; do
  data="$(cell_data "$cell")"
  mkdir -p "$OUT/$cell"
  section "render: $cell"

  for rel in "${TMPLS[@]}"; do
    f="${rel#./}"
    key="${f%.tmpl}"
    key="${key#.chezmoiscripts/}"
    out="$OUT/$cell/$key"
    mkdir -p "$(dirname "$out")"

    # The config template is covered by the init/apply integration tests.
    if [ "$f" = ".chezmoi.toml.tmpl" ]; then
      note "skip $f (covered by integration init/apply)"
      continue
    fi

    chezmoi execute-template --source "$SRC" --override-data "$data" < "$SRC/$f" > "$out"

    if grep -q '{{' "$out"; then
      fail "$cell/$key: unrendered template markers remain"
    fi

    # The PS1 script is guarded on {{ .chezmoi.os }}, which cannot be
    # overridden; its PowerShell body is linted/tested by the tests/windows
    # suite (extraction) and exercised end-to-end by the Windows VM.
    if [ "$f" = "$WINDOWS_PS1" ]; then
      if [ "$cell" = windows ]; then
        note "$cell/$key: skipped (renders only on real Windows; covered by tests/windows)"
      else
        if grep -q 'Install-WingetApps' "$out"; then
          fail "$cell/$key: windows-only body rendered on linux"
        else
          pass "$cell/$key: no PowerShell body on linux"
        fi
      fi
      continue
    fi

    rc=0
    renders_nonempty "$cell" "$key" || rc=$?
    b="$(body "$out")"
    case "$rc" in
      0)
        if [ -n "$b" ]; then pass "$cell/$key: rendered"; else fail "$cell/$key: expected content, rendered empty"; fi ;;
      1)
        if [ -n "$b" ]; then fail "$cell/$key: expected empty, got content ($(wc -c <"$out") bytes)"; else pass "$cell/$key: empty as expected"; fi ;;
      *)
        fail "$cell/$key: unknown template, add expectations to renders_nonempty()" ;;
    esac

    if [ "$rc" = 0 ] && [ -n "$b" ] && [[ "$key" == *.sh ]]; then
      if bash -n "$out" 2>"$out.syntax"; then
        pass "$cell/$key: bash -n"
      else
        fail "$cell/$key: bash syntax error"; cat "$out.syntax"
      fi
    fi
  done
done

section "zsh syntax"
if zsh -n "$OUT/desktop-full/dot_zshrc" 2>/tmp/zshrc.err; then
  pass "rendered dot_zshrc passes zsh -n"
else
  fail "rendered dot_zshrc: zsh syntax error"; cat /tmp/zshrc.err
fi
if zsh -n "$SRC/dot_aliases" 2>/tmp/aliases.err; then
  pass "dot_aliases passes zsh -n"
else
  fail "dot_aliases: zsh syntax error"; cat /tmp/aliases.err
fi

finish
