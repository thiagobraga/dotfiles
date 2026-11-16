#!/usr/bin/env pwsh
# PSScriptAnalyzer lint for the PowerShell content of this repository.
#
# Gate: severity Error fails the suite. Warnings and info-level findings are
# printed as a report (not fatal) so script style can be improved over time.
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $repo 'tests/windows/ChezmoiTemplate.psm1') -Force

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) 'dotfiles-ps-lint'
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

$targets = [System.Collections.Generic.List[string]]::new()

# Rendered winget script
$target = Join-Path $tmpDir '70-windows.ps1'
Set-Content -LiteralPath $target -Value (Get-TemplateBody -Path (Join-Path $repo '.chezmoiscripts/run_onchange_70-windows.ps1.tmpl')) -Encoding utf8
$targets.Add($target)

# Static PowerShell files
$targets.Add((Join-Path $repo 'Documents/PowerShell/aliases.ps1'))

# The profile template contains no template logic but is still a .tmpl file
$target = Join-Path $tmpDir 'Microsoft.PowerShell_profile.ps1'
Set-Content -LiteralPath $target -Value (Get-TemplateBody -Path (Join-Path $repo 'Documents/PowerShell/Microsoft.PowerShell_profile.ps1.tmpl')) -Encoding utf8
$targets.Add($target)

$failed = $false
foreach ($t in $targets) {
  Write-Host "-- $t"
  $errors = Invoke-ScriptAnalyzer -Path $t -Severity Error
  if ($errors) {
    $failed = $true
    Write-Host '   ERRORS:'
    $errors | Format-Table -AutoSize | Out-String | Write-Host
  } else {
    Write-Host '   no errors'
  }

  $report = Invoke-ScriptAnalyzer -Path $t
  if ($report) {
    Write-Host "   report: $($report.Count) finding(s) at warning/info level"
    $report | Format-Table RuleName, Severity, Line, Message -AutoSize | Out-String | Write-Host
  }
}

if ($failed) {
  Write-Host 'FAILED'
  exit 1
}
Write-Host 'ALL GREEN'
exit 0
