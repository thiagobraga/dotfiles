#!/usr/bin/env bats
# Unit tests for .helpers/utils.sh
#
# utils.sh is sourced by every setup script, so its logging helpers and the
# `run` executor are the foundation of the whole suite. Tests exercise it in
# subshells to avoid clashing with bats' own `run` helper.

bats_require_minimum_version 1.5.0

setup() {
  REPO="${REPO:-/mnt/dotfiles-ro}"
  UTILS="$REPO/.helpers/utils.sh"
  FIXTURES="$(cd "$(dirname "$BATS_TEST_FILENAME")/fixtures" && pwd)"
  [ -f "$UTILS" ] || skip "utils.sh not found at $UTILS"
}

@test "info prints message with [info] prefix" {
  run bash -c "source '$UTILS'; info 'hello world'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info]"*"hello world"* ]]
}

@test "success prints done with message" {
  run bash -c "source '$UTILS'; success 'installed'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"done"*"installed"* ]]
}

@test "warning prints warning prefix" {
  run bash -c "source '$UTILS'; warning 'careful'"
  [[ "$output" == *"warning:"*"careful"* ]]
}

@test "error prints error prefix" {
  run bash -c "source '$UTILS'; error 'boom'"
  [[ "$output" == *"error:"*"boom"* ]]
}

@test "status prints true and false" {
  run bash -c "source '$UTILS'; status true; echo; status false"
  [[ "$output" == *true* ]]
  [[ "$output" == *false* ]]
}

@test "run executes the command and reports done" {
  run bash -c "source '$UTILS'; run echo hello"
  [ "$status" -eq 0 ]
  [[ "$output" == *hello* ]]
  [[ "$output" == *done* ]]
}

@test "run propagates a failing exit code" {
  run bash -c "source '$UTILS'; run false"
  [ "$status" -eq 1 ]
}

@test "run reports a missing command as failure" {
  run -127 bash -c "source '$UTILS'; run definitely-not-a-command-xyz"
  [ "$status" -eq 127 ]
}

@test "run -n1 shows only the first output line" {
  run bash -c "source '$UTILS'; run -n1 seq 3"
  [ "$status" -eq 0 ]
  [[ "$output" == *1* ]]
  [[ "$output" != *2* ]]
}

@test "run heredoc executes the inline script" {
  run env UTILS_SH="$UTILS" bash "$FIXTURES/run_heredoc.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *from-heredoc* ]]
  [[ "$output" == *done* ]]
}

@test "ubuntu_codename reads UBUNTU_CODENAME for 24.04" {
  run bash -c "source '$UTILS'; ubuntu_codename '$FIXTURES/os-release-noble'"
  [ "$status" -eq 0 ]
  [ "$output" = "noble" ]
}

@test "ubuntu_codename reads UBUNTU_CODENAME for 26.04" {
  run bash -c "source '$UTILS'; ubuntu_codename '$FIXTURES/os-release-resolute'"
  [ "$status" -eq 0 ]
  [ "$output" = "resolute" ]
}

@test "ubuntu_codename falls back to VERSION_CODENAME" {
  run bash -c "source '$UTILS'; ubuntu_codename '$FIXTURES/os-release-version-only'"
  [ "$status" -eq 0 ]
  [ "$output" = "noble" ]
}

@test "ubuntu_codename fails when os-release has no codename" {
  run bash -c "source '$UTILS'; ubuntu_codename '/nonexistent/os-release'"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error:"* ]]
}

@test "colors lists the palette" {
  run bash -c "source '$UTILS'; colors"
  [ "$status" -eq 0 ]
  [[ "$output" == *RED* ]]
  [[ "$output" == *BLACK* ]]
}

@test "utils.sh is safe to source twice" {
  run bash -c "source '$UTILS'; source '$UTILS'; info twice"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info]"*"twice"* ]]
}
