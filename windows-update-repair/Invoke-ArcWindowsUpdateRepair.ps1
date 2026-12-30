<#
    Invoke-ArcWindowsUpdateRepair.ps1
    DATTO RMM COMPONENT  -  Script (PowerShell), Windows, Devices

    Purpose : Bootstrap stub. This is the ONLY thing pasted into the "Arc - Windows Update
              Repair" Datto component. It fetches the current Repair-ArcWindowsUpdate.ps1
              from this repo (branch named by usrBranch) and runs it, so a revision to the
              real logic only needs a git merge, never a re-paste into Datto.

    If the fetch fails it runs the last copy it fetched, kept in
    C:\ProgramData\Arc\WindowsUpdateRepair\cache\, and only fails if there isn't one.

    Component input variables: the usr* variables in Repair-ArcWindowsUpdate.ps1's header,
    which pass straight through, plus:
              usrBranch   String   default main   point a pilot device at 'develop' to
                                                  test a revision before merging

    Job result: succeeds on HEALTHY, FAULT_FOUND, REPAIRED, INSTALLED, REBOOT_REQUIRED and
    BUSY. Fails on BLOCKED, FAILED, ESCALATE and anything unknown, so a failed job always
    means a person is needed. The detail is in the UDF.

    Version : 0.1.0  -  30/12/2026  (first version. Fetch, cache and result handling follow
              datto-capacity-sampler/Invoke-ArcCapacityScreen.ps1)
#>

#Requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

# Older hosts (Server 2016) don't offer TLS 1.2 by default, and GitHub needs it
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$RepoRawBase = 'https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations'
$ScriptName  = 'Repair-ArcWindowsUpdate.ps1'

$Branch = [Environment]::GetEnvironmentVariable('usrBranch')
if ([string]::IsNullOrWhiteSpace($Branch)) { $Branch = 'main' }
$Url = "$RepoRawBase/$($Branch.Trim())/windows-update-repair/$ScriptName"

# SYSTEM runs the cached copy, so only administrators may write here
$WorkDir  = Join-Path $env:ProgramData 'Arc\WindowsUpdateRepair'
$CacheDir = Join-Path $WorkDir 'cache'
New-Item -Path $CacheDir -ItemType Directory -Force | Out-Null
& "$env:windir\System32\icacls.exe" $WorkDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null
$Local   = Join-Path $CacheDir $ScriptName
$Staging = "$Local.new"
Remove-Item -LiteralPath $Staging -Force -ErrorAction SilentlyContinue

$fetched = $false
$lastErr = $null
for ($attempt = 1; $attempt -le 3; $attempt++) {
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Staging -UseBasicParsing -ErrorAction Stop
        $fetched = $true
        break
    } catch {
        $lastErr = $_.Exception.Message
        if ($attempt -lt 3) { Start-Sleep -Seconds (3 * $attempt) }
    }
}

if ($fetched) {
    Move-Item -LiteralPath $Staging -Destination $Local -Force
    Write-Output "Fetched $ScriptName from the '$Branch' branch"
} elseif (Test-Path -LiteralPath $Local) {
    Write-Output "Fetch failed ($lastErr) - running the copy cached $((Get-Item -LiteralPath $Local).LastWriteTime)"
} else {
    Write-Output "Could not fetch $Url : $lastErr"
    Write-Output '<-Start Result->'
    Write-Output 'RepairStatus=FETCH_FAILED'
    Write-Output '<-End Result->'
    exit 1
}

# Judge by the result block, not $LASTEXITCODE, which doesn't survive this call in Datto
& $Local | Tee-Object -Variable capturedOutput
$status = [regex]::Match(($capturedOutput -join "`n"), 'RepairStatus=(\S+)').Groups[1].Value
$okStatuses = @('HEALTHY', 'FAULT_FOUND', 'REPAIRED', 'INSTALLED', 'REBOOT_REQUIRED', 'BUSY')
if ($okStatuses -notcontains $status) {
    Write-Output "Status '$status' needs attention - failing the job"
    exit 1
}
exit 0
