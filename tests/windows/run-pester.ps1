#!/usr/bin/env pwsh
# Pester runner used inside the pwsh test container (make test-windows-fast).
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

Import-Module Pester -MinimumVersion 5.0 -Force

$config = New-PesterConfiguration
$config.Run.Path = Join-Path $repo 'tests/windows/tests'
$config.Run.Exit = $false
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'

$result = Invoke-Pester -Configuration $config

# A Pester run that fails at the container level (e.g. an error in BeforeAll)
# can return no result object at all. Treat that as a failure too, instead of
# relying on $null -gt 0 being true (it is not).
if ($null -eq $result) {
  Write-Host 'FAILED: Pester run did not complete (no result object)'
  exit 1
}
if ($result.FailedCount -gt 0) {
  Write-Host "FAILED: $($result.FailedCount) test(s)"
  exit 1
}
Write-Host 'ALL GREEN'
exit 0
