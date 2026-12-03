#!/usr/bin/env bash

# Keep chezmoi's own config and state directory private.
if [ -d "${HOME}/.config/chezmoi" ]; then
  chmod 700 "${HOME}/.config/chezmoi"
fi
