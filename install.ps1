#Requires -Version 5.1
<#
.SYNOPSIS
    Windows counterpart to install.sh, which stays the source of truth.

.DESCRIPTION
    Installs and configures the same things as install.sh where they apply to
    Windows: CLI tools, Starship and its theme, a Nerd Font, icons in ls, the
    PowerShell profile, Clink, OpenCode, VS Code, Git and Claude Code. Sections
    that only make sense on Linux or in a Dev Container are listed at the end.

    Needs no admin rights, so it works on managed machines: winget installs
    with --scope user, fonts install per user and modules go to CurrentUser.
    Windows symlinks need admin or Developer Mode, so files install.sh
    symlinks are copied instead (re-run to refresh them) and skill folders
    are linked with directory junctions, which need neither.

    Safe to re-run. Each section fails independently. Run it from the clone,
    bypassing the execution policy for this process only:

        powershell -ExecutionPolicy Bypass -File .\install.ps1

    Add -WhatIf to see what would change without changing anything, like
    install.sh --dry-run.

    Kept to ASCII on purpose: Windows PowerShell 5.1 reads BOM-less scripts as
    ANSI, which would mangle anything else. Status icons are built from code
    points at runtime instead.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
    Justification = 'Interactive installer: progress goes to the console, like echo in install.sh')]
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
# Invoke-WebRequest's progress bar slows downloads to a crawl in 5.1.
$ProgressPreference = 'SilentlyContinue'
# 5.1 can default to TLS 1.0, which GitHub refuses.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$DotfilesDir = $PSScriptRoot
$UserBin = Join-Path $HOME '.local\bin'  # where Claude Code's installer puts claude.exe
$NerdFontFamily = 'FiraCode Nerd Font'  # matches .config/ghostty/config.ghostty
$P10kScript = Join-Path $HOME 'p10k-starship\p10k-starship.ps1'
$BlockStart = '# >>> dotfiles (managed by install.ps1; edits inside are overwritten) >>>'
$BlockEnd = '# <<< dotfiles <<<'

# Keep in sync with JQ_DEEPMERGE in install.sh: objects merge recursively
# (dotfiles wins on conflict) and arrays are unioned.
$JqDeepMerge = @'
def deepmerge($a; $b):
    if ($a | type) == "object" and ($b | type) == "object" then
        reduce ($b | keys_unsorted[]) as $key (
            $a;
            . + { ($key): deepmerge($a[$key]; $b[$key]) }
        )
    elif ($a | type) == "array" and ($b | type) == "array" then
        ($a + $b | unique)
    elif $b == null then $a
    else $b
    end;
deepmerge(.[0]; .[1])
'@

# Keep in sync with KEEP_MODE in install.sh: the permission mode is the
# environment's to choose, so the dotfiles' mode applies only where none is
# set yet.
$JqClaudeMerge = $JqDeepMerge.Replace('deepmerge(.[0]; .[1])', @'
.[0].permissions.defaultMode as $mode
| deepmerge(.[0]; .[1])
| if $mode then .permissions.defaultMode = $mode else . end
'@)

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

# The same icons as install.sh, built at runtime to keep this file ASCII.
$IconOk = [char]::ConvertFromUtf32(0x2705)
$IconWarn = [char]::ConvertFromUtf32(0x2757)
$IconSkip = [char]::ConvertFromUtf32(0x23E9)
$IconHint = [char]::ConvertFromUtf32(0x1F449)
$IconTodo = [char]::ConvertFromUtf32(0x26A0) + [char]::ConvertFromUtf32(0xFE0F)
$IconWould = [char]::ConvertFromUtf32(0x1F50D)

function Write-Section([string]$Title) { Write-Host ''; Write-Host $Title }
function Write-Info([string]$Label, [string]$Message) { Write-Host "  ...[$Label] $Message" }
function Write-Ok([string]$Label, [string]$Message) { Write-Host "  $IconOk [$Label] $Message" }
function Write-Skip([string]$Label, [string]$Message) { Write-Host "  $IconSkip [$Label] $Message" }
function Write-Warn([string]$Label, [string]$Message) { Write-Host "  $IconWarn [$Label] $Message" -ForegroundColor Yellow }
function Write-Hint([string]$Label, [string]$Message) { Write-Host "  $IconHint [$Label] $Message" }
# A known gap: something install.sh does that this script can't (yet).
function Write-Todo([string]$Label, [string]$Message) { Write-Host "  $IconTodo [$Label] TODO: $Message" -ForegroundColor Yellow }

# Every change goes through this. True when it should go ahead; with -WhatIf
# it prints what would change instead, in install.sh --dry-run's style, and
# returns $false. -WhatIf also reaches built-in cmdlets, which is why the
# temp-file cleanups on read-only paths pass -WhatIf:$false.
function Test-ShouldChange {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param([string]$Label, [string]$Action)
    if ($WhatIfPreference) {
        Write-Host "  $IconWould [$Label] Would $Action"
        return $false
    }
    return $PSCmdlet.ShouldProcess($Label, $Action)
}

# Prints the change from $Path to $Content as a diff, for -WhatIf. Uses git,
# which Claude Code on Windows needs anyway.
function Write-ChangeDiff([string]$Path, [string]$Content) {
    if (-not (Test-Command git)) {
        Write-Info 'diff' 'Install Git to see the changes'
        return
    }
    $tmp = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($tmp, $Content, (New-Object Text.UTF8Encoding($false)))
        & git --no-pager diff --no-index --no-color -- $Path $tmp | ForEach-Object { Write-Host "      $_" }
    } finally {
        Remove-Item -Force $tmp -WhatIf:$false -ErrorAction SilentlyContinue
    }
}

function Invoke-Section([string]$Label, [scriptblock]$Body) {
    try { & $Body }
    catch { Write-Warn $Label "Section encountered an error: $($_.Exception.Message); continuing with the rest of the install" }
}

function Test-Command([string]$Name) {
    [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# Installs add to the user PATH, which this session doesn't see until it
# re-reads it.
function Sync-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($machine, $user) | Where-Object { $_ }) -join ';'
}

# Appends $Dir to the user PATH. Read and written through the registry
# unexpanded, so entries such as %USERPROFILE%\bin survive. Returns $true when
# added, $false when already there, and $null when -WhatIf skipped it.
function Add-UserPath([string]$Dir) {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try {
        $current = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $entries = @($current -split ';' | Where-Object { $_ })
        $expanded = @($entries | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\') })
        if ($expanded -contains $Dir.TrimEnd('\')) { return $false }
        if (-not (Test-ShouldChange 'bin' "add $Dir to the user PATH")) { return $null }
        $key.SetValue('Path', ((@($entries) + $Dir) -join ';'), [Microsoft.Win32.RegistryValueKind]::ExpandString)
    } finally {
        $key.Close()
    }
    Sync-SessionPath
    return $true
}

# Installs a winget package for the current user unless $Command already
# exists. Returns whether $Command is available afterwards; with -WhatIf,
# whether it would be, so later steps still show their changes.
function Install-WingetPackage([string]$Label, [string]$Id, [string]$Command) {
    if (Test-Command $Command) {
        Write-Ok $Label "Already installed: $((& $Command --version 2>&1 | Select-Object -First 1))"
        return $true
    }
    if (-not (Test-Command winget)) {
        Write-Warn $Label 'winget not found; install App Installer from the Microsoft Store'
        return $false
    }
    if (-not (Test-ShouldChange $Label "install $Id with winget (user scope)")) { return [bool]$WhatIfPreference }
    Write-Info $Label "Installing $Id with winget (user scope, no admin)"
    # Out-Host keeps winget's output out of this function's return value.
    & winget install --id $Id --exact --scope user --silent `
        --accept-source-agreements --accept-package-agreements | Out-Host
    $exitCode = $LASTEXITCODE
    Sync-SessionPath
    if (Test-Command $Command) {
        Write-Ok $Label 'Installed'
        return $true
    }
    if ($exitCode -ne 0) { Write-Warn $Label "winget failed (exit $exitCode); see its output above" }
    else { Write-Warn $Label 'Installed but not on PATH yet; open a new terminal and re-run' }
    return $false
}

# Copies $Source over $Target when they differ. Stands in for install.sh's
# symlinks, so edits in the repo reach $Target on the next run.
function Copy-IfChanged([string]$Label, [string]$Source, [string]$Target) {
    if (-not (Test-Path $Source)) {
        Write-Warn $Label "Missing source: $Source; skipping"
        return
    }
    if ((Test-Path $Target) -and
        (Get-FileHash $Source).Hash -eq (Get-FileHash $Target).Hash) {
        Write-Ok $Label "Up to date: $Target"
        return
    }
    if (-not (Test-ShouldChange $Label "copy $Source to $Target")) { return }
    New-Item -ItemType Directory -Force -Path (Split-Path $Target) | Out-Null
    Copy-Item -Path $Source -Destination $Target -Force
    Write-Ok $Label "Copied to $Target"
}

# Runs jq with $Program read from a file: Windows PowerShell 5.1 mangles
# double quotes in arguments to native programs. Returns the output, or
# $null on failure.
function Invoke-Jq([string]$Program, [string[]]$Arguments) {
    $programFile = [IO.Path]::GetTempFileName()
    $previousEncoding = [Console]::OutputEncoding
    try {
        [IO.File]::WriteAllText($programFile, $Program)
        # jq writes UTF-8; without this, PowerShell decodes it as the OEM code page.
        [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
        $output = & jq -f $programFile @Arguments 2>$null
        if ($LASTEXITCODE -ne 0) { return $null }
        return ($output -join "`n") + "`n"
    } finally {
        [Console]::OutputEncoding = $previousEncoding
        Remove-Item -Force $programFile -WhatIf:$false -ErrorAction SilentlyContinue
    }
}

# Writes UTF-8 without a BOM, through a temp file so a failure can't leave
# $Target half-written.
function Write-FileAtomic([string]$Target, [string]$Content) {
    $tmp = "$Target.tmp"
    [IO.File]::WriteAllText($tmp, $Content, (New-Object Text.UTF8Encoding($false)))
    Move-Item -Path $tmp -Destination $Target -Force
}

# Returns the JSONC text $Text as strict JSON for jq: drops // and /* */
# comments and trailing commas, which VS Code's settings.json allows. Text
# inside strings is left alone. Mirrors jsonc_to_json in install.sh.
function ConvertTo-StrictJson([string]$Text) {
    $out = New-Object Text.StringBuilder
    $inString = $false; $escaped = $false; $inBlock = $false; $lineComment = $false
    $comma = -1
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $c = $Text[$i]
        $d = if ($i + 1 -lt $Text.Length) { $Text[$i + 1] } else { [char]0 }
        if ($lineComment) {
            if ($c -eq "`n") { $lineComment = $false; [void]$out.Append($c) }
            continue
        }
        if ($inBlock) {
            if ($c -eq '*' -and $d -eq '/') { $inBlock = $false; $i++ }
            continue
        }
        if ($inString) {
            [void]$out.Append($c)
            if ($escaped) { $escaped = $false }
            elseif ($c -eq '\') { $escaped = $true }
            elseif ($c -eq '"') { $inString = $false }
            continue
        }
        if ($c -eq '/' -and $d -eq '/') { $lineComment = $true; $i++; continue }
        if ($c -eq '/' -and $d -eq '*') { $inBlock = $true; $i++; continue }
        if ([char]::IsWhiteSpace($c)) { [void]$out.Append($c); continue }
        # A comma followed only by whitespace or comments, then } or ], is a
        # trailing comma: cut it out.
        if ($comma -ge 0 -and ($c -eq '}' -or $c -eq ']')) { [void]$out.Remove($comma, 1) }
        $comma = -1
        if ($c -eq ',') { $comma = $out.Length }
        if ($c -eq '"') { $inString = $true }
        [void]$out.Append($c)
    }
    return $out.ToString()
}

# Copies $Source to $Target, or deep-merges it into an existing $Target with
# jq, as install.sh does for VS Code and Claude Code settings.
function Merge-JsonSetting([string]$Label, [string]$Source, [string]$Target, [string]$Program = $JqDeepMerge) {
    if (-not (Test-Path $Source)) {
        Write-Warn $Label "Missing source: $Source; skipping"
        return
    }
    if (-not (Test-Path $Target)) {
        if (-not (Test-ShouldChange $Label "copy the dotfiles settings to $Target")) { return }
        Write-Info $Label 'No existing settings found; copying dotfiles settings'
        New-Item -ItemType Directory -Force -Path (Split-Path $Target) | Out-Null
        Copy-Item -Path $Source -Destination $Target
        Write-Ok $Label 'Settings applied'
        return
    }
    if (-not (Test-Command jq)) {
        Write-Warn $Label 'jq not installed; cannot merge into existing settings'
        Write-Info $Label 'Skipping (install jq and re-run to apply)'
        return
    }
    Write-Info $Label "Existing settings found at $Target; merging"
    # VS Code's settings.json is JSONC; jq only reads strict JSON.
    $original = [IO.File]::ReadAllText($Target)
    $strict = ConvertTo-StrictJson $original
    $strictFile = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($strictFile, $strict, (New-Object Text.UTF8Encoding($false)))
        $merged = Invoke-Jq $Program @('-s', $strictFile, $Source)
    } finally {
        Remove-Item -Force $strictFile -WhatIf:$false -ErrorAction SilentlyContinue
    }
    if (-not $merged) {
        Write-Warn $Label "Couldn't parse $Target, even allowing comments and trailing commas; skipping"
        return
    }
    if ($WhatIfPreference) {
        if ($merged.TrimEnd() -ceq $original.TrimEnd()) {
            Write-Ok $Label "Already up to date: $Target"
            return
        }
        if ($strict -cne $original) {
            Write-Host "  $IconWould [$Label] Would back up $Target to $Target.bak.<timestamp> (it has comments or trailing commas, which merging removes)"
        }
        Write-Host "  $IconWould [$Label] Would update ${Target}:"
        Write-ChangeDiff $Target $merged
        return
    }
    if (-not (Test-ShouldChange $Label "update $Target")) { return }
    # The merged file is strict JSON, so keep the original when that loses its
    # comments or trailing commas.
    if ($strict -cne $original) {
        $backup = "$Target.bak.$(Get-Date -Format yyyyMMddHHmmss)"
        Copy-Item -Path $Target -Destination $backup
        Write-Info $Label "Settings had comments or trailing commas, which merging removes; saved the original to $backup"
    }
    Write-FileAtomic $Target $merged
    Write-Ok $Label 'Settings merged'
}

Write-Host ''
Write-Host 'Starting dotfiles installation (Windows)'
if ($WhatIfPreference) {
    Write-Host "$IconWould -WhatIf: showing what would change; nothing is written. Checks see the"
    Write-Host '   machine as it is now, so a tool an earlier step would install may still'
    Write-Host '   show as missing later on.'
}

# Everything installs per user, so admin is never needed. Elevated, it
# would install into the admin account's profile, which on a managed machine
# is often a different user.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if ((New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Warn 'admin' "Running as administrator ($($identity.Name)); per-user installs go to that account. Re-run from a normal terminal"
}

# -ExecutionPolicy Bypass can't override a policy set by Group Policy, and
# changing that needs admin. AllSigned or Restricted would stop the profile
# from loading this repo's unsigned scripts.
foreach ($scope in @('MachinePolicy', 'UserPolicy')) {
    $policy = Get-ExecutionPolicy -Scope $scope
    if ($policy -in @('AllSigned', 'Restricted')) {
        # TODO: sign transient.ps1 and p10k-starship.ps1, or inline them into
        # the profile, for machines whose Group Policy requires AllSigned.
        Write-Todo 'policy' "Group Policy sets the execution policy to $policy ($scope); the profile can't load unsigned scripts"
    }
}

# Device Guard / AppLocker policies on managed machines can force Constrained
# Language Mode, which blocks the .NET calls below.
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Todo 'shell' "PowerShell is in $($ExecutionContext.SessionState.LanguageMode) mode, so several sections will fail; support for it isn't built yet"
}

# -----------------------------------------------------------------------------
# User bin (~\.local\bin on PATH; install.sh's section_local_bin)
# -----------------------------------------------------------------------------

Write-Section 'User bin'
Invoke-Section 'bin' {
    if (-not (Test-Path $UserBin) -and (Test-ShouldChange 'bin' "create $UserBin")) {
        New-Item -ItemType Directory -Force -Path $UserBin | Out-Null
    }
    $added = Add-UserPath $UserBin
    if ($added) { Write-Ok 'bin' "Added $UserBin to the user PATH" }
    elseif ($added -eq $false) { Write-Ok 'bin' "$UserBin already on the user PATH" }
    # install.sh also links .local/bin's scripts; both are Linux-only (a
    # Dev Container gh credential wrapper and a desktop display toggle).
    Write-Skip 'bin' 'Scripts in .local/bin are Linux-only; not installed'
}

# -----------------------------------------------------------------------------
# CLI tools: gh, ShellCheck, jq
# -----------------------------------------------------------------------------

Write-Section 'GitHub CLI (gh)'
Invoke-Section 'gh' {
    if (Test-Command gh) {
        Write-Ok 'gh' "Already installed: $((& gh --version | Select-Object -First 1))"
        return
    }
    # Not winget: gh's package is an MSI that can ask for admin. The portable
    # zip from its latest release never does.
    if (-not (Test-ShouldChange 'gh' "download the latest portable gh release to $UserBin")) { return }
    Write-Info 'gh' 'Installing the portable release from GitHub (no admin)'
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
    $release = Invoke-RestMethod -UseBasicParsing -Uri 'https://api.github.com/repos/cli/cli/releases/latest'
    $asset = $release.assets | Where-Object { $_.name -like "*_windows_$arch.zip" } | Select-Object -First 1
    if (-not $asset) {
        Write-Warn 'gh' "No windows_$arch zip in release $($release.tag_name); install gh from https://cli.github.com"
        return
    }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('gh-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp $asset.name
        Invoke-WebRequest -UseBasicParsing -Uri $asset.browser_download_url -OutFile $zip
        Expand-Archive -Path $zip -DestinationPath $tmp
        $exe = Get-ChildItem -Path $tmp -Recurse -Filter 'gh.exe' | Select-Object -First 1
        Copy-Item -Path $exe.FullName -Destination (Join-Path $UserBin 'gh.exe') -Force
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
    Sync-SessionPath
    if (Test-Command gh) { Write-Ok 'gh' "Installed $($release.tag_name) to $UserBin" }
    else { Write-Warn 'gh' "Copied to $UserBin but not on PATH; open a new terminal" }
}

Write-Section 'ShellCheck'
Invoke-Section 'shellcheck' { Install-WingetPackage -Label 'shellcheck' -Id 'koalaman.shellcheck' -Command 'shellcheck' | Out-Null }

Write-Section 'jq (used below to merge JSON configs, and by the Claude Code statusline)'
Invoke-Section 'jq' { Install-WingetPackage -Label 'jq' -Id 'jqlang.jq' -Command 'jq' | Out-Null }

# -----------------------------------------------------------------------------
# Starship
# -----------------------------------------------------------------------------

Write-Section 'Starship configuration'
Invoke-Section 'starship' {
    if (-not (Install-WingetPackage -Label 'starship' -Id 'Starship.Starship' -Command 'starship')) { return }

    # A user variable stands in for install.sh's symlink to
    # ~/.config/starship.toml, and reaches cmd and Clink as well.
    $config = Join-Path $DotfilesDir '.config\starship\starship.toml'
    if (-not (Test-Path $config)) {
        Write-Warn 'starship' "Missing source config: $config; skipping"
    } elseif ([Environment]::GetEnvironmentVariable('STARSHIP_CONFIG', 'User') -eq $config) {
        Write-Ok 'starship' "STARSHIP_CONFIG already points at $config"
    } elseif (Test-ShouldChange 'starship' "set the user variable STARSHIP_CONFIG to $config") {
        [Environment]::SetEnvironmentVariable('STARSHIP_CONFIG', $config, 'User')
        $env:STARSHIP_CONFIG = $config
        Write-Ok 'starship' "STARSHIP_CONFIG set to $config"
    }
}

# -----------------------------------------------------------------------------
# Nerd Font (per user: no admin)
# -----------------------------------------------------------------------------

Write-Section 'Nerd Font'
Invoke-Section 'font' {
    $fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $regPath = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'

    # Installed by this script, by Windows' own "Install" (per user, named
    # after the font: "FiraCode Nerd Font Regular (TrueType)"), or for all
    # users by an admin. Match value names and file paths in both hives;
    # reading HKLM needs no admin.
    $installed = $false
    foreach ($hive in @($regPath, 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Fonts')) {
        if (-not (Test-Path $hive)) { continue }
        foreach ($entry in (Get-ItemProperty $hive).PSObject.Properties) {
            if ($entry.Name -like 'PS*') { continue }
            if ($entry.Name -like 'FiraCode Nerd Font*' -or $entry.Name -like 'FiraCodeNerdFont*' -or
                [string]$entry.Value -like '*FiraCodeNerdFont*') {
                $installed = $true
                break
            }
        }
        if ($installed) { break }
    }
    if ($installed) {
        Write-Ok 'font' "$NerdFontFamily already installed"
        return
    }
    if (-not (Test-ShouldChange 'font' "download $NerdFontFamily and install it for $env:USERNAME")) { return }

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('nerd-font-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        Write-Info 'font' "Downloading $NerdFontFamily"
        $zip = Join-Path $tmp 'FiraCode.zip'
        Invoke-WebRequest -UseBasicParsing -OutFile $zip `
            -Uri 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.zip'
        Expand-Archive -Path $zip -DestinationPath $tmp

        # Per-user fonts (Windows 10 1809+) live in LOCALAPPDATA and are
        # registered under HKCU; the value name is only a label.
        New-Item -ItemType Directory -Force -Path $fontDir | Out-Null
        if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
        foreach ($font in Get-ChildItem -Path $tmp -Filter '*.ttf') {
            $dest = Join-Path $fontDir $font.Name
            # A font file already there may be loaded, and so locked; it's the
            # same font, so keep it and only make sure it's registered.
            if (-not (Test-Path $dest)) {
                Copy-Item -Path $font.FullName -Destination $dest
            }
            New-ItemProperty -Path $regPath -Name "$($font.BaseName) (TrueType)" `
                -Value $dest -PropertyType String -Force | Out-Null
        }
        Write-Ok 'font' "$NerdFontFamily installed for $env:USERNAME"
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
    Write-Hint 'font' "Restart Windows Terminal, then pick '$NerdFontFamily' in its profile's Appearance settings"
    Write-Hint 'font' "For VS Code, set terminal.integrated.fontFamily to '$NerdFontFamily'"
}

# -----------------------------------------------------------------------------
# Terminal-Icons (icons in ls; install.sh uses eza)
# -----------------------------------------------------------------------------

Write-Section 'Terminal-Icons'
Invoke-Section 'icons' {
    if (Get-Module -ListAvailable -Name Terminal-Icons) {
        Write-Ok 'icons' 'Already installed'
    } elseif (Test-ShouldChange 'icons' 'install the Terminal-Icons module from PSGallery (CurrentUser)') {
        Write-Info 'icons' 'Installing from PSGallery (CurrentUser)'
        # Windows PowerShell 5.1 needs the NuGet provider first. Installed
        # explicitly for the current user: the implicit bootstrap may target
        # all users, which needs admin.
        if ($PSVersionTable.PSVersion.Major -lt 6 -and
            -not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
        }
        # -Force skips the untrusted-repository prompt.
        Install-Module -Name Terminal-Icons -Repository PSGallery -Scope CurrentUser -Force
        Write-Ok 'icons' 'Installed'
    }
}

# -----------------------------------------------------------------------------
# p10k-starship.ps1 (the theme's right-hand frame in PowerShell)
# -----------------------------------------------------------------------------

Write-Section 'p10k-starship.ps1'
Invoke-Section 'p10k' {
    # Downloaded rather than vendored: upstream has no licence.
    if (Test-Path $P10kScript) {
        Write-Ok 'p10k' "Already at $P10kScript"
    } elseif (Test-ShouldChange 'p10k' "download p10k-starship.ps1 to $P10kScript") {
        New-Item -ItemType Directory -Force -Path (Split-Path $P10kScript) | Out-Null
        Invoke-WebRequest -UseBasicParsing -OutFile $P10kScript `
            -Uri 'https://raw.githubusercontent.com/odt1/starlevel10k/main/p10k-starship.ps1'
        Write-Ok 'p10k' "Downloaded to $P10kScript"
    }
}

# -----------------------------------------------------------------------------
# PowerShell profiles (install.sh's rc-file lines)
# -----------------------------------------------------------------------------

Write-Section 'PowerShell profile'
Invoke-Section 'profile' {
    # A clone downloaded as a zip carries Mark-of-the-Web, which RemoteSigned
    # refuses to dot-source.
    $transient = Join-Path $DotfilesDir '.config\starship\transient.ps1'
    $tokenScript = Join-Path $DotfilesDir '.config\claude\oauth-token.ps1'
    foreach ($script in @($transient, $P10kScript, $tokenScript)) {
        if ((Test-Path $script) -and
            (Get-Item -LiteralPath $script -Stream Zone.Identifier -ErrorAction SilentlyContinue) -and
            (Test-ShouldChange 'profile' "unblock $script (it carries a downloaded-file mark)")) {
            Unblock-File -Path $script
        }
    }

    # Doubled quotes keep a path such as C:\Users\O'Brien valid inside '...'.
    $p10kQuoted = $P10kScript -replace "'", "''"
    $transientQuoted = $transient -replace "'", "''"
    $tokenQuoted = $tokenScript -replace "'", "''"
    $block = @(
        $BlockStart
        "if (Test-Path '$tokenQuoted') { . '$tokenQuoted' }"
        "if (Get-Module -ListAvailable -Name Terminal-Icons) { Import-Module -Name Terminal-Icons }"
        "if (Get-Command starship -ErrorAction SilentlyContinue) {"
        "    Invoke-Expression (&starship init powershell)"
        "    if (Test-Path '$p10kQuoted') { . '$p10kQuoted' }"
        "    . '$transientQuoted'"
        "}"
        $BlockEnd
    ) -join [Environment]::NewLine

    # Windows PowerShell 5.1 and PowerShell 7 keep separate profiles. MyDocuments
    # follows OneDrive folder redirection, which managed machines often use.
    $documents = [Environment]::GetFolderPath('MyDocuments')
    $profiles = @(Join-Path $documents 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1')
    if ((Test-Command pwsh) -or $PSVersionTable.PSVersion.Major -ge 7) {
        $profiles += Join-Path $documents 'PowerShell\Microsoft.PowerShell_profile.ps1'
    }

    foreach ($path in $profiles) {
        $text = ''
        if (Test-Path $path) { $text = [IO.File]::ReadAllText($path) }

        # Drop the old block, then any hand-added init line it replaces, so
        # Starship isn't initialised twice.
        $pattern = '(?s)\r?\n?' + [regex]::Escape($BlockStart) + '.*?' + [regex]::Escape($BlockEnd)
        $kept = [regex]::Replace($text, $pattern, '')
        $lines = $kept -split '\r?\n'
        $initLine = 'Invoke-Expression (&starship init powershell)'
        $removed = @($lines | Where-Object { $_.Trim() -eq $initLine }).Count
        $lines = @($lines | Where-Object { $_.Trim() -ne $initLine })
        $body = ($lines -join [Environment]::NewLine).TrimEnd()

        $new = if ($body) { $body + [Environment]::NewLine + [Environment]::NewLine + $block } else { $block }
        $new += [Environment]::NewLine

        if ($new -eq $text) {
            Write-Ok 'profile' "Already up to date: $path"
            continue
        }
        $action = "update $path with the managed block (Starship, Claude Code token)"
        if ($removed) { $action += ", removing $removed hand-added init line(s)" }
        if (-not (Test-ShouldChange 'profile' $action)) { continue }
        New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
        # UTF-8 with a BOM, so 5.1 reads any non-ASCII already in the profile.
        [IO.File]::WriteAllText($path, $new, (New-Object Text.UTF8Encoding($true)))
        Write-Ok 'profile' "Configured $path"
        if ($removed) {
            Write-Ok 'profile' "Removed $removed hand-added Starship init line(s); the managed block does it"
        }
    }
}

# -----------------------------------------------------------------------------
# Clink (Starship in cmd), only if Clink is installed
# -----------------------------------------------------------------------------

Write-Section 'Clink'
Invoke-Section 'clink' {
    if (-not (Test-Command clink)) {
        Write-Skip 'clink' 'Not installed; skipping cmd setup'
        return
    }
    if (-not (Test-ShouldChange 'clink' 'register .config\clink with Clink and turn on its transient prompt')) { return }
    & clink installscripts (Join-Path $DotfilesDir '.config\clink') | Out-Null
    & clink set prompt.transient always | Out-Null
    Write-Ok 'clink' 'Registered .config\clink and turned on the transient prompt'
}

# -----------------------------------------------------------------------------
# OpenCode config
# -----------------------------------------------------------------------------

Write-Section 'OpenCode configuration'
Invoke-Section 'opencode' {
    if (-not (Test-Command opencode)) {
        Write-Skip 'opencode' 'Not installed; skipping'
        return
    }
    Write-Info 'opencode' 'Detected'

    $source = Join-Path $DotfilesDir '.config\opencode\opencode.json'
    # TODO: confirm OpenCode reads ~\.config\opencode on native Windows, as on
    # Linux and macOS; its docs only give the XDG path.
    $target = Join-Path $HOME '.config\opencode\opencode.json'
    Write-Todo 'opencode' "Confirm OpenCode on Windows reads $target"

    if (-not (Test-Path $source)) {
        Write-Warn 'opencode' "Missing source config: $source"
        Write-Info 'opencode' 'Skipping hydration'
        return
    }
    if (Test-Path $target) {
        Write-Ok 'opencode' 'Config already exists; skipping (delete to re-hydrate)'
        return
    }
    $action = "copy the dotfiles config to $target"
    if ($env:OLLAMA_BASE_URL) { $action = "write $target from the dotfiles config, with baseURL $env:OLLAMA_BASE_URL" }
    if (-not (Test-ShouldChange 'opencode' $action)) { return }
    New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null

    if (-not $env:OLLAMA_BASE_URL) {
        Write-Info 'opencode' 'OLLAMA_BASE_URL not set; copying default config'
        Copy-Item -Path $source -Destination $target
    } elseif (-not (Test-Command jq)) {
        Write-Warn 'opencode' 'jq not installed; cannot apply baseURL override'
        Write-Info 'opencode' 'Copying default config without URL override'
        Copy-Item -Path $source -Destination $target
    } else {
        Write-Info 'opencode' "OLLAMA_BASE_URL=$env:OLLAMA_BASE_URL"
        $result = Invoke-Jq '.provider.ollama.options.baseURL = $url' @('--arg', 'url', $env:OLLAMA_BASE_URL, $source)
        if ($result) {
            Write-FileAtomic $target $result
            Write-Info 'opencode' 'baseURL override applied'
        } else {
            Write-Warn 'opencode' 'jq failed; copying default config'
            Copy-Item -Path $source -Destination $target
        }
    }
    Write-Ok 'opencode' 'Config written'
}

# -----------------------------------------------------------------------------
# VS Code user settings
# -----------------------------------------------------------------------------

Write-Section 'VS Code configuration'
Invoke-Section 'vscode' {
    if (-not (Test-Command code)) {
        Write-Skip 'vscode' 'Not installed; skipping'
        return
    }
    Write-Info 'vscode' "Detected: $((& code --version 2>$null | Select-Object -First 1))"
    Merge-JsonSetting -Label 'vscode' -Source (Join-Path $DotfilesDir '.config\.vscode\user.settings.json') -Target (Join-Path $env:APPDATA 'Code\User\settings.json')
}

# -----------------------------------------------------------------------------
# Global Git attributes
# -----------------------------------------------------------------------------

Write-Section 'Global Git attributes'
Invoke-Section 'git' {
    # ~\.config\git\attributes is Git's default global attributes path on
    # Windows too (no git config needed). Copied, not linked: see the header.
    Copy-IfChanged -Label 'git' -Source (Join-Path $DotfilesDir '.config\git\attributes') -Target (Join-Path $HOME '.config\git\attributes')
}

# -----------------------------------------------------------------------------
# Git identity
# -----------------------------------------------------------------------------

Write-Section 'Git identity'
Invoke-Section 'git' {
    if (-not (Test-Command git)) {
        Write-Skip 'git' 'Not installed; skipping'
        Write-Hint 'git' 'Claude Code on Windows needs Git for Windows: winget install --id Git.Git --exact --scope user'
        Write-Hint 'git' 'If that asks for admin, use PortableGit from https://git-scm.com/download/win (no install needed)'
        return
    }
    # Only warn: the identity is personal, so it isn't kept in the dotfiles.
    $missing = $false
    foreach ($key in @('user.name', 'user.email')) {
        $value = & git config --get $key
        if ($value) { Write-Ok 'git' "${key}: $value" }
        else {
            Write-Warn 'git' "$key not set; commits will fail until it is"
            $missing = $true
        }
    }
    if ($missing) {
        Write-Hint 'git' 'Run: git config --global user.name "Your Name"; git config --global user.email "you@example.com"'
    }
}

# -----------------------------------------------------------------------------
# Git hooks for this repo
# -----------------------------------------------------------------------------

Write-Section 'Git hooks for the dotfiles repo'
Invoke-Section 'hooks' {
    if (-not (Test-Command git)) {
        Write-Skip 'hooks' 'git not installed; skipping'
        return
    }
    & git -C $DotfilesDir rev-parse --is-inside-work-tree 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Skip 'hooks' "$DotfilesDir isn't a git clone; skipping"
        return
    }
    # Check the effective setting, so hooks set globally (e.g. by a hooks
    # manager) are kept; write it repo-local, so other repos keep theirs.
    # Git for Windows runs the hooks with its bundled bash.
    $current = & git -C $DotfilesDir config --get core.hooksPath
    if ($current -eq '.githooks') { Write-Ok 'hooks' 'Already enabled' }
    elseif ($current) { Write-Warn 'hooks' "core.hooksPath is already $current; leaving it alone" }
    elseif (Test-ShouldChange 'hooks' "set core.hooksPath=.githooks in $DotfilesDir, enabling the pre-commit and commit-msg hooks") {
        & git -C $DotfilesDir config --local core.hooksPath .githooks
        Write-Ok 'hooks' 'Enabled pre-commit (lint, secret scan) and commit-msg (Conventional Commits)'
    }
    # gitleaks powers the pre-commit secret scan: free, open source, and needs
    # no account or config.
    Install-WingetPackage -Label 'hooks' -Id 'Gitleaks.Gitleaks' -Command 'gitleaks' | Out-Null
}

# -----------------------------------------------------------------------------
# Claude Code install
# -----------------------------------------------------------------------------

Write-Section 'Claude Code install'
Invoke-Section 'claude' {
    if (Test-Command claude) {
        Write-Ok 'claude' "Already installed: $((& claude --version | Select-Object -First 1))"
        return
    }
    if (-not (Test-ShouldChange 'claude' 'install Claude Code to ~\.local\bin with the native installer (https://claude.ai/install.ps1)')) { return }
    Write-Info 'claude' 'Not found; running the native installer'
    # The official Windows installer, run in its own scope so its variables
    # can't clash with this script's. It installs to ~\.local\bin.
    & ([scriptblock]::Create((Invoke-RestMethod -UseBasicParsing -Uri 'https://claude.ai/install.ps1')))
    Sync-SessionPath
    if (Test-Command claude) { Write-Ok 'claude' "Installed: $((& claude --version | Select-Object -First 1))" }
    else { Write-Warn 'claude' "Installer finished but claude isn't on PATH; open a new terminal" }
}

# -----------------------------------------------------------------------------
# Global Claude Code settings
# -----------------------------------------------------------------------------

Write-Section 'Global Claude Code settings'
Invoke-Section 'claude' {
    $claudeDir = Join-Path $HOME '.claude'
    $source = Join-Path $DotfilesDir '.config\claude'

    # Personal CLAUDE.md (user-scoped memory). Copied, not linked: see the header.
    Copy-IfChanged -Label 'claude' -Source (Join-Path $source 'CLAUDE.md') -Target (Join-Path $claudeDir 'CLAUDE.md')

    # Statusline script and the usage gate that reads its rate-limit cache.
    Copy-IfChanged -Label 'claude' -Source (Join-Path $source 'statusline-command.sh') -Target (Join-Path $claudeDir 'statusline-command.sh')
    Copy-IfChanged -Label 'claude' -Source (Join-Path $source 'usage-gate.sh') -Target (Join-Path $claudeDir 'usage-gate.sh')
    # TODO: check the statusline renders under native Windows Claude Code.
    # settings.json runs it as `bash "$HOME/.claude/statusline-command.sh"`,
    # which needs Git for Windows' bash and jq on PATH; it is untested there
    # and may need a PowerShell port.
    Write-Todo 'claude' 'Statusline is untested on native Windows (runs through bash; needs Git for Windows and jq)'
    if (-not (Test-Command jq)) {
        Write-Warn 'claude' 'jq not installed; the statusline will stay blank until it is'
    }

    # Global settings.json (allowlist; merged to preserve existing).
    Merge-JsonSetting -Label 'claude' -Source (Join-Path $source 'settings.json') -Target (Join-Path $claudeDir 'settings.json') -Program $JqClaudeMerge
}

# -----------------------------------------------------------------------------
# Claude Code token from Credential Manager (install.sh's section_claude_token)
# -----------------------------------------------------------------------------

Write-Section 'Claude Code token'
Invoke-Section 'token' {
    # The profile block above dot-sources oauth-token.ps1; this only checks
    # that there is a token for it to read. -LookupOnly leaves the variable
    # alone, so running .\install.ps1 (or -WhatIf) doesn't change the
    # calling session.
    . (Join-Path $DotfilesDir '.config\claude\oauth-token.ps1') -LookupOnly
    if (Read-ClaudeOAuthToken) {
        Write-Ok 'token' 'Found in Credential Manager; new PowerShell sessions set CLAUDE_CODE_OAUTH_TOKEN'
    } else {
        Write-Hint 'token' 'Not in Credential Manager yet. Run `claude setup-token`, then store the token (it prompts, so it stays out of history):'
        Write-Host '       cmdkey /generic:claude-code-oauth-token /user:claude /pass'
    }
}

# -----------------------------------------------------------------------------
# Claude Code personal skills
# -----------------------------------------------------------------------------

Write-Section 'Claude Code skills'
Invoke-Section 'skills' {
    $sourceDir = Join-Path $DotfilesDir '.config\claude\skills'
    $targetDir = Join-Path $HOME '.claude\skills'
    if (-not (Test-Path $sourceDir)) {
        Write-Warn 'skills' "Missing source dir: $sourceDir; skipping"
        return
    }

    # One junction per skill rather than one for the whole folder, since
    # $targetDir may already hold skills from elsewhere. Junctions need no
    # admin and, like install.sh's symlinks, follow edits in the repo.
    foreach ($skill in Get-ChildItem -Path $sourceDir -Directory) {
        $target = Join-Path $targetDir $skill.Name
        if (Test-Path $target) {
            $existing = Get-Item -Force $target
            if ($existing.LinkType -ne 'Junction') {
                Write-Warn 'skills' "$($skill.Name) already exists and isn't a junction; skipping"
                continue
            }
            if (@($existing.Target) -contains $skill.FullName) {
                Write-Ok 'skills' "Already linked $($skill.Name)"
                continue
            }
            if (-not (Test-ShouldChange 'skills' "re-point the $($skill.Name) junction at $($skill.FullName)")) { continue }
            # DirectoryInfo.Delete() on a junction removes only the link;
            # Remove-Item can recurse into the folder it points at.
            $existing.Delete()
        } elseif (-not (Test-ShouldChange 'skills' "link $target -> $($skill.FullName) (junction)")) {
            continue
        }
        New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
        New-Item -ItemType Junction -Path $target -Target $skill.FullName | Out-Null
        Write-Ok 'skills' "Linked $($skill.Name)"
    }
}

# -----------------------------------------------------------------------------
# Not ported: install.sh sections that don't apply here, or not yet
# -----------------------------------------------------------------------------

Write-Section 'Not ported from install.sh'
Invoke-Section 'n/a' {
    # Linux-only: zsh as the login shell, Ghostty's config, the fastfetch
    # config (for CachyOS's fish greeting), and Claude Code's npm ownership
    # fix, which only applies inside Dev Containers.
    Write-Skip 'n/a' 'zsh, Ghostty, fastfetch and the Dev Container Claude fix are Linux-only'

    # TODO: port section_lsp. It picks LSP plugins from the project in
    # /workspaces, which only exists in a Dev Container; on Windows there is
    # no project to inspect at install time.
    Write-Todo 'lsp' 'Language LSP plugins are not set up; install.sh derives them from a Dev Container project'

    # TODO: port section_sbx. Copying ~\.sbxenv.yaml works as on Linux, but
    # the kit folder it names needs a junction at ~\.config\sbx\kits\dotfiles,
    # and neither has been tried with sbx on Windows.
    Write-Todo 'sbx' 'Docker Sandboxes defaults (~\.sbxenv.yaml and the dotfiles kit) are not set up'
}

Write-Host ''
if ($WhatIfPreference) { Write-Host "$IconWould Dry run complete; nothing was changed. Run without -WhatIf to apply." }
else { Write-Host 'Done. Open a new terminal to pick up the changes.' }
