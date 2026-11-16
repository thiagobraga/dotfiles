# Helper for testing chezmoi templates that cannot be rendered off-Windows.
#
# run_onchange_70-windows.ps1.tmpl is guarded with
#   {{- if eq .chezmoi.os "windows" }}
# and .chezmoi.os cannot be overridden from the command line, so the PowerShell
# body is extracted by stripping pure template-control lines and asserting that
# no {{ markers remain (fails loudly if extraction ever becomes too naive).

function Get-TemplateBody {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Path
  )

  if (-not (Test-Path -LiteralPath $Path)) { throw "template not found: $Path" }

  $kept = foreach ($line in (Get-Content -LiteralPath $Path)) {
    if ($line -notmatch '^\s*\{\{') { $line }
  }
  $text = ($kept -join "`n")

  if ($text -match '\{\{') {
    throw "template markers remain after extraction: $Path"
  }
  return $text
}

Export-ModuleMember -Function Get-TemplateBody
