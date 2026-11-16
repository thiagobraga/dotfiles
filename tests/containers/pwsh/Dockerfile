FROM mcr.microsoft.com/powershell:7.5-ubuntu-24.04

# PowerShell test environment: Pester for unit tests, PSScriptAnalyzer for lint.
# Cross-platform PowerShell (no Windows COM), so suites here cover parsing,
# linting and logic-level tests of the Windows scripts, not winget/fonts/COM.

RUN pwsh -NoProfile -NonInteractive -Command "\
      Set-PSRepository -Name PSGallery -InstallationPolicy Trusted; \
      Install-Module Pester -RequiredVersion 5.7.1 -Scope AllUsers -Force; \
      Install-Module PSScriptAnalyzer -RequiredVersion 1.22.0 -Scope AllUsers -Force"
