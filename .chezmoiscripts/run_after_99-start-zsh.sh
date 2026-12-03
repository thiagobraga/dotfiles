#!/usr/bin/env bash

# Only hand over to zsh when chezmoi runs in an interactive terminal.
if [[ -t 0 && -t 1 ]]; then
  exec zsh
fi
