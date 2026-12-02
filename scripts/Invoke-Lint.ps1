#Requires -Version 5.1
<#
.SYNOPSIS
    Runs PSScriptAnalyzer on the given files with the repo's settings.

.DESCRIPTION
    Called by scripts/validate.sh. Exits 1 on any finding, and 3 when
    PSScriptAnalyzer isn't installed, so validate.sh can report it as missing.

    With VALIDATE_PS_COMPAT=1 (set by CI when PowerShell changes) it also
    checks commands and types against Windows PowerShell 5.1. Those rules
    parse a 24 MB profile, taking about 1.8 GB of memory and 10-30 seconds,
    so the pre-commit hook leaves them out.
#>
param(
    [Parameter(Mandatory, ValueFromRemainingArguments)]
    [string[]]$Path
)

if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) { exit 3 }

$settings = Import-PowerShellDataFile (Join-Path (Split-Path -Parent $PSScriptRoot) 'PSScriptAnalyzerSettings.psd1')
if ($env:VALIDATE_PS_COMPAT -eq '1') {
    $profile51 = @('win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
    $settings.Rules.PSUseCompatibleCommands = @{ Enable = $true; TargetProfiles = $profile51 }
    $settings.Rules.PSUseCompatibleTypes = @{ Enable = $true; TargetProfiles = $profile51 }
}
$findings = @($Path | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Settings $settings })
if ($findings.Count -gt 0) {
    $findings | Format-Table ScriptName, Line, Severity, RuleName, Message -AutoSize -Wrap |
        Out-String -Width 200 | Write-Output
    exit 1
}
