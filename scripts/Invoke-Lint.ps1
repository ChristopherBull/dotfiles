#Requires -Version 5.1
<#
.SYNOPSIS
    Runs PSScriptAnalyzer on the given files with the repo's settings.

.DESCRIPTION
    Called by scripts/validate.sh. Exits 1 on any finding, or when
    PSScriptAnalyzer isn't installed (CI installs it first).
#>
param(
    [Parameter(Mandatory, ValueFromRemainingArguments)]
    [string[]]$Path
)

if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) {
    Write-Error 'PSScriptAnalyzer not installed: Install-Module PSScriptAnalyzer -Scope CurrentUser'
    exit 1
}

$settings = Join-Path (Split-Path -Parent $PSScriptRoot) 'PSScriptAnalyzerSettings.psd1'
$findings = @($Path | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Settings $settings })
if ($findings.Count -gt 0) {
    $findings | Format-Table ScriptName, Line, Severity, RuleName, Message -AutoSize -Wrap |
        Out-String -Width 200 | Write-Output
    exit 1
}
