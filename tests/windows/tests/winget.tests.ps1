# Pester tests for .chezmoiscripts/run_onchange_70-windows.ps1.tmpl
#
# The same suite runs in the Linux pwsh container (make test-windows-fast)
# and inside a real Windows VM (tests/windows/run-tests.ps1).

BeforeAll {
  # $PSScriptRoot is tests/windows/tests; the repository root is three levels up.
  $repo = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
  $template = Join-Path $repo '.chezmoiscripts/run_onchange_70-windows.ps1.tmpl'

  Import-Module (Join-Path $repo 'tests/windows/ChezmoiTemplate.psm1') -Force

  $script:renderedPath = Join-Path $TestDrive '70-windows.ps1'
  Set-Content -LiteralPath $script:renderedPath -Value (Get-TemplateBody -Path $template) -Encoding utf8

  # Dot-source the rendered script. The script guards its main body with
  # `if ($MyInvocation.InvocationName -ne '.')`, so only functions and the
  # $apps list load here; font/COM installation does not run.
  . $script:renderedPath
}

Describe 'run_onchange_70-windows.ps1' {
  It 'has no template markers after extraction' {
    Get-Content -Raw -LiteralPath $script:renderedPath | Should -Not -Match '\{\{'
  }

  It 'parses as valid PowerShell' {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($script:renderedPath, [ref]$tokens, [ref]$errors) | Out-Null
    $errors.Count | Should -Be 0
  }

  It 'defines the expected winget apps' {
    $apps | Should -Contain 'BurntSushi.ripgrep.MSVC'
    $apps | Should -Contain 'Neovim.Neovim'
    $apps | Should -Contain 'JanDeDobbeleer.OhMyPosh'
    $apps | Should -Contain 'Microsoft.WindowsTerminal'
    $apps | Should -Contain 'Microsoft.VisualStudioCode'
  }

  It 'installs apps that are not present' {
    $script:calls = [System.Collections.Generic.List[string]]::new()
    $impl = {
      param([string[]]$WingetArgs)
      $script:calls.Add(($WingetArgs -join ' '))
      if ($WingetArgs[0] -eq 'list') { 'No installed package found matching input criteria.' }
    }

    Install-WingetApps -Apps @('Foo.Bar') -WingetImpl $impl

    $joined = $script:calls -join "`n"
    $joined | Should -Match 'list --id Foo\.Bar'
    $joined | Should -Match 'install --id Foo\.Bar'
  }

  It 'skips apps that are already installed' {
    $script:calls = [System.Collections.Generic.List[string]]::new()
    $impl = {
      param([string[]]$WingetArgs)
      $script:calls.Add(($WingetArgs -join ' '))
      if ($WingetArgs[0] -eq 'list') { "Name  Id       Version`nFoo   Foo.Bar  1.0.0" }
    }

    Install-WingetApps -Apps @('Foo.Bar') -WingetImpl $impl

    ($script:calls -join "`n") | Should -Not -Match 'install --id'
  }

  It 'reports what it is doing' {
    $impl = {
      param([string[]]$WingetArgs)
      if ($WingetArgs[0] -eq 'list') { 'No installed package found matching input criteria.' }
    }

    $output = Install-WingetApps -Apps @('Foo.Bar') -WingetImpl $impl 6>&1

    ($output | Out-String) | Should -Match 'Installing Foo\.Bar'
  }

  It 'does not execute the install body when dot-sourced' {
    # Reaching this test at all means the main body (Invoke-WebRequest,
    # New-Object -ComObject) did not run when the script was dot-sourced.
    Get-Command Install-WingetApps -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
  }
}
