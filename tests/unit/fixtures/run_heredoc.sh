#!/usr/bin/env bash
# Fixture: exercises `run <<EOF` (heredoc mode) of .helpers/utils.sh.
set -euo pipefail
source "${UTILS_SH:?UTILS_SH must be set}"

run <<EOF
echo from-heredoc
EOF
