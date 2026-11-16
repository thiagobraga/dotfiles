#!/usr/bin/env bash
# Control script for the local Windows test VMs (dockurr/windows + KVM).
#
#   tests/windows/vm.sh start [win11|win10]   boot (downloads Windows on first run)
#   tests/windows/vm.sh stop                  stop the VM(s)
#   tests/windows/vm.sh status                show VM containers
#   tests/windows/vm.sh logs [win11|win10]    follow VM logs
#   tests/windows/vm.sh share                 refresh the repository snapshot for \\host.lan\Data
#   tests/windows/vm.sh destroy [win11|win10] delete the VM and its disk (down + volume rm)
#
# The disk is a named volume; "stop" keeps it, "destroy" removes it.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
COMPOSE=(docker compose -f "$HERE/compose.yml")
SHARED="$HERE/shared"

port_of() {
  case "$1" in
    win11) echo 8006 ;;
    win10) echo 8007 ;;
    *) echo "unknown VM '$1' (use win11 or win10)" >&2; exit 2 ;;
  esac
}

share() {
  echo "== refreshing repository snapshot for the VM share =="
  rm -rf "$SHARED/repo"
  mkdir -p "$SHARED/repo"
  tar -C "$REPO" \
    --exclude=.git \
    --exclude=.remember \
    --exclude=tests/windows/shared \
    -cf - . | tar -C "$SHARED/repo" -xf -
  du -sh "$SHARED/repo"
}

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

case "${1:-}" in
  start)
    VM="${2:-win11}"
    share
    "${COMPOSE[@]}" up -d "$VM"
    cat <<EOF

Booting $VM (first run downloads Windows and can take 20+ minutes).
NoVNC console:  http://localhost:$(port_of "$VM")
RDP:            localhost:$(echo "$VM" | sed 's/win11/3389/; s/win10/3390/') (after setup)

One-time setup inside the VM console:
  1. wait for Windows setup to finish and log in
  2. open PowerShell and run:
       powershell -ExecutionPolicy Bypass -File \\\\host.lan\\Data\\repo\\tests\\windows\\bootstrap.ps1
     (add -Full to also run winget installs and the font script)

Later visits: run the same command, or just re-run the tests:
   powershell -File C:\\Users\\<you>\\projects\\dotfiles\\tests\\windows\\run-tests.ps1 -RepoPath C:\\Users\\<you>\\projects\\dotfiles
EOF
    ;;
  stop)
    "${COMPOSE[@]}" stop
    ;;
  status)
    "${COMPOSE[@]}" ps
    ;;
  logs)
    "${COMPOSE[@]}" logs -f "${2:-win11}"
    ;;
  share)
    share
    ;;
  destroy)
    VM="${2:-win11}"
    port_of "$VM" >/dev/null
    "${COMPOSE[@]}" rm -sf "$VM" 2>/dev/null || true
    docker volume rm "dotfiles-windows-vm_${VM}-data" >/dev/null 2>&1 || true
    echo "removed $VM and its disk volume"
    ;;
  help|-h|--help|"")
    usage 0
    ;;
  *)
    usage 2
    ;;
esac
