<#
================================================================
 BEFORE YOU RUN THIS SCRIPT
================================================================
 Prep-Windows.ps1 - the Windows build standard in one script. It
 replaces Prep-W11.ps1, Prep-WS2025-RDSH.ps1, Prep-WS2025-Server.ps1 and
 Prep-Lite.ps1. It asks two questions, then shows exactly what it will do
 and asks "Go ahead?" before changing anything.

 1 of 2 - WHAT is it? (-Target)
   [1] W11       Windows 11 desktop (VDI or physical). Office, Teams (+FSLogix
                 on VDI). Defender kept.
   [2] RDSH      Server 2025 Remote Desktop Session Host. RDSH role, Office,
                 Teams, FSLogix. Defender removed.
   [3] Server    Server 2025, any other role (file, app, print, FSLogix profile
                 share...). NO apps - hardening, UK settings, tuning. Defender removed.
   [4] Existing  Already in service: check/apply the hardening only. Installs
                 nothing, never restarts.

 2 of 2 - HOW will it be used? (-Mode)
   One machine going straight into service:
   [I] InPlace   build THIS machine as the finished one; optional static IP (current
                 settings offered as defaults), rename + domain join at the end
   [D] Desktop   W11 only: as [I] for a PHYSICAL PC/laptop (no VDI settings, RDP off)
   A template to clone:
   [G] Gold      build + sysprep in one go; clones rename/join at first boot
   [B] Base      step 1 of 2: build, no sysprep, so you can customise/UAT it
   [S] Sysprep   step 2 of 2: on the customised [B] machine - installs nothing, sysprepps
   Existing only:
   [C] Check     read-only report of what differs from the baseline
   [A] Apply     apply the differences, asking per risk group

 Common picks:
   New file server / FSLogix profile share ...... -Target Server   -Mode InPlace
   New single RD Session Host ................... -Target RDSH     -Mode InPlace
   RDSH template, customise + UAT first ......... -Target RDSH     -Mode Base, later -Mode Sysprep
   New physical Windows 11 PC ................... -Target W11      -Mode Desktop
   Server already in production ................. -Target Existing -Mode Check, then -Mode Apply

 BUILDS ([1]-[3]): start from a fresh install, logged in as any local admin
 (the built-in Administrator is fine). The script asks for the standing local
 admin's name (Enter = the named local admin you're signed in as, otherwise
 arc_local_admin; or type e.g. XXXAdmin) and password, creates or reuses it,
 then disables the built-in Administrator; stage 2 logs in as that account.
 Use a password unique to the customer and store it in IT Glue. Elevated PowerShell, then paste
 this as ONE line - it saves the script under C:\ArcLogs\WindowsBuild and
 runs it (the stage-2 resume needs a real file on disk, so don't irm|iex).
 It has no quote marks on purpose: a VM console that types pasted text
 (Hyper-V Type clipboard text) can turn ' and " into # and ~:

   [Net.ServicePointManager]::SecurityProtocol=3072; $p=Join-Path $env:SystemDrive ArcLogs\WindowsBuild\Prep-Windows.ps1; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-Windows.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p

 Add e.g. -Target RDSH -Mode Base to the end to skip the questions.
 Add -AdminName XXXAdmin to skip the admin name question, and -CommonApps
 Yes or No to skip the 7-Zip/SumatraPDF question (default yes on W11 and
 RDSH, no on Server).
 Gold image / [S]: answer ? to the name prefix question to type each clone's
 name at its first boot (e.g. XXX-RDS01..08) instead of a random suffix.
 Add -InstallLanguagePack to also install the en-GB language pack so the
 Windows menus are UK English (5-20 min, may fail on WSUS-managed devices).
 Not needed for time zone, formats, region, keyboard or system locale.
 Running a copied file directly hits the execution policy; use:
   Set-ExecutionPolicy Bypass -Scope Process -Force; & C:\path\Prep-Windows.ps1

 EXISTING ([4]): run -Target Existing -Mode Check first (read-only), read
 the plan, then -Mode Apply when the change is approved. Never reboots,
 never installs, refuses DCs, Hyper-V hosts and cluster nodes.

 Every run writes a full transcript AND appends a plain-text summary to
 C:\ArcLogs\WindowsBuild\TicketNotes.txt (printed at the end of the run)
 for pasting into the Autotask ticket. Passwords are never written to it.
================================================================

.SYNOPSIS
    Windows build standard: build (W11 / WS2025 RDSH / WS2025 Server) or
    standardise an existing machine (Lite), with ticket notes.

.DESCRIPTION
    BUILD STEPS by target (a dash = not done for that target)
                                              W11-VDI  W11-PC  RDSH  Server
    Standing admin created, built-in admin off   x        x      x      x
    Domain join / computer naming                x        x      x      x
    RD Session Host role                         -        -      x      -
    VMware Tools (only on VMware, if outdated)   x        x      x      x
    Windows Defender REMOVED (Sentinel = AV)     -        -      x      x
    Defender PUA + cloud protection on           x        x      -      -
    Microsoft 365 Apps (Shared Computer Lic.)    x(SCL)   x      x(SCL) -
    New Teams machine-wide (VDI flag)            x(VDI)   x      x(VDI) -
    7-Zip + SumatraPDF via winget (optional)     Y        Y      Y      N
    FSLogix agent (dormant / not configured)     x        -      x      -
    Remote Desktop WebRTC redirector (stage 2)   x        -      x      -
    Consumer appx removed + suggestions off      x        x      -      -
    UK regional settings                         x        x      x      x
    CE+/ISO 27001 baseline hardening             x        x(1)   x      x
    Performance tuning                           VDI      tasks  VDI    server
    Server Manager off at logon                  -        -      x      x
    Temp / Windows Update cache cleared          x        x      x      x
    (1) Desktop leaves Remote Desktop OFF.

    MODES
      [G] Gold image: everything, plus the sysprep prep (appx sweep, BitLocker
          decrypt + device-encryption block, unattend.xml with first-boot
          rename/domain join for each clone), reboot, stage 2, sysprep prompt.
      [I] In place: everything except the sysprep prep; stage 2 renames/joins
          THIS machine and offers the final reboot.
      [D] Desktop (W11 only): in place on a physical PC/laptop, without the
          VDI-only items: normal Office activation, Teams not VDI, no FSLogix
          or WebRTC, tuning = privacy/telemetry tasks only (defrag stays on),
          Remote Desktop OFF, BitLocker left to Intune/GPO (reported).
      [B] Base install: everything except the domain/naming questions and the
          sysprep prep. Reboots once, stage 2 installs WebRTC (where used) and
          stops. Customise the VM, snapshot, UAT, revert, then run [S].
      [S] Sysprep prep: single stage, no installs. Re-confirms the admin
          password, asks domain/naming for the clones, sweeps appx, decrypts
          BitLocker, cleans up, writes unattend.xml, then the sysprep prompt.
          Warns first if the [B] build was never done, the VM is domain-joined,
          a reboot is pending or SentinelOne/Sophos/Datto RMM is installed, then
          offers to delete user profiles left from UAT.
      [C]/[A] Existing machine (Lite): checks the security baseline and, on
          Apply, asks per risk group before changing anything. Never reboots.

.NOTES
    Version is shared with the CHANGELOG; '-dev' suffix while unreleased.
    Logs and ticket notes: C:\ArcLogs\WindowsBuild\.
    Windows Defender is fully removed on RDSH/Server builds - there is NO AV
    until SentinelOne is deployed from Datto RMM (on each clone, never in a
    template). Defender stays on Windows 11.
    Ticket notes are deleted when sysprep starts, so they aren't in every clone.
    RDS licensing and FSLogix profile settings are intentionally NOT set -
    do them by GPO.
    Engineer guide: windows-build/docs/GoldImage-Confluence-Guide.md.
#>

#Requires -RunAsAdministrator
# Stage 2 turns the domain-join password, saved DPAPI-protected by stage 1, back into a
# credential (ConvertTo-SecureString -AsPlainText, at the -Resume start).
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Rebuilds the DPAPI-saved domain-join credential in stage 2')]
param(
    [ValidateSet('W11', 'RDSH', 'Server', 'Existing')]
    [string]$Target,
    [ValidateSet('Gold', 'InPlace', 'Desktop', 'Base', 'Sysprep', 'Check', 'Apply')]
    [string]$Mode,
    [switch]$Resume,    # stage 2 after the stage-1 reboot (started automatically)
    [switch]$InstallLanguagePack,  # builds: also install the en-GB language pack (UK English menus). Slow, may fail on WSUS
    [string]$AdminName,            # builds: the standing local admin's name, without asking (default arc_local_admin)
    [ValidateSet('Ask', 'Yes', 'No')]
    [string]$CommonApps = 'Ask'    # builds: install 7-Zip and SumatraPDF (Yes/No) without asking
)

$ScriptVersion = '2.1.0-dev'

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # Invoke-WebRequest is far faster without the progress UI

# One place for logs, ticket notes, the stage hand-off file and a copy of the
# script (the stage-2 resume task runs this copy, so it doesn't matter where
# the engineer ran the script from).
$LogDir          = "$env:SystemDrive\ArcLogs\WindowsBuild"
$TicketNotesFile = Join-Path $LogDir 'TicketNotes.txt'
$StateFile       = Join-Path $LogDir 'BuildState.clixml'
$ScriptCopy      = Join-Path $LogDir 'Prep-Windows.ps1'
$Work            = "$env:TEMP\ArcWindowsBuild"
New-Item -ItemType Directory -Path $LogDir, $Work -Force | Out-Null
if ($PSCommandPath -and $PSCommandPath -ne $ScriptCopy) { Copy-Item -LiteralPath $PSCommandPath -Destination $ScriptCopy -Force }

# Pin the working directory: an `irm | iex` run can inherit an invalid one,
# which breaks native exe launches with "the directory name is invalid".
Set-Location -Path $Work
[Environment]::CurrentDirectory = $Work

$ResumeTaskName = 'ArcGoldImageResume'
$StandingAdminName = 'arc_local_admin'   # the DEFAULT name offered for the standing local admin (LAPS-managed after deployment)
# Written when a [B] stage 2 finishes (with the admin's name); [S] checks for it
# and it is removed when sysprep starts or another build begins.
$BaseDoneFile   = Join-Path $LogDir 'BaseInstall.complete'
$WinlogonKey    = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'

# =====================================================================
# Ticket notes - a short plain-text record of what each run did, skipped
# or warned about, separate from the full transcript, for pasting into the
# Autotask ticket. One file per machine, a headed block per run. No markdown,
# never any passwords.
# =====================================================================
$RunNotes = [System.Collections.Generic.List[string]]::new()

function Add-TicketNote {
    param([string]$Text, [switch]$NoTime)
    $line = if ($NoTime) { $Text } else { "{0}  {1}" -f (Get-Date -Format 'HH:mm'), $Text.Trim() }
    $RunNotes.Add($line)
    try { Add-Content -Path $TicketNotesFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
}

function Start-TicketNotes {
    param([string]$Title)
    Add-TicketNote -NoTime ''
    Add-TicketNote -NoTime "Windows build - $Title"
    Add-TicketNote -NoTime ("Machine: {0}   Date: {1}   Run by: {2}\{3}   Script: Prep-Windows.ps1 v{4}" -f `
        $env:COMPUTERNAME, (Get-Date -Format 'dd/MM/yyyy HH:mm'), $env:USERDOMAIN, $env:USERNAME, $ScriptVersion)
}

function Show-TicketNotes {
    # The whole file, so the end of a stage 2 shows stage 1 as well. Each run is
    # its own headed block - copy just the last one if the rest is on the ticket.
    $lines = if (Test-Path $TicketNotesFile) { Get-Content -Path $TicketNotesFile } else { $RunNotes }
    if (-not $lines) { return }
    Write-Host "`n---------------- TICKET NOTES (copy into the ticket) ----------------" -ForegroundColor Cyan
    $lines | ForEach-Object { Write-Host $_ }
    Write-Host '----------------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host "Saved to $TicketNotesFile (all runs on this machine, newest at the bottom)." -ForegroundColor DarkGray
}

function Complete-Run {
    Show-TicketNotes
    try { Stop-Transcript | Out-Null } catch { }
}

# Every warning the script raises also lands in the ticket notes. (A function
# called Write-Warning takes precedence over the cmdlet within this script.)
# Input-retry warnings call the cmdlet directly so they stay out of the notes.
function Write-Warning {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Deliberate: every warning also goes into the ticket notes')]
    param([Parameter(Position = 0)][string]$Message)
    Microsoft.PowerShell.Utility\Write-Warning -Message $Message
    Add-TicketNote "WARNING: $($Message.Trim())"
}

# =====================================================================
# Shared helpers
# =====================================================================

function Test-InstalledProduct {
    # Uninstall registry, native + WOW6432Node, so installs can be skipped when done.
    param([string]$NameLike)
    $paths = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
             'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    return [bool](Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like $NameLike } | Select-Object -First 1)
}

function Set-RegistryValue {
    # Best-effort (builds): some \Policies keys are locked to SYSTEM/TrustedInstaller
    # even for an elevated admin, and one denied write must not abort a build.
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -ErrorAction Stop
    } catch {
        Write-Warning "Could not set '$Name' under '$Path' - $($_.Exception.Message). Skipping; verify manually if this setting matters."
    }
}

function Set-RegistryValueStrict {
    # Throws on failure (Lite Apply reports each item as OK or FAIL).
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type
}

function Get-RegistryValue {
    param([string]$Path, [string]$Name)
    $p = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    if ($p) { return $p.$Name }
    return $null
}

function Start-ProcessWithHeartbeat {
    # Poll with a heartbeat so a slow silent install isn't mistaken for a hang.
    param([string]$FilePath, $ArgumentList, [string]$Label, [int]$HeartbeatSec = 30)
    $proc = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -PassThru -NoNewWindow -WorkingDirectory $Work
    $null = $proc.Handle   # cache the handle now, or PS 5.1 returns a null ExitCode
    $elapsed = 0
    while (-not $proc.WaitForExit($HeartbeatSec * 1000)) {
        $elapsed += $HeartbeatSec
        Write-Host "  still running $Label... (${elapsed}s elapsed)"
    }
    return $proc.ExitCode
}

function Write-InstallResult {
    # 0 and 3010 (success, reboot required) count as success.
    param($ExitCode, [string]$Label)
    if ($ExitCode -in 0, 3010) {
        Write-Host "  $Label succeeded (exit code $ExitCode)." -ForegroundColor Green
        Add-TicketNote "$Label - done."
    }
    else { Write-Warning "$Label failed (exit code $ExitCode) - check it and install manually if needed." }
}

function Disable-ServiceSafe {
    param([string]$Name)
    if (Get-Service -Name $Name -ErrorAction SilentlyContinue) {
        try {
            Set-Service -Name $Name -StartupType Disabled -ErrorAction Stop
            Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
            Write-Host "  service disabled: $Name"
        } catch { Write-Warning "  could not disable service '$Name' - $($_.Exception.Message)" }
    }
}

function Disable-ScheduledTaskSafe {
    param([string]$TaskPath, [string]$TaskName)
    if (Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue) {
        try {
            Disable-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction Stop | Out-Null
            Write-Host "  task disabled: $TaskPath$TaskName"
        } catch { Write-Warning "  could not disable task '$TaskPath$TaskName' - $($_.Exception.Message)" }
    }
}

function ConvertTo-PSStringLiteral {
    # Embed any string safely as a single-quoted literal in a generated script.
    param([string]$Value)
    "'" + $Value.Replace("'", "''") + "'"
}

function Read-Choice {
    # Single-letter menu answer; blank = the default.
    param([string]$Prompt, [string[]]$Allowed, [string]$Default)
    while ($true) {
        $a = (Read-Host $Prompt).Trim().ToUpper()
        if (-not $a) { return $Default }
        if ($a.Substring(0, 1) -in $Allowed) { return $a.Substring(0, 1) }
        Microsoft.PowerShell.Utility\Write-Warning "Answer one of: $($Allowed -join ', ')."
    }
}

# Telemetry/CEIP/Maps/error-report/feedback scheduled tasks - shared by the
# build tuning and the Lite check. Builds on VMs also turn off ScheduledDefrag.
$OptTasks = @(
    @('\Microsoft\Windows\Application Experience\', 'Microsoft Compatibility Appraiser'),
    @('\Microsoft\Windows\Application Experience\', 'ProgramDataUpdater'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'Consolidator'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'UsbCeip'),
    @('\Microsoft\Windows\DiskDiagnostic\', 'Microsoft-Windows-DiskDiagnosticDataCollector'),
    @('\Microsoft\Windows\Maps\', 'MapsUpdateTask'),
    @('\Microsoft\Windows\Maps\', 'MapsToastTask'),
    @('\Microsoft\Windows\Windows Error Reporting\', 'QueueReporting'),
    @('\Microsoft\Windows\Feedback\Siuf\', 'DmClient'),
    @('\Microsoft\Windows\Feedback\Siuf\', 'DmClientOnScenarioDownload')
)
# =====================================================================
# EXISTING MACHINE (Lite) - check the security baseline and apply on request.
# Never reboots, never installs. Every question defaults to No.
# =====================================================================

function Write-Step { param([string]$Text) Write-Host "`n== $Text ==" -ForegroundColor Cyan }

# Every question defaults to No: on a live machine, nothing changes unless asked for.
function Confirm-Action {
    param([string]$Prompt)
    return ((Read-Host "$Prompt [y/N]") -match '^[Yy]')
}
function Test-PendingReboot {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    foreach ($k in $keys) { if (Test-Path $k) { return $true } }
    return [bool](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue)
}

# ---------------------------------------------------------------------------
# The machine - type, and the machines this script must not run on
# ---------------------------------------------------------------------------

function Get-MachineInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $isServer = ($os.ProductType -ne 1)
    $rdsh = $false
    if ($isServer -and (Get-Command Get-WindowsFeature -ErrorAction SilentlyContinue)) {
        $f = Get-WindowsFeature RDS-RD-Server -ErrorAction SilentlyContinue
        $rdsh = [bool]($f -and $f.Installed)
    }
    $type = if (-not $isServer) { 'W11' } elseif ($rdsh) { 'RDSH' } else { 'Server' }
    $virtual = ($cs.Model -match 'Virtual|VMware|KVM|HVM|Xen') -or ($cs.Manufacturer -match 'VMware|QEMU|Xen|innotek')
    $mdm = $false
    try {
        $mdm = [bool](Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction Stop |
            Where-Object { (Get-ItemProperty $_.PSPath -Name ProviderID -ErrorAction SilentlyContinue).ProviderID -eq 'MS DM Server' })
    } catch { }
    [pscustomobject]@{
        Type        = $type
        IsServer    = $isServer
        ProductType = [int]$os.ProductType
        Caption     = $os.Caption
        Build       = [int]$os.BuildNumber
        Virtual     = [bool]$virtual
        Model       = "$($cs.Manufacturer) $($cs.Model)".Trim()
        Domain      = $(if ($cs.PartOfDomain) { $cs.Domain } else { $null })
        Mdm         = $mdm
    }
}

function Assert-Supported {
    param($M)
    if ($M.ProductType -eq 2) { throw 'This is a domain controller. Not for DCs: lockout, NTLM and SMB signing changes there apply to the whole domain - change those by domain GPO after testing.' }
    if ($M.IsServer) {
        $hv = Get-WindowsFeature Hyper-V -ErrorAction SilentlyContinue
        if ($hv -and $hv.Installed) { throw 'The Hyper-V role is installed - this is a Hyper-V host. Use hyperv-standalone\ArcHyperVHost-Lite.ps1 (it also checks the Hyper-V settings and Defender exclusions).' }
        $fc = Get-WindowsFeature Failover-Clustering -ErrorAction SilentlyContinue
        if ($fc -and $fc.Installed) { throw 'Failover Clustering is installed - this is (or was) a cluster node. Use hyperv-cluster\ArcHyperVCluster.ps1, which drains the node before changing anything.' }
        if ($M.Build -lt 26100) { Write-Warning "Built for Windows Server 2025 - this is $($M.Caption). Run Check first and read the plan carefully." }
    } else {
        if ($M.Build -lt 22000) { Write-Warning "Built for Windows 11 - this is $($M.Caption). Run Check first and read the plan carefully." }
    }
}

# ---------------------------------------------------------------------------
# The standard - registry values, kept in step with the Prep-* build scripts
# ---------------------------------------------------------------------------

$LiteSys     = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$LiteRdp     = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
$LiteExplore = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'

$RegCatalogue = New-Object System.Collections.Generic.List[object]
function Add-Reg { param($Id, $Area, $Desc, $Path, $Name, $Value, [bool]$Restart = $false)
    $RegCatalogue.Add([pscustomobject]@{ Id = $Id; Area = $Area; Desc = $Desc; Path = $Path; Name = $Name; Value = $Value; Restart = $Restart }) }

foreach ($proto in 'SSL 3.0', 'TLS 1.0', 'TLS 1.1') {
    foreach ($role in 'Server', 'Client') {
        $k = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$proto\$role"
        Add-Reg "Sec.Tls.$proto.$role.Enabled"           'Security' "$proto off ($role)"                  $k 'Enabled'           0 $true
        Add-Reg "Sec.Tls.$proto.$role.DisabledByDefault" 'Security' "$proto disabled by default ($role)" $k 'DisabledByDefault' 1 $true
    }
}
Add-Reg 'Sec.LmCompatibilityLevel'   'Security' 'NTLMv2 only (LM and NTLMv1 refused)'      'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'LmCompatibilityLevel' 5
Add-Reg 'Sec.WDigest'                'Security' 'WDigest plain-text credentials off'       'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential' 0
Add-Reg 'Sec.LLMNR'                  'Security' 'LLMNR off'                                'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast' 0
Add-Reg 'Sec.NoDriveTypeAutoRun'     'Security' 'AutoRun off for every drive type'         $LiteExplore 'NoDriveTypeAutoRun' 255
Add-Reg 'Sec.NoAutorun'              'Security' 'AutoPlay off'                             $LiteExplore 'NoAutorun' 1
Add-Reg 'Sec.UAC.EnableLUA'          'Security' 'UAC on'                                   $LiteSys 'EnableLUA' 1 $true
Add-Reg 'Sec.UAC.ConsentPrompt'      'Security' 'UAC prompts admins for consent'          $LiteSys 'ConsentPromptBehaviorAdmin' 5
Add-Reg 'Sec.UAC.SecureDesktop'      'Security' 'UAC uses the secure desktop'             $LiteSys 'PromptOnSecureDesktop' 1
Add-Reg 'Sec.InactivityTimeoutSecs'  'Security' 'Screen locks after 15 minutes idle'      $LiteSys 'InactivityTimeoutSecs' 900
Add-Reg 'Rdp.UserAuthentication'     'Security' 'Remote Desktop requires NLA'             $LiteRdp 'UserAuthentication' 1
Add-Reg 'Rdp.SecurityLayer'          'Security' 'Remote Desktop uses TLS'                 $LiteRdp 'SecurityLayer' 2
Add-Reg 'Rdp.MinEncryptionLevel'     'Security' 'Remote Desktop high encryption'          $LiteRdp 'MinEncryptionLevel' 3
Add-Reg 'Opt.FirstLogonAnimation'    'Tuning'   'First sign-in animation off'             $LiteSys 'EnableFirstLogonAnimation' 0
Add-Reg 'Opt.PrivacyExperience'      'Tuning'   '"Choose privacy settings" screen skipped for new users' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' 'DisablePrivacyExperience' 1

$LockoutThreshold = 10


# Rule groups opened before a firewall profile is turned on, so management
# doesn't drop. Remote Desktop is by its locale-independent resource string.
$ServerFirewallGroups = @('Windows Remote Management', 'File and Printer Sharing', 'Windows Management Instrumentation (WMI)', '@FirewallAPI.dll,-28752')

# ---------------------------------------------------------------------------
# Plan - everything that differs from the standard. Reads only.
# ---------------------------------------------------------------------------

function New-PlanItem {
    param([string]$Area, [string]$Id, [string]$Desc, $Current, $Desired, [bool]$Restart, [string]$Kind, [hashtable]$Arguments = @{})
    $cur = if ($null -eq $Current -or "$Current" -eq '') { '(not set)' } else { "$Current" }
    [pscustomobject]@{ Area = $Area; Id = $Id; Desc = $Desc; Current = $cur; Desired = "$Desired"; Restart = $Restart; Kind = $Kind; Arguments = $Arguments }
}

function Get-LockoutThreshold {
    $line = (net accounts 2>$null) | Where-Object { $_ -match '^Lockout threshold' } | Select-Object -First 1
    if ($line -match '(\d+)\s*$') { return [int]$Matches[1] }
    return 0   # "Never"
}

# 'Removed', 'Off', 'Passive' or 'Active'.
function Get-DefenderState {
    if (Get-Command Get-WindowsFeature -ErrorAction SilentlyContinue) {
        $f = Get-WindowsFeature Windows-Defender -ErrorAction SilentlyContinue
        if ($f -and -not $f.Installed) { return 'Removed' }
    }
    $svc = Get-Service WinDefend -ErrorAction SilentlyContinue
    if (-not $svc -or $svc.Status -ne 'Running') { return 'Off' }
    try {
        $st = Get-MpComputerStatus -ErrorAction Stop
        if ("$($st.AMRunningMode)" -match 'Passive') { return 'Passive' }
        if ("$($st.AMRunningMode)" -eq 'Not running') { return 'Off' }
    } catch { }
    return 'Active'
}

function Get-Edr {
    $s1 = @(Get-Service -Name SentinelAgent -ErrorAction SilentlyContinue)
    if ($s1) { return [pscustomobject]@{ Product = 'SentinelOne'; Running = ($s1[0].Status -eq 'Running') } }
    $so = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Sophos*' })
    if ($so) {
        $core = @($so | Where-Object { $_.DisplayName -like 'Sophos Endpoint Defense*' -or $_.DisplayName -like 'Sophos MCS*' })
        $check = if ($core) { $core } else { $so }
        return [pscustomobject]@{ Product = 'Sophos'; Running = -not @($check | Where-Object Status -ne 'Running') }
    }
    return $null
}

function Get-StandardPlan {
    param($M)
    $items = New-Object System.Collections.Generic.List[object]

    foreach ($r in $RegCatalogue) {
        $cur = Get-RegistryValue $r.Path $r.Name
        # The inactivity lock is a maximum - a shorter lock already set is stricter, so keep it.
        if ($r.Id -eq 'Sec.InactivityTimeoutSecs' -and "$cur" -match '^\d+$' -and [int]$cur -gt 0 -and [int]$cur -le $r.Value) { continue }
        if ("$cur" -ne "$($r.Value)") {
            $items.Add((New-PlanItem $r.Area $r.Id $r.Desc $cur $r.Value $r.Restart 'Registry' @{ Path = $r.Path; Name = $r.Name; Value = [int]$r.Value }))
        }
    }

    $smbS = Get-SmbServerConfiguration
    $smbC = Get-SmbClientConfiguration
    if ($smbS.EnableSMB1Protocol) { $items.Add((New-PlanItem 'Security' 'Sec.SMB1Protocol' 'SMBv1 protocol off (server)' 'On' 'Off' $false 'Smb1Protocol')) }
    if ($M.IsServer) {
        $f = Get-WindowsFeature FS-SMB1 -ErrorAction SilentlyContinue
        if ($f -and $f.Installed) { $items.Add((New-PlanItem 'Security' 'Sec.Feature.FS-SMB1' 'SMBv1 feature removed' 'Installed' 'Removed' $true 'RemoveFeature' @{ Name = 'FS-SMB1' })) }
    } else {
        foreach ($of in 'SMB1Protocol', 'MicrosoftWindowsPowerShellV2Root') {
            # Not present at all on newer builds (PowerShell 2.0 is gone from W11 24H2).
            $o = $null; try { $o = Get-WindowsOptionalFeature -Online -FeatureName $of -ErrorAction Stop } catch { }
            if ($o -and "$($o.State)" -eq 'Enabled') { $items.Add((New-PlanItem 'Security' "Sec.Feature.$of" "Optional feature $of removed" 'Enabled' 'Disabled' $true 'DisableOptionalFeature' @{ Name = $of })) }
        }
    }
    if (-not $smbS.RequireSecuritySignature) { $items.Add((New-PlanItem 'Security' 'Sec.SmbServerSigning' 'SMB signing required (server)' 'Not required' 'Required' $false 'SmbServerSigning')) }
    if (-not $smbC.RequireSecuritySignature) { $items.Add((New-PlanItem 'Security' 'Sec.SmbClientSigning' 'SMB signing required (client)' 'Not required' 'Required' $false 'SmbClientSigning')) }

    foreach ($p in Get-NetFirewallProfile) {
        if ("$($p.Enabled)" -ne 'True') { $items.Add((New-PlanItem 'Security' "Sec.Firewall.$($p.Name)" "Firewall on ($($p.Name) profile)" 'Off' 'On' $false 'Firewall' @{ Profile = $p.Name })) }
    }

    # Lockout threshold is a maximum: a lower non-zero value is stricter, so keep it.
    $lt = Get-LockoutThreshold
    if (-not ($lt -gt 0 -and $lt -le $LockoutThreshold)) {
        $items.Add((New-PlanItem 'Security' 'Sec.Lockout' "Local accounts lock for 15 min after $LockoutThreshold bad passwords" $(if ($lt -eq 0) { 'Never' } else { $lt }) $LockoutThreshold $false 'Lockout'))
    }
    $guest = Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.SID.Value -match '-501$' } | Select-Object -First 1
    if ($guest -and $guest.Enabled) { $items.Add((New-PlanItem 'Security' 'Sec.Guest' 'Guest account off' 'Enabled' 'Disabled' $false 'GuestDisable' @{ Name = $guest.Name })) }

    # Windows 11: Defender stays, with PUA blocking and cloud protection - when Defender is the antivirus.
    if (-not $M.IsServer -and (Get-DefenderState) -eq 'Active') {
        $mp = Get-MpPreference -ErrorAction SilentlyContinue
        if ($mp -and ([int]$mp.PUAProtection -ne 1 -or [int]$mp.MAPSReporting -ne 2 -or [int]$mp.SubmitSamplesConsent -ne 1)) {
            $items.Add((New-PlanItem 'Security' 'Sec.DefenderPrefs' 'Defender blocks potentially unwanted apps and uses cloud protection' ("PUA {0}, MAPS {1}, samples {2}" -f $mp.PUAProtection, $mp.MAPSReporting, $mp.SubmitSamplesConsent) 'PUA 1, MAPS 2, samples 1' $false 'DefenderPrefs'))
        }
    }

    $on = @(foreach ($t in $OptTasks) {
        $task = Get-ScheduledTask -TaskPath $t[0] -TaskName $t[1] -ErrorAction SilentlyContinue
        if ($task -and "$($task.State)" -ne 'Disabled') { $t[1] }
    })
    if ($on) { $items.Add((New-PlanItem 'Tuning' 'Opt.TelemetryTasks' 'Telemetry, CEIP, Maps, error-report and feedback tasks off (defrag stays on)' "$($on.Count) still on" 'All off' $false 'Tasks')) }

    return $items
}

# Items that can interrupt service on a live machine. Each group is asked for on
# its own, with the risk stated. Anything not matched is live-safe ("Now"), or
# takes effect at the next reboot ("At reboot").
$RiskGroups = @(
    @{ Key = 'Firewall'; Match = '^Sec\.Firewall\.'; Title = 'Turn the Windows Firewall on'
       Risk = 'Any inbound traffic without an enabled rule is blocked from then on: line-of-business apps, agents, backup data movers, SNMP or monitoring on their own ports. On a server, the Remote Desktop, WinRM, file sharing and WMI rules are enabled first. Check the listening ports below are expected.' }
    @{ Key = 'Uac'; Match = '^Sec\.UAC\.EnableLUA$'; Title = 'UAC turned back on'
       Risk = 'UAC is off today. From the next reboot, apps and scripts that expect to run elevated without a prompt can fail, and remote admin tools using a local account may get access denied.' }
    @{ Key = 'Ntlm'; Match = '^Sec\.LmCompatibilityLevel$'; Title = 'NTLMv2 only'
       Risk = 'Devices or old software that authenticate with LM or NTLMv1 (old NAS boxes, scanners and copiers that scan to a share, legacy apps) are refused.' }
    @{ Key = 'Tls'; Match = '^Sec\.Tls\.'; Title = 'SSL 3.0, TLS 1.0 and TLS 1.1 off'
       Risk = 'From the next reboot, software that only speaks TLS 1.0/1.1 can no longer connect to or from this machine. On older servers this includes .NET 4.x apps without strong crypto turned on (SchUseStrongCrypto / SystemDefaultTlsVersions), old SQL Server clients and old agents. This is the change most likely to break a line-of-business app.' }
    @{ Key = 'SmbSigning'; Match = '^Sec\.Smb(Server|Client)Signing$'; Title = 'SMB signing required'
       Risk = 'SMB connections that cannot sign are refused, in both directions: older NAS boxes, copiers and scanners that scan to a share on this machine, and old Linux/Samba clients.' }
    @{ Key = 'Legacy'; Match = '^Sec\.(SMB1Protocol|Feature\.)'; Title = 'SMBv1 (and on Windows 11, PowerShell 2.0) removed'
       Risk = 'Anything still using SMBv1 (very old NAS boxes or copiers) or PowerShell 2.0 stops working. Feature removals finish at the next reboot.' }
    @{ Key = 'Rdp'; Match = '^Rdp\.'; Title = 'Remote Desktop security (NLA, TLS, high encryption)'
       Risk = 'Old thin clients and RDP clients that cannot do Network Level Authentication or TLS can no longer connect. New connections only; open sessions stay.' }
    @{ Key = 'Lockout'; Match = '^Sec\.Lockout$'; Title = 'Account lockout'
       Risk = 'Local accounts lock for 15 minutes after 10 bad passwords - including any local service account an app or scheduled task still uses with an old password. Domain accounts follow the domain policy, not this.' }
)

function Get-Plan {
    param($M)
    $plan = @(Get-StandardPlan $M)
    foreach ($i in $plan) {
        $g = $RiskGroups | Where-Object { $i.Id -match $_.Match } | Select-Object -First 1
        $i | Add-Member -NotePropertyName RiskGroup -NotePropertyValue $(if ($g) { $g.Key } else { $null }) -Force
        $i | Add-Member -NotePropertyName When -NotePropertyValue $(if ($g) { "Ask: $($g.Title)" } elseif ($i.Restart) { 'At reboot' } else { 'Now' }) -Force
    }
    return $plan
}

function Show-Plan {
    param($Plan)
    $Plan | Sort-Object @{ e = { if ($_.RiskGroup) { 2 } elseif ($_.Restart) { 1 } else { 0 } } }, Area, Id |
        Format-Table Area, Desc, Current, Desired, When -AutoSize -Wrap | Out-String -Width 220 | Write-Host
}

# Listening TCP ports that aren't plain Windows plumbing - the evidence for the firewall question.
function Show-ListeningPorts {
    $skip = 135, 139, 445, 3389, 5985, 5986, 47001
    $rows = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.LocalAddress -notmatch '^(127\.|::1$)' -and $_.LocalPort -lt 49152 -and $_.LocalPort -notin $skip } |
        Sort-Object LocalPort -Unique |
        ForEach-Object { [pscustomobject]@{ Port = $_.LocalPort; Process = (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } }
    if ($rows) {
        Write-Host '  Listening TCP ports besides the Windows defaults (RPC, SMB, RDP, WinRM) - each needs an enabled inbound rule once the firewall is on:' -ForegroundColor Yellow
        $rows | Format-Table -AutoSize | Out-String | Write-Host
    } else {
        Write-Host '  No listening TCP ports besides the Windows defaults (RPC, SMB, RDP, WinRM).'
    }
}

# ---------------------------------------------------------------------------
# Applying an item
# ---------------------------------------------------------------------------

function Invoke-PlanItem {
    param([Parameter(Mandatory)]$Item, $M)
    $a = $Item.Arguments
    switch ($Item.Kind) {
        'Registry'               { Set-RegistryValueStrict -Path $a.Path -Name $a.Name -Value $a.Value }
        'Smb1Protocol'           { Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force }
        'RemoveFeature'          { Uninstall-WindowsFeature -Name $a.Name | Out-Null }
        'DisableOptionalFeature' { Disable-WindowsOptionalFeature -Online -FeatureName $a.Name -NoRestart | Out-Null }
        'SmbServerSigning'       { Set-SmbServerConfiguration -RequireSecuritySignature $true -Force }
        'SmbClientSigning'       { Set-SmbClientConfiguration -RequireSecuritySignature $true -Force }
        'Firewall' {
            # On a server, open the management rule groups first so nothing drops.
            # On Windows 11, only Remote Desktop, and only when it's switched on.
            $groups = if ($M.IsServer) { $ServerFirewallGroups }
                      elseif ("$(Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections')" -eq '0') { @('@FirewallAPI.dll,-28752') }
                      else { @() }
            foreach ($g in $groups) {
                $rules = if ($g -like '@*') { @(Get-NetFirewallRule -Group $g -ErrorAction SilentlyContinue) } else { @(Get-NetFirewallRule -DisplayGroup $g -ErrorAction SilentlyContinue) }
                if ($rules) { $rules | Enable-NetFirewallRule; Write-Host "    firewall rules enabled: $($rules[0].DisplayGroup)" }
            }
            Set-NetFirewallProfile -Profile $a.Profile -Enabled True
        }
        'Lockout'                { net accounts /lockoutthreshold:$LockoutThreshold /lockoutduration:15 /lockoutwindow:15 | Out-Null }
        'GuestDisable'           { Disable-LocalUser -Name $a.Name }
        'DefenderPrefs'          { Set-MpPreference -PUAProtection Enabled -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples }
        'Tasks' {
            foreach ($t in $OptTasks) {
                $task = Get-ScheduledTask -TaskPath $t[0] -TaskName $t[1] -ErrorAction SilentlyContinue
                if ($task -and "$($task.State)" -ne 'Disabled') { $task | Disable-ScheduledTask | Out-Null }
            }
        }
        default { throw "Unknown plan item kind '$($Item.Kind)'." }
    }
}

# ---------------------------------------------------------------------------
# Endpoint protection. Windows 11: Defender always stays. RDSH and Server:
# Defender is removed only once an EDR agent is installed and RUNNING - a live
# server is never left without antivirus while the EDR is awaited.
# ---------------------------------------------------------------------------

function Get-EndpointState {
    param($M)
    $edr = Get-Edr
    $def = Get-DefenderState
    $action = $null
    if ($M.IsServer -and $edr -and $edr.Running -and $def -ne 'Removed') { $action = 'RemoveDefender' }
    [pscustomobject]@{ Edr = $edr; Defender = $def; Action = $action }
}

function Show-Endpoint {
    param($M, $S)
    $edrText = if ($S.Edr) { "$($S.Edr.Product) ($(if ($S.Edr.Running) { 'running' } else { 'installed, not all services running' }))" } else { 'none found (SentinelOne, Sophos)' }
    Write-Host "  EDR: $edrText"
    Write-Host "  Microsoft Defender: $($S.Defender)"
    if (-not $M.IsServer) {
        if ($S.Defender -ne 'Active' -and -not $S.Edr) { Write-Host '  WARNING: no active antivirus found. Check which product protects this PC.' -ForegroundColor Red }
        else { Write-Host '  Windows 11: Defender stays, whatever the EDR.' -ForegroundColor Green }
        return
    }
    if ($S.Action -eq 'RemoveDefender') { Write-Host "  $($S.Edr.Product) is running, so Apply offers to remove Defender (completes at the next reboot)." -ForegroundColor Yellow }
    elseif ($S.Edr -and -not $S.Edr.Running) { Write-Host "  $($S.Edr.Product) isn't healthy - check it in its console. Defender is not removed while the EDR isn't running." -ForegroundColor Yellow }
    elseif (-not $S.Edr -and $S.Defender -eq 'Removed') { Write-Host '  WARNING: Defender is removed and no EDR was found - this server has no antivirus. Enrol the EDR now, or put Defender back: Install-WindowsFeature Windows-Defender' -ForegroundColor Red }
    elseif (-not $S.Edr) { Write-Host '  No EDR yet, so Defender stays. Enrol the EDR, then run Apply again to remove Defender.' -ForegroundColor Yellow }
    else { Write-Host '  Defender is already removed; the EDR is the antivirus.' -ForegroundColor Green }
}

# ---------------------------------------------------------------------------
# Information only - reported, never changed
# ---------------------------------------------------------------------------

function Show-Info {
    param($M)
    $rdpOn = "$(Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections')" -eq '0'
    Write-Host "  Remote Desktop: $(if ($rdpOn) { 'on' } else { 'off' }) (not changed by this script)"
    if (-not $M.IsServer) {
        $blv = $null; try { $blv = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop } catch { }
        if (-not $blv) { $bl = 'not available' }
        elseif ($blv.VolumeStatus -eq 'FullyEncrypted' -and "$($blv.ProtectionStatus)" -eq 'On') { $bl = 'encrypted and protected - check the recovery key is backed up to AD/Entra' }
        elseif ($blv.VolumeStatus -eq 'FullyEncrypted') { $bl = 'encrypted but protection is OFF (key not backed up yet) - Intune/GPO should turn it on and back the key up' }
        else { $bl = "$($blv.VolumeStatus) - Intune/GPO should turn BitLocker on and back the key up" }
        Write-Host "  BitLocker ($env:SystemDrive): $bl (not changed by this script)"
        if ($M.Virtual) { Write-Host '  Virtual desktop: VDI tuning and app removal are not part of this check. For consumer apps, use the Windows debloat script.' }
        else { Write-Host '  For consumer apps on this PC, use the Windows debloat script; this check covers the security baseline.' }
    }
    if (Test-PendingReboot) { Write-Host '  A reboot is already pending on this machine.' -ForegroundColor Yellow }
}

function Show-Machine {
    param($M)
    Write-Host ("  {0}  -  {1}, build {2}  -  {3}  -  {4}" -f $M.Type, $M.Caption, $M.Build, $(if ($M.Virtual) { "virtual ($($M.Model))" } else { "physical ($($M.Model))" }), $(if ($M.Domain) { "domain $($M.Domain)" } else { 'workgroup' })) -ForegroundColor Green
    if ($M.Type -eq 'Server') { Write-Host '  (RDSH is detected by the RD Session Host role; it isn''t installed here, so this is treated as a general server.)' -ForegroundColor DarkGray }
}

function Show-PolicyNote {
    param($M)
    if ($M.Domain -or $M.Mdm) {
        Write-Host "`n  This machine is $(if ($M.Domain) { 'domain-joined' })$(if ($M.Domain -and $M.Mdm) { ' and ' })$(if ($M.Mdm) { 'Intune-enrolled' }). A GPO or Intune policy can put values back at its next refresh: run gpupdate /target:computer /force, then Check again. Anything still listed is set by policy - fix it there." -ForegroundColor Cyan
    }
}

# ---------------------------------------------------------------------------
# Phases
# ---------------------------------------------------------------------------

function Invoke-Check {
    param($M)
    Write-Step "Standard check for $env:COMPUTERNAME (read-only - nothing is changed)"
    Show-Machine $M
    $plan = @(Get-Plan $M)
    if ($plan) {
        Show-Plan $plan
        if ($plan | Where-Object RiskGroup -eq 'Firewall') { Show-ListeningPorts }
        Add-TicketNote "Baseline check (read-only): $($plan.Count) item(s) differ from the standard:"
        foreach ($i in $plan) { Add-TicketNote -NoTime ("       - {0}: {1} -> {2} ({3})" -f $i.Desc, $i.Current, $i.Desired, $i.When) }
    } else {
        Write-Host '  This machine matches the security baseline.' -ForegroundColor Green
        Add-TicketNote 'Baseline check (read-only): machine matches the security baseline.'
    }
    Write-Step 'Endpoint protection'
    $ep = Get-EndpointState $M
    Show-Endpoint $M $ep
    Add-TicketNote ("Endpoint protection: EDR {0}; Microsoft Defender {1}." -f $(if ($ep.Edr) { "$($ep.Edr.Product) ($(if ($ep.Edr.Running) { 'running' } else { 'not all services running' }))" } else { 'none found' }), $ep.Defender)
    Write-Step 'For information'
    Show-Info $M
    Show-PolicyNote $M
    Write-Host "`n  Nothing was changed. When the change is approved, run:  -Target Existing -Mode Apply" -ForegroundColor Cyan
    Add-TicketNote 'Nothing changed. Apply to follow once the change is approved.' 
}

function Invoke-Apply {
    param($M)
    Write-Step "Standard check for $env:COMPUTERNAME"
    Show-Machine $M
    $plan = @(Get-Plan $M)
    if ($plan) { Show-Plan $plan } else { Write-Host '  This machine already matches the security baseline.' -ForegroundColor Green }

    # Every question first, then everything is applied in one go.
    $chosen   = New-Object System.Collections.Generic.List[object]
    $declined = New-Object System.Collections.Generic.List[string]

    $now = @($plan | Where-Object { -not $_.RiskGroup -and -not $_.Restart })
    if ($now -and (Confirm-Action "Apply the $($now.Count) live-safe change(s) marked Now")) { foreach ($i in $now) { $chosen.Add($i) } } elseif ($now) { $declined.Add('Live-safe changes') }
    $boot = @($plan | Where-Object { -not $_.RiskGroup -and $_.Restart })
    if ($boot) {
        Write-Host "`n  Items marked At reboot are set now and take effect at the next reboot. This script does not reboot." -ForegroundColor Cyan
        if (Confirm-Action "Apply the $($boot.Count) change(s) marked At reboot") { foreach ($i in $boot) { $chosen.Add($i) } } else { $declined.Add('At-reboot changes') }
    }
    foreach ($g in $RiskGroups) {
        $items = @($plan | Where-Object RiskGroup -eq $g.Key)
        if (-not $items) { continue }
        Write-Host "`n  $($g.Title) ($($items.Count) item(s))" -ForegroundColor Yellow
        Write-Host "  Risk: $($g.Risk)" -ForegroundColor Yellow
        if ($g.Key -eq 'Firewall') { Show-ListeningPorts }
        if (Confirm-Action "  Apply '$($g.Title)'") { foreach ($i in $items) { $chosen.Add($i) } } else { $declined.Add($g.Title) }
    }

    Write-Step 'Endpoint protection'
    $ep = Get-EndpointState $M
    Show-Endpoint $M $ep
    $removeDefender = $false
    if ($ep.Action -eq 'RemoveDefender') {
        $removeDefender = Confirm-Action "  Remove Microsoft Defender now that $($ep.Edr.Product) is running (completes at the next reboot)"
        if (-not $removeDefender) { $declined.Add('Defender removal') }
    }

    if (-not $chosen.Count -and -not $removeDefender) {
        Write-Host "`n  Nothing chosen - no changes made." -ForegroundColor Yellow
        Add-TicketNote 'Apply: nothing chosen - no changes made.'
        return
    }

    Write-Step 'Applying'
    $failed = 0
    foreach ($i in @($chosen | Sort-Object Area, Id)) {
        try {
            Invoke-PlanItem $i $M
            Write-Host "  OK   $($i.Desc)" -ForegroundColor Green
            Add-TicketNote "Applied: $($i.Desc) (was: $($i.Current))$(if ($i.Restart) { ' - takes effect at next reboot' })"
        }
        catch {
            $failed++
            Write-Host "  FAIL $($i.Desc) - $($_.Exception.Message)" -ForegroundColor Red
            Add-TicketNote "FAILED: $($i.Desc) - $($_.Exception.Message)"
        }
    }
    if ($removeDefender) {
        try {
            $r = Uninstall-WindowsFeature -Name Windows-Defender
            if (-not $r.Success) { throw "Uninstall-WindowsFeature reported no success (exit code $($r.ExitCode))." }
            Write-Host '  OK   Microsoft Defender removed - completes at the next reboot. If the EDR is ever uninstalled, put Defender back first: Install-WindowsFeature Windows-Defender' -ForegroundColor Green
            Add-TicketNote "Applied: Microsoft Defender removed ($($ep.Edr.Product) is the AV/EDR) - completes at next reboot."
        } catch { $failed++; Write-Host "  FAIL Defender removal - $($_.Exception.Message)" -ForegroundColor Red; Add-TicketNote "FAILED: Defender removal - $($_.Exception.Message)" }
    }

    # Check again. Items that wait for a reboot are expected to still show (feature
    # removals); registry items should have changed unless a policy set them back.
    $after = @(Get-Plan $M)
    $ids = @($chosen | ForEach-Object Id)
    $still = @($after | Where-Object { $_.Id -in $ids -and $_.Kind -ne 'RemoveFeature' -and $_.Kind -ne 'DisableOptionalFeature' })
    if ($still) {
        Write-Host "`n  Still different after applying (a GPO or Intune policy may be setting these - policy wins; fix it there):" -ForegroundColor Yellow
        Show-Plan $still
        Add-TicketNote ("Still different after applying (likely set by GPO/Intune): {0}." -f (($still | ForEach-Object Desc) -join '; '))
    }
    if ($failed) { Write-Warning "$failed change(s) failed - see above." }
    if ($declined.Count) {
        Write-Host "  Left as they were (declined): $($declined -join '; ')" -ForegroundColor Yellow
        Add-TicketNote "Declined (left as they were): $($declined -join '; ')."
    }
    if (@($chosen | Where-Object Restart).Count -or $removeDefender -or (Test-PendingReboot)) {
        Write-Host "`nREBOOT NEEDED for some changes to take effect. Plan it in a maintenance window - this script does not reboot." -ForegroundColor Yellow
        Add-TicketNote 'Outstanding: reboot needed in a maintenance window for some changes to take effect (not rebooted by the script).'
    }
    Show-PolicyNote $M
}

# ---------------------------------------------------------------------------
# Lite entry point
# ---------------------------------------------------------------------------

function Invoke-Lite {
    param([ValidateSet('Check', 'Apply')][string]$Phase)
    Start-TicketNotes "Existing machine (Lite) - $Phase"
    try {
        $machine = Get-MachineInfo
        Assert-Supported $machine
        Add-TicketNote ("Machine type detected: {0} - {1}, build {2}, {3}, {4}." -f $machine.Type, $machine.Caption, $machine.Build, $(if ($machine.Virtual) { 'virtual' } else { 'physical' }), $(if ($machine.Domain) { "domain $($machine.Domain)" } else { 'workgroup' }))
        if ($Phase -eq 'Check') { Invoke-Check $machine } else { Invoke-Apply $machine }
    } catch {
        Write-Host "`nSTOPPED: $($_.Exception.Message)" -ForegroundColor Red
        Add-TicketNote "STOPPED - $($_.Exception.Message)"
    }
}

# =====================================================================
# BUILD helpers (W11 / RDSH / Server)
# =====================================================================

function Invoke-AppxSweep {
    # Remove appx installed for a user but NOT provisioned for all users - the
    # classic "Sysprep was not able to validate" blocker.
    Write-Host '== Sweeping unprovisioned appx packages (sysprep blockers) ==' -ForegroundColor Cyan
    $provisioned = (Get-AppxProvisionedPackage -Online).DisplayName
    $removed = @(Get-AppxPackage -AllUsers | Where-Object {
        $_.Name -notin $provisioned -and -not $_.IsFramework -and -not $_.NonRemovable
    } | ForEach-Object {
        Write-Host "  removing unprovisioned: $($_.Name)"
        Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue
        $_.Name
    })
    if ($removed.Count) {
        Add-TicketNote ("Sysprep-blocking appx swept - removed {0} unprovisioned package(s): {1}." -f $removed.Count, (($removed | Sort-Object -Unique) -join ', '))
    } else {
        Add-TicketNote 'Sysprep-blocking appx sweep - nothing to remove.'
    }
}

function Get-ImageAgents {
    # Agents that register the machine with their own unique ID. Sysprep doesn't
    # reset that ID, so an agent in the image is shared by every clone. They
    # belong on each clone, after deployment.
    $found = @()
    if (Get-Service -Name SentinelAgent -ErrorAction SilentlyContinue) { $found += 'SentinelOne' }
    if (Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Sophos*' }) { $found += 'Sophos' }
    if (Get-Service -Name CagService -ErrorAction SilentlyContinue) { $found += 'Datto RMM agent' }
    return $found
}

function Get-PendingReboot {
    # Why a reboot is outstanding. Sysprep with servicing or an installer still
    # waiting for a reboot fails, or generalises a half-finished install.
    $why = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $why += 'Windows servicing (CBS)' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $why += 'Windows Update' }
    $pfro = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
    if ($pfro) { $why += 'files an installer replaces at the next restart' }
    $active  = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' -ErrorAction SilentlyContinue).ComputerName
    $pending = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -ErrorAction SilentlyContinue).ComputerName
    if ($active -and $pending -and $active -ne $pending) { $why += "a computer rename to $pending" }
    return $why
}

function Test-WingetInstalled {
    param([string]$Id)
    # try/catch: under 'Stop', winget's stderr throws despite 2>$null.
    try { $result = winget list --id $Id -e --accept-source-agreements 2>$null } catch { return $false }
    return ($LASTEXITCODE -eq 0) -and ($result -match [regex]::Escape($Id))
}

function Install-WingetApp {
    # winget resolves the current version, so no download URL goes stale. A
    # package that hangs behind a hidden dialog is killed after the timeout.
    param([string]$Id, [string]$Name, [int]$TimeoutSec = 300, [int]$HeartbeatSec = 30)
    if (Test-WingetInstalled -Id $Id) {
        Write-Host "  $Name already installed - skipping." -ForegroundColor Green
        Add-TicketNote "$Name - already installed."
        return
    }
    Write-Host "  installing $Name ($Id)..."
    $proc = Start-Process winget -ArgumentList @(
        'install', '--id', $Id, '-e', '--silent',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'
    ) -PassThru -WindowStyle Hidden -WorkingDirectory $Work
    $null = $proc.Handle   # cache the handle now, or PS 5.1 returns a null ExitCode
    $elapsed = 0
    while (-not $proc.HasExited -and $elapsed -lt $TimeoutSec) {
        if ($proc.WaitForExit($HeartbeatSec * 1000)) { break }
        $elapsed += $HeartbeatSec
        if ($elapsed -lt $TimeoutSec) { Write-Host "  still installing $Name... (${elapsed}s elapsed)" }
    }
    if (-not $proc.HasExited) {
        Write-Warning "$Name install via winget did not finish within $TimeoutSec s - likely hung. Killed it and continuing; install manually if needed."
        Start-Process taskkill -ArgumentList '/PID', $proc.Id, '/T', '/F' -Wait -NoNewWindow -WorkingDirectory $Work | Out-Null
        return
    }
    if ($proc.ExitCode -eq 0) {
        Write-Host "  $Name installed." -ForegroundColor Green
        Add-TicketNote "$Name - installed (winget)."
    } else { Write-Warning "$Name install via winget exited with code $($proc.ExitCode) - verify manually." }
}

function Protect-MachineSecret {
    # DPAPI, LocalMachine scope: readable only on THIS machine (by any local
    # admin process), never off it. Needed because stage 2 runs as the new
    # local admin, which can't read a secret encrypted to the account that ran
    # stage 1. The state file is deleted by stage 2.
    param([string]$Plain)
    Add-Type -AssemblyName System.Security
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Plain)
    [Convert]::ToBase64String([System.Security.Cryptography.ProtectedData]::Protect($bytes, $null, 'LocalMachine'))
}

function Unprotect-MachineSecret {
    param([string]$Protected)
    Add-Type -AssemblyName System.Security
    $bytes = [System.Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($Protected), $null, 'LocalMachine')
    [System.Text.Encoding]::UTF8.GetString($bytes)
}

function Save-BuildState {
    # Stage 1 -> stage 2 hand-off: target, mode and (in place) the name/join
    # details. The join password goes in machine-DPAPI encrypted (see
    # Protect-MachineSecret) - never plaintext on disk; stage 2 deletes the file.
    param([hashtable]$Extra = @{})
    $state = @{ Target = $Target; Mode = $Mode } + $Extra
    $state | Export-Clixml -Path $StateFile -Force
}

function Register-StageTwo {
    # Relaunch the saved copy of this script as stage 2 at the next logon, elevated.
    param([string]$RunAs = "$env:USERDOMAIN\$env:USERNAME")
    $resumeArgs = "-Resume -Target $Target -Mode $Mode"
    $file = if (Test-Path $ScriptCopy) { $ScriptCopy } else { $PSCommandPath }
    if (-not $file) {
        Write-Warning "No script file on disk (looks like an 'irm | iex' run) - cannot auto-resume. Reboot, then run the downloaded script with $resumeArgs."
        return $false
    }
    try {
        $action    = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -File `"$file`" $resumeArgs"
        $trigger   = New-ScheduledTaskTrigger -AtLogOn -User $RunAs
        $principal = New-ScheduledTaskPrincipal -UserId $RunAs -LogonType Interactive -RunLevel Highest
        # A VM can report "on battery"; no time limit so it can wait at the sysprep prompt.
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $ResumeTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
        return $true
    } catch {
        Write-Warning "Could not register the stage-2 resume task: $($_.Exception.Message)"
        return $false
    }
}

function Set-TemplateAutoLogon {
    # TEMPORARY one-shot auto-logon so stage 2 starts with nobody at the console.
    # Scrubbed by Clear-TemplateAutoLogon at the very start of stage 2.
    # Winlogon's DefaultPassword only takes plain text, hence the suppressions.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingUsernameAndPasswordParams', '', Justification = 'Winlogon auto-logon needs the plain-text password')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', '', Justification = 'Winlogon auto-logon needs the plain-text password')]
    param([string]$User, [string]$PlainPassword)
    Set-ItemProperty -Path $WinlogonKey -Name AutoAdminLogon    -Value '1'
    Set-ItemProperty -Path $WinlogonKey -Name DefaultUserName   -Value $User
    Set-ItemProperty -Path $WinlogonKey -Name DefaultDomainName -Value $env:COMPUTERNAME
    Set-ItemProperty -Path $WinlogonKey -Name DefaultPassword   -Value $PlainPassword
    New-ItemProperty  -Path $WinlogonKey -Name AutoLogonCount -Value 1 -PropertyType DWord -Force | Out-Null
}

function Clear-TemplateAutoLogon {
    Set-ItemProperty    -Path $WinlogonKey -Name AutoAdminLogon -Value '0' -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $WinlogonKey -Name DefaultPassword -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $WinlogonKey -Name AutoLogonCount  -ErrorAction SilentlyContinue
}

function Read-InPlaceComputerName {
    # NetBIOS rules: 1-15 letters, digits or hyphens, not all digits, no leading/trailing hyphen.
    while ($true) {
        $n = (Read-Host "  Computer name for this machine (blank = keep '$env:COMPUTERNAME')").Trim()
        if (-not $n) { return $null }
        if ($n -match '^(?![0-9]+$)(?!-)[A-Za-z0-9-]{1,15}(?<!-)$') { return $n }
        Microsoft.PowerShell.Utility\Write-Warning "'$n' is not a valid computer name: 1-15 letters, digits or hyphens, not all digits, not starting or ending with a hyphen."
    }
}

function Read-ConfirmedPassword {
    param([string]$Prompt)
    do {
        $a = Read-Host -AsSecureString "  $Prompt"
        $b = Read-Host -AsSecureString '  Confirm password'
        $p1 = [System.Net.NetworkCredential]::new('', $a).Password
        $p2 = [System.Net.NetworkCredential]::new('', $b).Password
        if ($p1 -ne $p2) { Microsoft.PowerShell.Utility\Write-Warning "Passwords didn't match - try again." }
    } while ($p1 -ne $p2)
    $p1 = $null; $p2 = $null
    return $a
}

function Test-IPv4 {
    param([string]$Value)
    $ip = $null
    return ($Value -match '^\d{1,3}(\.\d{1,3}){3}$') -and [System.Net.IPAddress]::TryParse($Value, [ref]$ip)
}

function ConvertTo-SubnetMask {
    param([int]$Prefix)
    $bits = ([uint32]::MaxValue -shl (32 - $Prefix)) -band [uint32]::MaxValue
    if ($Prefix -eq 0) { $bits = 0 }
    return (([BitConverter]::GetBytes([uint32]$bits))[3..0] -join '.')
}

function ConvertTo-PrefixLength {
    # Accepts 255.255.255.0, /24 or 24. Returns $null if it isn't a valid mask.
    param([string]$Value)
    $v = $Value.Trim().TrimStart('/')
    if ($v -match '^\d{1,2}$' -and [int]$v -ge 1 -and [int]$v -le 32) { return [int]$v }
    if (-not (Test-IPv4 $v)) { return $null }
    $bin = ($v.Split('.') | ForEach-Object { [Convert]::ToString([int]$_, 2).PadLeft(8, '0') }) -join ''
    if ($bin -notmatch '^1+0*$') { return $null }   # must be contiguous ones then zeros
    return ($bin.ToCharArray() | Where-Object { $_ -eq '1' }).Count
}

function Get-IPv4Network {
    param([string]$IP, [int]$Prefix)
    $b = ([System.Net.IPAddress]::Parse($IP)).GetAddressBytes(); [array]::Reverse($b)
    $mask = if ($Prefix -eq 0) { [uint32]0 } else { ([uint32]::MaxValue -shl (32 - $Prefix)) -band [uint32]::MaxValue }
    return ([BitConverter]::ToUInt32($b, 0) -band $mask)
}

function Read-IPv4 {
    # [current] is the default: Enter keeps it. Type just the last octet (e.g. 20)
    # to keep the first three and change only the last one, or type a full address.
    param([string]$Prompt, [string]$Default, [switch]$AllowBlank)
    while ($true) {
        $a = (Read-Host "  $Prompt [$(if ($Default) { $Default } else { 'none' })]").Trim()
        if (-not $a) {
            if ($Default) { return $Default }
            if ($AllowBlank) { return '' }
        } elseif ($a -match '^\.?(\d{1,3})$' -and $Default) {
            $candidate = ($Default.Split('.')[0..2] -join '.') + '.' + $Matches[1]
            if (Test-IPv4 $candidate) { return $candidate }
        } elseif (Test-IPv4 $a) {
            return $a
        }
        Microsoft.PowerShell.Utility\Write-Warning "'$a' isn't a valid IPv4 address. Enter a full address (e.g. 10.0.1.20), just the last number (e.g. 20), or press Enter to keep the default."
    }
}

function Read-NetworkSettings {
    # Static IPv4 for an in-place build. Every prompt shows the CURRENT value as
    # the default, so Enter keeps it; for the IP and gateway you can type just
    # the last octet. Applied in stage 2, just before the domain join (so the
    # build's downloads aren't interrupted, and the join uses the new DNS).
    param([bool]$DefaultYes)
    Write-Host '== Network - static IP (applied in stage 2, before the domain join) ==' -ForegroundColor Cyan
    $nics = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.HardwareInterface } | Sort-Object ifIndex)
    if (-not $nics) {
        Write-Warning '  No connected network adapter found - static IP not set. Set it by hand.'
        return $null
    }
    $q = if ($DefaultYes) { '  Set a static IP address? (Y/n)' } else { '  Set a static IP address? (y/N)' }
    $ans = Read-Host $q
    $yes = if ($DefaultYes) { $ans -notmatch '^[Nn]' } else { $ans -match '^[Yy]' }
    if (-not $yes) {
        Add-TicketNote 'Network: left as it is (no static IP requested).'
        return $null
    }

    $nic = $nics[0]
    if ($nics.Count -gt 1) {
        for ($i = 0; $i -lt $nics.Count; $i++) {
            $ipNow = (Get-NetIPAddress -InterfaceIndex $nics[$i].ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -notlike '169.254.*' | Select-Object -First 1).IPAddress
            Write-Host ("  [{0}] {1} - {2} - {3}" -f ($i + 1), $nics[$i].Name, $nics[$i].InterfaceDescription, $(if ($ipNow) { $ipNow } else { 'no IPv4' }))
        }
        $pick = Read-Choice "  Which adapter? 1-$($nics.Count) (Enter = 1)" (1..$nics.Count | ForEach-Object { "$_" }) '1'
        $nic = $nics[[int]$pick - 1]
    }

    $curIp    = Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -notlike '169.254.*' | Select-Object -First 1
    $curGw    = (Get-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1).NextHop
    $curDns   = @((Get-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
    $wasDhcp  = "$((Get-NetIPInterface -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).Dhcp)" -eq 'Enabled'
    $curMask  = if ($curIp) { ConvertTo-SubnetMask $curIp.PrefixLength } else { '255.255.255.0' }
    Write-Host ("  Adapter: {0} ({1})  -  now: {2} {3}, mask {4}, gateway {5}, DNS {6}" -f $nic.Name, $nic.MacAddress, $(if ($curIp) { $curIp.IPAddress } else { 'no IPv4' }), $(if ($wasDhcp) { '(DHCP)' } else { '(static)' }), $curMask, $(if ($curGw) { $curGw } else { 'none' }), $(if ($curDns) { $curDns -join ', ' } else { 'none' })) -ForegroundColor DarkGray
    Write-Host '  Press Enter to keep a value shown in [brackets]. For the IP and gateway you can type just the last number.' -ForegroundColor DarkGray

    while ($true) {
        $ip = Read-IPv4 'IP address' $(if ($curIp) { $curIp.IPAddress } else { '' })
        $prefix = $null
        while ($null -eq $prefix) {
            $m = (Read-Host "  Subnet mask [$curMask]").Trim()
            if (-not $m) { $m = $curMask }
            $prefix = ConvertTo-PrefixLength $m
            if ($null -eq $prefix) { Microsoft.PowerShell.Utility\Write-Warning "'$m' isn't a valid subnet mask - e.g. 255.255.255.0 or /24." }
        }
        # Gateway default: the current one, else .1 on the new IP's subnet.
        $gwDefault = if ($curGw) { $curGw } else { ($ip.Split('.')[0..2] -join '.') + '.1' }
        $gw = Read-IPv4 'Default gateway' $gwDefault -AllowBlank
        $dnsIn = (Read-Host "  DNS servers, comma-separated [$(if ($curDns) { $curDns -join ', ' } else { 'none' })]").Trim()
        $dns = if ($dnsIn) { @($dnsIn -split '[,; ]+' | Where-Object { $_ }) } else { $curDns }
        $bad = @($dns | Where-Object { -not (Test-IPv4 $_) })
        if ($bad) { Microsoft.PowerShell.Utility\Write-Warning "Not valid DNS server address(es): $($bad -join ', ') - let's go again."; continue }
        if (-not $dns) { Microsoft.PowerShell.Utility\Write-Warning 'At least one DNS server is needed (for a domain join, your domain controllers).'; continue }

        $problems = @()
        if ($gw -and (Get-IPv4Network $ip $prefix) -ne (Get-IPv4Network $gw $prefix)) { $problems += "gateway $gw is not in the same subnet as $ip/$prefix" }
        if ((-not $curIp -or $ip -ne $curIp.IPAddress) -and (Test-Connection -ComputerName $ip -Count 1 -Quiet -ErrorAction SilentlyContinue)) { $problems += "something already answers on $ip (address in use?)" }
        Write-Host ("`n  New settings: {0} / {1} ({2}), gateway {3}, DNS {4}" -f $ip, (ConvertTo-SubnetMask $prefix), "/$prefix", $(if ($gw) { $gw } else { 'none' }), ($dns -join ', ')) -ForegroundColor Green
        $problems | ForEach-Object { Microsoft.PowerShell.Utility\Write-Warning "  Check: $_" }
        $ok = Read-Host '  Use these settings? (Y/n, or r to re-enter)'
        if ($ok -match '^[Rr]') { continue }
        if ($ok -match '^[Nn]') { Add-TicketNote 'Network: static IP cancelled - left as it is.'; return $null }
        $problems | ForEach-Object { Add-TicketNote "WARNING: network check - $_ (accepted by engineer)." }
        break
    }
    Add-TicketNote ("Network: static IP to be set in stage 2 on '{0}' - {1}/{2} (mask {3}), gateway {4}, DNS {5} (was {6}{7})." -f $nic.Name, $ip, $prefix, (ConvertTo-SubnetMask $prefix), $(if ($gw) { $gw } else { 'none' }), ($dns -join ', '), $(if ($curIp) { $curIp.IPAddress } else { 'no IPv4' }), $(if ($wasDhcp) { ' via DHCP' } else { ' static' }))
    return @{ Mac = $nic.MacAddress; Alias = $nic.Name; IP = $ip; Prefix = [int]$prefix; Gateway = $gw; Dns = [string[]]$dns }
}

function Set-StaticIPv4 {
    # Stage 2: apply the saved static IPv4. Finds the adapter by MAC address. If
    # the new address can't be applied, puts the adapter back on DHCP so the
    # machine isn't left with no IP at all.
    param($Net)
    Write-Host "== Setting static IP $($Net.IP)/$($Net.Prefix) ==" -ForegroundColor Cyan
    $nic = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object MacAddress -eq $Net.Mac | Select-Object -First 1
    if (-not $nic) { Write-Warning "  Adapter $($Net.Alias) ($($Net.Mac)) not found - static IP NOT set; set it by hand."; return }
    $if = $nic.ifIndex
    try {
        Set-NetIPInterface -InterfaceIndex $if -AddressFamily IPv4 -Dhcp Disabled -ErrorAction Stop
        Get-NetIPAddress -InterfaceIndex $if -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
        Get-NetRoute -InterfaceIndex $if -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
        $p = @{ InterfaceIndex = $if; AddressFamily = 'IPv4'; IPAddress = $Net.IP; PrefixLength = $Net.Prefix; ErrorAction = 'Stop' }
        if ($Net.Gateway) { $p.DefaultGateway = $Net.Gateway }
        New-NetIPAddress @p | Out-Null
        Set-DnsClientServerAddress -InterfaceIndex $if -ServerAddresses $Net.Dns -ErrorAction Stop
        Start-Sleep -Seconds 5
        $gwOk = if ($Net.Gateway) { Test-Connection -ComputerName $Net.Gateway -Count 2 -Quiet -ErrorAction SilentlyContinue } else { $true }
        Write-Host "  $($nic.Name): $($Net.IP)/$($Net.Prefix), gateway $($Net.Gateway), DNS $($Net.Dns -join ', ')." -ForegroundColor Green
        Add-TicketNote ("Static IP set on '{0}': {1}/{2}, gateway {3}, DNS {4}.{5}" -f $nic.Name, $Net.IP, $Net.Prefix, $(if ($Net.Gateway) { $Net.Gateway } else { 'none' }), ($Net.Dns -join ', '), $(if ($gwOk) { ' Gateway reachable.' } else { '' }))
        if (-not $gwOk) { Write-Warning "  Gateway $($Net.Gateway) isn't answering ping - check the IP settings (some gateways block ping)." }
    } catch {
        Write-Warning "  Static IP FAILED - $($_.Exception.Message.Trim()). Putting $($nic.Name) back on DHCP; set the IP by hand."
        Set-NetIPInterface -InterfaceIndex $if -AddressFamily IPv4 -Dhcp Enabled -ErrorAction SilentlyContinue
        Set-DnsClientServerAddress -InterfaceIndex $if -ResetServerAddresses -ErrorAction SilentlyContinue
    }
}

function Invoke-InPlaceRenameJoin {
    # In-place stage 2: rename, then join under the new name. Done at the END of
    # stage 2 so a join can't break the stage hand-off. Returns $true when a
    # reboot is needed. A failure warns and carries on.
    # The rename is done locally first and the join then uses -Options
    # JoinWithNewName, so AD creates the account with the new name in one call.
    # (Add-Computer -NewName joins under the old name, then renames the AD
    # account straight away, which can fail with "The directory service is
    # busy" while the new account is still being written.)
    param($State)
    $newName = $State.ComputerName
    if ($newName -and $newName -ieq $env:COMPUTERNAME) { $newName = $null }
    $renamed = $false
    if ($newName) {
        Write-Host "== Renaming this machine to $newName ==" -ForegroundColor Cyan
        try {
            Rename-Computer -NewName $newName -Force -WarningAction SilentlyContinue -ErrorAction Stop
            $renamed = $true
            Write-Host "  renamed to $newName - takes effect at the reboot." -ForegroundColor Green
            Add-TicketNote "Renamed to $newName - takes effect at the reboot."
        } catch {
            Write-Warning "  rename FAILED: $($_.Exception.Message.Trim()) - rename it by hand."
        }
    }
    if ($State.DomainName) {
        Write-Host "== Joining $($State.DomainName)$(if ($renamed) { " as $newName" }) ==" -ForegroundColor Cyan
        $params = @{ DomainName = $State.DomainName; Credential = $State.Credential; Force = $true; WarningAction = 'SilentlyContinue'; ErrorAction = 'Stop' }
        if ($renamed)      { $params.Options = 'JoinWithNewName' }
        if ($State.OUPath) { $params.OUPath  = $State.OUPath }
        for ($i = 1; $i -le 3; $i++) {
            try {
                Add-Computer @params
                Write-Host "  joined $($State.DomainName)$(if ($renamed) { " as $newName" }) - takes effect at the reboot." -ForegroundColor Green
                Add-TicketNote "Joined domain $($State.DomainName)$(if ($State.OUPath) { " (OU: $($State.OUPath))" })$(if ($renamed) { " as $newName" }) - takes effect at the reboot."
                return $true
            } catch {
                $msg = $_.Exception.Message.Trim()
                $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
                if ($cs -and $cs.PartOfDomain -and $cs.Domain -ieq $State.DomainName) {
                    # The join went through even though the call reported an error.
                    Microsoft.PowerShell.Utility\Write-Warning "  join attempt $i reported: $msg"
                    Write-Host "  this machine is joined to $($State.DomainName) - takes effect at the reboot. Check its name in AD after the reboot." -ForegroundColor Yellow
                    Add-TicketNote "Joined domain $($State.DomainName), but the join reported: $msg - check the computer name in AD after the reboot."
                    return $true
                }
                Add-TicketNote "WARNING: join attempt $i failed: $msg"
                if ($i -lt 3) {
                    Microsoft.PowerShell.Utility\Write-Warning "  join attempt $i failed: $msg - retrying in 15 seconds..."
                    Start-Sleep -Seconds 15
                } else {
                    Write-Warning "  domain join FAILED: $msg - the build is complete; join this machine to $($State.DomainName) by hand."
                }
            }
        }
    }
    return $renamed
}

function Install-WebRtcRedirector {
    # Teams media optimisation for AVD/W365 sessions (inert on plain RDS). Runs
    # in stage 2: on a fresh build its service can't start until after the
    # stage-1 reboot (MSI error 1920, rolled back). Optional - warns on failure.
    Write-Host '== Installing Remote Desktop WebRTC Redirector ==' -ForegroundColor Cyan
    if (Test-InstalledProduct -NameLike 'Remote Desktop WebRTC Redirector Service*') {
        Write-Host '  already installed - skipping.' -ForegroundColor Green
        Add-TicketNote 'Remote Desktop WebRTC Redirector - already installed.'
        return
    }
    try {
        $rtc = "$Work\webrtc.msi"
        Invoke-WebRequest -Uri 'https://aka.ms/msrdcwebrtcsvc/msi' -OutFile $rtc
        $code = Start-ProcessWithHeartbeat -FilePath msiexec -ArgumentList "/i `"$rtc`" /qn /norestart" -Label 'WebRTC Redirector install'
        Write-InstallResult -ExitCode $code -Label 'Remote Desktop WebRTC Redirector install'
        Remove-Item $rtc -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Warning "WebRTC Redirector install failed - $($_.Exception.Message). Install it manually if these hosts need Teams media optimisation."
    }
}

function Show-OutstandingReminders {
    # What's left for the engineer, on screen and in the ticket notes.
    param([string]$Heading)
    $items = @()
    if ($RemovesDefender) {
        $items += $(if ($SysprepPrep -or $DeployBase) {
            "Windows Defender was removed, so the image has no AV. Don't install SentinelOne in the image (every clone would share its agent ID): deploy it from Datto RMM on each clone straight after deployment. If the customer's Datto site isn't set up to deploy SentinelOne, ask the security team to set it up."
        } else {
            "Deploy SentinelOne from Datto RMM now - Windows Defender was removed, so there is NO AV until then. If the customer's Datto site isn't set up to deploy SentinelOne, ask the security team to set it up."
        })
    }
    if ($InstallsOffice)  { $items += 'Verify Office and Teams launch.' }
    if (-not $items) { return }
    Write-Host "`n*** $Heading ***" -ForegroundColor Yellow
    $items | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    Add-TicketNote ("Outstanding: {0}" -f ($items -join ' '))
}

function Test-BitLockerDecrypted {
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        $blv = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
        if ($blv -and $blv.VolumeStatus -ne 'FullyDecrypted') {
            Write-Warning "C: is not fully decrypted ($($blv.VolumeStatus)) - sysprep will refuse it. Resolve before generalising."
            return
        }
    }
    Write-Host '  C: fully decrypted (or BitLocker not present).' -ForegroundColor Green
    Add-TicketNote 'BitLocker check before sysprep - C: not encrypted.'
}

function Invoke-SysprepPrompt {
    # End of a gold-image build ([G] stage 2, or [S]). Closes the run either way.
    param([string]$RerunHint)
    Test-BitLockerDecrypted
    $agents = @(Get-ImageAgents)
    if ($agents) {
        Write-Warning ("Installed in the image: {0}. Sysprep doesn't reset their IDs, so every clone would share them - uninstall them (or follow the vendor's golden-image steps) before you answer yes, and install them on each clone instead." -f ($agents -join ', '))
    }
    Show-OutstandingReminders -Heading 'BEFORE YOU SYSPREP'
    Write-Host '  (You can do those in another window - this prompt will wait.)' -ForegroundColor DarkGray

    # Show the notes now, while they can still be copied: the notes file is
    # deleted when sysprep starts, so it isn't copied into every clone.
    Show-TicketNotes
    Write-Host "  Copy the ticket notes above into the ticket NOW - $TicketNotesFile is deleted when sysprep starts, so it isn't copied into every clone." -ForegroundColor Yellow

    Write-Host "`nReady to generalise. This will run:" -ForegroundColor Green
    Write-Host '  C:\Windows\System32\Sysprep\sysprep.exe /oobe /generalize /shutdown /unattend:C:\Windows\Panther\unattend.xml' -ForegroundColor Green
    if ((Read-Host 'Run sysprep /generalize /shutdown now? (y/N)') -match '^[Yy]') {
        Write-Host '  syspreping - the VM shuts down when done. Snapshot/clone the template after it powers off.' -ForegroundColor Cyan
        Remove-Item -LiteralPath $BaseDoneFile -Force -ErrorAction SilentlyContinue
        try { Stop-Transcript | Out-Null } catch { }
        Remove-Item -LiteralPath $TicketNotesFile -Force -ErrorAction SilentlyContinue
        & C:\Windows\System32\Sysprep\sysprep.exe /oobe /generalize /shutdown /unattend:C:\Windows\Panther\unattend.xml
        return
    }
    Write-Host "  Skipped. When ready, sysprep manually with the command above, or $RerunHint." -ForegroundColor Yellow
    Write-Host "  REMINDER: delete $TicketNotesFile before you sysprep by hand (copy it into the ticket first), or it is copied into every clone." -ForegroundColor Yellow
    Add-TicketNote 'Sysprep NOT run (declined at the prompt) - template not yet generalised. Delete TicketNotes.txt before syspreping by hand.'
    try { Stop-Transcript | Out-Null } catch { }
}

# =====================================================================
# What is being built, and how - derived flags used by every step below
# =====================================================================

function Initialize-BuildFlags {
    $script:IsW11             = $Target -eq 'W11'
    $script:IsRDSH            = $Target -eq 'RDSH'
    $script:IsServerOS        = $Target -in 'RDSH', 'Server'
    $script:DeployDesktop     = $Mode -eq 'Desktop'
    $script:DeployInPlace     = $Mode -in 'InPlace', 'Desktop'
    $script:DeployBase        = $Mode -eq 'Base'
    $script:DeploySysprepOnly = $Mode -eq 'Sysprep'
    $script:DeployGold        = $Mode -eq 'Gold'
    $script:SysprepPrep       = $DeployGold -or $DeploySysprepOnly          # appx sweep, BitLocker decrypt, unattend.xml
    $script:UsesVdiApps       = ($IsW11 -and -not $DeployDesktop) -or $IsRDSH   # SCL, Teams VDI flag, FSLogix, WebRTC
    $script:InstallsOffice    = $IsW11 -or $IsRDSH
    $script:RemovesDefender   = $IsServerOS
    $script:TuningProfile     = if ($DeployDesktop) { 'Desktop' } elseif ($Target -eq 'Server') { 'Server' } else { 'VDI' }
    $script:TargetLabel       = switch ($Target) {
        'W11'    { if ($DeployDesktop) { 'Windows 11 physical PC' } else { 'Windows 11 virtual desktop' } }
        'RDSH'   { 'Windows Server 2025 RD Session Host' }
        'Server' { 'Windows Server 2025 member/app/file server' }
    }
    $script:ModeLabel         = switch ($Mode) {
        'Gold' { 'Gold image [G]' } 'InPlace' { 'In place [I]' } 'Desktop' { 'Desktop [D]' }
        'Base' { 'Base install [B]' } 'Sysprep' { 'Sysprep prep [S]' }
    }
    $script:NamePrefixExample = switch ($Target) { 'W11' { 'XXX-VDI' } 'RDSH' { 'XXX-RDS' } default { 'XXX-SRV' } }
}

# =====================================================================
# Start: transcript + trap
# =====================================================================
$LogFile = Join-Path $LogDir ("Prep-Windows_{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Start-Transcript -Path $LogFile -Append | Out-Null
trap {
    # Record the failure in the ticket notes, show them, close the log, stop.
    try { Add-TicketNote "FAILED - script stopped at an error: $($_.Exception.Message.Trim()) (full detail in $LogFile)"; Complete-Run } catch { }
    break
}
Write-Host "Logging this run to $LogFile" -ForegroundColor DarkGray
Write-Host ("Prep-Windows.ps1  v{0}" -f $ScriptVersion) -ForegroundColor Cyan

# =====================================================================
# STAGE 2 (-Resume) - after the stage-1 reboot, started by the one-time task
# =====================================================================
if ($Resume) {
    # A manual -Resume without -Target/-Mode takes them from the stage-1 hand-off.
    $state = $null
    if (Test-Path $StateFile) {
        try { $state = Import-Clixml -Path $StateFile }
        catch { Microsoft.PowerShell.Utility\Write-Warning "Couldn't read $StateFile - $($_.Exception.Message.Trim())" }
    }
    if (-not $Target -and $state) { $Target = $state.Target }
    if (-not $Mode   -and $state) { $Mode   = $state.Mode }
    if (-not $Target -or -not $Mode) {
        Write-Host 'Stage 2 needs -Target and -Mode (no saved build state found), e.g. -Resume -Target RDSH -Mode Base' -ForegroundColor Red
        try { Stop-Transcript | Out-Null } catch { }
        return
    }
    if ($state -and $state.JoinPasswordProtected) {
        try {
            $sec = ConvertTo-SecureString (Unprotect-MachineSecret $state.JoinPasswordProtected) -AsPlainText -Force
            $state.Credential = New-Object System.Management.Automation.PSCredential($state.JoinUser, $sec)
        } catch { Microsoft.PowerShell.Utility\Write-Warning "Couldn't read the saved domain-join password - $($_.Exception.Message.Trim())" }
    }
    Initialize-BuildFlags
    Start-TicketNotes "$TargetLabel - $ModeLabel - stage 2 (after reboot)"

    Unregister-ScheduledTask -TaskName $ResumeTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Clear-TemplateAutoLogon
    Add-TicketNote 'Stage 1 reboot done; stage-2 resume task and temporary auto-logon removed.'
    Write-Host "== Stage 2: $TargetLabel - $ModeLabel ==" -ForegroundColor Cyan

    if ($UsesVdiApps) { Install-WebRtcRedirector }

    if ($DeployInPlace) {
        Show-OutstandingReminders -Heading 'BEFORE THIS MACHINE GOES INTO SERVICE'
        if ($DeployDesktop) {
            # BitLocker is left to Intune/GPO (which also back up the key) - report only.
            $blv = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
            $blText = if ($blv -and $blv.VolumeStatus -eq 'FullyEncrypted' -and "$($blv.ProtectionStatus)" -eq 'On') { 'encrypted and protected - check the recovery key is backed up to AD/Entra' }
                      elseif ($blv -and $blv.VolumeStatus -eq 'FullyEncrypted') { 'encrypted but protection OFF (waiting for a key backup) - make sure Intune/GPO turns it on and backs the key up' }
                      else { "NOT encrypted ($(if ($blv) { $blv.VolumeStatus } else { 'BitLocker not available' })) - make sure Intune/GPO turns it on and backs the key up" }
            Write-Host "  - C: is $blText." -ForegroundColor Yellow
            Add-TicketNote "BitLocker (left to Intune/GPO): C: is $blText."
        }
        $needReboot = $false
        if ($state -and $state.Network) { Set-StaticIPv4 -Net $state.Network }
        if ($state) { $needReboot = Invoke-InPlaceRenameJoin -State $state }
        Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
        if ($needReboot) {
            if ((Read-Host "`nReboot now to finish the rename/domain join? (Y/n)") -notmatch '^[Nn]') {
                Add-TicketNote 'Build complete - rebooted to finish the rename/domain join.'
                Complete-Run
                Restart-Computer -Force
                return
            }
            Write-Host '  Skipped. Reboot when ready - the new name/domain takes effect then.' -ForegroundColor Yellow
            Add-TicketNote 'Build complete - reboot still needed for the rename/domain join to take effect.'
        } else {
            Write-Host "`nBuild complete - no rename or domain join to finish, no reboot needed." -ForegroundColor Green
            Add-TicketNote 'Build complete - no rename or domain join requested.'
        }
        Complete-Run
        return
    }

    if ($DeployBase) {
        Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
        # [S] checks for this, and offers this admin's name as its default.
        Set-Content -LiteralPath $BaseDoneFile -Value "AdminUser=$env:USERNAME" -Encoding ASCII
        Write-Host "`nBase install complete - server left in a workgroup, not sysprepped." -ForegroundColor Green
        Show-OutstandingReminders -Heading 'NEXT'
        Write-Host "  - Customise, snapshot, UAT, revert; don't domain-join it if it will be sysprepped." -ForegroundColor Yellow
        Write-Host "  - Then template and sysprep:  & $ScriptCopy -Target $Target -Mode Sysprep" -ForegroundColor Yellow
        Add-TicketNote "Base install complete - left in a workgroup, not sysprepped, ready for customisation. Next: customise, then run -Target $Target -Mode Sysprep [S]."
        Complete-Run
        return
    }

    # Gold image
    Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
    # Signed in as the built-in Administrator for stage 1, its profile would be
    # copied into every clone. The account is disabled by now, so remove it.
    $bp = Get-CimInstance Win32_UserProfile | Where-Object { $_.SID -like 'S-1-5-*-500' -and -not $_.Loaded }
    $ba = Get-LocalUser | Where-Object { $_.SID.Value -like 'S-1-5-*-500' }
    if ($bp -and $ba -and -not $ba.Enabled) {
        try {
            $bp | Remove-CimInstance -ErrorAction Stop
            Write-Host "  built-in Administrator's profile ($($bp.LocalPath)) removed from the template." -ForegroundColor Green
            Add-TicketNote "Built-in Administrator's profile ($($bp.LocalPath)) removed from the template."
        } catch { Write-Warning "Could not remove the built-in Administrator's profile ($($bp.LocalPath)) - $($_.Exception.Message.Trim()). Delete it before sysprep." }
    }
    # defaultuser0 is a temporary account Windows setup sometimes leaves behind.
    $du = Get-LocalUser -Name 'defaultuser0' -ErrorAction SilentlyContinue
    $dp = Get-CimInstance Win32_UserProfile | Where-Object { $_.LocalPath -like '*\defaultuser0' -and -not $_.Loaded }
    if ($du -or $dp) {
        try {
            if ($dp) { $dp | Remove-CimInstance -ErrorAction Stop }
            if ($du) { Remove-LocalUser -Name 'defaultuser0' -ErrorAction Stop }
            Write-Host '  leftover Windows setup account defaultuser0 removed from the template.' -ForegroundColor Green
            Add-TicketNote "Leftover Windows setup account defaultuser0$(if ($dp) { ' and its profile' }) removed from the template."
        } catch { Write-Warning "Could not remove defaultuser0 - $($_.Exception.Message.Trim()). Delete its profile before sysprep." }
    }
    Invoke-AppxSweep   # the reboot can let the Store re-provision packages
    Invoke-SysprepPrompt -RerunHint "re-run this script with -Resume -Target $Target -Mode Gold"
    return
}

# =====================================================================
# What and how - the two questions (skipped by -Target / -Mode)
# =====================================================================
Write-Host '  checking this machine...' -ForegroundColor DarkGray
$os = Get-CimInstance Win32_OperatingSystem
# The RDSH role check (Get-WindowsFeature) is done later, only when it's needed:
# it can take minutes - or wait indefinitely - while Windows servicing is busy
# (Windows Update installing, or a feature change waiting for a reboot).
$rdsRole = $false

if (-not $Target) {
    $default = if ($os.ProductType -eq 1) { '1' } else { '3' }
    Write-Host "`n== 1 of 2: WHAT is this machine?   (this OS: $($os.Caption)) ==" -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  NEW BUILD - start from a fresh Windows install:' -ForegroundColor White
    Write-Host '  [1] Windows 11 desktop - a virtual desktop (VDI) or a physical PC/laptop'
    Write-Host '        installs: Office, Teams (+ FSLogix on virtual desktops)   Defender: kept' -ForegroundColor DarkGray
    Write-Host '  [2] Windows Server 2025 - Remote Desktop Session Host (users log on to it)'
    Write-Host '        installs: RDSH role, Office, Teams, FSLogix               Defender: REMOVED' -ForegroundColor DarkGray
    Write-Host '  [3] Windows Server 2025 - any other server (file, app, print, FSLogix profile share...)'
    Write-Host '        installs: no apps - hardening, UK settings and tuning only Defender: REMOVED' -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '  ALREADY IN SERVICE - no reinstall:' -ForegroundColor White
    Write-Host '  [4] Existing machine (Windows 11, RDSH or server) - check/apply the hardening only'
    Write-Host '        installs: nothing; never restarts; asks before each risky change' -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '  (Not for domain controllers, Hyper-V hosts or cluster nodes.)' -ForegroundColor DarkGray
    $Target = switch (Read-Choice "  Choose 1-4 (Enter = $default)" @('1', '2', '3', '4') $default) {
        '1' { 'W11' } '2' { 'RDSH' } '3' { 'Server' } '4' { 'Existing' }
    }
}

$validModes = switch ($Target) {
    'W11'      { 'Gold', 'InPlace', 'Desktop', 'Base', 'Sysprep' }
    'Existing' { 'Check', 'Apply' }
    default    { 'Gold', 'InPlace', 'Base', 'Sysprep' }
}
if ($Mode -and $Mode -notin $validModes) {
    Write-Host "Mode '$Mode' isn't valid for target '$Target'. Valid: $($validModes -join ', ')." -ForegroundColor Red
    try { Stop-Transcript | Out-Null } catch { }
    return
}

if (-not $Mode) {
    if ($Target -eq 'Existing') {
        Write-Host "`n== 2 of 2: Check or apply? ==" -ForegroundColor Cyan
        Write-Host '  [C] Check - READ-ONLY. Lists what differs from the Arc baseline. Changes nothing. (Enter)'
        Write-Host '  [A] Apply - shows the same list, asks before each group of changes, then applies them.'
        Write-Host '        Never restarts - anything needing a restart is listed for a maintenance window.' -ForegroundColor DarkGray
        Write-Host '  Run Check first, get the change approved, then run Apply.' -ForegroundColor DarkGray
        $Mode = switch (Read-Choice '  Choose C or A (Enter = C)' @('C', 'A') 'C') { 'C' { 'Check' } 'A' { 'Apply' } }
    } else {
        $what = switch ($Target) { 'W11' { 'Windows 11 desktop' } 'RDSH' { 'RD Session Host' } default { 'server' } }
        Write-Host "`n== 2 of 2: HOW will this $what be used? ==" -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  ONE MACHINE, going straight into service:' -ForegroundColor White
        Write-Host '  [I] In place   - build THIS machine as the finished one. Renames it and joins the domain'
        Write-Host '                   at the end. No sysprep.' -ForegroundColor DarkGray
        if ($Target -eq 'W11') {
            Write-Host '  [D] Desktop    - as [I], but for a PHYSICAL PC or laptop: no virtual-desktop settings,'
            Write-Host '                   normal Office activation, Remote Desktop off.' -ForegroundColor DarkGray
        }
        Write-Host ''
        Write-Host '  A TEMPLATE, to clone into many machines:' -ForegroundColor White
        Write-Host '  [G] Gold image - build it and sysprep it in one go. Each clone renames itself and joins'
        Write-Host '                   the domain at first boot. (Enter)' -ForegroundColor DarkGray
        Write-Host '  [B] Base install - step 1 of 2: build it but DON''T sysprep, so you can add your own'
        Write-Host '                   apps and settings and test (UAT) first. Leaves it in a workgroup.' -ForegroundColor DarkGray
        Write-Host '  [S] Sysprep prep - step 2 of 2: run on the customised [B] machine when you''re done.'
        Write-Host '                   Installs nothing; asks the clone naming/domain questions and sysprepps.' -ForegroundColor DarkGray
        $letters = if ($Target -eq 'W11') { @('I', 'D', 'G', 'B', 'S') } else { @('I', 'G', 'B', 'S') }
        $Mode = switch (Read-Choice "  Choose $($letters -join ', ') (Enter = G)" $letters 'G') {
            'G' { 'Gold' } 'I' { 'InPlace' } 'D' { 'Desktop' } 'B' { 'Base' } 'S' { 'Sysprep' }
        }
    }
}


# =====================================================================
# EXISTING MACHINE - Lite check / apply, then done
# =====================================================================
if ($Target -eq 'Existing') {
    Invoke-Lite -Phase $Mode
    Complete-Run
    return
}

# =====================================================================
# BUILD - sanity checks
# =====================================================================
Initialize-BuildFlags
if ($IsRDSH) {
    Write-Host '  checking installed roles (Get-WindowsFeature - can take a minute if Windows is busy servicing)...' -ForegroundColor DarkGray
    $rdsRole = [bool](Get-WindowsFeature RDS-RD-Server -ErrorAction SilentlyContinue).Installed
}
if ($os.ProductType -eq 2) {
    Write-Host 'This is a domain controller - the build modes are not for DCs (and a DC must never be sysprepped).' -ForegroundColor Red
    try { Stop-Transcript | Out-Null } catch { }
    return
}
if ($IsW11 -and $os.ProductType -ne 1) {
    Write-Host "Target W11 chosen, but this is $($os.Caption). Choose RDSH or Server." -ForegroundColor Red
    try { Stop-Transcript | Out-Null } catch { }
    return
}
if ($IsServerOS -and $os.ProductType -eq 1) {
    Write-Host "Target $Target chosen, but this is $($os.Caption). Choose W11." -ForegroundColor Red
    try { Stop-Transcript | Out-Null } catch { }
    return
}

# =====================================================================
# Confirm before anything changes - plain list of what this run will do.
# =====================================================================
$plan = [System.Collections.Generic.List[string]]::new()
if ($DeploySysprepOnly) {
    $plan.Add('Installs NOTHING - expects a machine already built with [B]')
    $plan.Add("Re-confirms the standing admin's name and password (needed for the clones); built-in Administrator stays disabled")
    $plan.Add('Asks the domain-join and computer-name questions for the clones')
    $plan.Add('First checks the [B] build was done, no reboot is pending, it is not domain-joined and no SentinelOne/Sophos/Datto RMM agent is installed; offers to delete UAT user profiles')
    $plan.Add('Removes per-user apps that block sysprep, decrypts BitLocker, clears temp files')
    $plan.Add('Writes the sysprep answer file, then ASKS before running sysprep (VM shuts down)')
} else {
    $plan.Add("Creates the standing local admin (asks its name - Enter = $StandingAdminName - and password); disables the built-in Administrator")
    if ($DeployInPlace) { $plan.Add('Asks for this machine''s name, domain and (optionally) a static IP; sets the IP, then renames/joins it at the end') }
    elseif ($DeployGold) { $plan.Add('Asks the domain-join and naming questions for the clones (applied at their first boot)') }
    else { $plan.Add('No domain join or rename - stays in a workgroup ([S] asks later for the clones)') }
    if ($IsRDSH) { $plan.Add('Installs the Remote Desktop Session Host role') }
    $plan.Add('Installs/updates VMware Tools (only if this is a VMware VM)')
    if ($RemovesDefender) { $plan.Add('REMOVES Windows Defender - no antivirus until SentinelOne is deployed from Datto RMM') } else { $plan.Add('Keeps Windows Defender (turns on potentially-unwanted-app blocking and cloud protection)') }
    if ($InstallsOffice) { $plan.Add("Installs Microsoft 365 Apps ($(if ($UsesVdiApps) { 'shared computer licensing' } else { 'normal activation' })) and new Teams") }
    if ($UsesVdiApps) { $plan.Add('Installs the FSLogix agent (not configured) and the Teams WebRTC redirector') }
    $appsDefault = $Target -ne 'Server'
    if ($CommonApps -eq 'Yes' -or ($CommonApps -eq 'Ask' -and $appsDefault)) { $plan.Add("$(if ($CommonApps -eq 'Ask') { 'Asks whether to install' } else { 'Installs' }) 7-Zip and SumatraPDF (winget)") }
    elseif ($CommonApps -eq 'Ask') { $plan.Add('Asks whether to install 7-Zip and SumatraPDF (default no on Server)') }
    if (-not $InstallsOffice -and $CommonApps -ne 'Yes') { $plan.Add('Installs no other applications') }
    if ($IsW11) { $plan.Add('Removes consumer apps (Xbox, Solitaire, News etc.) and Windows suggestions') }
    $plan.Add("UK time zone, formats, keyboard and region$(if ($InstallLanguagePack) { ' + en-GB language pack' }); time sync")
    $plan.Add("Arc security baseline (CE+/ISO 27001)$(if ($DeployDesktop) { '; Remote Desktop left OFF' } else { '; Remote Desktop ON (NLA)' })")
    $plan.Add($(switch ($TuningProfile) { 'VDI' { 'Virtual desktop performance tuning' } 'Server' { 'Server VM performance tuning' } default { 'Privacy/telemetry tasks off only (no power or service changes)' } }))
    if ($DeployGold) { $plan.Add('Template prep: removes per-user apps, decrypts BitLocker, writes the sysprep answer file') }
    $plan.Add('RESTARTS once and logs back in by itself to finish (stage 2)')
    if ($DeployGold) { $plan.Add('Then ASKS before running sysprep (VM shuts down)') }
    if ($DeployBase) { $plan.Add('Then stops - customise/UAT, then run again with [S] to template it') }
}
Write-Host "`n== This run: $TargetLabel - $ModeLabel ==" -ForegroundColor Green
$plan | ForEach-Object { Write-Host "  - $_" }
if ((Read-Host "`n  Go ahead? (Y/n)") -match '^[Nn]') {
    Write-Host '  Stopped - nothing changed.' -ForegroundColor Yellow
    try { Stop-Transcript | Out-Null } catch { }
    return
}

Start-TicketNotes "$TargetLabel - $ModeLabel$(if (-not $DeploySysprepOnly) { ' - stage 1' })"
# A new build of any kind replaces an earlier base install; only [S] reads it.
if (-not $DeploySysprepOnly) { Remove-Item -LiteralPath $BaseDoneFile -Force -ErrorAction SilentlyContinue }

if ($DeploySysprepOnly) {
    # [S] expects a finished [B] VM, out of the domain, with nothing waiting for
    # a reboot and no agent that would give every clone the same identity.
    $issues = @()
    if (-not (Test-Path $BaseDoneFile)) { $issues += "No completed [B] base install found on this VM ($BaseDoneFile is missing). [S] does NOT do the installs or the baseline." }
    if ($IsRDSH -and -not $rdsRole) { $issues += "The RD Session Host role isn't installed - this doesn't look like a [B] base-install VM (the installs and baseline are NOT done by [S])." }
    if ($InstallsOffice -and -not (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue)) { $issues += "Microsoft 365 Apps isn't installed - this doesn't look like a [B] base-install VM." }
    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.PartOfDomain) { $issues += "This VM is joined to $($cs.Domain). Generalising a domain-joined machine isn't supported - leave the domain (back to a workgroup) and reboot first. Delete its computer account in AD afterwards." }
    $rebootWhy = @(Get-PendingReboot)
    if ($rebootWhy) { $issues += "A reboot is pending ($($rebootWhy -join '; ')). Sysprep can fail or capture a half-finished install - reboot, then run [S] again." }
    $agents = @(Get-ImageAgents)
    if ($agents) { $issues += "Installed: $($agents -join ', '). Sysprep doesn't reset their IDs, so every clone would share them - uninstall them (or follow the vendor's golden-image steps) and install them on each clone instead." }
    if ($issues) {
        $issues | ForEach-Object { Write-Warning "  $_" }
        if ((Read-Host '  Continue anyway? (y/N)') -notmatch '^[Yy]') {
            Write-Host '  Stopped - nothing changed.' -ForegroundColor Yellow
            Add-TicketNote 'Stopped at the pre-checks - nothing changed.'
            Complete-Run
            return
        }
    }
    # User profiles left by UAT or customisation are copied into every clone,
    # with any cached Office/Teams sign-in. Offer to delete them (not the
    # account running this, and not one that is signed in).
    $me  = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $uat = @(Get-CimInstance Win32_UserProfile | Where-Object { -not $_.Special -and $_.SID -ne $me })
    if ($uat) {
        Write-Host '  User profiles on this VM besides yours (UAT or customisation):' -ForegroundColor Yellow
        $uat | ForEach-Object { Write-Host ("    {0}{1}" -f $_.LocalPath, $(if ($_.Loaded) { '  (signed in - sign that user out first)' })) }
        Write-Host '  Left here, they are copied into every clone, with any cached Office/Teams sign-in.' -ForegroundColor Yellow
        if ((Read-Host '  Delete these profiles now? (y/N)') -match '^[Yy]') {
            foreach ($prof in $uat) {
                if ($prof.Loaded) { Write-Warning "Profile $($prof.LocalPath) is in use - not deleted. Sign that user out and delete it before sysprep."; continue }
                try {
                    $prof | Remove-CimInstance -ErrorAction Stop
                    Add-TicketNote "UAT/customisation profile deleted: $($prof.LocalPath)."
                } catch { Write-Warning "Could not delete profile $($prof.LocalPath) - $($_.Exception.Message.Trim())" }
            }
        } else {
            Write-Warning ("User profiles left in the template (copied into every clone): {0}" -f (($uat | ForEach-Object { $_.LocalPath }) -join ', '))
        }
    } else {
        Add-TicketNote 'No UAT/customisation user profiles to remove.'
    }
    # If a [B] stage 2 never ran, its task and auto-logon could still be here.
    Unregister-ScheduledTask -TaskName $ResumeTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Clear-TemplateAutoLogon
    Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
    Add-TicketNote 'Cleared any leftover stage-2 resume task / temporary auto-logon.'
}

# =====================================================================
# 0. Standing local admin - CREATES (or updates) the Arc local admin account
#    $StandingAdminName with the password you type, makes it a local
#    administrator, then disables the built-in Administrator (found by SID
#    -500, so renaming it doesn't fool this). You can run the script as any
#    admin, including the built-in Administrator: the current session carries
#    on, and stage 2 logs in automatically as the new account.
# =====================================================================
Write-Host '== Configuring the standing local admin account ==' -ForegroundColor Cyan
$builtin   = Get-LocalUser | Where-Object { $_.SID.Value -like 'S-1-5-*-500' }
# The standing admin's name: -AdminName, else asked (Enter = the default). [S]
# offers the account its [B] run used. A per-customer name (e.g. XXXAdmin) is fine.
$defaultAdmin = $StandingAdminName
# Signed in as a named local admin (e.g. XXXAdmin, the v1.x habit)? Offer that
# account, so Enter keeps it rather than adding a second admin to the image.
$me = [System.Security.Principal.WindowsIdentity]::GetCurrent()
if ($me.Name -like "$env:COMPUTERNAME\*" -and $me.User.Value -notlike 'S-1-5-*-500') { $defaultAdmin = $env:USERNAME }
if ($DeploySysprepOnly -and (Test-Path $BaseDoneFile)) {
    $saved = Get-Content -LiteralPath $BaseDoneFile -ErrorAction SilentlyContinue | Where-Object { $_ -like 'AdminUser=*' } | Select-Object -First 1
    if ($saved -and $saved.Length -gt 10) { $defaultAdmin = $saved.Substring(10) }
}
$reserved  = @($builtin.Name, 'Administrator', 'Guest', 'DefaultAccount', 'WDAGUtilityAccount', 'defaultuser0')
$candidate = $AdminName
while ($true) {
    if (-not $candidate) {
        $candidate = (Read-Host "  Name for the standing local admin account (Enter = $defaultAdmin)").Trim()
        if (-not $candidate) { $candidate = $defaultAdmin }
    }
    if ($candidate -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,19}$' -and $reserved -notcontains $candidate) { break }
    Microsoft.PowerShell.Utility\Write-Warning "'$candidate' can't be used: 1-20 letters, digits, dots, hyphens or underscores, starting with a letter or digit, and not a built-in account name."
    $candidate = $null
}
$AdminUser = $candidate
$existing  = Get-LocalUser -Name $AdminUser -ErrorAction SilentlyContinue
$StandingAdminReady = $false

if ($existing -and $existing.SID.Value -like 'S-1-5-*-500') {
    Write-Warning "'$AdminUser' is the built-in Administrator renamed. Rename it back (or use another name) so '$AdminUser' can be a separate account - account step skipped."
} else {
    Write-Host "  $(if ($existing) { "'$AdminUser' already exists - its password will be reset to the one you type." } else { "'$AdminUser' will be created." })" -ForegroundColor Cyan
    if ($SysprepPrep) {
        Write-Host '  The same password is declared in unattend.xml so OOBE skips account creation on clones.' -ForegroundColor Cyan
    } else {
        Write-Host '  It is also used once for the automatic logon into stage 2.' -ForegroundColor Cyan
    }
    if ($DeploySysprepOnly) { Write-Host '  (keeping the password set by the [B] run? just enter it again)' -ForegroundColor Cyan }
    Write-Host '  Use a password unique to this customer and store it in IT Glue now: LAPS rotates it after deployment, but you need it for console access until then.' -ForegroundColor Cyan

    # Re-prompt until Windows accepts the password (length/complexity policy).
    while ($true) {
        $AdminPasswordSecure = Read-ConfirmedPassword "Password for $AdminUser"
        try {
            if ($existing) {
                Set-LocalUser -Name $AdminUser -Password $AdminPasswordSecure -PasswordNeverExpires $true -AccountNeverExpires `
                    -Description 'Arc standing local admin - LAPS managed' -ErrorAction Stop
                if (-not $existing.Enabled) { Enable-LocalUser -Name $AdminUser -ErrorAction Stop }
            } else {
                New-LocalUser -Name $AdminUser -Password $AdminPasswordSecure -PasswordNeverExpires -AccountNeverExpires `
                    -FullName $AdminUser -Description 'Arc standing local admin - LAPS managed' -ErrorAction Stop | Out-Null
            }
            break
        } catch {
            Microsoft.PowerShell.Utility\Write-Warning "Windows rejected that password: $($_.Exception.Message.Trim()) Try again (longer / more complex)."
        }
    }
    # Administrators by its well-known SID, so this works on any OS language.
    if (-not (Get-LocalGroupMember -SID 'S-1-5-32-544' -Member $AdminUser -ErrorAction SilentlyContinue)) {
        Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $AdminUser
    }
    Write-Host "  '$AdminUser' $(if ($existing) { 'updated' } else { 'created' }) and in the local Administrators group." -ForegroundColor Green
    Add-TicketNote "Local admin '$AdminUser' - $(if ($existing) { 'already existed, password reset' } else { 'created' }) (password never expires, LAPS to manage), member of Administrators. Store the password in IT Glue."

    if ($builtin.Enabled) {
        Disable-LocalUser -SID $builtin.SID
        Write-Host "  built-in Administrator '$($builtin.Name)' disabled$(if ($env:USERNAME -eq $builtin.Name) { ' (this session carries on; use ' + $AdminUser + ' from now on)' })."
        Add-TicketNote "Built-in Administrator '$($builtin.Name)' - disabled."
    } else {
        Add-TicketNote "Built-in Administrator '$($builtin.Name)' - already disabled."
    }
    $StandingAdminReady = $true
}


# =====================================================================
# 1. Domain join + computer naming. Gold/[S]: applied on EACH CLONE's first
#    logon with a random suffix (a static name would collide across clones).
#    In place: applied to this machine at the end of stage 2. Base: not asked.
# =====================================================================
$JoinDomain = $false; $DomainName = $null; $DomainOU = $null; $DomainJoinUser = $null; $DomainJoinPasswordPlain = $null
$NamePrefix = $null; $InPlaceName = $null; $NetSettings = $null; $AskCloneName = $false
if ($DeployBase) {
    Write-Host '== Domain join / computer naming - not asked in a base install ([S] asks for the clones) ==' -ForegroundColor Cyan
    Add-TicketNote 'Domain join / naming: not set by the base install - left in a workgroup (set later by [S] for the clones).'
} else {
    if ($DeployInPlace) {
        Write-Host '== Domain join / computer naming (applied to this machine at the end of stage 2) ==' -ForegroundColor Cyan
        $JoinDomain = (Read-Host '  Join a domain? (y/N)') -match '^[Yy]'
    } else {
        Write-Host "== Domain join / computer naming (applied at first boot on each clone) ==" -ForegroundColor Cyan
        $JoinDomain = (Read-Host '  Join a domain on first boot? (y/N)') -match '^[Yy]'
    }
    if ($JoinDomain) {
        $DomainName     = Read-Host '  Domain FQDN (e.g. corp.contoso.com)'
        $DomainOU       = Read-Host '  Target OU distinguished name (blank = default Computers container)'
        $DomainJoinUser = Read-Host '  Domain join account username (e.g. svc-join)'
        $joinPwSecure   = Read-ConfirmedPassword "Password for $DomainJoinUser"
        $DomainJoinPasswordPlain = [System.Net.NetworkCredential]::new('', $joinPwSecure).Password
        # Check the OU exists before baking it in: a typo otherwise fails the join
        # on EVERY clone with an opaque 0x2. Bind with the join creds - root first
        # (AD reachable + creds valid), then the OU. Offline build: warn, continue.
        while ($DomainOU) {
            try {
                $rootDe = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$DomainName", $DomainJoinUser, $DomainJoinPasswordPlain)
                $rootDe.RefreshCache()
            } catch {
                Write-Warning "  Couldn't reach or authenticate to '$DomainName' to validate the OU ($($_.Exception.Message.Trim())) - DOUBLE-CHECK this DN, the join uses it as typed: $DomainOU"
                break
            }
            try {
                $ouDe = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$DomainName/$DomainOU", $DomainJoinUser, $DomainJoinPasswordPlain)
                $ouDe.RefreshCache()
                Write-Host "  OU verified in AD: $DomainOU" -ForegroundColor Green
                break
            } catch {
                Microsoft.PowerShell.Utility\Write-Warning "  OU '$DomainOU' not found in '$DomainName' - check for a typo, e.g. 'U=' instead of 'OU='."
                $DomainOU = Read-Host '  Re-enter target OU distinguished name (blank = default Computers container)'
            }
        }
        Add-TicketNote ("Domain join: {0}{1} using account '{2}' - {3}." -f $DomainName, $(if ($DomainOU) { " (OU: $DomainOU)" } else { ' (default Computers container)' }), $DomainJoinUser, $(if ($DeployInPlace) { 'applied at the end of stage 2' } else { "applied on each clone's first boot" }))
    } else {
        Add-TicketNote "Domain join: none requested - $(if ($DeployInPlace) { 'this machine stays' } else { 'clones stay' }) in a workgroup."
    }

    if ($DeployInPlace) {
        $InPlaceName = Read-InPlaceComputerName
        Add-TicketNote $(if ($InPlaceName) { "Computer name: renamed to $InPlaceName at the end of stage 2." } else { "Computer name: keeping $env:COMPUTERNAME." })
        # Static IP: default Yes on servers, No on Windows 11 (usually DHCP).
        $NetSettings = Read-NetworkSettings -DefaultYes $IsServerOS
    } else {
        $NamePrefix = (Read-Host "  Computer name prefix, e.g. $NamePrefixExample (blank = Windows' random name; ? = type each clone's name at its first boot)").Trim()
        if ($NamePrefix -eq '?') {
            # Specific names (e.g. XXX-RDS01, XXX-RDS02): each clone's first boot
            # opens a window asking for its name before the rename/join.
            $NamePrefix = $null; $AskCloneName = $true
            Write-Host "  each clone asks for its computer name at its first boot (someone types it at the console), then renames$(if ($JoinDomain) { ' and joins' })." -ForegroundColor Green
            Add-TicketNote "Clone naming: name typed at each clone's first boot (console), not automatic."
        } elseif ($NamePrefix) {
            $maxPrefixLen = 15 - 1 - 6   # 15-char NetBIOS limit, minus "-" and a 6-char random suffix
            if ($NamePrefix.Length -gt $maxPrefixLen) {
                Write-Warning "Prefix '$NamePrefix' too long for a 15-char name with a random suffix - truncated to '$($NamePrefix.Substring(0, $maxPrefixLen))'."
                $NamePrefix = $NamePrefix.Substring(0, $maxPrefixLen)
            }
            Add-TicketNote "Clone naming: $NamePrefix-XXXXXX (random 6-character suffix per clone, set at first boot)."
        } else {
            Add-TicketNote "Clone naming: no prefix - clones keep Windows' random name."
        }
    }
}

# =====================================================================
# Optional apps (7-Zip, SumatraPDF via winget). Asked with the other questions
# so stage 1 then runs unattended. Default yes on W11/RDSH, no on Server.
# [S] installs nothing.
# =====================================================================
$InstallCommonApps = $false
if (-not $DeploySysprepOnly) {
    Write-Host '== Optional apps ==' -ForegroundColor Cyan
    $appsDefault = $Target -ne 'Server'
    if ($CommonApps -eq 'Ask') {
        $a = Read-Host "  Install 7-Zip and SumatraPDF (via winget)? $(if ($appsDefault) { '(Y/n)' } else { '(y/N)' })"
        $InstallCommonApps = if ($appsDefault) { $a -notmatch '^[Nn]' } else { $a -match '^[Yy]' }
    } else {
        $InstallCommonApps = ($CommonApps -eq 'Yes')
    }
    Write-Host ("  7-Zip and SumatraPDF: {0}." -f $(if ($InstallCommonApps) { 'will be installed' } else { 'not installed' })) -ForegroundColor Green
}

# =====================================================================
# Install + baseline block: every build mode EXCEPT [S], which runs on a VM
# [B] has already built. NOT indented: the Office here-string must keep its
# closing "@ in column 0.
# =====================================================================
if ($DeploySysprepOnly) {
    Write-Host '== Sysprep prep - installs, hardening and tuning skipped (done by the [B] base install) ==' -ForegroundColor Cyan
    Add-TicketNote 'Installs, hardening and tuning not re-run (done by the [B] base install).'
    if ($UsesVdiApps) { Install-WebRtcRedirector }   # in case the [B] stage 2 never ran
} else {

# ---------------------------------------------------------------
# 2. RD Session Host role (RDSH only)
# ---------------------------------------------------------------
if ($IsRDSH) {
    Write-Host '== Installing RD Session Host role ==' -ForegroundColor Cyan
    if ($rdsRole) {
        Write-Host '  role already installed - skipping.'
        Add-TicketNote 'RD Session Host role - already installed.'
    } else {
        $feat = Install-WindowsFeature RDS-RD-Server -IncludeManagementTools
        Write-Host "  role installed. Restart needed: $($feat.RestartNeeded)"
        Add-TicketNote 'RD Session Host role (RDS-RD-Server) + management tools - installed.'
    }
}

# ---------------------------------------------------------------
# 3. VMware Tools - detected via the BIOS manufacturer; compares the installed
#    version with VMware's public feed and only installs if out of date.
# ---------------------------------------------------------------
Write-Host '== Checking VMware platform / tools ==' -ForegroundColor Cyan
$biosMfr = (Get-CimInstance Win32_ComputerSystem).Manufacturer
if ($biosMfr -match 'VMware') {
    $toolboxCmd   = "$env:ProgramFiles\VMware\VMware Tools\VMwareToolboxCmd.exe"
    $installedVer = $null
    if (Test-Path $toolboxCmd) {
        try { $toolsVer = (& $toolboxCmd -v 2>&1) -join ' ' } catch { $toolsVer = "unknown ($($_.Exception.Message))" }
        Write-Host "  VMware Tools currently installed: $toolsVer"
        if ($toolsVer -match '(\d+\.\d+\.\d+)') { $installedVer = [version]$Matches[1] }
    } else {
        Write-Host '  VMware Tools not currently installed.'
    }
    $toolsIndexUrl = 'https://packages.vmware.com/tools/releases/latest/windows/x64/'
    $exeName = $null
    try {
        $html    = (Invoke-WebRequest -Uri $toolsIndexUrl -UseBasicParsing).Content
        $exeName = [regex]::Match($html, 'href="([^"/]+\.exe)"').Groups[1].Value
    } catch { }
    if (-not $exeName) {
        Write-Warning "Could not reach $toolsIndexUrl to check for updates - install/upgrade VMware Tools manually from vCenter/ESXi if needed."
    } else {
        $latestVer = $null
        if ($exeName -match '-(\d+\.\d+\.\d+)-') { $latestVer = [version]$Matches[1] }
        if ($installedVer -and $latestVer -and $installedVer -ge $latestVer) {
            Write-Host '  already up to date - skipping.' -ForegroundColor Green
            Add-TicketNote "VMware Tools - already up to date ($installedVer)."
        } else {
            $toolsExe = "$Work\$exeName"
            Invoke-WebRequest -Uri "$toolsIndexUrl$exeName" -OutFile $toolsExe
            Write-Host "  installing $exeName silently..."
            $code = Start-ProcessWithHeartbeat -FilePath $toolsExe -ArgumentList '/S /v"/qn REBOOT=ReallySuppress"' -Label 'VMware Tools install'
            Write-InstallResult -ExitCode $code -Label "VMware Tools install/upgrade to $(if ($latestVer) { $latestVer } else { $exeName })"
        }
    }
} else {
    Write-Host "  not running on VMware ($biosMfr) - skipping."
    Add-TicketNote "VMware Tools - not applicable (platform: $biosMfr)."
}

# ---------------------------------------------------------------
# 4. Windows Defender - REMOVED on RDSH/Server (Sentinel is the AV/EDR; both
#    together conflict). Stays on Windows 11 (PUA/cloud set in hardening).
# ---------------------------------------------------------------
if ($RemovesDefender) {
    Write-Host '== Removing Windows Defender (Sentinel EDR will replace it) ==' -ForegroundColor Cyan
    if ((Get-WindowsFeature Windows-Defender).Installed) {
        $defFeat = Uninstall-WindowsFeature Windows-Defender
        Write-Host "  Windows Defender removed. Restart needed: $($defFeat.RestartNeeded)"
        Add-TicketNote 'Windows Defender - feature uninstalled (SentinelOne, deployed from Datto RMM, is the AV/EDR; NO AV until then).'
    } else {
        Write-Host '  Windows Defender feature already absent.'
        Add-TicketNote 'Windows Defender - already removed.'
    }
}

# ---------------------------------------------------------------
# 5. Microsoft 365 Apps via ODT (W11 + RDSH). Shared Computer Licensing for
#    VDI/RDSH; normal activation on a physical PC. RDSH also leaves OneDrive out.
# ---------------------------------------------------------------
if ($InstallsOffice) {
    Write-Host '== Installing Microsoft 365 Apps ==' -ForegroundColor Cyan
    $cfg      = 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
    $c2rNow = Get-ItemProperty -Path $cfg -ErrorAction SilentlyContinue
    if ($c2rNow -and $c2rNow.ProductReleaseIds -match 'O365ProPlusRetail') {
        Write-Host "  already installed (version $($c2rNow.VersionToReport)) - skipping." -ForegroundColor Green
        Add-TicketNote "Microsoft 365 Apps - already installed (version $($c2rNow.VersionToReport))."
    } else {
        $sclXml      = if ($UsesVdiApps) { '<Property Name="SharedComputerLicensing" Value="1" />' } else { '' }
        $oneDriveXml = if ($IsRDSH) { '<ExcludeApp ID="OneDrive" />' } else { '' }
@"
<Configuration>
  <Add OfficeClientEdition="64" Channel="MonthlyEnterprise">
    <Product ID="O365ProPlusRetail">
      <Language ID="en-gb" />
      <ExcludeApp ID="Groove" />
      <ExcludeApp ID="Lync" />
      $oneDriveXml
    </Product>
  </Add>
  $sclXml
  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />
  <Property Name="AUTOACTIVATE" Value="0" />
  <Updates Enabled="TRUE" />
  <Display Level="None" AcceptEULA="TRUE" />
</Configuration>
"@ | Set-Content "$Work\office.xml" -Encoding UTF8
        $odt = "$Work\odt.exe"
        Invoke-WebRequest -Uri 'https://officecdn.microsoft.com/pr/wsus/setup.exe' -OutFile $odt
        # ODT's setup.exe doesn't reliably exit - poll Click-to-Run instead.
        # ProductReleaseIds is the completion signal (VersionToReport appears mid-install).
        Start-Process $odt -ArgumentList "/configure `"$Work\office.xml`"" -NoNewWindow -WorkingDirectory $Work
        $deadline = (Get-Date).AddMinutes(40)
        do {
            Start-Sleep -Seconds 20
            $c2r = Get-ItemProperty -Path $cfg -ErrorAction SilentlyContinue
            Write-Host '  waiting for Office install to complete...'
        } until ($c2r.ProductReleaseIds -match 'O365ProPlusRetail' -or (Get-Date) -gt $deadline)
        $ver = if ($c2r.ProductReleaseIds -match 'O365ProPlusRetail') { $c2r.VersionToReport }
        if ($ver) {
            Write-Host "  Office $ver installed." -ForegroundColor Green
            Add-TicketNote ("Microsoft 365 Apps {0} - installed (64-bit, Monthly Enterprise, en-GB, {1}; Skype for Business/Groove{2} excluded)." -f $ver, $(if ($UsesVdiApps) { 'Shared Computer Licensing' } else { 'normal activation' }), $(if ($IsRDSH) { '/OneDrive' } else { '' }))
        } else {
            Write-Warning 'Timed out after 40 min waiting for Office to finish - the reboot may cut it off. Check the Click-to-Run log in C:\Windows\Temp and verify Office; continuing anyway.'
        }
        Get-Process -Name odt, setup -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Work*" } |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }

    # -----------------------------------------------------------
    # 6. New Teams, machine-wide. VDI flag only on VDI/RDSH (on a physical PC it
    #    would send Teams down the VDI media path).
    # -----------------------------------------------------------
    Write-Host '== Installing Teams (new) ==' -ForegroundColor Cyan
    if ($UsesVdiApps) { Set-RegistryValue -Path 'HKLM:\SOFTWARE\Microsoft\Teams' -Name 'IsWVDEnvironment' -Value 1 }
    $teamsLabel = "New Teams (machine-wide$(if ($UsesVdiApps) { ', VDI mode' }))"
    if (Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq 'MSTeams') {
        Write-Host '  already provisioned - skipping.' -ForegroundColor Green
        Add-TicketNote "$teamsLabel - already provisioned."
    } else {
        $boot = "$Work\teamsbootstrapper.exe"
        Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/?linkid=2243204' -OutFile $boot
        $code = Start-ProcessWithHeartbeat -FilePath $boot -ArgumentList '-p' -Label 'Teams bootstrapper'
        Write-InstallResult -ExitCode $code -Label "$teamsLabel install"
    }
}
# WebRTC redirector: stage 2 (its service can't start before the stage-1 reboot).

# ---------------------------------------------------------------
# 6b. Optional common apps via winget (asked at the start, or -CommonApps).
# ---------------------------------------------------------------
if ($InstallCommonApps) {
    Write-Host '== Installing common apps (7-Zip, SumatraPDF) ==' -ForegroundColor Cyan
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Install-WingetApp -Id '7zip.7zip' -Name '7-Zip'
        Install-WingetApp -Id 'SumatraPDF.SumatraPDF' -Name 'SumatraPDF'
    } else {
        Write-Warning 'winget not found on this machine - 7-Zip/SumatraPDF skipped. Install them manually or add winget (App Installer) first.'
    }
} else {
    Add-TicketNote '7-Zip and SumatraPDF - not installed (not selected).'
}

# ---------------------------------------------------------------
# 7. FSLogix agent (W11 VDI + RDSH) - installed only; profile containers stay
#    dormant until enabled by GPO (VHDLocations etc.).
# ---------------------------------------------------------------
if ($UsesVdiApps) {
    Write-Host '== Installing FSLogix agent ==' -ForegroundColor Cyan
    if (Test-InstalledProduct -NameLike 'Microsoft FSLogix Apps*') {
        Write-Host '  already installed - skipping.' -ForegroundColor Green
        Add-TicketNote 'FSLogix agent - already installed (profile settings not configured by this script).'
    } else {
        $fsl = "$Work\fslogix.zip"
        Invoke-WebRequest -Uri 'https://aka.ms/fslogix_download' -OutFile $fsl
        Expand-Archive $fsl -DestinationPath "$Work\fslogix" -Force
        $fslSetup = Get-ChildItem "$Work\fslogix" -Recurse -Filter 'FSLogixAppsSetup.exe' |
            Where-Object FullName -like '*x64*' | Select-Object -First 1
        # Another install still finishing (Teams provisioning, a Store or Office
        # update) holds Windows Installer, and FSLogix then fails with 1618 /
        # 0x80070652. Wait and retry rather than skip it.
        for ($try = 1; $try -le 5; $try++) {
            $code = Start-ProcessWithHeartbeat -FilePath $fslSetup.FullName -ArgumentList '/install /quiet /norestart' -Label 'FSLogix agent install'
            if ($code -ne 1618 -and $code -ne -2147023278) { break }
            if ($try -lt 5) { Write-Host "  another installation is in progress - retrying FSLogix in 60 seconds ($try of 4)..." -ForegroundColor Yellow; Start-Sleep -Seconds 60 }
        }
        Write-InstallResult -ExitCode $code -Label 'FSLogix agent install (profile settings not configured by this script)'
    }
}

# ---------------------------------------------------------------
# 8. Windows 11 only: remove consumer appx (provisioned = future users,
#    installed = current) and stop Windows re-adding them on new profiles.
# ---------------------------------------------------------------
if ($IsW11) {
    Write-Host '== Removing consumer apps ==' -ForegroundColor Cyan
    $Bloat = @(
        'Microsoft.549981C3F5F10', 'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.BingSearch',
        'Microsoft.GamingApp', 'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.Microsoft3DViewer',
        'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.MixedReality.Portal',
        'Microsoft.People', 'Microsoft.PowerAutomateDesktop', 'Microsoft.SkypeApp', 'Microsoft.Todos',
        'Microsoft.WindowsFeedbackHub', 'Microsoft.WindowsMaps', 'Microsoft.Xbox.TCUI', 'Microsoft.XboxGameOverlay',
        'Microsoft.XboxGamingOverlay', 'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay',
        'Microsoft.YourPhone', 'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo',
        'Microsoft.OutlookForWindows',   # new Outlook stub (remove from the list if deploying new Outlook)
        'MicrosoftTeams',                # old personal/consumer Teams
        'Clipchamp.Clipchamp', 'MicrosoftCorporationII.QuickAssist', 'MicrosoftCorporationII.MicrosoftFamily',
        'Microsoft.WindowsCommunicationsApps'
    )
    $removedApps = @()
    $provisionedNow = Get-AppxProvisionedPackage -Online
    foreach ($app in $Bloat) {
        $hit = $false
        foreach ($pkg in @($provisionedNow | Where-Object DisplayName -eq $app)) {
            Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -ErrorAction SilentlyContinue | Out-Null; $hit = $true }
        foreach ($pkg in @(Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue)) {
            Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction SilentlyContinue; $hit = $true }
        if ($hit) { Write-Host "  removed: $app"; $removedApps += $app }
    }
    Add-TicketNote $(if ($removedApps) { "Consumer apps removed ($($removedApps.Count)): $($removedApps -join ', ')." } else { 'Consumer apps - none present to remove.' })

    Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name 'DisableWindowsConsumerFeatures' -Value 1
    Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name 'DisableConsumerAccountStateContent' -Value 1
    Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests' -Value 0
    Add-TicketNote 'Consumer features/suggested apps and widgets news off (policy).'
}

# ---------------------------------------------------------------
# 9. UK regional settings - time zone, display language (with the en-GB
#    language pack), formats, region, UK keyboard only, system locale; copied
#    to the welcome screen, system accounts and new users; time synced.
#    System locale and display language finish at the stage-1 reboot.
# ---------------------------------------------------------------
Write-Host '== Setting UK regional/time settings ==' -ForegroundColor Cyan
$UkLang     = 'en-GB'
$UkGeoId    = 242                   # United Kingdom
$UkKeyboard = '0809:00000809'       # English (UK) keyboard
Set-TimeZone -Id 'GMT Standard Time'

# en-GB language pack + display language - OPTIONAL (-InstallLanguagePack).
# Install-Language downloads from Windows Update (slow; a failure on a no-internet
# or WSUS-only build warns and carries on). Not needed for anything else here.
$langPackInstalled = $false
if (-not $InstallLanguagePack) {
    Write-Host '  language pack skipped (add -InstallLanguagePack for UK English menus).'
    $langPackNote = 'language pack not installed (not requested) - display language left as installed'
} elseif (Get-Command Install-Language -ErrorAction SilentlyContinue) {
    try {
        if (Get-InstalledLanguage | Where-Object LanguageId -eq $UkLang) {
            Write-Host "  $UkLang language pack already installed."
            $langPackNote = 'language pack already installed and set as display language'
        } else {
            Write-Host "  installing the $UkLang language pack (can take a few minutes)..."
            Install-Language -Language $UkLang -CopyToSettings | Out-Null
            $langPackNote = 'language pack installed and set as display language'
        }
        Set-SystemPreferredUILanguage -Language $UkLang
        $langPackInstalled = $true
    } catch {
        Write-Warning "  $UkLang language pack install/selection failed - $($_.Exception.Message). Display language may stay en-US; install it manually if needed."
        $langPackNote = 'language pack install FAILED (see warning)'
    }
} else {
    Write-Warning "  Install-Language isn't available on this OS - en-GB language pack not installed; display language may stay en-US."
    $langPackNote = 'language pack not available on this OS'
}

# Current user: en-GB only with the UK keyboard only (removes en-US / US keyboard).
$ukList = New-WinUserLanguageList -Language $UkLang
$ukList[0].InputMethodTips.Clear()
$ukList[0].InputMethodTips.Add($UkKeyboard)
Set-WinUserLanguageList -LanguageList $ukList -Force
if ($langPackInstalled) {
    Set-WinUILanguageOverride     -Language $UkLang     # display language (needs the pack)
}
Set-WinDefaultInputMethodOverride -InputTip $UkKeyboard  # default keyboard
Set-Culture                       -CultureInfo $UkLang  # date/time/number formats
Set-WinHomeLocation               -GeoId $UkGeoId       # region / location
Set-WinCultureFromLanguageListOptOut -OptOut $false
Set-WinSystemLocale -SystemLocale $UkLang               # non-Unicode programs (needs the reboot)

# Copy to the welcome screen, system accounts and new users (the default profile).
if (Get-Command Copy-UserInternationalSettingsToSystem -ErrorAction SilentlyContinue) {
    Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
} else {
    # Older builds: the intl.cpl answer-file route.
    $intlXml = @"
<gs:GlobalizationServices xmlns:gs="urn:longhornGlobalizationUnattend">
  <gs:UserList>
    <gs:User UserID="Current" CopySettingsToDefaultUserAcct="true" CopySettingsToSystemAcct="true"/>
  </gs:UserList>
  <gs:LocationPreferences><gs:GeoID Value="$UkGeoId"/></gs:LocationPreferences>
  <gs:MUILanguagePreferences>
    <gs:MUILanguage Value="$UkLang"/>
    <gs:MUIFallback Value="en-US"/>
  </gs:MUILanguagePreferences>
  <gs:SystemLocale Name="$UkLang"/>
  <gs:InputPreferences>
    <gs:InputLanguageID Action="add" ID="$UkKeyboard" Default="true"/>
    <gs:InputLanguageID Action="remove" ID="0409:00000409"/>
  </gs:InputPreferences>
  <gs:UserLocale>
    <gs:Locale Name="$UkLang" SetAsCurrent="true" ResetAllSettings="true"/>
  </gs:UserLocale>
</gs:GlobalizationServices>
"@
    $intlPath = Join-Path $Work 'UKRegion.xml'
    $intlXml | Out-File -FilePath $intlPath -Encoding utf8
    Start-Process -FilePath "$env:SystemRoot\System32\control.exe" -ArgumentList "intl.cpl,,/f:`"$intlPath`"" -Wait
    Remove-Item $intlPath -Force -ErrorAction SilentlyContinue
}
Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' -Name 'DisablePrivacyExperience' -Value 1

# Time sync: make sure Windows Time runs and resync now. Best effort - a workgroup
# build syncs with time.windows.com; once domain-joined it follows the domain
# hierarchy. (Builds refuse DCs, so this never touches a PDC's time source.)
$timeNote = 'time synced'
try {
    Set-Service w32time -StartupType Automatic
    Start-Service w32time -ErrorAction SilentlyContinue
    $null = & w32tm.exe /resync /force 2>&1
    if ($LASTEXITCODE -ne 0) { $timeNote = 'time resync did not complete (Windows Time set to automatic; it will sync on its own)' }
} catch {
    $timeNote = 'time resync did not complete (Windows Time set to automatic; it will sync on its own)'
}

Write-Host ("  time zone {0}; culture {1}; system locale {2} (after reboot); keyboard(s) {3}; local time {4}" -f `
    (Get-TimeZone).Id, (Get-Culture).Name, (Get-WinSystemLocale).Name, ((Get-WinUserLanguageList).InputMethodTips -join ', '), (Get-Date).ToString('dd/MM/yyyy HH:mm:ss'))
Add-TicketNote "UK regional settings - time zone GMT Standard Time; en-GB $langPackNote; formats, region (UK) and system locale en-GB; UK keyboard only (US removed); copied to welcome screen, system accounts and new users; first-sign-in privacy screen off; $timeNote. System locale$(if ($langPackInstalled) { ' and display language' }) complete at the reboot."

# ---------------------------------------------------------------
# 10. CE+ / ISO 27001 baseline hardening - image-safe defaults; domain GPO /
#     Intune can tighten further. TLS 1.0/1.1 off is the main app-compat risk.
# ---------------------------------------------------------------
Write-Host '== Applying CE+/ISO 27001 baseline hardening ==' -ForegroundColor Cyan

# SMBv1 (and PowerShell 2.0 on Windows 11). Disable-WindowsOptionalFeature throws a
# hard error for a feature that doesn't exist on this build, hence try/catch.
Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force
if ($IsServerOS) {
    if ((Get-WindowsFeature FS-SMB1).Installed) { Remove-WindowsFeature FS-SMB1 -ErrorAction SilentlyContinue | Out-Null; Write-Host '  removed: FS-SMB1' }
} else {
    foreach ($feat in 'SMB1Protocol', 'MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2') {
        try { Disable-WindowsOptionalFeature -Online -FeatureName $feat -NoRestart -ErrorAction Stop | Out-Null; Write-Host "  disabled: $feat" }
        catch { Write-Host "  '$feat' not present on this build - skipping." }
    }
}
Set-SmbServerConfiguration -RequireSecuritySignature $true -Force
Set-SmbClientConfiguration -RequireSecuritySignature $true -Force
Set-NetFirewallProfile -Profile Domain, Private, Public -Enabled True
if ($IsW11) {
    # Defender stays on Windows 11: block potentially unwanted apps, cloud protection on.
    Set-MpPreference -PUAProtection Enabled -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples -ErrorAction SilentlyContinue
}
foreach ($proto in 'SSL 3.0', 'TLS 1.0', 'TLS 1.1') {
    foreach ($role in 'Server', 'Client') {
        $k = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$proto\$role"
        Set-RegistryValue -Path $k -Name 'Enabled' -Value 0
        Set-RegistryValue -Path $k -Name 'DisabledByDefault' -Value 1
    }
}
Set-RegistryValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'LmCompatibilityLevel' -Value 5
Set-RegistryValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' -Name 'UseLogonCredential' -Value 0
Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Name 'EnableMulticast' -Value 0
Set-RegistryValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Name 'NoDriveTypeAutoRun' -Value 255
Set-RegistryValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Name 'NoAutorun' -Value 1
$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Set-RegistryValue -Path $sys -Name 'EnableLUA' -Value 1
Set-RegistryValue -Path $sys -Name 'ConsentPromptBehaviorAdmin' -Value 5
Set-RegistryValue -Path $sys -Name 'PromptOnSecureDesktop' -Value 1
Set-RegistryValue -Path $sys -Name 'InactivityTimeoutSecs' -Value 900

# Remote Desktop on (with its firewall group, by locale-independent resource
# string) - except on a physical PC, which roams onto networks where an open RDP
# listener is a risk. The NLA/TLS/encryption settings apply either way.
if ($DeployDesktop) {
    Set-RegistryValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 1
    Write-Host '  physical PC - Remote Desktop left OFF.'
} else {
    Set-RegistryValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0
    try {
        Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752' -ErrorAction Stop
        Write-Host '  Remote Desktop enabled (firewall rules opened).'
    } catch {
        Write-Warning "  Could not open the Remote Desktop firewall rules - $($_.Exception.Message). Enable manually if RDP access is needed."
    }
}
$rdp = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
Set-RegistryValue -Path $rdp -Name 'UserAuthentication' -Value 1
Set-RegistryValue -Path $rdp -Name 'SecurityLayer' -Value 2
Set-RegistryValue -Path $rdp -Name 'MinEncryptionLevel' -Value 3
net accounts /lockoutthreshold:10 /lockoutduration:15 /lockoutwindow:15 | Out-Null
# Guest by its well-known RID (-501), so a renamed or non-English Guest is found.
Get-LocalUser | Where-Object { $_.SID.Value -like 'S-1-5-*-501' -and $_.Enabled } | ForEach-Object { Disable-LocalUser -SID $_.SID }

Add-TicketNote 'CE+/ISO 27001 baseline hardening applied:'
Add-TicketNote -NoTime "       - SMBv1 removed$(if (-not $IsServerOS) { ' (and PowerShell 2.0 where present)' }); SMB signing required (server and client); firewall on for Domain/Private/Public"
Add-TicketNote -NoTime '       - SSL 3.0, TLS 1.0 and TLS 1.1 disabled (server and client)'
Add-TicketNote -NoTime '       - NTLMv2 only (LmCompatibilityLevel 5); WDigest off; LLMNR off; AutoRun/AutoPlay off'
Add-TicketNote -NoTime '       - UAC on with secure desktop; 15-minute inactivity lock'
Add-TicketNote -NoTime $(if ($DeployDesktop) { '       - Remote Desktop left OFF (physical PC); NLA, TLS and high encryption set for if it is turned on' } else { '       - Remote Desktop enabled + firewall rules; NLA, TLS security layer and high encryption required' })
Add-TicketNote -NoTime '       - Local lockout 10 attempts / 15 min; Guest account disabled'
if ($IsW11) { Add-TicketNote -NoTime '       - Microsoft Defender kept: potentially unwanted app blocking and cloud protection on' }

# ---------------------------------------------------------------
# 11. Performance tuning. VDI (W11 VDI, RDSH) = VM tuning + default-profile UI;
#     Server = VM tuning only; Desktop = privacy/telemetry tasks only (power,
#     service and UI changes would hurt a laptop's battery, sleep and offline use).
#     Search, OneDrive, Spooler, Windows Update, CDPSvc and Themes stay ON.
# ---------------------------------------------------------------
Write-Host "== Applying performance tuning ($TuningProfile) ==" -ForegroundColor Cyan
if ($TuningProfile -ne 'Desktop') {
    powercfg /setactive SCHEME_MIN | Out-Null
    powercfg /hibernate off        | Out-Null
    fsutil behavior set disablelastaccess 1 | Out-Null
    fsutil 8dot3name set 1                  | Out-Null
    Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\StorageSense' -Name 'AllowStorageSenseGlobal' -Value 0
    # SysMain is deliberately NOT here - Windows restores it at servicing/first boot.
    'WerSvc', 'MapsBroker', 'CscService', 'XblAuthManager', 'XblGameSave', 'XboxGipSvc', 'XboxNetApiSvc' |
        ForEach-Object { Disable-ServiceSafe -Name $_ }
    Disable-ScheduledTaskSafe -TaskPath '\Microsoft\Windows\Defrag\' -TaskName 'ScheduledDefrag'   # harmful on thin/SSD-backed VM disks
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        ForEach-Object { Disable-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue }
}
$OptTasks | ForEach-Object { Disable-ScheduledTaskSafe -TaskPath $_[0] -TaskName $_[1] }
Set-RegistryValue -Path $sys -Name 'EnableFirstLogonAnimation' -Value 0

$defaultProfileTuned = $false
if ($TuningProfile -eq 'VDI') {
    # Per-user UI settings in the DEFAULT profile, so every new user (incl. a fresh
    # FSLogix container) inherits them. reg.exe, not the PS provider: the provider
    # caches handles, blocking the unload and leaving edits unflushed. The
    # Accessibility "Animation effects" master toggle (UserPreferencesMask) is
    # deliberately NOT preset - Windows re-initialises it at first logon.
    $defaultHive = "$env:SystemDrive\Users\Default\NTUSER.DAT"
    $mount = 'ArcDefaultUser'
    & reg.exe load "HKLM\$mount" $defaultHive | Out-Null
    if ($LASTEXITCODE -eq 0) {
        $defaultProfileTuned = $true
        & reg.exe add "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" /v EnableTransparency /t REG_DWORD /d 0 /f | Out-Null
        & reg.exe add "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" /v VisualFXSetting /t REG_DWORD /d 3 /f | Out-Null
        & reg.exe add "HKLM\$mount\Control Panel\Desktop\WindowMetrics" /v MinAnimate /t REG_SZ /d 0 /f | Out-Null
        & reg.exe add "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v TaskbarAnimations /t REG_DWORD /d 0 /f | Out-Null
        & reg.exe add "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize" /v StartupDelayInMSec /t REG_DWORD /d 0 /f | Out-Null
        & reg.exe unload "HKLM\$mount" | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warning '  default user hive did not unload cleanly - it will release on reboot.' }
    } else {
        Write-Warning "  could not load the default user hive ($defaultHive) - per-user UI optimisations skipped."
    }
}

if ($TuningProfile -eq 'Desktop') {
    Add-TicketNote 'Performance tuning (physical PC): telemetry, CEIP, Maps, error-report and feedback tasks off; first sign-in animation off. Power, service and UI settings left as Windows has them.'
} else {
    Add-TicketNote "Performance tuning applied ($(if ($TuningProfile -eq 'VDI') { 'VDI' } else { 'server VM' })):"
    Add-TicketNote -NoTime '       - High performance power plan; hibernation off; last-access timestamps and 8.3 names off; Storage Sense off'
    Add-TicketNote -NoTime '       - Services disabled: WerSvc, MapsBroker, CscService, Xbox services (where present)'
    Add-TicketNote -NoTime '       - Scheduled tasks disabled: defrag, compatibility appraiser/telemetry, CEIP, disk diagnostics, Maps, WER queue, feedback'
    Add-TicketNote -NoTime '       - First-logon animation off; NIC power saving off'
    if ($defaultProfileTuned) { Add-TicketNote -NoTime '       - Default user profile: transparency off, animations reduced, no startup delay' }
}

}   # end install/baseline block

# =====================================================================
# 12. Sysprep prep ([G] and [S]): appx sweep, BitLocker decrypt + block
#     device encryption on clones. Other modes leave BitLocker alone.
# =====================================================================
if ($SysprepPrep) {
    Invoke-AppxSweep
    Write-Host '== Checking BitLocker ==' -ForegroundColor Cyan
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        $blv = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
        if ($blv -and $blv.VolumeStatus -ne 'FullyDecrypted') {
            Disable-BitLocker -MountPoint C: -ErrorAction SilentlyContinue | Out-Null
            $deadline = (Get-Date).AddMinutes(60)
            do {
                Start-Sleep -Seconds 15
                $blv = Get-BitLockerVolume -MountPoint C:
                Write-Host "  decrypting C: ... status: $($blv.VolumeStatus) ($($blv.EncryptionPercentage)%)"
            } until ($blv.VolumeStatus -eq 'FullyDecrypted' -or (Get-Date) -gt $deadline)
            if ($blv.VolumeStatus -ne 'FullyDecrypted') { Write-Warning 'C: not fully decrypted - do NOT sysprep yet.' }
            else { Add-TicketNote 'BitLocker - C: decrypted.' }
        } else {
            Add-TicketNote 'BitLocker - C: already fully decrypted.'
        }
    } else {
        Add-TicketNote 'BitLocker - feature not installed, nothing to decrypt.'
    }
    Set-RegistryValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker' -Name 'PreventDeviceEncryption' -Value 1
    Add-TicketNote 'Automatic device encryption blocked on clones.'
} else {
    Add-TicketNote $(if ($DeployDesktop) { 'BitLocker - left to Intune/GPO (state reported in stage 2).' } elseif ($DeployBase) { 'BitLocker - left as it is (handled by [S] before sysprep).' } else { 'BitLocker - left as it is (in-place build).' })
}

# =====================================================================
# 13. Cleanup: Server Manager off at logon (servers); temp + WU download cache.
# =====================================================================
Write-Host '== Cleanup ==' -ForegroundColor Cyan
if ($IsServerOS) {
    Get-ScheduledTask -TaskName ServerManager -ErrorAction SilentlyContinue | Disable-ScheduledTask | Out-Null
    Set-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Server\ServerManager' -Name 'DoNotOpenAtLogon' -Value 1
}
Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
Get-ChildItem $env:TEMP, 'C:\Windows\Temp', 'C:\Windows\SoftwareDistribution\Download' -Recurse -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notlike "$Work*" } |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Start-Service wuauserv -ErrorAction SilentlyContinue
Add-TicketNote "$(if ($IsServerOS) { 'Server Manager no longer opens at logon; ' })temp folders and Windows Update download cache cleared."

# =====================================================================
# 14. Sysprep answer file ([G] and [S]). Skips OOBE; declares the standing
#     admin (so OOBE doesn't ask for an account); one-shot AutoLogon so the
#     clone's first-logon rename/domain join runs hands-free; FirstLogonCommands
#     delete this file (plaintext credentials) and any leftover build task /
#     auto-logon. Server's OOBE catalogue rejects the client-only Hide* elements,
#     so the OOBE block differs by target. NOT indented: here-strings.
# =====================================================================
if ($SysprepPrep) {
Write-Host '== Writing sysprep unattend.xml ==' -ForegroundColor Cyan
$userAccountsXml = ''
$autoLogonXml    = ''
if ($StandingAdminReady) {
    $AdminPasswordPlain = [System.Security.SecurityElement]::Escape([System.Net.NetworkCredential]::new('', $AdminPasswordSecure).Password)
    $userAccountsXml = @"

      <UserAccounts>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Password>
              <Value>$AdminPasswordPlain</Value>
              <PlainText>true</PlainText>
            </Password>
            <Group>Administrators</Group>
            <DisplayName>$AdminUser</DisplayName>
            <Name>$AdminUser</Name>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
"@
    if ($JoinDomain -or $NamePrefix -or $AskCloneName) {
        $autoLogonXml = @"

      <AutoLogon>
        <Password>
          <Value>$AdminPasswordPlain</Value>
          <PlainText>true</PlainText>
        </Password>
        <Enabled>true</Enabled>
        <LogonCount>1</LogonCount>
        <Username>$AdminUser</Username>
      </AutoLogon>
"@
    }
    $AdminPasswordPlain = $null
} else {
    Write-Host '  no standing admin was set up - skipping account declaration (the account screen may appear on first boot).' -ForegroundColor Yellow
    if ($JoinDomain -or $NamePrefix -or $AskCloneName) {
        Write-Warning '  no standing admin means no AutoLogon - the rename/domain join will NOT run until someone logs in on the clone.'
    }
}

$commands = [System.Collections.Generic.List[string]]::new()
$commands.Add(@"
        <SynchronousCommand wcm:action="add">
          <Order>1</Order>
          <CommandLine>cmd /c del /f /q C:\Windows\Panther\unattend.xml</CommandLine>
          <Description>Remove sysprep answer file (contains plaintext credentials) immediately after first boot</Description>
        </SynchronousCommand>
"@)
$commands.Add(@"
        <SynchronousCommand wcm:action="add">
          <Order>2</Order>
          <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Unregister-ScheduledTask -TaskName '$ResumeTaskName' -Confirm:`$false -ErrorAction SilentlyContinue; `$w='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'; Set-ItemProperty `$w AutoAdminLogon '0' -ErrorAction SilentlyContinue; Remove-ItemProperty `$w DefaultPassword -ErrorAction SilentlyContinue; Remove-ItemProperty `$w AutoLogonCount -ErrorAction SilentlyContinue"</CommandLine>
          <Description>Defensively remove the stage-2 build resume task and any leftover template auto-logon</Description>
        </SynchronousCommand>
"@)

if ($JoinDomain -or $NamePrefix -or $AskCloneName) {
    # The rename/join logic goes in a real .ps1 (C:\Windows\Setup\Scripts survives
    # generalize) rather than a long CommandLine. It waits for a DC to be locatable
    # (first-boot DNS race = 0x2), retries the join, scrubs the auto-logon password
    # BEFORE rebooting, deletes itself, and logs to C:\Windows\Temp\ArcDomainJoin.log.
    $scriptLines = [System.Collections.Generic.List[string]]::new()
    $scriptLines.Add('$needReboot = $false')
    $scriptLines.Add('try {')
    $scriptLines.Add('    $suffix  = -join ((48..57) + (65..90) | Get-Random -Count 6 | ForEach-Object { [char]$_ })')
    $scriptLines.Add("    `$prefix  = $(ConvertTo-PSStringLiteral $NamePrefix)")
    $scriptLines.Add('    $newName = if ($prefix) { "$prefix-$suffix" } else { $null }')
    if ($AskCloneName) {
        # Specific naming: ask at the console (this window is visible in that
        # case). The one-shot auto-logon has already happened: clear its plaintext
        # password now, not after the prompt, which may wait a long time.
        $scriptLines.Add('    Remove-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" -Name DefaultPassword -ErrorAction SilentlyContinue')
        $scriptLines.Add("    Write-Host 'Name this machine. It is renamed$(if ($JoinDomain) { ' and joined to the domain' }) next, then reboots.'")
        $scriptLines.Add('    while ($true) {')
        $scriptLines.Add('        $n = (Read-Host "Computer name (blank = keep $env:COMPUTERNAME)").Trim()')
        $scriptLines.Add('        if (-not $n) { break }')
        $scriptLines.Add('        if ($n -match ''^(?![0-9]+$)(?!-)[A-Za-z0-9-]{1,15}(?<!-)$'') { $newName = $n; break }')
        $scriptLines.Add('        Write-Host "''$n'' is not a valid computer name: 1-15 letters, digits or hyphens, not all digits, not starting or ending with a hyphen." -ForegroundColor Yellow')
        $scriptLines.Add('    }')
        $scriptLines.Add('    "$(Get-Date -Format o) name typed at the console: $(if ($newName) { $newName } else { ''(kept '' + $env:COMPUTERNAME + '')'' })" | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append')
    }
    if ($JoinDomain) {
        $scriptLines.Add("    `$sec    = ConvertTo-SecureString $(ConvertTo-PSStringLiteral $DomainJoinPasswordPlain) -AsPlainText -Force")
        $scriptLines.Add("    `$cred   = New-Object System.Management.Automation.PSCredential($(ConvertTo-PSStringLiteral $DomainJoinUser), `$sec)")
        $scriptLines.Add("    `$params = @{ DomainName = $(ConvertTo-PSStringLiteral $DomainName); Credential = `$cred; Force = `$true; WarningAction = 'SilentlyContinue' }")
        # Rename locally first, then join with JoinWithNewName: AD gets the new
        # name in one call. Add-Computer -NewName joins, then renames the AD
        # account at once, which can fail with 'The directory service is busy'.
        $scriptLines.Add('    if ($newName) { Rename-Computer -NewName $newName -Force -WarningAction SilentlyContinue -ErrorAction Stop; $params.Options = ''JoinWithNewName'' }')
        if ($DomainOU) { $scriptLines.Add("    `$params.OUPath = $(ConvertTo-PSStringLiteral $DomainOU)") }
        $scriptLines.Add('    $domain = $params.DomainName')
        $scriptLines.Add('    $dcFound = $false')
        $scriptLines.Add('    for ($i = 1; $i -le 30; $i++) {')
        $scriptLines.Add('        & nltest.exe /dsgetdc:$domain /force > $null 2>&1')
        $scriptLines.Add('        if ($LASTEXITCODE -eq 0) { $dcFound = $true; break }')
        $scriptLines.Add('        "$(Get-Date -Format o) waiting for DC $domain ($i/30)..." | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append')
        $scriptLines.Add('        Start-Sleep -Seconds 10')
        $scriptLines.Add('    }')
        $scriptLines.Add('    if (-not $dcFound) { throw "No domain controller for $domain locatable after ~5 min - DNS/network not ready at first boot." }')
        $scriptLines.Add('    for ($j = 1; $j -le 5; $j++) {')
        $scriptLines.Add('        try { Add-Computer @params -ErrorAction Stop; $needReboot = $true; break }')
        $scriptLines.Add('        catch {')
        $scriptLines.Add('            "$(Get-Date -Format o) join attempt $j reported: $($_.Exception.Message)" | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append')
        $scriptLines.Add('            $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue')
        $scriptLines.Add('            if ($cs -and $cs.PartOfDomain -and $cs.Domain -ieq $domain) { "$(Get-Date -Format o) joined to $domain anyway - check the name in AD after the reboot." | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append; $needReboot = $true; break }')
        $scriptLines.Add('            if ($j -eq 5) { throw }')
        $scriptLines.Add('            Start-Sleep -Seconds 15')
        $scriptLines.Add('        }')
        $scriptLines.Add('    }')
    } else {
        $scriptLines.Add('    if ($newName) { Rename-Computer -NewName $newName -Force -ErrorAction Stop; $needReboot = $true }')
    }
    $scriptLines.Add('    "$(Get-Date -Format o) OK: $newName" | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append')
    $scriptLines.Add('} catch {')
    $scriptLines.Add('    "$(Get-Date -Format o) FAILED: $($_.Exception.Message)" | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append')
    $scriptLines.Add('} finally {')
    $scriptLines.Add('    $wl = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"')
    $scriptLines.Add('    Remove-ItemProperty -Path $wl -Name DefaultPassword -ErrorAction SilentlyContinue')
    $scriptLines.Add('    Set-ItemProperty    -Path $wl -Name AutoAdminLogon -Value "0" -ErrorAction SilentlyContinue')
    $scriptLines.Add('    Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue')
    $scriptLines.Add('    if ($needReboot) { Restart-Computer -Force }')
    $scriptLines.Add('}')
    $joinScriptPath = 'C:\Windows\Setup\Scripts\ArcDomainJoin.ps1'
    New-Item -ItemType Directory -Path (Split-Path $joinScriptPath) -Force | Out-Null
    Set-Content -Path $joinScriptPath -Value ($scriptLines -join "`r`n") -Encoding UTF8
    $commands.Add(@"
        <SynchronousCommand wcm:action="add">
          <Order>3</Order>
          <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass$(if (-not $AskCloneName) { ' -WindowStyle Hidden' }) -File $joinScriptPath</CommandLine>
          <Description>Rename computer$(if ($JoinDomain) { ' and join domain' }) with a value computed fresh on this clone; logs to C:\Windows\Temp\ArcDomainJoin.log</Description>
        </SynchronousCommand>
"@)
}
$firstLogonXml = "`n      <FirstLogonCommands>`n" + ($commands -join "`n") + "`n      </FirstLogonCommands>`n"
$DomainJoinPasswordPlain = $null

# OOBE fails if UILanguage names a language pack that isn't installed (e.g. en-GB
# on an image from a US ISO without -InstallLanguagePack) - use the system's own.
$unattendUiLang = if (Get-Command Get-SystemPreferredUILanguage -ErrorAction SilentlyContinue) { "$(Get-SystemPreferredUILanguage)" } else { [System.Globalization.CultureInfo]::InstalledUICulture.Name }
if (-not $unattendUiLang) { $unattendUiLang = [System.Globalization.CultureInfo]::InstalledUICulture.Name }

$oobeXml = if ($IsW11) {
    # Client OOBE: HideLocalAccountScreen alone isn't reliable - the declared
    # account above is what stops OOBE asking for one.
@"
        <HideEULAPage>true</HideEULAPage>
        <HideLocalAccountScreen>true</HideLocalAccountScreen>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <NetworkLocation>Work</NetworkLocation>
        <ProtectYourPC>3</ProtectYourPC>
"@
} else {
    # Server OOBE: the client-only Hide* elements (and legacy SkipMachineOOBE/
    # SkipUserOOBE) are a hard parse error on Server 2022/2025.
@"
        <HideEULAPage>true</HideEULAPage>
        <NetworkLocation>Work</NetworkLocation>
        <ProtectYourPC>1</ProtectYourPC>
"@
}

@"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>0809:00000809</InputLocale>
      <SystemLocale>en-GB</SystemLocale>
      <UILanguage>$unattendUiLang</UILanguage>
      <UserLocale>en-GB</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE>
$oobeXml
      </OOBE>
      <TimeZone>GMT Standard Time</TimeZone>$autoLogonXml$userAccountsXml$firstLogonXml
    </component>
  </settings>
</unattend>
"@ | Set-Content 'C:\Windows\Panther\unattend.xml' -Encoding UTF8
Write-Host '  written to C:\Windows\Panther\unattend.xml'
Add-TicketNote ("Sysprep answer file written (C:\Windows\Panther\unattend.xml) - OOBE skipped on clones{0}; deleted on each clone's first logon." -f $(if ($JoinDomain -or $NamePrefix -or $AskCloneName) { ', first-boot rename/domain join via C:\Windows\Setup\Scripts\ArcDomainJoin.ps1' } else { '' }))
} else {
    Add-TicketNote $(if ($DeployBase) { 'Sysprep answer file - not written (done by [S] when ready to template).' } else { 'Sysprep answer file - not needed (in-place build).' })
}   # end answer file

# =====================================================================
# Finish
# =====================================================================
Set-Location -Path "$env:SystemDrive\"
Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue

# [S] is a single stage - straight to the same sysprep prompt as [G] stage 2.
if ($DeploySysprepOnly) {
    Add-TicketNote 'Sysprep prep complete - template ready to generalise.'
    Invoke-SysprepPrompt -RerunHint "re-run this script with -Target $Target -Mode Sysprep"
    return
}

# Hand-off to stage 2: state file, one-time task, one-shot auto-logon, reboot.
$extra = @{}
if ($DeployInPlace) {
    $extra = @{ ComputerName = $InPlaceName; DomainName = $DomainName; OUPath = $DomainOU; JoinUser = $DomainJoinUser; Network = $NetSettings
                JoinPasswordProtected = $(if ($JoinDomain) { Protect-MachineSecret $DomainJoinPasswordPlain } else { $null }) }
}
Save-BuildState -Extra $extra
$joinPwSecure = $null; $DomainJoinPasswordPlain = $null

$stageTwoUser = if ($StandingAdminReady) { "$env:COMPUTERNAME\$AdminUser" } else { "$env:USERDOMAIN\$env:USERNAME" }
if (Register-StageTwo -RunAs $stageTwoUser) {
    if ($StandingAdminReady) {
        $alPw = [System.Net.NetworkCredential]::new('', $AdminPasswordSecure).Password
        Set-TemplateAutoLogon -User $AdminUser -PlainPassword $alPw
        $alPw = $null
        Write-Host "This machine will AUTO-LOG-IN as $AdminUser after the reboot and run stage 2 by itself." -ForegroundColor Green
        Add-TicketNote "Stage 1 complete - rebooting; stage 2 runs automatically (one-time auto-logon as $AdminUser, removed at the start of stage 2)."
    } else {
        Write-Warning 'No standing admin, so no auto-logon: after the reboot, log in manually to start stage 2.'
        Add-TicketNote 'Stage 1 complete - rebooting; stage 2 starts at the next manual logon.'
    }
    Write-Host "If stage 2 doesn't start, run:  & $ScriptCopy -Resume -Target $Target -Mode $Mode" -ForegroundColor DarkGray
    Write-Host "Ticket notes so far are in $TicketNotesFile - the full notes are shown at the end of stage 2." -ForegroundColor DarkGray
    Write-Host "`nRebooting in 15 seconds to finish role/feature changes. Press Ctrl+C to cancel..." -ForegroundColor Yellow
    try { Stop-Transcript | Out-Null } catch { }
    Start-Sleep -Seconds 15
    Restart-Computer -Force
} else {
    Write-Host "REBOOT this machine, then run:  & $ScriptCopy -Resume -Target $Target -Mode $Mode" -ForegroundColor Yellow
    Add-TicketNote "Stage 1 complete - stage 2 could not be scheduled; reboot and run -Resume -Target $Target -Mode $Mode to finish."
    Complete-Run
}
