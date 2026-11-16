#!/usr/bin/env bash
# Shared helpers for the dotfiles test suite.
#
# Source from a test script:
#   TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
#   source "$TESTS/lib/common.sh"
#
# Never let the suites write to the host repository: the compose file mounts
# it read-only at /mnt/dotfiles-ro and suites work on a private copy.

FAILURES=0

_c() { printf '\033[%sm%s\033[0m' "$1" "$2"; }

section() { printf '\n%s\n' "$(_c '1;34' "== $* ==")"; }
pass()    { printf '  %s %s\n' "$(_c '32' 'ok')" "$*"; }
fail()    { printf '  %s %s\n' "$(_c '31' 'FAIL')" "$*"; FAILURES=$((FAILURES + 1)); }
note()    { printf '  %s %s\n' "$(_c '90' '..')" "$*"; }

finish() {
  if [ "$FAILURES" -eq 0 ]; then
    printf '\n%s\n' "$(_c '1;32' 'ALL GREEN')"
  else
    printf '\n%s: %d failure(s)\n' "$(_c '1;31' 'FAILED')" "$FAILURES"
    exit 1
  fi
}

assert_file()    { if [ -f "$1" ]; then pass "file: $1"; else fail "missing file: $1"; fi; }
assert_no_file() { if [ -e "$1" ]; then fail "unexpected path: $1"; else pass "absent: $1"; fi; }
assert_dir()     { if [ -d "$1" ]; then pass "dir: $1"; else fail "missing dir: $1"; fi; }
assert_no_dir()  { if [ -d "$1" ]; then fail "unexpected dir: $1"; else pass "absent dir: $1"; fi; }
assert_eq()      { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (expected '$2', got '$1')"; fi; }

assert_mode() {
  local actual
  actual="$(stat -c %a "$1" 2>/dev/null || true)"
  if [ "$actual" = "$2" ]; then pass "mode $2: $1"; else fail "mode $2 expected, got '$actual': $1"; fi
}

# assert_grep <regex> <file> <description>
assert_grep() {
  if grep -qE -- "$1" "$2" 2>/dev/null; then pass "$3"; else fail "$3 (pattern /$1/ not found in $2)"; fi
}

assert_no_grep() {
  if grep -qE -- "$1" "$2" 2>/dev/null; then fail "$3 (pattern /$1/ found in $2)"; else pass "$3"; fi
}

# run_ok <description> <command...>
run_ok() {
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

# Copy the (read-only) repository mount to a writable source directory,
# mirroring how chezmoi sees a real checkout. Excludes .git and .remember.
copy_repo() {
  local ro="$1" dst="$2"
  rm -rf "$dst"
  mkdir -p "$dst"
  tar -C "$ro" --exclude=.git --exclude=.remember -cf - . | tar -C "$dst" -xf -
}
