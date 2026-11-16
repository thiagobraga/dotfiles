# Windows testing (local VMs, one-time install)

Real Windows behavior (`.chezmoi.os == "windows"`) cannot be tested in a
Linux container: Windows containers need a Windows kernel, and Git Bash is not
a substitute — the `.sh` scripts are gated on `isLinux`/`isUbuntu` and never
run on Windows. This directory provides:

- **Fast container checks** (`make test-windows-fast`): PSScriptAnalyzer +
  Pester for the winget script, runnable on any Linux box.
- **A real Windows VM** via [dockurr/windows](https://github.com/dockurr/windows)
  (KVM + QEMU): install Windows once, reuse the disk, run the Windows test
  suite end-to-end.

## Fast checks (no VM)

```bash
make test-windows-fast
```

## Real Windows 10/11 VM

Requirements:

- Linux host with `/dev/kvm` (bare metal, or Windows 11 + WSL2 with nested
  virtualization) and `NET_ADMIN` container capability
- ~20 GB free disk for the ISO download + disk image, 8 GB RAM while running
- First boot takes 20+ minutes (downloads Windows); later boots are normal VM
  boot times. The disk is a Docker named volume (`dotfiles-windows-vm_win11-data`).

Flow:

```bash
make windows-vm-up            # Win11: boot + share the repo; console http://localhost:8006
make windows-vm-up-win10      # Win10 variant instead: console http://localhost:8007
```

1. In the web console, complete Windows setup and log in (one time only).
2. Open PowerShell **inside** the VM and run the bootstrap from the host share:

   ```powershell
   powershell -ExecutionPolicy Bypass -File \\host.lan\Data\repo\tests\windows\bootstrap.ps1
   ```

   This installs chezmoi via winget, copies the repo snapshot to
   `%USERPROFILE%\projects\dotfiles`, and runs `run-tests.ps1`, which checks:
   detection (`isWindows`), the apply plan (PowerShell profile, Windows
   Terminal settings, winget script — and that Linux scripts stay out),
   real deployment of those files with `--exclude=scripts`, and the Pester
   suite with real Windows PowerShell.

   Add `-Full` to also run `chezmoi apply` for real (winget installs the five
   apps, installs the Nerd Font, refreshes Oh My Posh) — slower, do it when you
   changed those parts.

3. Re-running tests later (no reinstall needed):

   ```powershell
   powershell -File C:\Users\<you>\projects\dotfiles\tests\windows\run-tests.ps1 -RepoPath C:\Users\<you>\projects\dotfiles
   ```

After changing the repo, refresh the share from the host (`tests/windows/vm.sh
share` runs automatically on `make windows-vm-up`) and repeat step 2 to get the
new snapshot into the VM.

Manage the VM:

```bash
tests/windows/vm.sh status     # container state
tests/windows/vm.sh stop       # keep the installed disk
tests/windows/vm.sh destroy    # delete VM + disk (full reinstall next time)
tests/windows/vm.sh logs win11 # follow boot logs
```

## Notes

- The share is a snapshot: `vm.sh start/share` re-syncs `tests/windows/shared/repo`
  from the repo (excluding `.git` and `.remember`), visible in Windows as
  `\\host.lan\Data\repo`. `tests/windows/shared/` is gitignored.
- Running `chezmoi apply` on Windows **including scripts** also executes the
  un-gated `run_before_00-chezmoi-env.sh` and `run_after_99-start-zsh.sh`,
  which need `bash`/`zsh` (e.g. Git Bash with zsh) on PATH. The default test
  flow excludes scripts for this reason; `-Full` runs them.
- The `win10` profile is a separate VM with its own disk volume; the same
  bootstrap command works there.
