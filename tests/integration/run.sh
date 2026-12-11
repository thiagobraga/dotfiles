#!/usr/bin/env bash
# Containerized integration test for one Linux environment:
#
#   server-minimal        headless, minimal        (defaults)
#   server-full           headless, full           (CHEZMOI_FULL=true, not disabled)
#   server-full-disabled  headless, full but AI/self-hosting disabled
#   desktop-minimal       desktop detected via fake gnome binaries
#   desktop-full          desktop + full
#
# Steps:
#   1. copy the repo to a writable source dir (host repo stays untouched)
#   2. chezmoi init: assert detection data
#   3. dry-run -v: assert which scripts/files the plan contains per environment
#   4. chezmoi apply with mocked external tools (tests/mocks/bin on PATH):
#      real file deployment, real sudo/tee/chmod/chsh/locale, fake apt/docker/...
#   5. assert deployed artifacts, system state and mock call log
#   6. apply again (idempotency) and assert convergence with `chezmoi status`
set -euo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RO_SRC="$(dirname "$TESTS")"
source "$TESTS/lib/common.sh"

MODE="${1:-}"
case "$MODE" in
  server-minimal|server-full|server-full-disabled|desktop-minimal|desktop-full) ;;
  *) echo "usage: $0 <server-minimal|server-full|server-full-disabled|desktop-minimal|desktop-full>" >&2; exit 2 ;;
esac

# Login shells export USER/LOGNAME, but `docker compose run` does not set
# them. Scripts 55 and 60 use $USER, so provide it like a real session does.
export USER="$(id -un)" LOGNAME="$(id -un)"

SRC="$HOME/projects/dotfiles"
section "linux integration: $MODE"

FULL=false; DISABLED=true; DESKTOP=false
case "$MODE" in
  server-full)          FULL=true; DISABLED=false ;;
  server-full-disabled) FULL=true; DISABLED=true ;;
  desktop-minimal)      DESKTOP=true ;;
  desktop-full)         DESKTOP=true; FULL=true; DISABLED=false ;;
esac

note "copying repository to writable source: $SRC"
copy_repo "$RO_SRC" "$SRC"

export CHEZMOI_FULL="$FULL" CHEZMOI_DISABLED="$DISABLED"

# --- mocks ---------------------------------------------------------------
export MOCK_DIR="$HOME/.test-mocks" MOCK_LOG="$HOME/.test-mocks/calls.log"
rm -rf "$MOCK_DIR"
mkdir -p "$MOCK_DIR"
# Mocks invoked through sudo (e.g. `sudo apt-get`) run as root and must be
# able to append to the log, so keep the directory world-writable and the
# log world-writable (do not rely on root's DAC override).
chmod 777 "$MOCK_DIR"
: > "$MOCK_LOG"
chmod 666 "$MOCK_LOG"

if [ "$DESKTOP" = true ]; then
  mkdir -p "$HOME/test-bin"
  for b in gnome-shell gnome-session; do
    printf '#!/bin/sh\nexit 0\n' > "$HOME/test-bin/$b"
    chmod +x "$HOME/test-bin/$b"
  done
else
  rm -rf "$HOME/test-bin"
fi

export PATH="$SRC/tests/mocks/bin:$HOME/test-bin:$PATH"

if [ "$FULL" = true ]; then
  # The mocked `docker` binary makes scripts take the "docker is installed"
  # branch; create the docker group that the docker package would have made
  # so that usermod/add-to-group behaves like on a real machine.
  sudo groupadd -f docker
fi

# --- init and detection ----------------------------------------------------
section "init and detection"
rm -rf "$HOME/.config/chezmoi" "$HOME/.local/share/chezmoi"
run_ok "chezmoi init" chezmoi init --source "$SRC" --no-tty --promptDefaults
CFG="$HOME/.config/chezmoi/chezmoi.toml"
assert_file "$CFG"
sed -i 's/autoCommit = true/autoCommit = false/; s/autoPush = true/autoPush = false/' "$CFG"

CZM=(chezmoi --source "$SRC")
get_data() { "${CZM[@]}" data | jq -r "$1"; }

assert_eq "$(get_data .isLinux)" "true" "data: isLinux"
assert_eq "$(get_data .isUbuntu)" "true" "data: isUbuntu"
assert_eq "$(get_data .isWsl)" "false" "data: isWsl"
assert_eq "$(get_data .isWindows)" "false" "data: isWindows"
assert_eq "$(get_data .isFull)" "$FULL" "data: isFull=$FULL"
assert_eq "$(get_data .isDisabled)" "$DISABLED" "data: isDisabled=$DISABLED"
if [ "$DESKTOP" = true ]; then
  assert_eq "$(get_data .isDesktop)" "true" "data: isDesktop (fake gnome binaries)"
  assert_eq "$(get_data .isServer)" "false" "data: isServer"
else
  assert_eq "$(get_data .isDesktop)" "false" "data: isDesktop"
  assert_eq "$(get_data .isServer)" "true" "data: isServer"
fi

# --- plan -------------------------------------------------------------------
section "apply plan (dry-run -v)"
PLAN="$MOCK_DIR/plan.log"
if "${CZM[@]}" apply --dry-run -v --no-pager --no-tty >"$PLAN" 2>&1; then
  pass "dry-run ok"
else
  fail "dry-run failed (see $PLAN)"
fi

plan_has()   { if grep -q "a/.chezmoiscripts/$1" "$PLAN"; then pass "plan runs $1"; else fail "plan is missing $1"; fi; }
plan_lacks() { if grep -q "a/.chezmoiscripts/$1" "$PLAN"; then fail "plan unexpectedly runs $1"; else pass "plan skips $1"; fi; }

ALWAYS_SCRIPTS=(00-chezmoi-env.sh 01-sudoers.sh 05-locale.sh 15-apt-update.sh 25-chsh-zsh.sh 26-oh-my-zsh.sh 27-oh-my-zsh-plugins.sh 28-oh-my-zsh-themes.sh 98-chezmoi-dir.sh 99-start-zsh.sh)
UBUNTU_SCRIPTS=(10-apt-mirrors.sh 20-apt-install.sh)
FULL_SCRIPTS=(30-nvm.sh 33-npm-packages.sh 40-rust.sh 41-rust-crates.sh 45-python.sh 55-docker.sh)
GATED_SCRIPTS=(50-ai-related.sh 60-self-hosting.sh)
DESKTOP_SCRIPTS=(65-default-apps.sh 70-gnome-customizations.sh)
DESKTOP_FULL_SCRIPTS=(21-apt-install-desktop.sh 22-nerd-font-install.sh 71-gnome-extensions.sh)

for s in "${ALWAYS_SCRIPTS[@]}" "${UBUNTU_SCRIPTS[@]}"; do plan_has "$s"; done
if [ "$FULL" = true ]; then
  for s in "${FULL_SCRIPTS[@]}"; do plan_has "$s"; done
else
  for s in "${FULL_SCRIPTS[@]}"; do plan_lacks "$s"; done
fi
if [ "$FULL" = true ] && [ "$DISABLED" = false ]; then
  for s in "${GATED_SCRIPTS[@]}"; do plan_has "$s"; done
else
  for s in "${GATED_SCRIPTS[@]}"; do plan_lacks "$s"; done
fi
if [ "$DESKTOP" = true ]; then
  for s in "${DESKTOP_SCRIPTS[@]}"; do plan_has "$s"; done
else
  for s in "${DESKTOP_SCRIPTS[@]}"; do plan_lacks "$s"; done
fi
if [ "$DESKTOP" = true ] && [ "$FULL" = true ]; then
  for s in "${DESKTOP_FULL_SCRIPTS[@]}"; do plan_has "$s"; done
else
  for s in "${DESKTOP_FULL_SCRIPTS[@]}"; do plan_lacks "$s"; done
fi
plan_lacks "70-windows.ps1"

if grep -q 'a/\.zshrc ' "$PLAN"; then pass "plan deploys .zshrc"; else fail "plan is missing .zshrc"; fi
if grep -q 'a/AppData/' "$PLAN"; then fail "AppData must not deploy on linux"; else pass "AppData not in linux plan"; fi
if grep -q 'a/Documents/' "$PLAN"; then fail "Documents must not deploy on linux"; else pass "Documents not in linux plan"; fi
if grep -qE 'a/(tests|Makefile) ' "$PLAN"; then fail "repo/tooling files must not deploy"; else pass "tests/Makefile not deployed"; fi

# --- apply (mocked) ---------------------------------------------------------
# A leftover ~/.oh-my-zsh without .git must trigger a reinstall, not git pull.
mkdir -p "$HOME/.oh-my-zsh/custom/plugins/keep-me"
printf 'keep\n' > "$HOME/.oh-my-zsh/custom/plugins/keep-me/marker"

section "apply #1 (mocked external tools)"
if timeout 600 "${CZM[@]}" apply --no-pager --no-tty </dev/null >"$MOCK_DIR/apply-1.log" 2>&1; then
  pass "apply #1 exit 0"
else
  fail "apply #1 failed (log below)"
  tail -40 "$MOCK_DIR/apply-1.log"
fi
assert_no_grep 'command not found' "$MOCK_DIR/apply-1.log" "no missing commands in apply #1"
assert_file "$HOME/.oh-my-zsh/custom/plugins/keep-me/marker"
assert_no_grep '^git -C .*oh-my-zsh pull' "$MOCK_LOG" "broken oh-my-zsh reinstalled instead of pulled"

section "deployed files"
assert_file "$HOME/.zshrc"
assert_file "$HOME/.p10k.zsh"
assert_file "$HOME/.aliases"
assert_file "$HOME/.claude/CLAUDE.md"
run_ok "~/.claude/AGENTS.md symlinks to CLAUDE.md" bash -c '[ "$(readlink "$HOME/.claude/AGENTS.md")" = CLAUDE.md ]'
run_ok "~/.claude/GEMINI.md symlinks to CLAUDE.md" bash -c '[ "$(readlink "$HOME/.claude/GEMINI.md")" = CLAUDE.md ]'
# The repo's own CLAUDE.md/AGENTS.md/GEMINI.md are project instructions and
# must never be installed into $HOME.
assert_no_file "$HOME/CLAUDE.md"
assert_no_file "$HOME/AGENTS.md"
assert_no_file "$HOME/GEMINI.md"
# The "novo projeto" trigger references /p/projects/easy-social, so it is only
# rendered on full environments.
if [ "$FULL" = true ]; then
  assert_grep 'novo projeto' "$HOME/.claude/CLAUDE.md" "global CLAUDE.md has new-project trigger (full)"
else
  assert_no_grep 'novo projeto' "$HOME/.claude/CLAUDE.md" "global CLAUDE.md omits new-project trigger (minimal)"
fi
assert_file "$HOME/.vimrc"
assert_file "$HOME/.hushlogin"
assert_file "$HOME/.antigravity/statusline.sh"
assert_file "$HOME/.antigravity/statusline-legacy.sh"
assert_grep 'coralline/statusline.sh' "$HOME/.antigravity/statusline.sh" "agy statusline runs coralline"
assert_grep 'CORALLINE_AGY_EMAIL' "$HOME/.antigravity/statusline.sh" "agy statusline passes the payload email"
assert_grep 'CORALLINE_AGY_MODE' "$HOME/.antigravity/statusline.sh" "agy statusline passes the mode"
assert_grep '^seg_agymode()' "$HOME/.claude/coralline.conf" "coralline.conf defines seg_agymode"
assert_file "$HOME/.claude/statusline.sh"
assert_file "$HOME/.claude/statusline-legacy.sh"
assert_file "$HOME/.claude/coralline.conf"
assert_file "$HOME/.claude/coralline/statusline.sh"
assert_file "$HOME/.claude/coralline/themes/nord.conf"
assert_grep 'themes/nord.conf' "$HOME/.claude/coralline.conf" "coralline uses the nord theme"
assert_grep '^seg_branch()' "$HOME/.claude/coralline.conf" "coralline.conf defines seg_branch"
assert_grep '^seg_account()' "$HOME/.claude/coralline.conf" "coralline.conf defines seg_account"
assert_grep '^seg_ctx_gauge()' "$HOME/.claude/coralline.conf" "coralline.conf defines seg_ctx_gauge"
assert_grep '^seg_ctx_io()' "$HOME/.claude/coralline.conf" "coralline.conf defines seg_ctx_io"
assert_grep '^seg_ctx_cache()' "$HOME/.claude/coralline.conf" "coralline.conf defines seg_ctx_cache"
assert_file "$HOME/.config/bat/config"
assert_file "$HOME/.config/nvim/init.vim"
assert_file "$HOME/.config/terminator/config"
assert_mode "$HOME/.config" 700
assert_mode "$HOME/.config/chezmoi" 700
assert_mode "$HOME/.config/bat/config" 644
assert_no_dir "$HOME/Documents"
assert_no_dir "$HOME/AppData"
assert_no_dir "$HOME/tests"
assert_no_file "$HOME/Makefile"
# .editorconfig is intentionally excluded from deployment via .chezmoiignore
# (repo tooling file, kept only in the source).
assert_no_file "$HOME/.editorconfig"

section "system state (real tools)"
assert_file /etc/sudoers.d/tester
# The sudoers file is root-only readable (0440), so read it through sudo.
run_ok "passwordless sudo entry written" bash -c "sudo grep -q NOPASSWD /etc/sudoers.d/tester"
assert_eq "$(sudo stat -c %a /etc/sudoers.d/tester 2>/dev/null || true)" "440" "sudoers file mode 440"
assert_grep 'en_US.UTF-8' /etc/default/locale "locale written to /etc/default/locale"
run_ok "en_US.UTF-8 locale generated" bash -c "locale -a | grep -qi 'en_US.utf8'"
assert_eq "$(getent passwd tester | cut -d: -f7)" "/usr/bin/zsh" "default shell is zsh"
assert_grep 'br.archive.ubuntu.com' /etc/apt/sources.list.d/ubuntu.sources "brazilian apt mirrors configured"
CODENAME="$(. /etc/os-release && printf '%s' "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"
assert_grep "^Suites: ${CODENAME} ${CODENAME}-updates ${CODENAME}-backports$" /etc/apt/sources.list.d/ubuntu.sources "apt suites use ${CODENAME}"
assert_grep "^Suites: ${CODENAME}-security$" /etc/apt/sources.list.d/ubuntu.sources "apt security suite uses ${CODENAME}"

section "script behavior (mock call log)"
assert_grep '^apt-get update' "$MOCK_LOG" "apt-get update ran"
assert_grep '^apt-get install .*neovim' "$MOCK_LOG" "essential packages installed"
assert_grep 'Upgrading installed apt packages \(0 B/12\.8 MB\)' "$MOCK_DIR/apply-1.log" "apt upgrade size keeps units"
assert_grep '^wget .*ohmyzsh/master/tools/install\.sh' "$MOCK_LOG" "oh-my-zsh installer downloaded"
assert_grep '^git clone https://github\.com/zsh-users/zsh-syntax-highlighting' "$MOCK_LOG" "zsh plugins cloned"
assert_grep '^git clone https://github\.com/romkatv/powerlevel10k' "$MOCK_LOG" "powerlevel10k cloned"

if [ "$DESKTOP" = true ]; then
  assert_grep '^gsettings set org\.gnome\.desktop\.peripherals\.touchpad' "$MOCK_LOG" "gnome touchpad settings applied"
  assert_grep '^xdg-mime default nemo\.desktop' "$MOCK_LOG" "nemo set as default file manager"
  assert_grep '^update-alternatives --set x-terminal-emulator' "$MOCK_LOG" "terminator set as default terminal"
fi

if [ "$FULL" = true ]; then
  assert_grep '^nvm install --lts' "$MOCK_LOG" "nvm install --lts ran"
  assert_grep '^npm i -g yarn' "$MOCK_LOG" "npm globals installed"
  assert_grep '^pipx install colo' "$MOCK_LOG" "pipx colo installed"
  assert_grep '^apt-get install .*containerd\.io' "$MOCK_LOG" "docker update branch ran"
  assert_no_grep '^apt-get install .*libasound2-dev' "$MOCK_LOG" "rust crates deps skipped without cargo (run 1)"
fi

if [ "$FULL" = true ] && [ "$DISABLED" = false ]; then
  assert_grep '^curl -fsSL https://ollama\.com/install\.sh' "$MOCK_LOG" "ollama installer downloaded"
  assert_grep '^docker pull ghcr\.io/ggml-org/llama\.cpp:server' "$MOCK_LOG" "llama.cpp image pulled"
  assert_dir "$HOME/projects/self-hosted/llama.cpp"
  assert_dir "$HOME/projects/self-hosted/paperless-ngx"
  assert_dir "$HOME/projects/self-hosted/glance"
  assert_file "$HOME/projects/self-hosted/paperless-ngx/compose.yml"
  assert_file "$HOME/projects/self-hosted/paperless-ngx/docker-compose.env"
  assert_no_file "$HOME/compose.yml"
  assert_no_file "$SRC/compose.yml"
fi

if [ "$FULL" = true ] && [ "$DISABLED" = true ]; then
  assert_no_grep 'ollama\.com' "$MOCK_LOG" "AI scripts disabled (isDisabled=true)"
  assert_no_grep 'llama\.cpp' "$MOCK_LOG" "self-hosting disabled (isDisabled=true)"
fi

if [ "$DESKTOP" = true ] && [ "$FULL" = true ]; then
  assert_grep '^wget .*FiraCode\.zip' "$MOCK_LOG" "nerd font downloaded"
  assert_grep '^unzip ' "$MOCK_LOG" "nerd font extracted"
  assert_grep '^gnome-extensions-cli install dash-to-panel' "$MOCK_LOG" "gnome extension installed"
  assert_grep '^dconf load' "$MOCK_LOG" "dash-to-panel config loaded"
  assert_grep '^gpg --dearmor' "$MOCK_LOG" "desktop app signing keys imported"
  assert_grep '^wget .*google-chrome' "$MOCK_LOG" "google chrome downloaded"
fi

# --- idempotency ------------------------------------------------------------
section "apply #2 (idempotency, update branches)"
export PATH="$SRC/tests/mocks/bin-second-run:$PATH"   # cargo + uv now "present"
# Simulate a valid oh-my-zsh checkout so apply #2 uses the update branch.
mkdir -p "$HOME/.oh-my-zsh/.git"
if timeout 600 "${CZM[@]}" apply --no-pager --no-tty </dev/null >"$MOCK_DIR/apply-2.log" 2>&1; then
  pass "apply #2 exit 0"
else
  fail "apply #2 failed (log below)"
  tail -40 "$MOCK_DIR/apply-2.log"
fi
assert_no_grep 'command not found' "$MOCK_DIR/apply-2.log" "no missing commands in apply #2"
assert_grep '^git -C .*oh-my-zsh pull' "$MOCK_LOG" "oh-my-zsh update branch ran (run 2)"

if [ "$FULL" = true ]; then
  assert_grep '^apt-get install .*libasound2-dev' "$MOCK_LOG" "rust crates deps installed with cargo (run 2)"
  assert_grep '^uv self update' "$MOCK_LOG" "uv update branch ran (run 2)"
  assert_eq "$(grep -c '^newgrp docker' "$MOCK_LOG" || true)" "1" "docker group re-add skipped on second run"
fi

STATUS_OUTPUT="$("${CZM[@]}" status --no-pager --no-tty 2>&1 || true)"
STATUS_OUTPUT_FILTERED="$(printf '%s' "$STATUS_OUTPUT" | grep -v 'chezmoiscripts' || true)"
assert_eq "$STATUS_OUTPUT_FILTERED" "" "chezmoi status converged (no pending changes)"

finish
