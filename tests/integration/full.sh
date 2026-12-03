#!/usr/bin/env bash
# Full bootstrap test: runs the real base scripts with real apt and network
# access on a clean Ubuntu container, as root.
#
# Opt-in: `make test-linux-full`
#
# Coverage is the base bootstrap chain only (window manager, rust, node,
# AI and self-hosting scripts are exercised by the mocked integration suite):
#   00 env, 01 sudoers, 05 locale, 10 apt mirrors, 15 apt update,
#   20 apt install, 25 chsh zsh, 26-28 oh-my-zsh + plugins + themes
set -euo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RO_SRC="$(dirname "$TESTS")"
source "$TESTS/lib/common.sh"

section "full bootstrap (real apt + network; opt-in)"

if [ "$(id -un)" != "root" ]; then
  fail "run as root: docker compose run --user root -e HOME=/root ..."
  finish
fi
note "running as root, HOME=$HOME"

export CHEZMOI_FULL=true CHEZMOI_DISABLED=true
DATA='{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":false,"isDesktop":false,"isServer":true,"isFull":true,"hasAVX":true,"isDisabled":true}'

WORK=/tmp/full-render
rm -rf "$WORK"
mkdir -p "$WORK"

for n in 00 01 05 10 15 20 25 26 27 28; do
  f="$(ls "$RO_SRC"/.chezmoiscripts/run_before_"$n"-*.sh.tmpl)"
  out="$WORK/$(basename "$f" .tmpl)"
  chezmoi execute-template --source "$RO_SRC" --override-data "$DATA" < "$f" > "$out"
  section "run: $(basename "$out")"
  if bash "$out"; then
    pass "script finished"
  else
    fail "script failed"
  fi
done

section "results: packages and system state"
run_ok "zsh installed" command -v zsh
run_ok "neovim installed" command -v nvim
run_ok "bat installed" command -v batcat
run_ok "eza installed" command -v eza
run_ok "fzf installed" command -v fzf
assert_grep 'br.archive.ubuntu.com' /etc/apt/sources.list.d/ubuntu.sources "brazilian apt mirrors configured"
CODENAME="$(. /etc/os-release && printf '%s' "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"
assert_grep "^Suites: ${CODENAME} ${CODENAME}-updates ${CODENAME}-backports$" /etc/apt/sources.list.d/ubuntu.sources "apt suites use ${CODENAME}"
assert_grep "^Suites: ${CODENAME}-security$" /etc/apt/sources.list.d/ubuntu.sources "apt security suite uses ${CODENAME}"
assert_grep 'en_US.UTF-8' /etc/default/locale "locale configured"
run_ok "en_US.UTF-8 locale generated" bash -c "locale -a | grep -qi 'en_US.utf8'"
assert_grep 'NOPASSWD' /etc/sudoers.d/root "passwordless sudo entry written"
assert_eq "$(getent passwd root | cut -d: -f7)" "/usr/bin/zsh" "root default shell is zsh"
assert_file "$HOME/.oh-my-zsh/oh-my-zsh.sh"
assert_dir "$HOME/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting"
assert_dir "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
assert_dir "$HOME/.oh-my-zsh/custom/themes/powerlevel10k"
assert_dir "$HOME/.oh-my-zsh/custom/themes/spaceship-prompt"

section "deploy files with chezmoi (scripts excluded)"
rm -rf "$HOME/.config/chezmoi"
run_ok "chezmoi init" chezmoi init --source "$RO_SRC" --no-tty --promptDefaults
if timeout 300 chezmoi --source "$RO_SRC" apply --exclude=scripts --no-pager --no-tty </dev/null >/tmp/full-apply.log 2>&1; then
  pass "chezmoi apply --exclude=scripts exit 0"
else
  fail "chezmoi apply --exclude=scripts failed"
  tail -40 /tmp/full-apply.log
fi
assert_file "$HOME/.zshrc"
assert_grep 'p10k' "$HOME/.zshrc" ".zshrc loads powerlevel10k"
run_ok "zsh -n ~/.zshrc" zsh -n "$HOME/.zshrc"

finish
