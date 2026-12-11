# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is a [chezmoi](https://www.chezmoi.io/)-managed dotfiles repository for Ubuntu 24.04 (Noble) and 26.04 (Resolute), supporting both native Linux and WSL environments. It automates the setup of a full development workstation including shell configuration, runtime management, Docker containers, and self-hosted services. Every change is validated by a Docker-based test suite (`tests/`, see "Testing & TDD" below).

## Testing & TDD (mandatory)

Every new feature, script, or behavior change **must ship with tests in the same
commit**. This is TDD: write the failing check first, then make it pass. No
feature is "done" until `make test` is green.

Rules:

1. **Tests run in Linux containers.** The host needs only `docker` + `make` —
   never install or rely on host tooling (shellcheck, bats, pwsh, chezmoi).
   Run everything through the Makefile targets below.
2. **`make test` must pass before every commit/push.** Do not commit red, do
   not "fix" a failing test by weakening it; fix the code or the test bug.
3. **New `run_before_*`/`run_after_*` script** → update in the same change:
   - put the guard first with a trailing `-}}` and the `#!/bin/bash` inside it,
     so non-matching environments render to whitespace only and chezmoi skips
     the script entirely (see `tests/README.md`)
   - `tests/render/run.sh` (`renders_nonempty()` expectation table)
   - `tests/mocks/` (mock any new external command; see `tests/mocks/README.md`)
   - `tests/integration/run.sh` (plan + behavior assertions per environment)
4. **New Windows/PowerShell logic** → keep it in functions that can be
   dot-sourced and add Pester tests in `tests/windows/tests/` (pattern:
   `Install-WingetApps` in `run_onchange_70-windows.ps1.tmpl`). The script's
   main body must stay behind `if ($MyInvocation.InvocationName -ne '.')`.
5. **Full architecture and how-to-add-a-test walkthrough**: `tests/README.md`.
   Real-Windows (VM) testing: `tests/windows/README.md`.

Commands:

```bash
make test            # default suite: render + lint + unit + mocked integration + windows-fast
make test-fast       # static checks only (render matrix, shellcheck, bats)
make render          # template matrix (8 environments) + bash -n / zsh -n
make lint            # shellcheck (severity=warning)
make unit            # bats tests for .helpers/utils.sh
make test-linux      # mocked end-to-end apply, 5 environments + idempotency
make test-linux-full # opt-in: real apt/network bootstrap on clean Ubuntu
make test-windows-fast # PSScriptAnalyzer + Pester (container)
make windows-vm-up   # one-time local Windows 11 VM for real Windows testing
```


## Common Commands

### Chezmoi Operations

```bash
# Apply dotfiles to the current machine (run from anywhere)
chezmoi apply

# Apply a specific file
chezmoi apply ~/.zshrc

# Edit a source file (automatically applies after edit)
chezmoi edit ~/.zshrc

# View diff between source and target
chezmoi diff

# Re-initialize from remote (destructive - applies fresh)
chezmoi init --apply thiagobraga
```

### Template Testing

```bash
# Test template rendering without applying
chezmoi execute-template < dot_zshrc.tmpl

# Execute a specific script in dry-run mode (review the script first)
bash -x .chezmoiscripts/run_before_20-apt-install.sh.tmpl
```

## Architecture

### Chezmoi Configuration Model

The repository uses `.chezmoi.toml.tmpl` to define environment detection variables:

- `isLinux` / `isWindows` - OS detection
- `isUbuntu` - Distribution detection
- `isWsl` - WSL detection via kernel osrelease
- `isDesktop` / `isServer` - Environment type (detected via display server presence)
- `hasAVX` - CPU feature detection for runtime compatibility
- `isFull` - Toggle for full development environment (set via `CHEZMOI_FULL=true` or prompt)

Scripts and config files use these variables via Go templates (`{{ if .isWsl }}...{{ end }}`).

### File Naming Conventions

Chezmoi translates filenames to actual paths:

- `dot_*` → `.*` (hidden files in home directory)
  - `dot_zshrc.tmpl` → `~/.zshrc`
  - `dot_p10k.zsh` → `~/.p10k.zsh`
- `private_*` → sets 0600 permissions
  - `private_dot_config/` → `~/.config/` (private)
- `run_before_*` - Executed before file updates (setup scripts)
- `run_after_*` - Executed after file updates
- `run_onchange_*` - Executed only when template content changes
- `*.tmpl` - Processed as Go templates

### Script Organization

Scripts in `.chezmoiscripts/` execute in alphabetical order by phase:

| Phase            | Scripts                                                    | Purpose                                              |
|------------------|------------------------------------------------------------|------------------------------------------------------|
| `run_before_*`   | `00-chezmoi-env.sh.tmpl` through `60-self-hosting.sh.tmpl` | System setup: APT packages, shells, runtimes, Docker |
| `run_after_*`    | `99-start-zsh.sh`                                          | Post-apply actions                                   |
| `run_onchange_*` | `70-windows.ps1.tmpl`                                      | Windows-side configuration (WSL only)                |

### Helper Utilities

All setup scripts source `.helpers/utils.sh` for consistent logging:

```bash
source '{{ .chezmoi.sourceDir }}/.helpers/utils.sh'

info "Message"      # Gray [info] prefix
success "Message"  # Green "done" prefix
warning "Message"  # Yellow warning
error "Message"    # Red error

# Execute with tracing
run command arg1 arg2    # Prints command and executes, shows "done" on success
run -n1 command          # Same but only shows first line of output

# Execute heredoc
run <<EOF
  cd /some/path
  some command
EOF
```

### Environment Detection Pattern

Template files should use the configured variables:

```bash
{{ if and .isLinux .isFull }}
# Full install logic for Linux
{{ end }}

{{ if .isWsl }}
# WSL-specific logic
{{ end }}
```

### Key Configuration Files

- `dot_zshrc.tmpl` - Shell config with conditional loading (NVM, Bun, Pyenv only if `isFull`)
- `dot_aliases` - Shell aliases (batcat for cat, eza for ls, apt shortcuts)
- `private_dot_config/` - Application configs (bat, nvim, terminator)

- `dot_claude/` - Claude Code config installed to `~/.claude/`: `settings.json`, `executable_statusline.sh` (wrapper: ai-usage-bar quota snapshot, then vendored coralline in `coralline/`, config `coralline.conf`, theme nord; old renderer kept as `executable_statusline-legacy.sh`), and `CLAUDE.md.tmpl` (the **global** instructions, rendered per machine)
- `dot_antigravity/executable_statusline.sh` - agy statusline, a wrapper that sets `CORALLINE_AGY=1` and runs the same vendored coralline (old renderer: `executable_statusline-legacy.sh`). Both agy accounts point their `statusLine` at `~/.antigravity/statusline.sh`
  - `symlink_AGENTS.md` / `symlink_GEMINI.md` create `~/.claude/AGENTS.md` and `GEMINI.md` as symlinks to `CLAUDE.md`

### CLAUDE.md files: project vs. global

- **This file (`/CLAUDE.md`) is project instructions.** It is listed in `.chezmoiignore` and never installed. `AGENTS.md` and `GEMINI.md` at the repo root are symlinks to it (also ignored). Edit only `CLAUDE.md`; never replace the symlinks.
- **`dot_claude/CLAUDE.md.tmpl` is the global file** installed to `~/.claude/CLAUDE.md` on every machine. Edit it in the source, not in `~`. The "novo projeto" section is rendered only when `and .isLinux .isFull`, because it references `/p/projects/easy-social`.

### Feature Flags

- `isDisabled` (default `true`) gates the AI (`50-ai-related`) and self-hosting (`60-self-hosting`) scripts, together with `isLinux` and `isFull`. Override with `CHEZMOI_DISABLED=false`.
- After changing `.chezmoi.toml.tmpl`, run `chezmoi init` to regenerate `~/.config/chezmoi/chezmoi.toml`; chezmoi warns "config file template has changed" until you do.

### Git Configuration

`.chezmoi.toml.tmpl` has `autoCommit = true` and `autoPush = true`, and `sourceDir` is `/p/projects/dotfiles`. `chezmoi add`/`edit` therefore commits **and pushes** on its own. Prefer editing files in the repo directly and committing by hand when the working tree has unrelated changes.

## Modifying Scripts

When adding new setup steps:

1. Use appropriate phase prefix (`run_before_`, `run_after_`)
2. Use numeric prefix for ordering (e.g., `25-script.sh.tmpl` runs before `30-script.sh.tmpl`)
3. Always source the utils helper: `source '{{ .chezmoi.sourceDir }}/.helpers/utils.sh'`
4. Use the `run` function for command execution
5. Wrap OS-specific logic in template conditionals: `{{ if .isUbuntu }}...{{ end }}`
6. For commands needing `isFull` context, check: `{{ if and .isLinux .isFull }}`
7. **Write tests first (TDD), then make `make test` pass** — see "Testing & TDD" above and `tests/README.md`
