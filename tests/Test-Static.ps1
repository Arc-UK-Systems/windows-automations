<#
.SYNOPSIS
    Static checks for every PowerShell script in the repository. Nothing is run.

.DESCRIPTION
    Three checks, none of which executes the scripts being checked:

    1. Parse    - every tracked .ps1/.psm1/.psd1 file is parsed with the PowerShell parser.
                  Any parse error fails the run.
    2. Lint     - PSScriptAnalyzer with tests/PSScriptAnalyzerSettings.psd1. Any finding,
                  error or warning, fails the run. Deliberate patterns are suppressed in
                  the script with their reason, or excluded in the settings file.
                  Skipped with a notice if PSScriptAnalyzer is not installed, unless
                  -RequireAnalyzer is given (CI gives it).
    3. Shared   - the helper blocks that must stay identical across the hyperv-standalone
                  scripts are compared line by line.

    Run it with Windows PowerShell 5.1 (powershell.exe), the version the scripts target:
    PowerShell 7 accepts syntax that 5.1 rejects, so parsing under 7 can miss errors.

    Exit code 0 = passed, 1 = failed.

.PARAMETER Path
    Files or folders to check. Defaults to the whole repository.

.PARAMETER RequireAnalyzer
    Fail instead of skipping when PSScriptAnalyzer is not installed.

.EXAMPLE
    powershell -NoProfile -File tests\Test-Static.ps1
#>
[CmdletBinding()]
param(
    [string[]]$Path,
    [switch]$RequireAnalyzer
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$settings = Join-Path $PSScriptRoot 'PSScriptAnalyzerSettings.psd1'
$failed   = $false

function Write-Section([string]$Title) { Write-Host ''; Write-Host "== $Title" -ForegroundColor Cyan }

# In GitHub Actions, findings become annotations on the pull request.
$inCi = [bool]$env:GITHUB_ACTIONS
function Write-Finding([string]$Level, [string]$File, [int]$Line, [string]$Message) {
    $rel = $File.Substring($repoRoot.Length).TrimStart('\', '/') -replace '\\', '/'
    # GitHub shows at most 10 warning annotations per step, so in CI the finding is
    # also printed as plain text, where the log keeps every one with its file and line.
    if ($inCi) { Write-Host "::$Level file=$rel,line=$Line::$Message" }
    $colour = if ($Level -eq 'error') { 'Red' } else { 'Yellow' }
    Write-Host ("  {0} {1}:{2}  {3}" -f $Level.ToUpper(), $rel, $Line, $Message) -ForegroundColor $colour
}

# ---- files to check -------------------------------------------------------------
if (-not $Path) { $Path = @($repoRoot) }
$files = foreach ($p in $Path) {
    $item = Get-Item -LiteralPath $p
    if ($item.PSIsContainer) {
        # Filter on Extension: Windows PowerShell 5.1 ignores -Include with -LiteralPath.
        Get-ChildItem -LiteralPath $item.FullName -Recurse -File |
            Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' -and $_.FullName -notmatch '[\\/](\.git|\.claude)[\\/]' }
    }
    else { $item }
}
$files = @($files | Sort-Object FullName -Unique)
Write-Host "Checking $($files.Count) file(s) with PowerShell $($PSVersionTable.PSVersion)"
if ($PSVersionTable.PSVersion.Major -ne 5) {
    Write-Host 'Note: not Windows PowerShell 5.1, so 5.1-only parse errors may be missed.' -ForegroundColor Yellow
}

# ---- 1. parse -------------------------------------------------------------------
Write-Section 'Parse'
$parseErrors = 0
foreach ($f in $files) {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    foreach ($e in $errors) {
        $parseErrors++
        Write-Finding 'error' $f.FullName $e.Extent.StartLineNumber "Parse error: $($e.Message)"
    }
}
if ($parseErrors) { $failed = $true; Write-Host "  $parseErrors parse error(s)" -ForegroundColor Red }
else { Write-Host '  all files parse' -ForegroundColor Green }

# ---- 2. lint --------------------------------------------------------------------
Write-Section 'Lint (PSScriptAnalyzer)'
if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) {
    if ($RequireAnalyzer) {
        $failed = $true
        Write-Host '  PSScriptAnalyzer is not installed (required).' -ForegroundColor Red
    }
    else {
        Write-Host '  skipped: PSScriptAnalyzer is not installed (Install-Module PSScriptAnalyzer -Scope CurrentUser)' -ForegroundColor Yellow
    }
}
else {
    Import-Module PSScriptAnalyzer
    $lintErrors = 0; $lintWarnings = 0
    foreach ($f in $files) {
        foreach ($r in @(Invoke-ScriptAnalyzer -Path $f.FullName -Settings $settings)) {
            if ($r.Severity -eq 'Error' -or $r.Severity -eq 'ParseError') {
                $lintErrors++
                Write-Finding 'error' $f.FullName $r.Line "$($r.RuleName): $($r.Message)"
            }
            else {
                $lintWarnings++
                Write-Finding 'warning' $f.FullName $r.Line "$($r.RuleName): $($r.Message)"
            }
        }
    }
    if ($lintErrors -or $lintWarnings) { $failed = $true }
    $colour = if ($lintErrors -or $lintWarnings) { 'Red' } else { 'Green' }
    Write-Host "  $lintErrors error(s), $lintWarnings warning(s)" -ForegroundColor $colour
}

# ---- 3. shared helper blocks ------------------------------------------------------
# Blocks duplicated across files on purpose. Each must be byte-for-byte the same
# (line endings aside) in every file listed. See CLAUDE.md, hyperv-standalone.
Write-Section 'Shared helper blocks'
$sharedBlocks = @(
    @{ Name = 'shared helpers'; Files = @(
            'hyperv-standalone/ArcHyperVHost-Workshop.ps1'
            'hyperv-standalone/ArcHyperVHost-Site.ps1'
            'hyperv-standalone/ArcHyperVHost-Lite.ps1') }
    @{ Name = 'report helpers'; Files = @(
            'hyperv-standalone/ArcHyperVHost-Site.ps1'
            'hyperv-standalone/ArcHyperVHost-Lite.ps1') }
)

function Get-Block([string]$File, [string]$Name) {
    $lines = [System.IO.File]::ReadAllLines($File)
    $start = -1; $end = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($start -lt 0 -and $lines[$i] -like "*---- start of $Name ----*") { $start = $i }
        elseif ($start -ge 0 -and $lines[$i] -like "*---- end of $Name ----*") { $end = $i; break }
    }
    if ($start -lt 0 -or $end -lt 0) { return $null }
    # Everything between the two marker lines, comments included.
    return @{ Start = $start + 1; Lines = $lines[($start + 1)..($end - 1)] }
}

foreach ($b in $sharedBlocks) {
    $paths = $b.Files | ForEach-Object { Join-Path $repoRoot $_ }
    $missing = @($paths | Where-Object { -not (Test-Path -LiteralPath $_) })
    if ($missing) { Write-Host "  '$($b.Name)': skipped, file(s) not found" -ForegroundColor Yellow; continue }

    $ref = Get-Block $paths[0] $b.Name
    if (-not $ref) { $failed = $true; Write-Finding 'error' $paths[0] 1 "No '$($b.Name)' start/end markers"; continue }

    $same = $true
    foreach ($p in $paths[1..($paths.Count - 1)]) {
        $other = Get-Block $p $b.Name
        if (-not $other) { $failed = $true; $same = $false; Write-Finding 'error' $p 1 "No '$($b.Name)' start/end markers"; continue }
        $max = [Math]::Max($ref.Lines.Count, $other.Lines.Count)
        for ($i = 0; $i -lt $max; $i++) {
            $a = if ($i -lt $ref.Lines.Count) { $ref.Lines[$i] } else { '<end of block>' }
            $c = if ($i -lt $other.Lines.Count) { $other.Lines[$i] } else { '<end of block>' }
            if ($a -cne $c) {
                $failed = $true; $same = $false
                Write-Finding 'error' $p ($other.Start + $i + 1) ("'$($b.Name)' differs from {0} line {1}" -f (Split-Path -Leaf $paths[0]), ($ref.Start + $i + 1))
                break
            }
        }
    }
    if ($same) { Write-Host "  '$($b.Name)': identical in $($paths.Count) files" -ForegroundColor Green }
}

# ---- result -----------------------------------------------------------------------
Write-Host ''
if ($failed) { Write-Host 'Static checks FAILED' -ForegroundColor Red; exit 1 }
Write-Host 'Static checks passed' -ForegroundColor Green
exit 0
