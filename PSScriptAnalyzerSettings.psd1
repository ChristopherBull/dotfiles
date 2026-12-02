# PSScriptAnalyzer settings for CI and local runs:
#   Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
# The default rules, plus a syntax check that every script still parses on
# Windows PowerShell 5.1 (the version Windows ships) as well as 7. CI also
# checks commands and types against 5.1: see scripts/Invoke-Lint.ps1.
@{
    # ParseError too: without it a script that doesn't parse reports nothing.
    Severity = @('ParseError', 'Error', 'Warning', 'Information')
    Rules    = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.4')
        }
    }
}
