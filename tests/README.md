# dotfiles test suite

Everything runs in Docker containers. The host needs only `docker` (with
Compose v2) and `make` — no shellcheck, bats, chezmoi or PowerShell installed
locally. The host repository is mounted **read-only** and each suite works on a
private copy, so tests can never modify your checkout.

## Commands

| Command                  | What it does                                                              | Speed |
|--------------------------|---------------------------------------------------------------------------|-------|
| `make test`              | Default suite: render + lint + unit + mocked Linux integration + Windows fast | ~4-8 min |
| `make test-fast`         | `render lint unit` only (static checks)                                   | ~1-2 min |
| `make render`            | Renders every `*.tmpl` across 8 environment cells; `bash -n`/`zsh -n`     | fast |
| `make lint`              | shellcheck (severity=warning) over all rendered + static shell scripts    | fast |
| `make unit`              | bats tests for `.helpers/utils.sh`                                        | fast |
| `make test-linux`        | Mocked end-to-end: init → plan → apply → idempotency, 5 environments      | ~3-6 min |
| `make test-linux-full`   | **Opt-in**: real `apt`/network bootstrap on a clean Ubuntu (container)     | ~3-8 min, network |
| `make test-windows-fast` | PSScriptAnalyzer + Pester for the Windows scripts (Linux pwsh container)  | fast |
| `make windows-vm-up`     | One-time local Windows 11 VM ([details](windows/README.md))               | one-time, heavy |

Run a single integration environment:

```bash
make render
docker compose -f tests/docker-compose.yml run --rm -T tester \
  bash /mnt/dotfiles-ro/tests/integration/run.sh server-full
```

## Layers

1. **render** (`tests/render/run.sh`) — `chezmoi execute-template` with
   `--override-data` across cells: server/desktop × minimal/full ×
   ubuntu/non-ubuntu/WSL/windows. Asserts each script renders content exactly
   for the environments it guards, stays empty elsewhere, leaves no `{{`
   markers, and produces valid `bash`/`zsh` syntax. Add every new template to
   the `renders_nonempty()` table.
2. **lint** (`tests/lint/run.sh`) — renders all scripts with every flag
   enabled and runs shellcheck at `warning` severity. Config:
   `tests/lint/shellcheck.rc`.
3. **unit** (`tests/unit/utils.bats`) — bats tests for `.helpers/utils.sh`
   (`info`/`success`/`warning`/`error`/`status`/`run`, including heredoc and
   `-n1` modes and exit-code propagation).
4. **integration** (`tests/integration/run.sh <mode>`) — the core Linux test.
   As user `tester` on the Ubuntu 24.04 test image, per environment:
   - copies the repo to a writable source dir
   - `chezmoi init`: asserts detected `isLinux/isUbuntu/isDesktop/isServer/isFull/isDisabled` (desktop is simulated with fake `gnome-shell` binaries on PATH)
   - `chezmoi apply --dry-run -v`: asserts exactly which setup scripts enter
     the plan. chezmoi skips a script only when its rendered content is
     whitespace-only, so every guarded script wraps its own shebang inside
     the guard: in a non-matching environment it renders to a single blank
     line and never enters the plan (see "Adding tests for a new script").
   - **mocked apply**: real `chezmoi apply` with `tests/mocks/bin` first on
     PATH — external tools (apt, docker, wget, gsettings, …) are fakes that
     log calls; everything local (file deployment, `sudo tee`, `chmod`,
     `chsh`, `locale-gen`) is real and asserted (see
     `tests/mocks/README.md`)
   - asserts artifacts: deployed dotfiles + permissions, sudoers entry, apt
     sources, locale, shell, per-mode script behavior, mock call log
   - **apply #2**: idempotency run where previously "installed" tools
     (`cargo`, `uv`) exist, so update branches execute; ends with
     `chezmoi status` convergence check
5. **full** (`tests/integration/full.sh`) — opt-in: runs scripts 00–28 with
   real apt and network on a clean Ubuntu container and verifies installed
   packages, locale, shell, oh-my-zsh, plugins, themes, then deploys files
   with `--exclude=scripts`.
6. **windows fast** (`tests/windows/`) — the `run_onchange_70-windows.ps1.tmpl`
   body is extracted (it is guarded on `.chezmoi.os`, which cannot be
   overridden on Linux), parsed, linted (PSScriptAnalyzer) and unit-tested
   with Pester (winget detection/install/skip logic via an injected
   `WingetImpl` scriptblock).
7. **windows VM** (`tests/windows/`) — opt-in local dockurr/windows VM for
   real Windows 10/11 verification. See `tests/windows/README.md`.

## Adding tests for a new script

When you add `.chezmoiscripts/run_before_XX-foo.sh.tmpl`:

0. **Wrap the shebang in the guard** so the script is skipped (and stays out
   of the apply plan) on environments it does not target:

   ```
   {{- if and .isLinux .isFull -}}
   #!/bin/bash

   ...body...
   {{- end }}
   ```

   The guard is the first line with a trailing `-}}`; without it the script
   renders a bare `#!/bin/bash` elsewhere and chezmoi still runs it.
1. `tests/render/run.sh` — add the script to `renders_nonempty()` with the
   cells where it must render content.
2. `tests/mocks/` — if it calls a new external tool, add a mock logging the
   call (see `tests/mocks/README.md`).
3. `tests/integration/run.sh` — add plan assertions (which modes include it)
   and behavior assertions (mock log / artifacts) for the modes that run it.
4. Run `make test` — it must be green before pushing (also mandated in
   `CLAUDE.md`).

New Windows scripts: extend `tests/windows/tests/*.tests.ps1` and keep the
logic in functions that can be dot-sourced (see the `Install-WingetApps`
pattern: main body guarded with `if ($MyInvocation.InvocationName -ne '.')`).

## Debugging

- Mock call log inside the container: `$HOME/.test-mocks/calls.log` plus
  `plan.log`, `apply-1.log`, `apply-2.log`.
- Rendered output: `/tmp/render-out/<cell>/...` inside the tester container.
- Open a shell in the test environment:
  `docker compose -f tests/docker-compose.yml run --rm -T tester bash`
- Images pin versions (chezmoi, bats, shellcheck, Pester/PSScriptAnalyzer) in
  `tests/containers/`; rebuild after editing Dockerfiles with `make images`.

## Notes and limitations

- Desktop detection is simulated (fake `gnome-shell`) because containers have
  no GNOME; GNOME tools (`gsettings`, `gnome-extensions-cli`, `dconf`, …) are
  mocked. Real desktop behavior is only fully verified on a real desktop.
- WSL is covered at the template-render level only (no WSL kernel in Docker).
- Windows containers cannot run on Linux Docker (no Windows kernel); the real
  Windows run is the opt-in KVM VM (`make windows-vm-up`). Git Bash cannot
  replace it either: the `.sh` scripts are gated on `isLinux`/`isUbuntu` and
  never run on Windows, where the Windows-side behavior is `chezmoi apply`
  of the PS1/JSON/txt files plus the winget script.
- The `tests/` directory and `Makefile` are excluded via `.chezmoiignore` and
  never deployed.
