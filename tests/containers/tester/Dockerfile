FROM ubuntu:24.04

# Baseline "stock Ubuntu" test image for the dotfiles test suite.
#
# Deliberately NOT installed (tests must prove they get installed):
#   neovim, bat, eza, fzf, docker, nvm, rust, ...  -> mocked or installed by scripts
# Deliberately installed (present on a stock Ubuntu before dotfiles run):
#   sudo, locales, git, curl, wget, zsh for test scaffolding (package installs are mocked)
#
# The zsh package is present because package installation is mocked in most
# suites: script 25 (chsh) needs a real zsh binary on PATH.

ARG DEBIAN_FRONTEND=noninteractive
ARG CHEZMOI_VERSION=2.70.0
ARG BATS_VERSION=1.11.0

# shellcheck depends on universe
RUN if [ -f /etc/apt/sources.list.d/ubuntu.sources ] && ! grep -q universe /etc/apt/sources.list.d/ubuntu.sources; then \
      sed -i 's/^Components: main$/Components: main universe restricted multiverse/' /etc/apt/sources.list.d/ubuntu.sources; \
    fi

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      git \
      gnupg \
      jq \
      locales \
      rsync \
      shellcheck \
      sudo \
      unzip \
      wget \
      xz-utils \
      zsh \
 && rm -rf /var/lib/apt/lists/*

# chezmoi (pinned)
RUN arch="$(dpkg --print-architecture)" \
 && curl -fsSL "https://github.com/twpayne/chezmoi/releases/download/v${CHEZMOI_VERSION}/chezmoi_${CHEZMOI_VERSION}_linux_${arch}.tar.gz" -o /tmp/chezmoi.tar.gz \
 && tar -xzf /tmp/chezmoi.tar.gz -C /usr/local/bin chezmoi \
 && rm /tmp/chezmoi.tar.gz \
 && chezmoi --version

# bats-core (pinned)
RUN curl -fsSL "https://github.com/bats-core/bats-core/archive/refs/tags/v${BATS_VERSION}.tar.gz" -o /tmp/bats.tar.gz \
 && tar -xzf /tmp/bats.tar.gz -C /tmp \
 && "/tmp/bats-core-${BATS_VERSION}/install.sh" /usr/local \
 && rm -rf /tmp/bats.tar.gz "/tmp/bats-core-${BATS_VERSION}"

# Non-root user with passwordless sudo.
# The sudoers tweak keeps the caller's PATH (so mocked commands from
# tests/mocks/bin resolve even when invoked through sudo) while preserving
# real privilege for unmocked tools (tee, chmod, chown, mkdir, chsh, ...).
RUN useradd -m -s /bin/bash tester \
 && printf 'tester ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/tester \
 && chmod 0440 /etc/sudoers.d/tester \
 && printf 'Defaults !secure_path\nDefaults !use_pty\nDefaults env_keep += "PATH MOCK_LOG MOCK_DIR"\n' > /etc/sudoers.d/00-test-path \
 && chmod 0440 /etc/sudoers.d/00-test-path \
 && visudo -c

USER tester
WORKDIR /home/tester
