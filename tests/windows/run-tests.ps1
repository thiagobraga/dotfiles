# Windows test suite - runs inside a real Windows 10/11 machine or VM.
#
# Covered here (and NOT in the Linux containers):
#   - chezmoi init/apply on real Windows (.chezmoi.os == "windows")
#   - deployment of Documents/PowerShell and Windows Terminal settings
#   - the run_onchange winget script being part of the plan
# Optional: full apply (winget installs + fonts) with -Full.
#
# The same Pester unit tests also run in the pwsh container (make test-windows-fast).
#
#Requires -Version 5.1
param(
  [Parameter(Mandatory)][string]$RepoPath,
  [switch]$Full
)

$ErrorActionPreference = 'Stop'
$failed = 0

function Check {
  param([string]$Description, [bool]$Ok)
  if ($Ok) {
    Write-Host "  ok   $Description" -ForegroundColor Green
  } else {
    Write-Host "  FAIL $Description" -ForegroundColor Red
    $script:failed++
  }
}

Write-Host "== Windows tests: $RepoPath ==" -ForegroundColor Cyan

$env:CHEZMOI_FULL = 'false'
$env:CHEZMOI_DISABLED = 'true'

Push-Location $RepoPath
try {
  # --- 1. init and detection ------------------------------------------------
  chezmoi init --source $RepoPath --no-tty --promptDefaults | Out-Null
  $data = chezmoi --source $RepoPath data | ConvertFrom-Json
  Check 'isWindows detected' ($data.isWindows -eq $true)
  Check 'isLinux not detected' ($data.isLinux -eq $false)

  # --- 2. plan --------------------------------------------------------------
  $plan = (chezmoi --source $RepoPath apply --dry-run -v --no-pager --no-tty 2>&1 | Out-String)
  Check 'plan deploys PowerShell profile' ($plan -match [regex]::Escape('Documents/PowerShell/Microsoft.PowerShell_profile.ps1'))
  Check 'plan deploys Windows Terminal settings' ($plan -match [regex]::Escape('AppData/Local/Packages/Microsoft.WindowsTerminal'))
  Check 'plan runs the winget script' ($plan -match [regex]::Escape('.chezmoiscripts/70-windows.ps1'))
  Check 'plan skips linux-only scripts' ($plan -notmatch [regex]::Escape('.chezmoiscripts/15-apt-update.sh'))

  # --- 3. deploy files (scripts excluded) -----------------------------------
  chezmoi --source $RepoPath apply --exclude=scripts --no-pager --no-tty
  Check 'PowerShell profile deployed' (Test-Path "$env:USERPROFILE\Documents\PowerShell\Microsoft.PowerShell_profile.ps1")
  Check 'PowerShell aliases deployed' (Test-Path "$env:USERPROFILE\Documents\PowerShell\aliases.ps1")
  Check 'Windows Terminal settings deployed' (Test-Path "$env:USERPROFILE\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json")

  # --- 4. Pester unit tests (same as make test-windows-fast) ----------------
  if (-not (Get-Module -ListAvailable -Name Pester | Where-Object { $_.Version -ge [version]'5.0' })) {
    Write-Host 'Installing Pester...' -ForegroundColor Yellow
    Install-Module Pester -Scope CurrentUser -Force -MinimumVersion 5.0
  }
  Import-Module Pester -MinimumVersion 5.0 -Force

  $config = New-PesterConfiguration
  $config.Run.Path = Join-Path $RepoPath 'tests/windows/tests'
  $config.Run.Exit = $false
  $config.Run.PassThru = $true
  $config.Output.Verbosity = 'Detailed'
  $result = Invoke-Pester -Configuration $config
  Check 'Pester unit tests' ($null -ne $result -and $result.FailedCount -eq 0)

  # --- 5. optional full apply (slow) ----------------------------------------
  if ($Full) {
    Write-Host '== FULL apply: winget installs + fonts (takes a while) ==' -ForegroundColor Yellow
    chezmoi --source $RepoPath apply --no-pager
    $font = Get-ChildItem "$env:WINDIR\Fonts", "$env:LOCALAPPDATA\Microsoft\Windows\Fonts" -Filter '*FiraCode*' -ErrorAction SilentlyContinue
    Check 'Fira Code Nerd Font installed' ($null -ne $font)
  }
} finally {
  Pop-Location
}

if ($failed -gt 0) {
  Write-Host "FAILED: $failed check(s)" -ForegroundColor Red
  exit 1
}
Write-Host 'ALL GREEN' -ForegroundColor Green
exit 0
