#!/usr/bin/env bash
# ShellCheck lint for all shell content in the repository.
#
# Renders every .sh.tmpl with all feature flags enabled (so the full body of
# each script is linted), adds the static shell files, and runs shellcheck at
# severity=warning. Findings fail the suite.
set -euo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RO_SRC="$(dirname "$TESTS")"
source "$TESTS/lib/common.sh"

# chezmoi needs to traverse the whole tree; the read-only mount can contain
# unreadable paths (e.g. .remember), so work on a private copy.
SRC="${TMPDIR:-/tmp}/lint-src"
copy_repo "$RO_SRC" "$SRC"

WORK="${TMPDIR:-/tmp}/lint-work"
rm -rf "$WORK"
mkdir -p "$WORK"
cp "$TESTS/lint/shellcheck.rc" "$WORK/.shellcheckrc"

# All-true data renders every guarded script body exactly once.
DATA='{"isLinux":true,"isWindows":false,"isUbuntu":true,"isWsl":false,"isDesktop":true,"isServer":false,"isFull":true,"hasAVX":true,"isDisabled":false}'

section "shellcheck (severity=warning)"
for f in "$SRC"/.chezmoiscripts/*.sh.tmpl; do
  b="$(basename "$f" .tmpl)"
  chezmoi execute-template --source "$SRC" --override-data "$DATA" < "$f" > "$WORK/$b"
done
cp "$SRC/.helpers/utils.sh" "$WORK/utils.sh"
cp "$SRC/.chezmoiscripts/run_after_99-start-zsh.sh" "$WORK/run_after_99-start-zsh.sh"

if out="$(cd "$WORK" && shellcheck -S warning -x --format=gcc ./*.sh 2>&1)"; then
  pass "shellcheck clean ($(ls -1 "$WORK"/*.sh | wc -l) files)"
else
  fail "shellcheck findings"
  printf '%s\n' "$out"
fi

finish
