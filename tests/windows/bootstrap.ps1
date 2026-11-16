# One-time bootstrap inside the Windows VM.
#
# Run from the NoVNC console (the shared folder is visible as \\host.lan\Data):
#
#   powershell -ExecutionPolicy Bypass -File \\host.lan\Data\repo\tests\windows\bootstrap.ps1
#
# Installs chezmoi (winget), copies the repository snapshot from the host
# share, initializes chezmoi and runs the Windows test suite.
#
#Requires -Version 5.1
param(
  [string]$RepoSource = '\\host.lan\Data\repo',
  [string]$RepoDest = "$env:USERPROFILE\projects\dotfiles",
  [switch]$Full
)

$ErrorActionPreference = 'Stop'

Write-Host '== dotfiles | Windows VM bootstrap ==' -ForegroundColor Cyan

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
  throw 'winget is not available. Install "App Installer" from the Microsoft Store first.'
}

if (-not (Get-Command chezmoi -ErrorAction SilentlyContinue)) {
  Write-Host 'Installing chezmoi via winget...' -ForegroundColor Yellow
  winget install --id twpayne.chezmoi --silent --accept-package-agreements --accept-source-agreements
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path', 'User')
}

chezmoi --version

Write-Host "Copying repository: $RepoSource -> $RepoDest"
if (Test-Path $RepoDest) { Remove-Item -Recurse -Force $RepoDest }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $RepoDest) | Out-Null
Copy-Item -Recurse -Force $RepoSource $RepoDest

& "$RepoDest\tests\windows\run-tests.ps1" -RepoPath $RepoDest -Full:$Full
