<#
    Repair-ArcWindowsUpdate.ps1
    Windows Update repair for machines Datto RMM reports as failing to patch

    Not pasted into Datto: Invoke-ArcWindowsUpdateRepair.ps1 is. That stub fetches this
    file from git on every run and executes it, so a revision only needs a git merge.

    Purpose : Works out WHY Windows Update is failing on this machine, repairs only what
              that failure needs, and (Active mode) retries the updates that failed. Not
              tied to any KB or CVE. Windows 10/11 and Windows Server 2016 or later.

    How it decides
      1. Failed installs: Windows Update history plus System log events 19/20 (installed /
         failed). A failure counts only if nothing later in the same update family
         installed.
      2. A live update scan, because Datto's error may be a failed audit, not a failed
         install. The scan also shows which failed updates are still offered.
      3. The error code picks the repair (see $ErrorInfo). Network, proxy and policy
         errors are reported, never "repaired" with a reset or DISM.

    Datto's patch status: Datto doesn't pass it to components, so the script works out the
    same three answers here (audit, deployment, updates waiting) and acts on them:
      audit failing                     fix the scan first
      deployment failing                repair by error code, retry in Active
      failed in Datto, no trace here    reset the cache once, then ask for a person
      waiting, but nothing ever tried   not a Windows fault: report policy/approval/window
      cumulative updates half-installed several of them: report it, repair and install nothing
      last cumulative update too old    report it, with whatever else is wrong
      restart pending                   nothing else until it has restarted

    What it installs: only updates that have ALREADY failed on this machine and are still
    offered, whoever started them. It does not check Datto approvals. Anything newer is left
    to the Datto patch window.
    Drivers, previews, feature updates and Defender definitions are always left alone.

    Component input variables (all optional):
      usrMode          Check (default)  diagnose only, changes nothing on the machine
                       Repair           repair, install nothing; Datto patches as normal
                       Active           repair and retry the failed updates
      usrTrigger       Auto (default)   work it out from the machine alone
                       AuditError       this job targets failed Datto audits: get the scan
                                        working and install nothing, even in Active
                       DeployError      this job targets failed Datto installs: if Windows
                                        recorded no failure, don't assume all is well
      usrStaleDays     Integer  default 45     report a machine with updates waiting and no
                                               install tried for this long. 0 = off; raise
                                               it for machines patched less than monthly
      usrBehindDays    Integer  default 90     report a machine whose last cumulative update
                                               was installed longer ago than this. 0 = off
      usrUdf           Integer  default 92     UDF for the result
      usrReboot        Boolean  default false  restart if needed, 5 minutes' warning.
                                               Never in Check mode or on a cluster node
      usrBypassWsus    Boolean  default false  scan and install direct from Microsoft
                                               instead of the machine's configured source
      usrLookbackDays  Integer  default 45     how far back a failed install counts
      usrMaxAttempts   Integer  default 2      failed runs on the same fault within 30 days
                                               before it stops trying and reports ESCALATE
      usrForce         Boolean  default false  ignore usrMaxAttempts, and the stop for stuck
                                               updates, for this run
      usrRepairSource  String   default blank  last resort when DISM can't fix the store:
                                               auto   find the older cumulative update whose
                                                      files are missing and use it as source
                                               KB...  use that update from the catalog
                                               or a link to / path of a .msu, or a folder
                                               already expanded from one

    Result  : UDF text "STATE | detail | time", plus a <-Start Result-> block for the stub.
      HEALTHY          scan works, no failed updates outstanding
      FAULT_FOUND      Check mode found something to repair
      REPAIRED         repaired and the scan works; Datto's next patch window installs
      INSTALLED        the failed updates are now installed
      REBOOT_REQUIRED  restart needed before anything else can be done
      BUSY             something else is updating this machine; nothing changed
      BLOCKED          needs a person: network, proxy, policy, disk space
      FAILED           repair was tried and did not work
      ESCALATE         failed usrMaxAttempts times; no more automatic attempts

    Log     : C:\ProgramData\Arc\WindowsUpdateRepair\<stamp>.log
    State   : C:\ProgramData\Arc\WindowsUpdateRepair\state.json (failures and past runs:
              resetting Windows Update wipes its own history, so it is kept here)

    Version : 0.4.0-dev  -  30/12/2026  (stops on machines with several cumulative updates
              stuck half-installed; reads only the end of CBS.log)

    Version : 0.3.0-dev  -  30/12/2026  (usrBehindDays: flags machines whose last cumulative
              update is too old, even when nothing has failed)

    Version : 0.2.0-dev  -  30/12/2026  (acts on Datto's separate audit and deployment
              statuses: usrTrigger, usrStaleDays, and a second scan before any reset)

    Version : 0.1.0-dev  -  30/12/2026  (first version, generalised from Arc's one-off IIS
              out-of-band patch component. Not yet run on a real machine)
#>

#Requires -Version 5.1
[CmdletBinding()]
param()

# The stub runs with 'Stop', which a child script inherits; under it any stderr text from
# DISM or w32tm would end the run.
$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
$ScriptVersion = '0.4.0-dev'

# 32-bit PowerShell sees a redirected registry and System32: start again as 64-bit.
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    & "$env:windir\Sysnative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    exit $LASTEXITCODE
}

# ---------- settings ----------
function Get-Setting([string]$Name, [string]$Default) {
    $v = [Environment]::GetEnvironmentVariable($Name)
    if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
    $v.Trim()
}
function Get-IntSetting([string]$Name, [int]$Default, [int]$Min, [int]$Max) {
    $n = 0
    if ([int]::TryParse((Get-Setting $Name "$Default"), [ref]$n) -and $n -ge $Min -and $n -le $Max) { return $n }
    $Default
}

$Mode         = Get-Setting 'usrMode' 'Check'
$Trigger      = Get-Setting 'usrTrigger' 'Auto'
$StaleDays    = Get-IntSetting 'usrStaleDays' 45 0 365
$BehindDays   = Get-IntSetting 'usrBehindDays' 90 0 3650
$UdfNumber    = Get-IntSetting 'usrUdf' 92 1 300
$AllowReboot  = (Get-Setting 'usrReboot' 'false') -eq 'true'
$BypassWsus   = (Get-Setting 'usrBypassWsus' 'false') -eq 'true'
$LookbackDays = Get-IntSetting 'usrLookbackDays' 45 1 365
$MaxAttempts  = Get-IntSetting 'usrMaxAttempts' 2 1 10
$Force        = (Get-Setting 'usrForce' 'false') -eq 'true'
$RepairSource = Get-Setting 'usrRepairSource' ''

$CleanBelowGB   = 10     # free some space if a repair is needed anyway
$BlockBelowGB   = 6      # too little to install a cumulative update
$SourceNeedsGB  = 15     # expanding an old cumulative update
$SoftBusyMinutes = 30    # update orchestrator younger than this = someone may be patching
$RebootWarnSeconds = 300
$AttemptWindowDays = 30
$UnrecordedWaitDays = 35 # one monthly patch cycle, before calling a reset unsuccessful
$KeepRunsDays      = 60
$StuckLimit        = 3      # half-installed cumulative updates before repairs are pointless
$LogTailMB         = 50     # how much of a servicing log to read

$ScriptStart = Get-Date
$Stamp     = $ScriptStart.ToString('yyyyMMdd-HHmmss')
$Sys32     = "$env:windir\System32"
$WorkDir   = "$env:ProgramData\Arc\WindowsUpdateRepair"
$StateFile = Join-Path $WorkDir 'state.json'
$LogFile   = Join-Path $WorkDir "$Stamp.log"
$UdfKey    = 'HKLM:\SOFTWARE\CentraStage'
New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null

$script:Result  = @{ State = 'FAILED'; Detail = 'script ended without a result' }
$script:Done    = @{}        # repair steps already run
$script:OwnDism = $false     # DISM leftovers after this are ours, not someone else's
$script:Skew    = $null
$script:RecordedFailures = 0 # any failed install Windows recorded, whatever happened since
$script:LeftAlone = ''       # failing updates of a type this script never touches
$script:OldestRecord = $null # how far back this machine's update records go
$script:View    = [ordered]@{ Audit = 'Unknown'; Deployment = 'Unknown'; Waiting = 'Unknown'; LastCumulative = 'Unknown'; Stuck = 'Unknown' }
$script:Rescanned = $false
$script:Run     = $null     # this run's entry in state.json, once it starts repairing

# Missing-package build -> the cumulative update that shipped it. Newer catalog titles carry
# the build number and are found by searching for it; add older ones here as they turn up.
$KnownBuildKB = @{
    '20348.2849' = 'KB5046616'
}

# ---------- error codes ----------
# Class decides the repair:
#   Cache    reset the Windows Update cache, then the store if that isn't enough
#   Store    DISM RestoreHealth + sfc, then usrRepairSource if given
#   Disk / Service / Clock   fix that one thing
#   Retry    nothing to repair, try once more
#   Network / Manual         report only
# Checked against Microsoft's "Windows Update common errors", "error reference" and "fix
# Windows Update errors" pages, 30/12/2026. (*) = not on those pages: from Arc's own cases
# or the general Win32/COM meaning.
$ErrorInfo = @{
    '0x80070002' = @('Cache',   'file not found')
    '0x80070003' = @('Cache',   'path not found')
    '0x80070005' = @('Manual',  'access denied: find the locked-down object in CBS.log')
    '0x8007000D' = @('Cache',   'corrupt download')
    '0x8007000E' = @('Manual',  'out of memory: check RAM and pagefile')                      # *
    '0x80070020' = @('Retry',   'file in use, usually antivirus')
    '0x80070057' = @('Cache',   'invalid parameter, a general code: look in CBS.log')
    '0x80070070' = @('Disk',    'disk full')                                                  # *
    '0x80070306' = @('Store',   'servicing error')                                            # *
    '0x80070422' = @('Service', 'Windows Update service disabled')
    '0x80070490' = @('Store',   'servicing data missing')
    '0x80070643' = @('Retry',   'installer failed: for a recovery (WinRE) update, check the recovery partition size') # *
    '0x800706BA' = @('Retry',   'RPC server unavailable')                                     # *
    '0x800706BE' = @('Store',   'cumulative update install failed')
    '0x80070BC9' = @('Manual',  'restart needed to roll back a failed update')
    '0x80072EE2' = @('Network', 'timed out reaching the update source')
    '0x80072EE7' = @('Network', 'update source name not resolved: check DNS')                 # *
    '0x80072EFD' = @('Network', 'cannot connect to the update source: firewall or proxy')
    '0x80072EFE' = @('Network', 'connection to the update source dropped: firewall or proxy')
    '0x80072F8F' = @('Clock',   'secure connection failed: clock, TLS 1.2 or root certificates')
    '0x80073701' = @('Store',   'component store damaged')
    '0x80073712' = @('Store',   'component store damaged')
    '0x800736B3' = @('Store',   'component store damaged')                                    # *
    '0x800736CC' = @('Store',   'component store file does not match')
    '0x80080005' = @('Cache',   'Windows Update service not responding')                      # *
    '0x800F081F' = @('Store',   'component store files missing')
    '0x800F0831' = @('Store',   'an earlier cumulative update is missing from the component store')
    '0x800F0920' = @('Manual',  'servicing timed out: check CPU and memory, then retry')
    '0x800F0922' = @('Manual',  'installer step failed: check system partition space, spp folder permissions and CBS.log')
    '0x800F0982' = @('Store',   'component store damaged')
    '0x800F0984' = @('Store',   'component store damaged')
    '0x800F0986' = @('Store',   'component store damaged')
    '0x8024000B' = @('Retry',   'cancelled')
    '0x80240016' = @('Retry',   'another install was running or a restart was pending')
    '0x80240017' = @('Manual',  'not applicable: a prerequisite update is missing')
    '0x8024001E' = @('Cache',   'Windows Update service stopped during the operation')
    '0x80240022' = @('Cache',   'all updates failed: antivirus may be blocking SoftwareDistribution')
    '0x8024002E' = @('Manual',  'Windows Update blocked by policy')                           # *
    '0x80240034' = @('Cache',   'download failed')
    '0x80240438' = @('Network', 'update source unreachable: firewall or proxy')               # *
    '0x8024402F' = @('Network', 'download blocked, often by a web filter')
    '0x8E5E03FA' = @('Store',   'servicing error')                                            # *
}
# Ranges from the error reference, used when the exact code isn't above. The commas matter:
# without them PowerShell flattens the rows into one list.
$ErrorRanges = @(
    @('0x80244', 'Network', 'cannot talk to the update source'),
    @('0x80242', 'Cache',   'update handler error'),
    @('0x80246', 'Cache',   'download manager error'),
    @('0x80248', 'Cache',   'Windows Update data store error'),
    @('0x800736', 'Store',  'component store error'),
    @('0x800737', 'Store',  'component store error')
)

function Get-ErrorClass([string]$Hex) {
    if ($ErrorInfo.ContainsKey($Hex)) { return $ErrorInfo[$Hex][0] }
    foreach ($r in $ErrorRanges) { if ($Hex -like "$($r[0])*") { return $r[1] } }
    'Cache'      # unknown: the standard reset, then the store
}
function Get-ErrorText([string]$Hex) {
    if ($ErrorInfo.ContainsKey($Hex)) { return "$Hex ($($ErrorInfo[$Hex][1]))" }
    foreach ($r in $ErrorRanges) { if ($Hex -like "$($r[0])*") { return "$Hex ($($r[2]))" } }
    $Hex
}
function Get-Hex($Value) { '0x{0:X8}' -f $Value }

function Get-ExceptionCode($ErrorRecord) {
    # PowerShell wraps COM errors, and the wrapper has its own code (0x8013....)
    $found = ''
    $e = $ErrorRecord.Exception
    while ($e) {
        $h = Get-Hex $e.HResult
        if ($h -notlike '0x8013*') { $found = $h }
        elseif ($e.Message -match '0x[0-9A-Fa-f]{8}') { $found = '0x' + $Matches[0].Substring(2).ToUpperInvariant() }
        $e = $e.InnerException
    }
    if ($found) { return $found }
    Get-Hex $ErrorRecord.Exception.HResult
}

# ---------- output ----------
function Log([string]$Text) {
    # Write-Host, not the pipeline: functions that log also return values
    $line = (Get-Date -Format 'HH:mm:ss') + ' ' + $Text
    Write-Host " $line"
    Add-Content -LiteralPath $LogFile -Value $line -ErrorAction SilentlyContinue
}

function Set-Udf([string]$Text) {
    if ($Text.Length -gt 255) { $Text = $Text.Substring(0, 252) + '...' }
    if (-not (Test-Path $UdfKey)) { Log "Datto agent key not found - UDF $UdfNumber not written"; return }
    New-ItemProperty -Path $UdfKey -Name "Custom$UdfNumber" -Value $Text -PropertyType String -Force | Out-Null
}

function Set-Result([string]$State, [string]$Detail) { $script:Result = @{ State = $State; Detail = $Detail } }

# ---------- state kept between runs ----------
function Get-State {
    $s = @{ Pending = @(); Runs = @() }
    if (Test-Path -LiteralPath $StateFile) {
        try {
            $j = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
            $s.Pending = @($j.Pending | Where-Object { $_ -and $_.Title -and $_.Time })
            $s.Runs    = @($j.Runs | Where-Object { $_ -and $_.Time })
        }
        catch { Log "state.json unreadable, starting afresh: $($_.Exception.Message)" }
    }
    $s
}
function Save-State {
    [ordered]@{ Pending = @($script:State.Pending); Runs = @($script:State.Runs) } |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $StateFile -Encoding UTF8
}
function Save-Pending($Failures) {
    $script:State.Pending = @($Failures | ForEach-Object {
            [pscustomobject]@{ Time = $_.Time.ToString('o'); Title = $_.Title; Id = $_.Id; Code = $_.Code }
        })
    Save-State
}
function Start-Run([string]$Signature) {
    # Recorded before any repair, so a run Datto kills part-way still counts as an attempt
    $cut = (Get-Date).AddDays(-$KeepRunsDays)
    $script:Run = [pscustomobject]@{ Time = (Get-Date).ToString('o'); Signature = $Signature; State = 'STARTED'; Steps = '' }
    $script:State.Runs = @($script:State.Runs | Where-Object { [datetime]$_.Time -gt $cut }) + $script:Run
    Save-State
}
function Complete-Run {
    if (-not $script:Run) { return }      # stopped before any repair
    $script:Run.Time = (Get-Date).ToString('o')
    $script:Run.State = $script:Result.State
    $script:Run.Steps = $script:Done.Keys -join ','
    Save-State
}

# ---------- is anything else updating this machine? ----------
function Get-UpdateActivity {
    $why = @()
    try { if ((New-Object -ComObject Microsoft.Update.Installer).IsBusy) { $why += 'Windows Update is installing' } } catch { }

    foreach ($p in @('wusa', 'dism', 'DismHost')) {
        foreach ($proc in @(Get-CimInstance Win32_Process -Filter "name='$p.exe'" -ErrorAction SilentlyContinue)) {
            # DISM winding down after our own step is ours
            if ($script:OwnDism -and $p -ne 'wusa' -and $proc.CreationDate -ge $ScriptStart) { continue }
            $since = if ($proc.CreationDate) { ' since ' + $proc.CreationDate.ToString('dd MMM HH:mm') } else { '' }
            $why += "$p running$since"      # the start time makes a hung one easy to spot
        }
    }
    # TiWorker is not a sign: it starts for every scan. The orchestrator counts only if it
    # started recently and before this run (our own scan starts it too).
    foreach ($proc in @(Get-Process -Name 'MoUsoCoreWorker', 'wuauclt' -ErrorAction SilentlyContinue)) {
        $started = $null
        try { $started = $proc.StartTime } catch { }
        if ($started -and $started -lt $ScriptStart -and ($ScriptStart - $started).TotalMinutes -lt $SoftBusyMinutes) {
            $why += 'Windows Update started in the last half hour'
        }
    }
    # The one-off IIS patch component this grew from
    $old = Get-Item "$env:ProgramData\Arc\PatchRemediate\running.lock" -ErrorAction SilentlyContinue
    if ($old -and ((Get-Date) - $old.LastWriteTime).TotalHours -lt 4) { $why += 'the Arc patch remediation component is running' }
    @($why | Sort-Object -Unique)
}
function Assert-NotBusy([string]$Before) {
    $busy = @(Get-UpdateActivity)
    if ($busy.Count) { throw "ArcBusy:stopped before $Before - $($busy -join ', ')" }
}

function Test-RebootPending {
    (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
    (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
}

function Set-RebootResult([string]$Detail) {
    Set-Result 'REBOOT_REQUIRED' $Detail
    if (-not $AllowReboot -or $Mode -eq 'Check') { return }
    if ((Get-Service ClusSvc -ErrorAction SilentlyContinue).Status -eq 'Running') {
        Set-Result 'REBOOT_REQUIRED' "$Detail - not restarted: cluster node, drain it first"
        return
    }
    $busy = @(Get-UpdateActivity)
    if ($busy.Count) { Set-Result 'REBOOT_REQUIRED' "$Detail - not restarted: $($busy -join ', ')"; return }
    $mins = [int]($RebootWarnSeconds / 60)
    $msg = "Arc IT: this computer will restart in $mins minutes to finish installing updates. Please save your work."
    & "$Sys32\shutdown.exe" /r /t $RebootWarnSeconds /c $msg /d p:2:17 2>&1 | Out-Null
    switch ($LASTEXITCODE) {
        0       { Set-Result 'REBOOT_REQUIRED' "$Detail - restarting in $mins min" }
        1190    { Set-Result 'REBOOT_REQUIRED' "$Detail - a restart was already scheduled" }
        default { Set-Result 'REBOOT_REQUIRED' "$Detail - could not schedule the restart (exit $LASTEXITCODE)" }
    }
}

# ---------- what has failed? ----------
function Get-UpdateFamily([string]$Title) {
    # The same update month to month: title without date, KB and build numbers
    $t = $Title.ToLowerInvariant() -replace 'kb\d+', '' -replace '\b\d{4}-\d{2}\b', '' -replace '\(\d+\.\d+[^)]*\)', '' -replace 'version \d+\.[\d.]+', ''
    ($t -replace '[^a-z0-9.]+', ' ').Trim()
}
function Get-UpdateKB([string]$Title) { if ($Title -match 'KB\d{6,8}') { $Matches[0] } else { '' } }

# Never counted and never installed. Drivers drop out because the scan asks for software only.
$IgnoreTitle = 'Security Intelligence|Definition Update|Defender Antivirus|antimalware platform|Preview|' +
    'Feature update|Upgrade to Windows|^Windows 1\d, version \w+$'

function Get-InstallAttempts {
    # Two sources, because each has gaps: a Windows Update reset wipes the history but not
    # the event log, and a busy System log rolls over but the history does not.
    $since = (Get-Date).AddDays(-[math]::Max($LookbackDays, $StaleDays))
    $list = @()
    $ages = @(Get-WinEvent -LogName System -Oldest -MaxEvents 1 -ErrorAction SilentlyContinue | ForEach-Object { $_.TimeCreated })
    try {
        $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
        $count = $searcher.GetTotalHistoryCount()
        if ($count -gt 0) {
            foreach ($h in $searcher.QueryHistory(0, [math]::Min($count, 300))) {
                if ($h.Date) { $ages += [datetime]::SpecifyKind($h.Date, 'Utc').ToLocalTime() }
                if (-not $h.Title -or $h.Operation -ne 1 -or $h.ResultCode -lt 2) { continue }
                $list += [pscustomobject]@{
                    Time = [datetime]::SpecifyKind($h.Date, 'Utc').ToLocalTime()
                    Ok = ($h.ResultCode -le 3); Title = [string]$h.Title
                    Id = [string]$h.UpdateIdentity.UpdateID; Code = (Get-Hex $h.HResult)
                }
            }
        }
    }
    catch { Log "Windows Update history unreadable: $(Get-ExceptionCode $_)" }

    $filter = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 19, 20; StartTime = $since }
    foreach ($ev in @(Get-WinEvent -FilterHashtable $filter -ErrorAction SilentlyContinue)) {
        $d = @{}
        foreach ($n in ([xml]$ev.ToXml()).Event.EventData.Data) { $d[[string]$n.Name] = [string]$n.'#text' }
        if (-not $d['updateTitle']) { continue }
        $code = ''
        if ($d['errorCode'] -match '^0x[0-9A-Fa-f]+$') { $code = Get-Hex ([Convert]::ToUInt32($d['errorCode'], 16)) }
        $list += [pscustomobject]@{
            Time = $ev.TimeCreated; Ok = ($ev.Id -eq 19); Title = $d['updateTitle']
            Id = ([string]$d['updateGuid']).Trim('{}'); Code = $code
        }
    }
    foreach ($p in $script:State.Pending) {
        $list += [pscustomobject]@{ Time = [datetime]$p.Time; Ok = $false; Title = $p.Title; Id = $p.Id; Code = $p.Code }
    }
    $script:OldestRecord = $ages | Sort-Object | Select-Object -First 1
    # Store apps log the same events, with titles like 9NBLGGH4R315-Microsoft...
    $list = @($list | Where-Object { $_.Title -cnotmatch '^9[A-Z0-9]{11}-' })
    $recent = @($list | Where-Object { $_.Time -ge (Get-Date).AddDays(-$LookbackDays) })
    $script:RecordedFailures = @($recent | Where-Object { -not $_.Ok }).Count
    $script:LeftAlone = @($recent | Where-Object { $_.Title -match $IgnoreTitle } | Group-Object { Get-UpdateFamily $_.Title } | ForEach-Object {
            $last = $_.Group | Sort-Object Time, Ok | Select-Object -Last 1
            if (-not $last.Ok) { "$($last.Title) $($last.Code)" }
        }) -join '; '
    @($list | Where-Object { $_.Time -ge $since -and $_.Title -notmatch $IgnoreTitle })
}

function Get-OpenFailures($Attempts) {
    # Families whose latest attempt failed
    $since = (Get-Date).AddDays(-$LookbackDays)
    foreach ($g in @($Attempts | Where-Object { $_.Time -ge $since } | Group-Object { Get-UpdateFamily $_.Title })) {
        $last = $g.Group | Sort-Object Time, Ok | Select-Object -Last 1
        if ($last.Ok) { continue }
        [pscustomobject]@{
            Time = $last.Time; Title = $last.Title; Id = $last.Id; Code = $last.Code
            KB = (Get-UpdateKB $last.Title); Family = $g.Name; Status = 'Unknown'; Update = $null
        }
    }
}

function Invoke-Scan {
    # ServerSelection 0 = whatever this machine is set to use, 2 = Microsoft directly
    param([int]$Server = $(if ($BypassWsus) { 2 } else { 0 }))
    Log ('Scanning for updates' + $(if ($Server -eq 2) { ' (direct from Microsoft)' } else { '' }))
    $r = @{ Ok = $false; Code = ''; Updates = @() }
    try {
        $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
        $searcher.ServerSelection = $Server
        $res = $searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
        if ($res.ResultCode -ge 4) {
            if ($res.Warnings.Count) { $r.Code = Get-Hex $res.Warnings.Item(0).HResult } else { $r.Code = '0x80240FFF' }
        }
        else {
            $r.Ok = $true
            $r.Updates = @($res.Updates | Where-Object { $_.Title -notmatch $IgnoreTitle })
        }
    }
    catch { $r.Code = Get-ExceptionCode $_ }
    if ($r.Ok) { Log "  scan OK, $($r.Updates.Count) update(s) waiting" } else { Log "  scan FAILED: $(Get-ErrorText $r.Code)" }
    $r
}

function Set-FailureStatus($Failures, $Updates) {
    # Offered = still waiting, can be retried. Superseded = a newer one has replaced it.
    # Cleared = Windows no longer needs it.
    foreach ($f in $Failures) {
        $f.Update = $Updates | Where-Object {
            ($f.Id -and $_.Identity.UpdateID -eq $f.Id) -or ($f.KB -and @($_.KBArticleIDs) -contains $f.KB.Substring(2))
        } | Select-Object -First 1
        if ($f.Update) { $f.Status = 'Offered'; continue }
        $newer = $Updates | Where-Object { (Get-UpdateFamily $_.Title) -eq $f.Family } | Select-Object -First 1
        $f.Status = if ($newer) { 'Superseded' } else { 'Cleared' }
        if ($newer) { Log "  $($f.KB) replaced by: $($newer.Title)" } else { Log "  no longer needed: $($f.Title)" }
    }
}

function Get-PatchGap($Attempts, $Updates) {
    # Updates waiting but none even tried: Windows is fine, patching isn't reaching it
    if ($StaleDays -eq 0) { return '' }
    $cut = (Get-Date).AddDays(-$StaleDays)
    # Records that don't go back far enough prove nothing
    if (-not $script:OldestRecord -or $script:OldestRecord -gt $cut) { return '' }
    if (@($Attempts | Where-Object { $_.Time -ge $cut -and (Get-UpdateKB $_.Title) }).Count) { return '' }
    $due = @($Updates | Where-Object {
            $_.Title -match 'Cumulative Update|Security Update' -and $_.LastDeploymentChangeTime -lt (Get-Date).AddDays(-14) })
    if (-not $due.Count) { return '' }
    "no update tried in $StaleDays days, $($due.Count) waiting: check patch policy, approvals and patch window"
}

function Get-CumulativePackages {
    # Every cumulative update in the servicing records, installed or not. No table of builds
    # to keep up to date. Hotpatched machines record theirs under a different name.
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages'
    foreach ($name in @(Get-ChildItem $key -Name -ErrorAction SilentlyContinue | Where-Object { $_ -match '^Package_for_(RollupFix|HotpatchFix)' })) {
        if ($name -notmatch '~~(\d+\.\d+)\.') { continue }
        $build = [version]$Matches[1]
        $p = Get-ItemProperty -LiteralPath "$key\$name" -ErrorAction SilentlyContinue
        $date = $null
        if ($p.InstallTimeHigh) {
            # The halves can come back signed or unsigned; hex reads the same either way
            $high = [Convert]::ToUInt32(('{0:X8}' -f $p.InstallTimeHigh), 16)
            $low  = [Convert]::ToUInt32(('{0:X8}' -f $p.InstallTimeLow), 16)
            $date = [datetime]::FromFileTime(([int64]$high -shl 32) -bor [int64]$low)
        }
        [pscustomobject]@{ Build = $build; State = [int]$p.CurrentState; Installed = $date }     # 112 = installed, 64 = staged
    }
}

function Get-StuckText($Packages) {
    # Updates copied on but never finished. Older than the installed one is normal: Windows
    # images ship with one. Newer means failed attempts, and each makes the next one harder.
    $top = $Packages | Where-Object { $_.State -eq 112 } | Sort-Object Build | Select-Object -Last 1
    $stuck = @($Packages | Where-Object { $_.State -eq 64 -and (-not $top -or $_.Build -gt $top.Build) } | Sort-Object Build)
    $script:View.Stuck = $stuck.Count
    if ($stuck.Count -lt $StuckLimit) { return '' }
    "$($stuck.Count) cumulative updates stuck half-installed ($($stuck[0].Build) to $($stuck[-1].Build)): needs an in-place repair upgrade or rebuild"
}

function Get-FailureText($Failures) {
    @($Failures | ForEach-Object {
            $name = if ($_.KB) { $_.KB } else { $_.Title.Substring(0, [math]::Min(40, $_.Title.Length)) }
            "$name $(Get-ErrorText $_.Code)"
        }) -join '; '
}

# ---------- machine checks ----------
function Get-FreeGB { [math]::Round((Get-PSDrive $env:SystemDrive.Substring(0, 1)).Free / 1GB, 1) }

function Get-StoreHealth {
    # Match the healthy text first: it contains the word "corruption" too
    $script:OwnDism = $true
    $out = (& "$Sys32\dism.exe" /Online /Cleanup-Image /CheckHealth /English 2>&1) -join ' '
    if ($out -match 'No component store corruption detected') { return 'Healthy' }
    if ($out -match 'component store is repairable') { return 'Repairable' }
    if ($out -match 'component store cannot be repaired') { return 'NotRepairable' }
    'Unknown'
}

function Get-ClockSkew {
    try {
        $m = & "$Sys32\w32tm.exe" /stripchart /computer:time.windows.com /samples:1 /dataonly 2>$null |
            Select-String -Pattern '([+-]\d+\.\d+)s' | Select-Object -Last 1
        if ($m) { return [math]::Abs([double]$m.Matches[0].Groups[1].Value) }
    }
    catch { }
    $null       # NTP blocked: unknown, not a fault
}

# Service -> Windows default start type, used only if it has been disabled
$Services = [ordered]@{ wuauserv = 'Manual'; BITS = 'Manual'; CryptSvc = 'Automatic'; TrustedInstaller = 'Manual' }
function Get-DisabledServices {
    @($Services.Keys | Where-Object { (Get-Service $_ -ErrorAction SilentlyContinue).StartType -eq 'Disabled' })
}

function Get-WsusServer {
    $wu = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
    $au = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
    if ($wu.WUServer -and $au.UseWUServer -eq 1) { return [string]$wu.WUServer }
    ''
}

function Get-NetworkDetail {
    # Called when the scan can't reach its source: say which end is at fault
    $proxy = (& "$Sys32\netsh.exe" winhttp show proxy 2>&1 | Where-Object { "$_".Trim() }) -join ' '
    Log "WinHTTP proxy: $proxy"
    $wsus = Get-WsusServer
    if (-not $wsus -or $BypassWsus) { return 'check firewall, proxy and web filter for Windows Update' }
    $reach = $false
    $tcp = New-Object Net.Sockets.TcpClient
    try { $u = [uri]$wsus; $reach = $tcp.ConnectAsync($u.Host, $u.Port).Wait(5000) -and $tcp.Connected } catch { } finally { $tcp.Close() }
    $direct = (Invoke-Scan -Server 2).Ok
    $text = if ($reach) { "WSUS $wsus answers but the scan fails" } else { "WSUS $wsus unreachable" }
    if ($direct) { return "$text; direct from Microsoft works: fix or remove the WSUS policy, or use usrBypassWsus" }
    "$text; direct from Microsoft fails too"
}

# ---------- repairs ----------
function Repair-Services {
    foreach ($s in @(Get-DisabledServices)) {
        Log "Repair: $s was disabled, setting to $($Services[$s])"
        try { Set-Service $s -StartupType $Services[$s] -ErrorAction Stop } catch { Log "  failed: $($_.Exception.Message)" }
    }
    @(Get-DisabledServices).Count -eq 0
}

function Repair-Clock {
    Log 'Repair: resyncing the clock'
    & "$Sys32\w32tm.exe" /resync /rediscover 2>&1 | Out-Null
    Start-Sleep -Seconds 5
    $script:Skew = Get-ClockSkew
    $null -eq $script:Skew -or $script:Skew -le 300
}

function Repair-Disk {
    Log 'Repair: freeing disk space'
    $script:OwnDism = $true
    & "$Sys32\dism.exe" /Online /Cleanup-Image /StartComponentCleanup /English 2>&1 | Out-Null
    Remove-ResetCopies
    Get-ChildItem "$env:windir\SoftwareDistribution\Download" -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem "$env:windir\Temp" -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-7) } |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    $free = Get-FreeGB
    Log "  $free GB free"
    $free -ge $BlockBelowGB
}

$ResetFolders = @("$env:windir\SoftwareDistribution", "$Sys32\catroot2")
function Remove-ResetCopies {
    foreach ($dir in $ResetFolders) {
        Get-ChildItem (Split-Path $dir) -Directory -Filter ((Split-Path $dir -Leaf) + '.arc-*') -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Repair-Cache {
    Log 'Repair: resetting the Windows Update cache'
    Repair-Services | Out-Null
    Remove-ResetCopies
    $ok = $true
    $wasRunning = @('UsoSvc', 'wuauserv', 'BITS', 'CryptSvc' | Where-Object { (Get-Service $_ -ErrorAction SilentlyContinue).Status -eq 'Running' })
    try {
        # The orchestrator goes first, or it starts wuauserv again
        foreach ($s in @('UsoSvc', 'wuauserv', 'BITS', 'CryptSvc')) {
            $svc = Get-Service $s -ErrorAction SilentlyContinue
            if (-not $svc -or $svc.Status -eq 'Stopped') { continue }
            try {
                Stop-Service $s -Force -NoWait -ErrorAction Stop
                $svc.WaitForStatus('Stopped', [timespan]::FromSeconds(90))
            }
            catch { Log "  $s would not stop"; if ($s -eq 'wuauserv') { $ok = $false } }
        }
        if (-not $ok) { Log '  the Windows Update service is hung: a restart is needed'; return $false }
        foreach ($dir in $ResetFolders) {
            for ($try = 1; $try -le 3 -and (Test-Path -LiteralPath $dir); $try++) {
                try { Rename-Item -LiteralPath $dir -NewName ((Split-Path $dir -Leaf) + ".arc-$Stamp") -ErrorAction Stop; break }
                catch {
                    if ($try -lt 3) { Start-Sleep -Seconds 5; continue }
                    Log "  could not rename $dir - $($_.Exception.Message)"
                    if ($dir -like '*SoftwareDistribution') { $ok = $false }
                }
            }
        }
    }
    finally {
        foreach ($s in (@('CryptSvc', 'BITS', 'wuauserv') + $wasRunning | Select-Object -Unique)) {
            Start-Service $s -ErrorAction SilentlyContinue
        }
    }
    $ok
}

function Repair-Store {
    Log 'Repair: DISM RestoreHealth (can take 15-60 minutes)'
    $script:OwnDism = $true
    & "$Sys32\dism.exe" /Online /Cleanup-Image /RestoreHealth /English 2>&1 | Out-Null
    $code = $LASTEXITCODE
    if ($code -ne 0 -and $code -ne 3010) { Log "  RestoreHealth failed: $(Get-ErrorText (Get-Hex $code))"; return $false }
    Log '  component store OK, running sfc'
    & "$Sys32\sfc.exe" /scannow 2>&1 | Out-Null
    Log "  sfc exit code $LASTEXITCODE"
    $true
}

function Get-MissingPackage {
    # The package the servicing log could not resolve during THIS run's install attempt
    $from = $ScriptStart.ToString('yyyy-MM-dd HH:mm:ss')
    $pattern = '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d).*(?:Failed to resolve execution package|manifest missing for package): ' +
        '([^~\s]+)~31bf3856ad364e35~\w+~[^~]*~\d+\.\d+\.(\d+\.\d+)'
    $logs = Get-ChildItem "$env:windir\Logs\CBS" -Filter '*.log' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $ScriptStart } | Sort-Object LastWriteTime -Descending
    foreach ($l in $logs) {
        $found = $null; $reader = $null
        try {
            # Only the end: these logs can reach 2 GB, and this run's entries are the last ones
            $file = [IO.File]::Open($l.FullName, 'Open', 'Read', 'ReadWrite')
            if ($file.Length -gt $LogTailMB * 1MB) { [void]$file.Seek(-$LogTailMB * 1MB, 'End') }
            $reader = New-Object IO.StreamReader($file)
            while (-not $reader.EndOfStream) {
                $line = $reader.ReadLine()
                if ($line -match $pattern -and $Matches[1] -ge $from) { $found = @{ Package = $Matches[2]; Build = $Matches[3] } }
            }
        }
        catch { Log "  could not read $($l.Name): $($_.Exception.Message)" }
        finally { if ($reader) { $reader.Dispose() } }
        if ($found) { return $found }
    }
    $null
}

function Get-CatalogPattern {
    # How this OS's updates are titled in the catalog. Build 26100 is both Windows 11 24H2
    # and Server 2025, so the product type matters.
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    $b = [int]$cv.CurrentBuildNumber
    if ($cv.InstallationType -ne 'Client') {
        $names = @{ 14393 = 'Windows Server 2016'; 17763 = 'Windows Server 2019'
            20348 = '(server operating system,? version 21H2|Windows Server 2022)'
            26100 = '(server operating system,? version 24H2|Windows Server 2025)' }
        if (-not $names.ContainsKey($b)) { return '' }
        return "$($names[$b]).*$arch"
    }
    $major = if ($b -ge 22000) { 11 } else { 10 }
    "Windows $major,? version $($cv.DisplayVersion).*$arch"
}

function Get-CatalogUrl([string]$Query) {
    # The two requests the catalog web page makes: search, then the download dialog
    $want = Get-CatalogPattern
    if (-not $want) { Log '  no catalog title known for this OS'; return $null }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $site = 'https://www.catalog.update.microsoft.com'
        $page = Invoke-WebRequest "$site/Search.aspx?q=$Query" -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        $hit = [regex]::Matches($page.Content, 'id=["'']([0-9a-f-]{36})_link["''][^>]*>\s*([^<]+?)\s*<') |
            Where-Object {
                $t = $_.Groups[2].Value
                $t -match $want -and $t -match 'Cumulative Update' -and $t -notmatch 'Dynamic|Preview|\.NET'
            } | Select-Object -First 1
        if (-not $hit) { Log "  nothing in the catalog for $Query on this OS"; return $null }
        Log "  catalog: $($hit.Groups[2].Value)"
        $id = $hit.Groups[1].Value
        $body = @{ updateIDs = "[{`"size`":0,`"languages`":`"`",`"uidInfo`":`"$id`",`"updateID`":`"$id`"}]" }
        $dlg = Invoke-WebRequest "$site/DownloadDialog.aspx" -Method Post -Body $body -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        $urls = @([regex]::Matches($dlg.Content, 'https?://[^''"]+\.msu') | ForEach-Object { $_.Value } | Sort-Object -Unique)
        # The download can list prerequisites too: prefer the file named after the KB
        $kb = (Get-UpdateKB $hit.Groups[2].Value).ToLowerInvariant()
        $url = $urls | Where-Object { $kb -and $_ -match $kb } | Select-Object -First 1
        if (-not $url) { $url = $urls | Select-Object -First 1 }
        return $url
    }
    catch { Log "  catalog lookup failed: $($_.Exception.Message)"; return $null }
}

function Repair-FromSource {
    # DISM with an older cumulative update as its source, for files DISM can't get online
    $src = $RepairSource
    if ($src -eq 'auto') {
        $miss = Get-MissingPackage
        if (-not $miss) { Log 'Repair source: the servicing log names no missing package'; return $false }
        Log "Repair source: missing $($miss.Package) $($miss.Build)"
        $src = if ($KnownBuildKB.ContainsKey($miss.Build)) { $KnownBuildKB[$miss.Build] } else { $miss.Build }
        $src = Get-CatalogUrl $src
    }
    elseif ($src -match '^(KB)?\d{6,8}$') { $src = Get-CatalogUrl ('KB' + ($src -replace '\D', '')) }
    if (-not $src) { return $false }

    $root = Join-Path $WorkDir 'RepairSource'
    $folder = $src
    try {
        if (-not (Test-Path -LiteralPath $src -PathType Container)) {
            if ((Get-FreeGB) -lt $SourceNeedsGB) { Log "Repair source: needs $SourceNeedsGB GB free"; return $false }
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
            $x1 = Join-Path $root 'msu'; $folder = Join-Path $root 'cab'
            New-Item -ItemType Directory -Path $x1, $folder -Force | Out-Null
            $msu = Join-Path $root 'source.msu'
            if (Test-Path -LiteralPath $src -PathType Leaf) { Copy-Item -LiteralPath $src -Destination $msu -ErrorAction Stop }
            else {
                Log 'Repair source: downloading'
                try { Start-BitsTransfer -Source $src -Destination $msu -ErrorAction Stop }
                catch { Invoke-WebRequest -Uri $src -OutFile $msu -UseBasicParsing -ErrorAction Stop }
            }
            $sig = Get-AuthenticodeSignature -LiteralPath $msu
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
                Log "  not signed by Microsoft ($($sig.Status)) - not used"; return $false
            }
            # Newer .msu files are WIM images, which expand.exe can't open
            $head = -join (Get-Content -LiteralPath $msu -Encoding Byte -TotalCount 4 | ForEach-Object { [char]$_ })
            if ($head -ne 'MSCF') { Log '  this .msu is not a cabinet file - give usrRepairSource an expanded folder instead'; return $false }
            Log '  expanding (takes a few minutes)'
            & "$Sys32\expand.exe" '-f:*' $msu $x1 | Out-Null
            $cab = Get-ChildItem $x1 -Filter '*.cab' | Where-Object { $_.Name -notmatch '^(SSU-|WSUSSCAN)' } |
                Sort-Object Length -Descending | Select-Object -First 1
            if (-not $cab) { Log '  no update cab inside the .msu'; return $false }
            if (Get-ChildItem $x1 -Filter '*.psf') { Log '  note: differential package, it may not hold the full files' }
            & "$Sys32\expand.exe" '-f:*' $cab.FullName $folder | Out-Null
        }
        Assert-NotBusy 'source repair'
        Log 'Repair: DISM RestoreHealth from the repair source'
        $script:OwnDism = $true
        & "$Sys32\dism.exe" /Online /Cleanup-Image /RestoreHealth "/Source:$folder" /LimitAccess /English 2>&1 | Out-Null
        $code = $LASTEXITCODE
        Log "  exit code $(Get-Hex $code)"
        return ($code -eq 0 -or $code -eq 3010)
    }
    catch {
        if ("$($_.Exception.Message)" -like 'ArcBusy:*') { throw }
        Log "  repair source failed: $($_.Exception.Message)"
        return $false
    }
    finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}

function Get-NextRepair([string]$Code) {
    # The next step for this error that hasn't been tried in this run, or nothing
    $ladder = switch (Get-ErrorClass $Code) {
        'Cache'   { 'Cache', 'Store', 'Source' }
        'Store'   { 'Store', 'Source' }
        'Disk'    { 'Disk' }
        'Service' { 'Service' }
        'Clock'   { 'Clock' }
        'Retry'   { 'Retry' }
    }
    foreach ($step in $ladder) {
        if ($script:Done.ContainsKey($step)) { continue }
        if ($step -eq 'Source' -and -not $RepairSource) { continue }
        return $step
    }
    ''
}
function Invoke-RepairStep([string]$Step) {
    Assert-NotBusy "repair ($Step)"
    $ok = switch ($Step) {
        'Cache'   { Repair-Cache }
        'Store'   { Repair-Store }
        'Source'  { Repair-FromSource }
        'Disk'    { Repair-Disk }
        'Service' { Repair-Services }
        'Clock'   { Repair-Clock }
        'Retry'   { Log 'Nothing to repair for this error, retrying in a minute'; Start-Sleep -Seconds 60; $true }
    }
    $script:Done[$Step] = [bool]$ok
    [bool]$ok
}

# ---------- install ----------
function Install-Updates($Updates) {
    # Returns one row per update: KB, Title, Ok, Code, Reboot
    $Updates = @($Updates)
    $rows = @()
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'Arc Windows Update Repair'
    $all = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($u in $Updates) {
        if (-not $u.EulaAccepted) { $u.AcceptEula() }
        [void]$all.Add($u)
        Log "Retrying: $($u.Title)"
    }
    Assert-NotBusy 'download'
    $dlCode = ''
    try {
        $dl = $session.CreateUpdateDownloader(); $dl.Updates = $all
        $dr = $dl.Download()
    }
    catch { $dr = $null; $dlCode = Get-ExceptionCode $_ }

    $ready = New-Object -ComObject Microsoft.Update.UpdateColl
    for ($i = 0; $i -lt $all.Count; $i++) {
        $u = $all.Item($i)
        if ($u.IsDownloaded) { [void]$ready.Add($u); continue }
        $code = if ($dr) { Get-Hex $dr.GetUpdateResult($i).HResult } else { $dlCode }
        Log "  download failed: $(Get-ErrorText $code)"
        $rows += [pscustomobject]@{ KB = (Get-UpdateKB $u.Title); Title = $u.Title; Ok = $false; Code = $code; Reboot = $false }
    }
    if ($ready.Count) {
        Assert-NotBusy 'install'
        $inCode = ''; $ir = $null
        try {
            $inst = $session.CreateUpdateInstaller(); $inst.Updates = $ready
            try { $inst.ForceQuiet = $true } catch { }
            $ir = $inst.Install()
        }
        catch { $inCode = Get-ExceptionCode $_ }
        for ($i = 0; $i -lt $ready.Count; $i++) {
            $u = $ready.Item($i)
            # The overall code is often just "all updates failed": the cause is per update
            $ok = $false; $code = $inCode; $reboot = $false
            if ($ir) {
                $ur = $ir.GetUpdateResult($i)
                $ok = $ur.ResultCode -eq 2 -or $ur.ResultCode -eq 3
                $code = Get-Hex $ur.HResult
                $reboot = [bool]$ur.RebootRequired
            }
            if ($ok) { Log ("  installed: $($u.Title)" + $(if ($reboot) { ' (restart needed)' })) }
            else { Log "  install failed: $(Get-ErrorText $code)" }
            $rows += [pscustomobject]@{ KB = (Get-UpdateKB $u.Title); Title = $u.Title; Ok = $ok; Code = $code; Reboot = $reboot }
        }
    }
    $rows
}

# ---------- main ----------
function Invoke-Main {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    Log "$env:COMPUTERNAME - Windows Update repair v$ScriptVersion ($Mode) - build $($cv.CurrentBuildNumber).$($cv.UBR) $($cv.InstallationType)"
    if (@('Check', 'Repair', 'Active') -notcontains $Mode) { Set-Result 'FAILED' "unknown usrMode '$Mode' (Check, Repair or Active)"; return }
    if (@('Auto', 'AuditError', 'DeployError') -notcontains $Trigger) { Set-Result 'FAILED' "unknown usrTrigger '$Trigger' (Auto, AuditError or DeployError)"; return }
    # A failed audit is a scan problem: installs belong to the job for failed deployments
    $canInstall = $Mode -eq 'Active' -and $Trigger -ne 'AuditError'
    if ([int]$cv.CurrentBuildNumber -lt 14393) { Set-Result 'BLOCKED' 'this Windows version no longer gets updates - plan an upgrade'; return }
    Set-Udf "RUNNING | $Mode started, no result yet | $($ScriptStart.ToString('yyyy-MM-dd HH:mm'))"

    # Read the failures first: a Windows Update reset wipes its history
    $script:State = Get-State
    $attempts = @(Get-InstallAttempts)
    $open = @(Get-OpenFailures $attempts)
    foreach ($f in $open) { Log "Failed $($f.Time.ToString('dd MMM HH:mm')): $($f.Title) - $(Get-ErrorText $f.Code)" }

    Assert-NotBusy 'starting'
    if (Test-RebootPending) { Set-RebootResult 'an earlier update is waiting for a restart - run again afterwards'; return }

    # ----- diagnose -----
    $free = Get-FreeGB
    $script:Skew = Get-ClockSkew
    $disabled = @(Get-DisabledServices)
    $store = Get-StoreHealth
    $wsus = Get-WsusServer
    Log "Free space: $free GB. Component store: $store. Update source: $(if ($wsus) { "WSUS $wsus" } else { 'Microsoft' })"
    $clockOut = $null -ne $script:Skew -and $script:Skew -gt 300

    $scan = Invoke-Scan
    if ($scan.Ok) {
        Set-FailureStatus $open $scan.Updates
        $open = @($open | Where-Object { $_.Status -ne 'Cleared' })
    }
    Save-Pending $open

    # The same answers Datto shows as separate statuses, from this machine's side
    $script:View.Audit = if ($scan.Ok) { 'Success' } else { 'Error' }
    $script:View.Deployment = if ($open.Count) { 'Error' } elseif ($attempts.Count) { 'Success' } else { 'NotRun' }
    if ($scan.Ok) { $script:View.Waiting = $scan.Updates.Count }
    Log "Status here: audit $($script:View.Audit), deployment $($script:View.Deployment), waiting $($script:View.Waiting). Job trigger: $Trigger"
    $unrecorded = $false; $gap = ''; $behind = ''
    $packages = @(Get-CumulativePackages)
    $stuckText = Get-StuckText $packages
    Log "Cumulative updates stuck half-installed: $($script:View.Stuck)"
    $lastCu = ($packages | Where-Object { $_.State -eq 112 -and $_.Installed } | Sort-Object Installed | Select-Object -Last 1).Installed
    if ($lastCu) {
        $script:View.LastCumulative = $lastCu.ToString('yyyy-MM-dd')
        $age = [int]((Get-Date) - $lastCu).TotalDays
        Log "Last cumulative update installed $($script:View.LastCumulative), $age days ago"
        if ($BehindDays -gt 0 -and $age -gt $BehindDays) {
            $behind = "last cumulative update $($script:View.LastCumulative) ($age days ago)"
            # Nothing offered to a machine this old is a clue of its own
            if ($scan.Ok -and -not $scan.Updates.Count) { $behind += ', none offered: check WSUS approvals, deferrals and that this Windows version is still supported' }
        }
    }
    if ($scan.Ok -and -not $open.Count) {
        $gap = Get-PatchGap $attempts $scan.Updates
        # Only if Windows recorded no failure at all: one that has since installed is just
        # Datto's status waiting for its next audit
        $unrecorded = $Trigger -eq 'DeployError' -and $scan.Updates.Count -and -not $gap -and -not $script:RecordedFailures
    }

    $faults = @()
    if ($stuckText)     { $faults += $stuckText }
    if (-not $scan.Ok)  { $faults += "scan fails $(Get-ErrorText $scan.Code)" }
    if ($open.Count)    { $faults += Get-FailureText $open }
    if ($disabled)      { $faults += "service disabled: $($disabled -join ', ')" }
    if ($clockOut)      { $faults += "clock out by $([int]$script:Skew)s" }
    if ($free -lt $BlockBelowGB) { $faults += "only $free GB free" }
    if (@('Repairable', 'NotRepairable') -contains $store) { $faults += 'component store damaged' }
    if ($unrecorded)    { $faults += 'Datto reports a failed install but Windows recorded none' }
    # Being behind or never patched needs a person. Repairs run only for the faults above
    $person = @($behind, $gap | Where-Object { $_ }) -join '; '
    $personOnly = $person -and -not $faults.Count
    if ($person)        { $faults += $person }

    if (-not $faults.Count) {
        $note = if ($Trigger -eq 'AuditError') { 'audit error has cleared, ' } else { '' }
        Set-Result 'HEALTHY' "${note}scan OK, $($scan.Updates.Count) waiting, no failed updates outstanding. If Datto still shows an error, request a device audit$(if ($script:LeftAlone) { ". Left alone: $($script:LeftAlone)" })"
        return
    }
    $faultText = $faults -join '; '
    Log "Faults: $faultText"

    # ----- should this run do anything? -----
    $signature = (@($open | ForEach-Object { if ($_.KB) { $_.KB } else { $_.Family } } | Sort-Object) +
        $(if (-not $scan.Ok) { "scan:$($scan.Code)" }) + $(if ($store -like '*Repairable') { 'store' }) + $(if ($unrecorded) { 'unrecorded' })) -join ','
    $past = @($script:State.Runs | Where-Object {
            $_.Signature -eq $signature -and [datetime]$_.Time -gt (Get-Date).AddDays(-$AttemptWindowDays) })
    # A run that looked fine but was followed by the same failure counts as failed too, such
    # as an update that rolls back at the restart, or a scan or store that broke again
    $newestFailure = $open | Sort-Object Time | Select-Object -Last 1
    $failedRuns = @($past | Where-Object {
            @('FAILED', 'STARTED') -contains $_.State -or
            ($_.State -eq 'REPAIRED' -and $_.Steps -match 'Cache|Store' -and (-not $scan.Ok -or $store -like '*Repairable')) -or
            (@('REPAIRED', 'INSTALLED', 'REBOOT_REQUIRED') -contains $_.State -and $newestFailure -and $newestFailure.Time -gt [datetime]$_.Time)
        }).Count
    $atLimit = $failedRuns -ge $MaxAttempts -and -not $Force

    if ($Mode -eq 'Check') {
        $next = if ($atLimit) { "already failed $failedRuns times, needs hands-on" } else { 'run Repair or Active' }
        if (-not $scan.Ok -and (Get-ErrorClass $scan.Code) -eq 'Network') { $next = Get-NetworkDetail }
        if ($stuckText) { $next = 'do not run Repair or Active' }
        if ($personOnly) { $next = 'nothing to repair on the machine' }
        Set-Result 'FAULT_FOUND' "$faultText - $next"
        return
    }
    # Another attempt would only add to the backlog, and neither a reset nor DISM clears it
    if ($stuckText -and -not $Force) { Set-Result 'BLOCKED' $faultText; return }
    if ($personOnly) { Set-Result 'BLOCKED' "$person - nothing to repair on the machine"; return }
    if ($atLimit) { Set-Result 'ESCALATE' "failed $failedRuns times: $faultText - needs hands-on (usrForce to try again)"; return }

    # Repaired already and nothing has failed since: wait for the patch window rather than
    # run DISM again on every schedule
    $lastRun = $past | Sort-Object { [datetime]$_.Time } | Select-Object -Last 1
    if ($unrecorded -and -not $Force) {
        # Datto's status describes its last patch run, so give it a full cycle to try again
        $reset = $script:State.Runs | Where-Object {
            $_.Signature -eq $signature -and $_.State -eq 'REPAIRED' -and [datetime]$_.Time -gt (Get-Date).AddDays(-$KeepRunsDays)
        } | Sort-Object { [datetime]$_.Time } | Select-Object -Last 1
        if ($reset -and [datetime]$reset.Time -lt (Get-Date).AddDays(-$UnrecordedWaitDays)) {
            Set-Result 'BLOCKED' "$faultText, still so after a reset on $(([datetime]$reset.Time).ToString('dd MMM')) - read StdOut in the device's Activities card"
            return
        }
        if ($reset) { $lastRun = $reset }
    }
    $retryable = $canInstall -and @($open | Where-Object { $_.Status -eq 'Offered' }).Count
    $wasRepaired = $lastRun -and ($lastRun.State -eq 'REPAIRED' -or ($lastRun.State -eq 'BLOCKED' -and $lastRun.Steps -match 'Cache|Store'))
    if (-not $Force -and $wasRepaired -and $scan.Ok -and $store -notlike '*Repairable' -and -not $retryable -and
        -not $disabled -and -not $clockOut -and $free -ge $BlockBelowGB -and
        -not ($newestFailure -and $newestFailure.Time -gt [datetime]$lastRun.Time)) {
        $when = ([datetime]$lastRun.Time).ToString('dd MMM')
        if ($lastRun.State -eq 'BLOCKED') { Set-Result 'BLOCKED' "repaired $when but still needs hands-on: $faultText" }
        else { Set-Result 'REPAIRED' "repaired $when, waiting for the next Datto patch window" }
        return
    }

    Start-Run $signature

    # ----- repair the simple things -----
    if ($disabled) { Invoke-RepairStep 'Service' | Out-Null }
    if ($clockOut) { Invoke-RepairStep 'Clock' | Out-Null }
    if ($free -lt $CleanBelowGB -and -not (Invoke-RepairStep 'Disk')) {
        Set-Result 'BLOCKED' "only $(Get-FreeGB) GB free after cleanup - free space by hand"
        return
    }
    if ($disabled -or $clockOut) {
        $scan = Invoke-Scan
        if ($scan.Ok) { Set-FailureStatus $open $scan.Updates }
    }

    # ----- get the scan working -----
    while (-not $scan.Ok) {
        # Datto says audit errors are often temporary, so look twice before resetting anything
        if (-not $script:Rescanned) {
            $script:Rescanned = $true
            Log 'Scanning again in a minute, in case it was temporary'
            Start-Sleep -Seconds 60
            $scan = Invoke-Scan
            if ($scan.Ok) { Set-FailureStatus $open $scan.Updates }
            continue
        }
        $class = Get-ErrorClass $scan.Code
        if ($class -eq 'Network' -or $class -eq 'Manual') {
            $why = if ($class -eq 'Network') { ' - ' + (Get-NetworkDetail) } else { '' }
            Set-Result 'BLOCKED' "scan fails $(Get-ErrorText $scan.Code)$why"
            return
        }
        $step = Get-NextRepair $scan.Code
        if (-not $step) {
            Set-Result 'FAILED' "scan still fails $(Get-ErrorText $scan.Code) after: $($script:Done.Keys -join ', ')"
            return
        }
        $ok = Invoke-RepairStep $step
        if ($step -eq 'Cache' -and -not $ok) {
            Set-Result 'FAILED' 'Windows Update cache could not be reset, service hung or folder locked - restart, then run again'
            return
        }
        $scan = Invoke-Scan
        if ($scan.Ok) { Set-FailureStatus $open $scan.Updates }
    }
    $open = @($open | Where-Object { $_.Status -ne 'Cleared' })
    Save-Pending $open

    # ----- Repair mode, or nothing left to retry -----
    $targets = @($open | Where-Object { $_.Status -eq 'Offered' })
    if (-not $canInstall -or -not $targets.Count) {
        $steps = @()
        # Retry means nothing to repair: the next patch window is the retry
        foreach ($f in $open) { $s = Get-NextRepair $f.Code; if ($s -and $s -ne 'Retry') { $steps += $s } }
        if ($store -like '*Repairable' -and -not $script:Done.ContainsKey('Store')) { $steps += 'Store' }
        if ($unrecorded -and -not $script:Done.ContainsKey('Cache')) { $steps += 'Cache' }
        $steps = @($steps | Select-Object -Unique)
        $bad = @()
        foreach ($s in $steps) { if (-not (Invoke-RepairStep $s)) { $bad += $s } }
        if ($steps -contains 'Cache' -or $steps -contains 'Store') { $scan = Invoke-Scan }

        $manual = @($open | Where-Object { @('Manual', 'Network') -contains (Get-ErrorClass $_.Code) })
        if ($bad.Count)          { Set-Result 'FAILED' "repair failed: $($bad -join ', ') - $faultText" }
        elseif (-not $scan.Ok)   { Set-Result 'FAILED' "scan fails after repair $(Get-ErrorText $scan.Code)" }
        elseif ($manual.Count)   { Set-Result 'BLOCKED' "needs hands-on: $(Get-FailureText $manual)" }
        elseif (Test-RebootPending) { Set-RebootResult 'repaired, restart needed to finish' }
        else {
            $what = if ($script:Done.Count) { "repaired ($($script:Done.Keys -join ', '))" } elseif ($script:Rescanned) { 'second scan worked' } else { 'nothing to repair for this error' }
            Set-Result 'REPAIRED' "$what, scan OK - Datto's next patch window installs. Was: $faultText"
        }
        return
    }

    # ----- Active: retry the failed updates, repairing between attempts -----
    $installed = @(); $reboot = $false; $failed = @(); $updates = @($targets | ForEach-Object { $_.Update })
    while ($updates.Count) {
        $rows = @(Install-Updates $updates)
        $installed += @($rows | Where-Object { $_.Ok })
        $failed = @($rows | Where-Object { -not $_.Ok })
        if (@($rows | Where-Object { $_.Reboot }).Count) { $reboot = $true }
        # Repairs and further installs can't run on top of a pending restart
        if (-not $failed.Count -or $reboot -or (Test-RebootPending)) { break }

        $step = ''
        foreach ($f in $failed) { $step = Get-NextRepair $f.Code; if ($step) { break } }
        if (-not $step) { break }
        if (-not (Invoke-RepairStep $step) -and $step -eq 'Cache') { break }
        $scan = Invoke-Scan
        if (-not $scan.Ok) { break }
        $failKb = @($failed | ForEach-Object { $_.KB }); $failTitle = @($failed | ForEach-Object { $_.Title })
        $updates = @($scan.Updates | Where-Object {
                $kb = Get-UpdateKB $_.Title
                ($kb -and $failKb -contains $kb) -or $failTitle -contains $_.Title
            })
        if (-not $updates.Count) { Log 'The failed updates are no longer offered'; $failed = @() }
    }

    $okText = (@($installed | ForEach-Object { if ($_.KB) { $_.KB } else { $_.Title } }) -join ', ')
    $badText = Get-FailureText $failed
    $did = if ($script:Done.Count) { " after: $($script:Done.Keys -join ', ')" } else { '' }
    if ($reboot -or (Test-RebootPending)) {
        $d = if ($okText) { "installed $okText$did" } else { 'an update needs a restart' }
        if ($failed.Count) { $d += "; still failing $badText - run again after the restart" }
        Set-RebootResult $d
    }
    elseif (-not $scan.Ok) { Set-Result 'FAILED' "scan fails after repair $(Get-ErrorText $scan.Code)" }
    elseif ($failed.Count) {
        if (@($failed | Where-Object { (Get-ErrorClass $_.Code) -ne 'Network' }).Count) {
            $d = "$badText$did"
            $miss = if ($script:Done.ContainsKey('Store')) { Get-MissingPackage }
            if ($miss) {
                $d += "; missing $($miss.Package) $($miss.Build)"
                $d += if ($RepairSource) { ', in-place repair upgrade needed' } else { ', try usrRepairSource=auto' }
            }
            Set-Result 'FAILED' $d
        }
        else { Set-Result 'BLOCKED' "$badText - $(Get-NetworkDetail)" }
    }
    elseif ($okText) { Set-Result 'INSTALLED' "$okText$did" }
    else { Set-Result 'REPAIRED' "failed updates no longer offered$did" }

    # What is still failing carries over to the next run
    if ($failed.Count) { $open = @($open | Where-Object { $o = $_; @($failed | Where-Object { $_.Title -eq $o.Title -or ($o.KB -and $_.KB -eq $o.KB) }).Count }) }
    else { $open = @($open | Where-Object { $_.Status -eq 'Superseded' }) }
    Save-Pending $open
}

# One run at a time. A mutex, not a file: Windows releases it if Datto kills the job.
$mutex = New-Object System.Threading.Mutex($false, 'Global\ArcWindowsUpdateRepair')
$owned = $false
try { $owned = $mutex.WaitOne(0) }
catch { if ($_.Exception.GetBaseException() -is [System.Threading.AbandonedMutexException]) { $owned = $true } else { Log "lock failed: $($_.Exception.Message)" } }

if (-not $owned) {
    Set-Result 'BUSY' 'this component is already running on this machine'     # leave its UDF alone
}
else {
    try {
        Get-ChildItem $WorkDir -Filter '*.log' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-90) } |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Invoke-Main | Out-Null
        if (@('REPAIRED', 'INSTALLED', 'HEALTHY') -contains $script:Result.State -and $Mode -ne 'Check') { Remove-ResetCopies }
    }
    catch {
        $m = [string]$_.Exception.Message
        if ($m -like 'ArcBusy:*') { Set-Result 'BUSY' ($m.Substring(8) + ' - run again later') }
        else {
            Log "SCRIPT ERROR line $($_.InvocationInfo.ScriptLineNumber): $m"
            Set-Result 'FAILED' "script error line $($_.InvocationInfo.ScriptLineNumber): $m"
        }
    }
    finally {
        Complete-Run
        Set-Udf ("$($script:Result.State -replace '_', ' ') | $($script:Result.Detail) | " + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
        $mutex.ReleaseMutex()
    }
}
$mutex.Dispose()

Log "RESULT: $($script:Result.State) - $($script:Result.Detail)"
Write-Output ''
Write-Output '<-Start Result->'
Write-Output "RepairStatus=$($script:Result.State)"
Write-Output "RepairDetail=$($script:Result.Detail)"
Write-Output "AuditHere=$($script:View.Audit)"
Write-Output "DeploymentHere=$($script:View.Deployment)"
Write-Output "UpdatesWaiting=$($script:View.Waiting)"
Write-Output "LastCumulativeUpdate=$($script:View.LastCumulative)"
Write-Output "StuckUpdates=$($script:View.Stuck)"
Write-Output '<-End Result->'
exit 0
