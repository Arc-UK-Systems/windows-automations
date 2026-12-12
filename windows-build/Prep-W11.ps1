<#
.DESCRIPTION
================================================================
 BEFORE YOU RUN THIS SCRIPT
================================================================
 1. Start from a fresh Windows install on the template VM and log in
    as the persistent/standing local admin account you want the image
    to keep (e.g. XXXAdmin) - NOT the built-in Administrator, and not a
    domain account. This is the account the script adopts as the
    standing admin and bakes into the image.
 2. Open an elevated PowerShell prompt (Run as Administrator) on the
    image and DOWNLOAD-THEN-RUN the script. Paste this as a SINGLE line
    (multi-line paste breaks in the console) - it saves the script next
    to the logs under C:\ArcLogs\GoldImagePrep, then runs it:

       $p="$env:SystemDrive\ArcLogs\GoldImagePrep\Prep-W11.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-W11.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p

    Why download-then-run (not `irm | iex`): this is a two-stage build.
    Stage 1 installs/configures, sets a one-shot auto-logon, then REBOOTS
    by itself to flush pending operations (VMware Tools, locale). The VM
    logs back in automatically and stage 2 starts on its own: it installs
    the Remote Desktop WebRTC redirector (which can't install before that
    reboot), re-sweeps appx, checks BitLocker, and prompts before
    syspreping. The reboot/resume needs a real script file on disk to
    relaunch, which a piped `irm | iex` run does not have.
    (A local copy works too: just run `.\Prep-W11.ps1`.)
    A piped `irm | iex` run still works but cannot auto-reboot/resume - it
    falls back to telling you to reboot and re-run with -Resume.

 3. The first question is the build mode:
      [G] Gold image   - full build, then sysprep it as a template (the default)
      [I] In place     - build THIS virtual desktop and put it straight into service
      [D] Desktop      - build THIS physical PC or laptop in place, without the
                         VDI-only settings
      [B] Base install - full build and Arc baseline, NO sysprep prep and no
                         sysprep, so you can carry on customising the VM
      [S] Sysprep prep - the template/sysprep parts only, run on a [B] VM once
                         your customisations are done; ends at the sysprep prompt
    Add -InPlace, -Desktop, -BaseInstall or -SysprepOnly to the end of the
    one-liner to skip the question. [G], [I], [D] and [B] start from a fresh
    install. See "IN-PLACE MODE" and "BASE INSTALL + SYSPREP PREP" under .NOTES.

 4. Early on, the script prompts for a password for the standing admin
    account - note it down, you'll need it for console access until LAPS
    rotates it away post-deploy. It then asks whether clones should join a
    domain (domain, OU - checked against AD - and join account) and for a
    computer-name prefix (up to 8 characters). In place, it asks for this
    machine's full computer name instead of a prefix. [B] asks for the
    password only; the domain/naming questions are asked by [S]. Every mode
    except [S] also asks whether to install 7-Zip and SumatraPDF (default
    yes); add -CommonApps Yes or -CommonApps No to skip that question.
================================================================

.SYNOPSIS
    Windows 11 VDI golden image prep - run once on the template VM; it reboots
    itself between the two stages and prompts before sysprep.
    Stage 1:
    1. Adopts the logged-in local admin as the standing admin; disables the
       built-in Administrator
    2. Prompts for (optional) domain join details and a computer-name prefix, applied
       on each clone's own first boot rather than baked as one static value
    3. Detects VMware platform (via BIOS/SMBIOS) and installs/upgrades VMware Tools if out of date
    4. Installs Microsoft 365 Apps (64-bit, Monthly Enterprise, Shared Computer Licensing for VDI)
    5. Installs new Teams machine-wide (with VDI/AVD optimisation reg key)
    6. Installs common apps (7-Zip, SumatraPDF) via winget - optional
    7. Installs the FSLogix agent, dormant until profile containers are enabled
    8. Removes provisioned + installed bloatware appx packages
    9. Disables consumer content / suggested apps so clones stay clean
    10. Sweeps unprovisioned appx packages (sysprep blockers)
    11. Decrypts C: and stops clones self-encrypting (BitLocker / device encryption)
    12. Sets UK regional/time settings
    13. Applies CE+/ISO 27001 baseline hardening
    14. Applies VDI performance optimisations (incl. default-profile UI settings)
    15. Clears temp and the Windows Update download cache
    16. Writes the sysprep unattend.xml, then reboots into stage 2
    Stage 2 (-Resume, started automatically after the reboot):
    17. Installs the Remote Desktop WebRTC redirector
    18. Re-sweeps appx, checks BitLocker, then prompts before sysprep /generalize
    [B] base install runs 1, 3-9 and 11-15 (BitLocker: device encryption blocked, no
    decrypt) and 17, then stops; [S] sysprep prep runs 1-2, 10-11, 15-16 and 18.

.NOTES
    Run elevated:  Set-ExecutionPolicy Bypass -Scope Process -Force; .\Prep-W11.ps1
    Each stage is logged to C:\ArcLogs\GoldImagePrep\ (transcript, timestamped per run).
    If a step fails, the script stops, closes the log and shows the error. Fix the
    cause and run it again - work already done is skipped.
    TICKET NOTES: alongside the transcript, every run appends a short plain-text
    summary of what it did, skipped or warned about to
    C:\ArcLogs\GoldImagePrep\TicketNotes.txt (one file per machine, a headed block
    per run, no passwords) and prints the notes at the end, ready to paste into
    the Autotask ticket. Any warning the script raises is included automatically.
    The notes file is deleted when sysprep starts, so it isn't copied into every
    clone: copy the notes into the ticket at the sysprep prompt. If you sysprep
    by hand instead, delete TicketNotes.txt first.
    7-Zip and SumatraPDF are optional (asked at the start, default yes) and install
    via winget, so they always pull the current published version; Office, Teams,
    WebRTC and FSLogix come from Microsoft's evergreen links.
    IN-PLACE MODE (-InPlace, or answer I to the first question): the same
    installs, hardening and tuning, but no appx sweep, no BitLocker decrypt
    or device-encryption block, no unattend.xml and no sysprep. The computer
    name and domain join are saved (join password DPAPI-encrypted) for stage
    2, which installs the WebRTC redirector, reminds you to verify
    Office/Teams, then renames/joins this machine with Add-Computer and
    offers the final reboot. Still VDI-tuned: for virtual desktops.
    DESKTOP MODE (-Desktop, or answer D): in place on a PHYSICAL PC or laptop,
    without the VDI-only steps. Office installs with normal activation (no
    shared computer licensing), Teams isn't marked as VDI, FSLogix and the
    WebRTC redirector are skipped, and the tuning keeps only the privacy/
    telemetry scheduled tasks (minus defrag) and the first-logon animation.
    Remote Desktop is left OFF (the baseline turns it on for VDI).
    BitLocker is left to Intune/GPO; stage 2 reports whether C: is encrypted.
    BASE INSTALL + SYSPREP PREP ([B] then [S]): splits [G] in two so the VM
    can be customised (and UAT'd) between the build and sysprep.
    [B] (-BaseInstall) runs everything in [G] stage 1 EXCEPT the
    sysprep-only parts: standing admin, VMware Tools, Office, Teams, the
    optional apps, FSLogix, bloatware removal, UK regional settings,
    CE+/ISO 27001 hardening, VDI tuning and cleanup. Device encryption is
    blocked so C: doesn't encrypt itself while you work, but nothing is
    decrypted. It reboots into stage 2, which installs the WebRTC redirector
    and stops. There is no domain-join or naming question, no appx sweep, no
    unattend.xml and no sysprep. Stage 2 leaves a marker that [S] checks for.
    If UAT needs domain users, join the VM for UAT, then leave the domain and
    reboot before [S] (and delete its computer account in AD afterwards).
    [S] (-SysprepOnly) is a single stage with no reboot, run on the
    customised VM: it re-confirms the standing admin password (needed for
    unattend.xml), asks the domain-join/naming questions, sweeps appx,
    decrypts BitLocker and blocks device encryption, clears temp/WU cache,
    writes unattend.xml (+ ArcDomainJoin.ps1), then shows the same sysprep
    prompt as [G] stage 2. Before changing anything it checks the VM and asks
    before carrying on if: no completed [B] run is found, the VM is
    domain-joined, a reboot is pending, or an agent with its own identity
    (SentinelOne, Sophos, Datto RMM) is installed - sysprep doesn't reset
    those, so every clone would share it. It then lists user profiles left by
    UAT and offers to delete them.
    Engineer guide: windows-build/docs/GoldImage-Confluence-Guide.md (Confluence:
    "Windows build standard: gold image or in place").
#>

#Requires -RunAsAdministrator
param(
    [switch]$Resume,       # -Resume = stage 2 (post-reboot): WebRTC redirector, then the mode's finish (sysprep prompt / rename+join / stop)
    [switch]$InPlace,      # -InPlace = deploy THIS machine (no sysprep); skips the build-mode question
    [switch]$Desktop,      # -Desktop = build THIS physical PC/laptop in place, without the VDI-only steps (implies -InPlace)
    [switch]$BaseInstall,  # -BaseInstall = [B] full build without the sysprep prep or sysprep; skips the build-mode question
    [switch]$SysprepOnly,  # -SysprepOnly = [S] sysprep/template prep only, on a customised [B] VM; skips the build-mode question
    [ValidateSet('Ask', 'Yes', 'No')]
    [string]$CommonApps = 'Ask'   # -CommonApps Yes/No = install 7-Zip and SumatraPDF or not, without asking
)
# Build mode. Script-scoped so the stage-2 resume task can pass it on.
if (([int]([bool]$InPlace -or [bool]$Desktop) + [int][bool]$BaseInstall + [int][bool]$SysprepOnly) -gt 1) {
    throw "Use only one of -InPlace/-Desktop, -BaseInstall or -SysprepOnly."
}
if ($Resume -and $SysprepOnly) {
    throw "-SysprepOnly is a single stage with no reboot - run it without -Resume."
}
$DeployInPlace     = [bool]$InPlace
$DeployDesktop     = [bool]$Desktop
$DeployBase        = [bool]$BaseInstall
$DeploySysprepOnly = [bool]$SysprepOnly
if ($DeployDesktop) { $DeployInPlace = $true }

# Version of this script, surfaced in the run banner/transcript so a build log
# unambiguously records which revision produced an image. Bump in lockstep with
# the CHANGELOG (all three gold-image scripts share one version); use a '-dev'
# suffix (e.g. 1.8.0-dev) while work accumulates under [Unreleased], and drop it
# when that work is cut to a released version.
$ScriptVersion = '1.10.0-dev'

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # Invoke-WebRequest is dramatically faster with the progress UI off
$Work = "$env:TEMP\VDIPrep"
New-Item -ItemType Directory -Path $Work -Force | Out-Null

# Pin the process's actual working directory to $Work. Running via `irm | iex`
# (piped, no backing script file) can leave the inherited working directory
# invalid, which breaks any native exe launch (Start-Process, or a bare
# call like `winget install ...`) with "the directory name is invalid".
Set-Location -Path $Work
[Environment]::CurrentDirectory = $Work

# Shared helper - checks the Uninstall registry (both native and WOW6432Node
# views) for a product already installed, so install steps below can skip
# work that's already done instead of always re-downloading/re-running.
function Test-InstalledProduct {
    param([string]$NameLike)
    $paths = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
             'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    return [bool](Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like $NameLike } | Select-Object -First 1)
}

# Shared helper - some HKLM keys (especially under \Policies) can have ACLs
# tightened past what -ErrorAction SilentlyContinue on Set-ItemProperty catches
# (it throws a terminating UnauthorizedAccessException), e.g. AllowNewsAndInterests
# under Policies\Microsoft\Dsh, which Microsoft has locked to SYSTEM/TrustedInstaller
# on some builds even for an elevated Administrator token. With $ErrorActionPreference
# = 'Stop' above, one denied write here would otherwise abort the whole run. These are
# best-effort baseline settings (see section 11 below), so warn and move on instead.
function Set-RegistryValue {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -ErrorAction Stop
    } catch {
        Write-BuildWarning "Could not set '$Name' under '$Path' - $($_.Exception.Message). Skipping; verify manually if this setting matters."
    }
}

# Shared helper - Start-Process -Wait blocks silently until the child exits, which
# looks identical to a hang during multi-minute silent installs (VMware Tools, Teams
# bootstrapper, WebRTC redirector, FSLogix). Poll with a heartbeat instead so a slow
# but healthy install doesn't get mistaken for a stuck one.
function Start-ProcessWithHeartbeat {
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

# ---------------------------------------------------------------
# Ticket notes - a short plain-English record of what this run did,
# skipped or warned about, kept separate from the transcript so it can go
# straight into the Autotask ticket. Every run appends a block to one file per
# machine, so a [B] run, its stage 2 and a later [S] run read top to bottom as
# one history. Each run's block is also printed to the console at the end.
# Plain text only (no markdown) so it pastes cleanly. Never records passwords.
# ---------------------------------------------------------------
$TicketNotesFile = "$env:SystemDrive\ArcLogs\GoldImagePrep\TicketNotes.txt"
$RunNotes        = [System.Collections.Generic.List[string]]::new()

function Add-TicketNote {
    param([string]$Text, [switch]$NoTime)
    $line = if ($NoTime) { $Text } else { "{0}  {1}" -f (Get-Date -Format 'HH:mm'), $Text.Trim() }
    $RunNotes.Add($line)
    try {
        $dir = Split-Path $TicketNotesFile
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path $TicketNotesFile -Value $line -Encoding UTF8 -ErrorAction Stop
    } catch { }   # notes are best-effort - never stop a build over them
}

function Start-TicketNotes {
    # Header for this run's block: what, where, when, who, which script version.
    param([string]$Title)
    Add-TicketNote -NoTime ""
    Add-TicketNote -NoTime "W11 build - $Title"
    Add-TicketNote -NoTime ("Machine: {0}   Date: {1}   Run by: {2}\{3}   Script: Prep-W11.ps1 v{4}" -f `
        $env:COMPUTERNAME, (Get-Date -Format 'dd/MM/yyyy HH:mm'), $env:USERDOMAIN, $env:USERNAME, $ScriptVersion)
}

function Show-TicketNotes {
    # Print the notes to the console (and so the transcript) for copying: the
    # whole file, so the end of a stage 2 shows stage 1 as well. Each run is
    # its own block with a header, so after an [S] run just copy the last
    # block if the earlier ones are already on the ticket.
    $lines = if (Test-Path $TicketNotesFile) { Get-Content -Path $TicketNotesFile } else { $RunNotes }
    if (-not $lines) { return }
    Write-Host "`n---------------- TICKET NOTES (copy into the ticket) ----------------" -ForegroundColor Cyan
    $lines | ForEach-Object { Write-Host $_ }
    Write-Host "----------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host "Saved to $TicketNotesFile (all runs on this machine, newest at the bottom)." -ForegroundColor DarkGray
}

function Complete-Run {
    # Every way out of a run: show the notes, then close the transcript.
    Show-TicketNotes
    try { Stop-Transcript | Out-Null } catch { }
}

# Warnings about the build go through Write-BuildWarning, which also adds them
# to the ticket notes, so a skipped or failed step can't be missed when the
# notes are pasted. Prompts that just ask again (a mistyped password, an OU
# typo) use the plain Write-Warning cmdlet and stay out of the notes.
function Write-BuildWarning {
    param([Parameter(Position = 0)][string]$Message)
    Write-Warning -Message $Message
    Add-TicketNote "WARNING: $($Message.Trim())"
}

# Shared helper - report an installer's exit code rather than discarding it, so
# a failed install shows in the log instead of passing silently. 0 and 3010
# (success, reboot required) count as success.
function Write-InstallResult {
    param($ExitCode, [string]$Label)
    if ($ExitCode -in 0, 3010) {
        Write-Host "  $Label succeeded (exit code $ExitCode)." -ForegroundColor Green
        Add-TicketNote "$Label - done."
    }
    else { Write-BuildWarning "$Label failed (exit code $ExitCode) - check it and install manually if needed." }
}

# Shared helpers for the VDI-optimisation step. Both GUARD against the target
# not existing (Server lacks some services; task names vary by build) and
# warn-and-continue, so an optimisation can never abort a build.
function Disable-ServiceSafe {
    param([string]$Name)
    if (Get-Service -Name $Name -ErrorAction SilentlyContinue) {
        try {
            Set-Service -Name $Name -StartupType Disabled -ErrorAction Stop
            Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
            Write-Host "  service disabled: $Name"
        } catch { Write-BuildWarning "  could not disable service '$Name' - $($_.Exception.Message)" }
    }
}

function Disable-ScheduledTaskSafe {
    param([string]$TaskPath, [string]$TaskName)
    if (Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue) {
        try {
            Disable-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction Stop | Out-Null
            Write-Host "  task disabled: $TaskPath$TaskName"
        } catch { Write-BuildWarning "  could not disable task '$TaskPath$TaskName' - $($_.Exception.Message)" }
    }
}

function Disable-VDIServices {
    # Overhead services to disable on a shared/non-persistent VM. Guarded, so a
    # SKU missing a service (e.g. Xbox on Server) is simply skipped. NB: leaves
    # WSearch/Spooler/UsoSvc/CDPSvc alone. SysMain is deliberately NOT here -
    # Windows actively restores it at servicing / clone first-boot, so the image
    # is the wrong layer to enforce it and the payoff on SSD-backed VDI is marginal
    # (enforce via GPO if ever needed). These services are not Windows-restored, so
    # a single stage-1 pass holds through the reboot.
    'WerSvc','MapsBroker','CscService','XblAuthManager','XblGameSave','XboxGipSvc','XboxNetApiSvc' |
        ForEach-Object { Disable-ServiceSafe -Name $_ }
}

# Shared helper - safely embeds an arbitrary string (domain name, OU, username,
# password) as a single-quoted PowerShell string literal inside a larger script
# built by this outer script, so nothing in the value (quotes, $, backticks) can
# break out of its literal context or get interpolated at the wrong time.
function ConvertTo-PSStringLiteral {
    param([string]$Value)
    "'" + $Value.Replace("'", "''") + "'"
}

# ---------------------------------------------------------------
# Two-stage build support. Stage 1 (default) installs/configures and
# writes the answer file, then reboots to flush pending operations
# (VMware Tools install, locale change). A one-time logon-triggered
# scheduled task relaunches this same script as stage 2 (-Resume), which
# re-sweeps appx (a reboot can let the Store re-provision packages) and
# then prompts before syspreping. Requires the download-and-run
# invocation (a real script file on disk) - it cannot resume an
# `irm | iex` piped run, which has no file to relaunch.
# ---------------------------------------------------------------
$ResumeTaskName = "ArcGoldImageResume"
# In-place mode only: the computer name and domain-join details collected in
# stage 1, handed to stage 2, which does the rename/join and deletes the file.
# Written with Export-Clixml; the join password inside is DPAPI-encrypted to
# this machine and the file is locked to Administrators and SYSTEM - never
# plaintext on disk.
$InPlaceStateFile = "$env:SystemDrive\ArcLogs\GoldImagePrep\InPlaceDeploy.clixml"
# Base-install mode only: marks a [B] build so a manual "-Resume" that forgot
# -BaseInstall still finishes as a base install (no sysprep prompt). Removed
# when [B] stage 2 completes, and by [G]/[I]/[D]/[S] runs.
$BaseMarkerFile   = "$env:SystemDrive\ArcLogs\GoldImagePrep\BaseInstall.marker"
# Written when a [B] stage 2 finishes; [S] checks for it (a VM with no
# completed base install would be sysprepped without the build) and removes
# it when sysprep starts.
$BaseDoneFile     = "$env:SystemDrive\ArcLogs\GoldImagePrep\BaseInstall.complete"

function Get-ImageAgents {
    # Agents that register the machine with their own unique ID. Sysprep
    # doesn't reset that ID, so an agent installed in the image is shared by
    # every clone (duplicate devices in the console, broken policy and
    # telemetry). They belong on each clone, after deployment.
    $found = @()
    if (Get-Service -Name SentinelAgent -ErrorAction SilentlyContinue) { $found += 'SentinelOne' }
    if (Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Sophos*' }) { $found += 'Sophos' }
    if (Get-Service -Name CagService -ErrorAction SilentlyContinue) { $found += 'Datto RMM agent' }
    return $found
}

function Get-PendingReboot {
    # Reasons a reboot is outstanding. Sysprep on a machine with servicing
    # or an installer still waiting for a reboot fails or generalises a
    # half-finished install.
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

function Invoke-AppxSweep {
    # Remove appx packages installed for a user but NOT provisioned for all
    # users - the classic "Sysprep was not able to validate" blocker (Store
    # auto-updates and per-user installs create them silently).
    Write-Host "== Sweeping unprovisioned appx packages (sysprep blockers) ==" -ForegroundColor Cyan
    $provisioned = (Get-AppxProvisionedPackage -Online).DisplayName
    $swept = 0
    Get-AppxPackage -AllUsers | Where-Object {
        $_.Name -notin $provisioned -and -not $_.IsFramework -and -not $_.NonRemovable
    } | ForEach-Object {
        Write-Host "  removing unprovisioned: $($_.Name)"
        Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue
        $swept++
    }
    Add-TicketNote "Appx sweep (sysprep blockers) - $swept unprovisioned package(s) removed."
}

function Register-GoldImageResume {
    # Schedule this script to relaunch as stage 2 at the next logon of the
    # current admin, elevated (RunLevel Highest) so sysprep can run without a
    # UAC prompt. Returns $false if there's no script file to relaunch.
    $resumeArgs = if ($DeployDesktop) { "-Resume -Desktop" } elseif ($DeployInPlace) { "-Resume -InPlace" } elseif ($DeployBase) { "-Resume -BaseInstall" } else { "-Resume" }
    if (-not $PSCommandPath) {
        Write-BuildWarning "No script file on disk (looks like an 'irm | iex' run) - cannot auto-resume."
        Write-BuildWarning "Reboot manually, then re-run the downloaded script with $resumeArgs to finish."
        return $false
    }
    try {
        $action    = New-ScheduledTaskAction -Execute "powershell.exe" `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -File `"$PSCommandPath`" $resumeArgs"
        # Stage 2 runs as the standing admin - the auto-logon account, which
        # the script may have just created - not necessarily who runs stage 1.
        $taskUser  = if ($StandingAdminReady) { "$env:COMPUTERNAME\$AdminUser" } else { "$env:USERDOMAIN\$env:USERNAME" }
        $trigger   = New-ScheduledTaskTrigger -AtLogOn -User $taskUser
        $principal = New-ScheduledTaskPrincipal -UserId $taskUser -LogonType Interactive -RunLevel Highest
        # A VM can report as "on battery", which the default task settings would
        # block; no execution time limit so it isn't killed while waiting at the
        # sysprep prompt. No start-delay set, so it fires as promptly as the
        # AtLogOn trigger allows.
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $ResumeTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
        return $true
    } catch {
        Write-BuildWarning "Could not register the stage-2 resume task: $($_.Exception.Message)"
        return $false
    }
}

$WinlogonKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"

function Set-TemplateAutoLogon {
    # TEMPORARY one-shot auto-logon on the TEMPLATE, so that after the stage-1
    # reboot the box logs in by itself and the resume scheduled task fires
    # stage 2 with nobody at the console. AutoLogonCount=1 limits it to a single
    # automatic logon. This is DISTINCT from the clone's own one-shot AutoLogon
    # baked into unattend.xml (that one is for the clone at OOBE). This template
    # copy is scrubbed by Clear-TemplateAutoLogon at the very start of stage 2 -
    # i.e. before the sysprep prompt - so it can never survive into the image.
    param([string]$User, [string]$PlainPassword)
    Set-ItemProperty -Path $WinlogonKey -Name AutoAdminLogon    -Value "1"
    Set-ItemProperty -Path $WinlogonKey -Name DefaultUserName   -Value $User
    Set-ItemProperty -Path $WinlogonKey -Name DefaultDomainName -Value $env:COMPUTERNAME
    Set-ItemProperty -Path $WinlogonKey -Name DefaultPassword   -Value $PlainPassword
    New-ItemProperty  -Path $WinlogonKey -Name AutoLogonCount -Value 1 -PropertyType DWord -Force | Out-Null
}

function Clear-TemplateAutoLogon {
    # Remove the temporary template auto-logon set above. Safe to call even if it
    # was never set. Leaves DefaultUserName/DefaultDomainName (harmless - just
    # pre-fills the last user); only the secret + the enable flags are removed.
    Set-ItemProperty    -Path $WinlogonKey -Name AutoAdminLogon -Value "0" -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $WinlogonKey -Name DefaultPassword -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $WinlogonKey -Name AutoLogonCount  -ErrorAction SilentlyContinue
}

function Read-InPlaceComputerName {
    # In-place mode: the machine's own final name (no random suffix - there is
    # only one machine). Blank keeps the current name. NetBIOS rules: 1-15
    # letters, digits or hyphens, not all digits, no leading/trailing hyphen.
    while ($true) {
        $n = (Read-Host "  Computer name for this machine (blank = keep '$env:COMPUTERNAME')").Trim()
        if (-not $n) { return $null }
        if ($n -match '^(?![0-9]+$)(?!-)[A-Za-z0-9-]{1,15}(?<!-)$') { return $n }
        Write-Warning "'$n' is not a valid computer name: 1-15 letters, digits or hyphens, not all digits, not starting or ending with a hyphen."
    }
}

function Invoke-InPlaceRenameJoin {
    # In-place stage 2: rename and/or join the domain in one step
    # (Add-Computer -NewName), using what stage 1 saved. Done at the END of
    # stage 2, not in stage 1, so a domain join can't break the auto-logon
    # handoff between the stages (a renamed machine, domain logon banners or
    # LAPS rotating the admin password would all stop it). Returns $true when
    # a reboot is needed to finish. A failure warns and carries on: the build
    # itself is done, and the machine can be joined by hand.
    param($State)
    $newName = $State.ComputerName
    if ($newName -and $newName -ieq $env:COMPUTERNAME) { $newName = $null }
    if ($State.DomainName) {
        Write-Host "== Joining $($State.DomainName)$(if ($newName) { " as $newName" }) ==" -ForegroundColor Cyan
        $params = @{ DomainName = $State.DomainName; Credential = $State.Credential; Force = $true; ErrorAction = 'Stop' }
        if ($newName)        { $params.NewName = $newName }
        if ($State.OUPath)   { $params.OUPath  = $State.OUPath }
        for ($i = 1; $i -le 3; $i++) {
            try {
                Add-Computer @params
                Write-Host "  joined $($State.DomainName)$(if ($newName) { " and renamed to $newName" }) - takes effect at the reboot." -ForegroundColor Green
                return $true
            } catch {
                if ($i -lt 3) {
                    Write-Warning "  join attempt $i failed: $($_.Exception.Message.Trim()) - retrying in 15 seconds..."
                    Start-Sleep -Seconds 15
                } else {
                    Write-BuildWarning "  domain join FAILED: $($_.Exception.Message.Trim())"
                    Write-BuildWarning "  The build is complete - join this machine to $($State.DomainName) by hand."
                }
            }
        }
    }
    if ($newName) {
        Write-Host "== Renaming this machine to $newName ==" -ForegroundColor Cyan
        try {
            Rename-Computer -NewName $newName -Force -ErrorAction Stop
            Write-Host "  renamed to $newName - takes effect at the reboot." -ForegroundColor Green
            return $true
        } catch {
            Write-BuildWarning "  rename FAILED: $($_.Exception.Message.Trim()) - rename it by hand."
        }
    }
    return $false
}

function Install-WebRtcRedirector {
    # Remote Desktop WebRTC Redirector Service - enables Teams media optimisation
    # for sessions connected via AVD/W365. Harmless but inert on plain RDS; remove
    # the stage-2 call if these hosts will never be AVD session hosts. Runs in
    # stage 2 because on a fresh build its service can't start until stage 1's
    # reboot has happened: the MSI fails with error 1920 and rolls back (seen on
    # both W11 25H2 and WS2025 RDSH). Optional, so a failure warns instead of
    # stopping before the sysprep prompt.
    Write-Host "== Installing Remote Desktop WebRTC Redirector ==" -ForegroundColor Cyan
    if (Test-InstalledProduct -NameLike "Remote Desktop WebRTC Redirector Service*") {
        Write-Host "  WebRTC Redirector Service already installed - skipping." -ForegroundColor Green
        return
    }
    try {
        $rtc = "$Work\webrtc.msi"
        Invoke-WebRequest -Uri "https://aka.ms/msrdcwebrtcsvc/msi" -OutFile $rtc
        $code = Start-ProcessWithHeartbeat -FilePath msiexec -ArgumentList "/i `"$rtc`" /qn /norestart" -Label "WebRTC Redirector install"
        Write-InstallResult -ExitCode $code -Label "WebRTC Redirector install"
        Remove-Item $rtc -Force -ErrorAction SilentlyContinue
    } catch {
        Write-BuildWarning "WebRTC Redirector install failed - $($_.Exception.Message). Install it manually before sysprep if these hosts need Teams media optimisation."
    }
}

function Invoke-SysprepPrompt {
    # The end of a gold-image build ([G] stage 2, or [S]): check BitLocker and
    # agents, remind about Office/Teams, show the ticket notes, then ask before
    # generalising. Closes the transcript either way - the caller just returns.
    param([string]$RerunHint)
    $blv = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
    if ($blv -and $blv.VolumeStatus -ne 'FullyDecrypted') {
        Write-BuildWarning "C: is not fully decrypted ($($blv.VolumeStatus)) - sysprep will refuse it. Resolve before generalising."
    } else {
        Write-Host "  C: fully decrypted." -ForegroundColor Green
        Add-TicketNote "BitLocker check before sysprep - C: fully decrypted."
    }

    $agents = @(Get-ImageAgents)
    if ($agents) {
        Write-BuildWarning ("Installed in the image: {0}. Sysprep doesn't reset their IDs, so every clone would share them - uninstall them (or follow the vendor's golden-image steps) before you answer yes, and install them on each clone instead." -f ($agents -join ', '))
    }

    Write-Host "`n*** BEFORE YOU SYSPREP ***" -ForegroundColor Yellow
    Write-Host "  - Verify Office / Teams launch." -ForegroundColor Yellow
    Write-Host "  - Don't install agents with their own ID (SentinelOne, Sophos, Datto RMM) in the image:" -ForegroundColor Yellow
    Write-Host "    every clone would share it. Install them on each clone straight after deployment." -ForegroundColor Yellow
    Write-Host "  (You can do that in another window - this prompt will wait.)" -ForegroundColor DarkGray
    Add-TicketNote "Ready to sysprep. Outstanding on each clone: install agents (SentinelOne/Datto RMM etc.) after deployment."

    # Show the notes now, while they can still be copied: the notes file is
    # deleted when sysprep starts, so it isn't copied into every clone.
    Show-TicketNotes
    Write-Host "  Copy the ticket notes above into the ticket NOW - $TicketNotesFile is deleted when sysprep starts," -ForegroundColor Yellow
    Write-Host "  so it isn't copied into every clone." -ForegroundColor Yellow

    Write-Host "`nReady to generalise. This will run:" -ForegroundColor Green
    Write-Host "  C:\Windows\System32\Sysprep\sysprep.exe /oobe /generalize /shutdown /unattend:C:\Windows\Panther\unattend.xml" -ForegroundColor Green
    $go = Read-Host "Run sysprep /generalize /shutdown now? (y/N)"
    if ($go -match '^[Yy]') {
        Write-Host "  syspreping - the VM will shut down when done. Snapshot/clone the template after it powers off." -ForegroundColor Cyan
        Remove-Item -LiteralPath $BaseDoneFile -Force -ErrorAction SilentlyContinue
        try { Stop-Transcript | Out-Null } catch { }
        Remove-Item -LiteralPath $TicketNotesFile -Force -ErrorAction SilentlyContinue
        & C:\Windows\System32\Sysprep\sysprep.exe /oobe /generalize /shutdown /unattend:C:\Windows\Panther\unattend.xml
        return
    }
    Write-Host "  Skipped. When ready, sysprep manually with the command above, or $RerunHint." -ForegroundColor Yellow
    Write-Host "  REMINDER: delete $TicketNotesFile before you sysprep by hand (copy it into the ticket first)," -ForegroundColor Yellow
    Write-Host "  or it is copied into every clone." -ForegroundColor Yellow
    Add-TicketNote "Sysprep NOT run (declined at the prompt) - template not yet generalised. Delete TicketNotes.txt before syspreping by hand."
    try { Stop-Transcript | Out-Null } catch { }
}

# ---------------------------------------------------------------
# Transcript logging - full run output captured for troubleshooting
# failed image builds. trap closes the transcript and then stops the run
# if a later step throws (ErrorActionPreference is 'Stop' above). The
# break matters: without it PowerShell carries on after the error with
# logging off. Steps that are allowed to fail have their own try/catch.
# ---------------------------------------------------------------
$LogDir  = "$env:SystemDrive\ArcLogs\GoldImagePrep"
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$LogFile = Join-Path $LogDir ("Prep-W11_{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
Start-Transcript -Path $LogFile -Append | Out-Null
# (try/catch, not -ErrorAction: "not transcribing" throws regardless of it.)
trap {
    # Record the failure in the ticket notes too, then show them and stop.
    try { Add-TicketNote "FAILED - script stopped at an error: $($_.Exception.Message.Trim()) (full detail in $LogFile)"; Complete-Run } catch {}
    break
}
Write-Host "Logging this run to $LogFile" -ForegroundColor DarkGray
Write-Host ("Prep-W11.ps1  v{0}" -f $ScriptVersion) -ForegroundColor Cyan

# ---------------------------------------------------------------
# STAGE 2 (-Resume): runs after the stage-1 reboot, relaunched by the
# one-time scheduled task. Tears down the stage-1->2 handoff, installs the
# WebRTC redirector (it needs the stage-1 reboot first), then finishes the
# mode: in place renames/joins, base install stops, gold image re-sweeps
# appx (the reboot may have let the Store re-provision packages), checks
# BitLocker and prompts before generalising. Returns before the stage-1
# body below, so none of the install/config steps run again.
# ---------------------------------------------------------------
if ($Resume) {
    # A manual "-Resume" re-run that forgot -Desktop: stage 1 saved the mode too.
    if (-not $DeployDesktop -and (Test-Path $InPlaceStateFile)) {
        try { if ((Import-Clixml -Path $InPlaceStateFile).Desktop) { $DeployDesktop = $true; $DeployInPlace = $true } } catch { }
    }
    # A manual "-Resume" re-run that forgot -InPlace is still in place if
    # stage 1 left its settings file (other modes' stage 1 deletes any stale one).
    if (-not $DeployInPlace -and (Test-Path $InPlaceStateFile)) { $DeployInPlace = $true }
    # Likewise a manual "-Resume" that forgot -BaseInstall is still a base
    # install if stage 1 left its marker - it must not offer sysprep.
    if (-not $DeployInPlace -and -not $DeployBase -and (Test-Path $BaseMarkerFile)) { $DeployBase = $true }

    Start-TicketNotes ("{0} - stage 2 (after reboot)" -f $(if ($DeployDesktop) { 'Desktop [D]' } elseif ($DeployInPlace) { 'In place [I]' } elseif ($DeployBase) { 'Base install [B]' } else { 'Gold image [G]' }))
    # First thing: tear down the stage-1 -> stage-2 handoff so nothing survives
    # into the image - remove the resume task and scrub the temporary template
    # auto-logon (incl. the plaintext DefaultPassword). Both happen here, well
    # before the sysprep prompt, so even answering "no" leaves a clean template.
    Unregister-ScheduledTask -TaskName $ResumeTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Clear-TemplateAutoLogon
    Add-TicketNote "Stage 1 reboot done; stage-2 resume task and temporary auto-logon removed."
    Write-Host "== Resuming (stage 2) after reboot ==" -ForegroundColor Cyan

    # The WebRTC redirector only serves virtual desktop (AVD/Windows 365) sessions.
    if ($DeployDesktop) {
        Write-Host "  physical desktop - no WebRTC redirector (it only serves virtual desktop sessions)."
        Add-TicketNote "WebRTC redirector - not installed (physical desktop)."
    } else {
        Install-WebRtcRedirector
    }

    if ($DeployInPlace) {
        # In place: no appx sweep, BitLocker check or sysprep - those only
        # exist to make an image generalise. Remind about what's left, then do
        # the rename/join stage 1 asked for, then the final reboot.
        Write-Host "  in-place deploy: no sysprep." -ForegroundColor Cyan
        Write-Host "`n*** BEFORE THIS MACHINE GOES INTO SERVICE ***" -ForegroundColor Yellow
        Write-Host "  - Verify Office / Teams launch." -ForegroundColor Yellow
        if ($DeployDesktop) {
            # Desktop mode leaves BitLocker to Intune/GPO, which also back up the
            # recovery key - the script never handles one. Just report the state.
            $blv = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
            if ($blv -and $blv.VolumeStatus -eq 'FullyEncrypted' -and $blv.ProtectionStatus -eq 'On') {
                Write-Host "  - C: is BitLocker-encrypted - check its recovery key is backed up to AD/Entra." -ForegroundColor Yellow
                Add-TicketNote "BitLocker - C: encrypted and protected; check the recovery key is backed up to AD/Entra."
            } elseif ($blv -and $blv.VolumeStatus -eq 'FullyEncrypted') {
                # Typical of Windows device encryption before a backup: the key is
                # in the clear on disk and stored nowhere else yet.
                Write-Host "  - C: is encrypted but protection is SUSPENDED/OFF (device encryption waiting for a key backup) - make sure Intune/GPO turns BitLocker on and backs the recovery key up to AD/Entra." -ForegroundColor Yellow
                Add-TicketNote "BitLocker - C: encrypted but protection suspended/off; Intune/GPO must turn it on and back up the recovery key."
            } else {
                $blState = if ($blv) { $blv.VolumeStatus } else { 'BitLocker not available' }
                Write-Host "  - C: is NOT BitLocker-encrypted ($blState) - make sure Intune/GPO turns it on and backs the recovery key up to AD/Entra." -ForegroundColor Yellow
                Add-TicketNote "BitLocker - C: NOT encrypted ($blState); Intune/GPO must turn it on and back up the recovery key."
            }
        }

        $state = $null
        if (Test-Path $InPlaceStateFile) {
            try {
                $state = Import-Clixml -Path $InPlaceStateFile
                if ($state.JoinPassword) {
                    Add-Type -AssemblyName System.Security
                    $jp = [System.Text.Encoding]::UTF8.GetString([System.Security.Cryptography.ProtectedData]::Unprotect(
                        [Convert]::FromBase64String($state.JoinPassword), $null, 'LocalMachine'))
                    $state.Credential = New-Object System.Management.Automation.PSCredential($state.JoinUser, (ConvertTo-SecureString $jp -AsPlainText -Force))
                    $jp = $null
                }
            }
            catch { Write-BuildWarning "Couldn't read the saved name/domain settings ($InPlaceStateFile): $($_.Exception.Message.Trim()) - rename/join this machine by hand." }
        }
        $needReboot = $false
        if ($state) { $needReboot = Invoke-InPlaceRenameJoin -State $state }
        Remove-Item -LiteralPath $InPlaceStateFile -Force -ErrorAction SilentlyContinue

        if ($needReboot) {
            $go = Read-Host "`nReboot now to finish the rename/domain join? (Y/n)"
            if ($go -notmatch '^[Nn]') {
                Write-Host "  rebooting - the build is complete." -ForegroundColor Green
                Add-TicketNote "Build complete - rebooted to finish the rename/domain join."
                Add-TicketNote "Outstanding: verify Office/Teams."
                Complete-Run
                Restart-Computer -Force
                return
            }
            Write-Host "  Skipped. Reboot when ready - the new name/domain takes effect then." -ForegroundColor Yellow
            Add-TicketNote "Build complete - reboot still needed for the rename/domain join to take effect."
        } else {
            Write-Host "`
Build complete - no rename or domain join to finish, no reboot needed." -ForegroundColor Green
            Add-TicketNote "Build complete - no rename or domain join requested."
        }
        Add-TicketNote "Outstanding: verify Office/Teams."
        Complete-Run
        return
    }

    if ($DeployBase) {
        # Base install: the build is done. No appx sweep, BitLocker decrypt,
        # unattend.xml or sysprep - those are the [S] sysprep prep, run after
        # the customisations.
        Remove-Item -LiteralPath $BaseMarkerFile -Force -ErrorAction SilentlyContinue
        New-Item -ItemType File -Path $BaseDoneFile -Force | Out-Null
        Write-Host "`nBase install complete - apps, Arc baseline hardening and VDI tuning are in place." -ForegroundColor Green
        Write-Host "`n*** NEXT ***" -ForegroundColor Yellow
        Write-Host "  - Carry on with your customisations and UAT. If UAT needs domain users, join it for UAT, then leave" -ForegroundColor Yellow
        Write-Host "    the domain and reboot before [S]. Install agents (SentinelOne, Datto RMM, backup) on the clones, not here." -ForegroundColor Yellow
        Write-Host "  - When you're done, prep it as a template and sysprep by running this script again and choosing [S]:" -ForegroundColor Yellow
        Write-Host "      & '$PSCommandPath' -SysprepOnly" -ForegroundColor Yellow
        Add-TicketNote "Base install complete - VM left in a workgroup, not sysprepped, ready for customisation."
        Add-TicketNote "Outstanding: customise and UAT (leave the domain and reboot first if joined for UAT); then run the script with -SysprepOnly [S] to template and sysprep. Agents go on each clone, not in the image."
        Complete-Run
        return
    }

    # Signed in as the built-in Administrator for stage 1, its profile would
    # be copied into every clone. The account is disabled by now, so remove
    # the profile (unless it's somehow in use).
    $bp = Get-CimInstance Win32_UserProfile | Where-Object { $_.SID -like 'S-1-5-*-500' -and -not $_.Loaded }
    $ba = Get-LocalUser | Where-Object { $_.SID.Value -like 'S-1-5-*-500' }
    if ($bp -and $ba -and -not $ba.Enabled) {
        try {
            $bp | Remove-CimInstance -ErrorAction Stop
            Write-Host "  built-in Administrator's profile ($($bp.LocalPath)) removed from the template." -ForegroundColor Green
            Add-TicketNote "Built-in Administrator's profile ($($bp.LocalPath)) removed from the template."
        } catch { Write-BuildWarning "Could not remove the built-in Administrator's profile ($($bp.LocalPath)) - $($_.Exception.Message.Trim()). Delete it before sysprep." }
    }
    # defaultuser0 is a temporary account Windows setup (OOBE) sometimes leaves
    # behind, with its profile. Nothing uses it; remove both so they aren't in
    # every clone.
    $du = Get-LocalUser -Name 'defaultuser0' -ErrorAction SilentlyContinue
    $dp = Get-CimInstance Win32_UserProfile | Where-Object { $_.LocalPath -like '*\defaultuser0' -and -not $_.Loaded }
    if ($du -or $dp) {
        try {
            if ($dp) { $dp | Remove-CimInstance -ErrorAction Stop }
            if ($du) { Remove-LocalUser -Name 'defaultuser0' -ErrorAction Stop }
            Write-Host "  leftover Windows setup account defaultuser0 removed from the template." -ForegroundColor Green
            Add-TicketNote "Leftover Windows setup account defaultuser0$(if ($dp) { ' and its profile' }) removed from the template."
        } catch { Write-BuildWarning "Could not remove defaultuser0 - $($_.Exception.Message.Trim()). Delete its profile before sysprep." }
    }

    Invoke-AppxSweep
    Invoke-SysprepPrompt -RerunHint "re-run this script with -Resume"
    return
}

# ---------------------------------------------------------------
# Build mode. Gold image (the default): prep this VM as a template,
# then sysprep it for cloning. In place: build THIS machine and put it
# straight into service - the same installs, hardening and tuning, but
# no answer file, appx sweep, BitLocker decrypt or sysprep, and the
# name/domain join is applied to this machine at the end of stage 2.
# Desktop (-Desktop, or D) is in place on a PHYSICAL PC or laptop. It
# also drops the VDI-only steps: Office uses normal activation (no shared
# computer licensing), Teams isn't marked as VDI, no FSLogix or WebRTC
# redirector, only the privacy/telemetry part of the tuning, and Remote
# Desktop left off. BitLocker is left to Intune/GPO; stage 2 reports
# whether C: is encrypted.
# Base install: the gold-image build WITHOUT its sysprep-only parts, so the
# VM can be customised; Sysprep prep: ONLY those parts, run on the customised
# VM, ending at the sysprep prompt. Base + Sysprep prep = Gold image, with a
# customisation gap in the middle.
# -InPlace / -Desktop / -BaseInstall / -SysprepOnly skip the question.
# [G], [I], [D] and [B] start from a fresh install.
# ---------------------------------------------------------------
Write-Host "== Build mode ==" -ForegroundColor Cyan
if (-not ($DeployInPlace -or $DeployBase -or $DeploySysprepOnly)) {
    Write-Host "  [G] Gold image   - prep this VM as a template, then sysprep it for cloning"
    Write-Host "  [I] In place     - build THIS virtual desktop and put it straight into service (no sysprep)"
    Write-Host "  [D] Desktop      - build THIS physical PC or laptop in place, without the VDI-only settings"
    Write-Host "  [B] Base install - full build and Arc baseline, no sysprep prep, so you can keep customising"
    Write-Host "  [S] Sysprep prep - template/sysprep steps only, on a customised [B] VM, then the sysprep prompt"
    switch -Regex ((Read-Host "  Build mode? (G/i/d/b/s)").Trim()) {
        '^[Dd]' { $DeployDesktop = $true; $DeployInPlace = $true }
        '^[Ii]' { $DeployInPlace     = $true }
        '^[Bb]' { $DeployBase        = $true }
        '^[Ss]' { $DeploySysprepOnly = $true }
    }
}
# Stale hand-off files from an abandoned run of another mode would make
# stage 2 take the wrong path - remove any that don't belong to this mode.
if (-not $DeployInPlace) { Remove-Item -LiteralPath $InPlaceStateFile -Force -ErrorAction SilentlyContinue }
if (-not $DeployBase)    { Remove-Item -LiteralPath $BaseMarkerFile   -Force -ErrorAction SilentlyContinue }
# A new build of any kind replaces an earlier base install; only [S] reads it.
if (-not $DeploySysprepOnly) { Remove-Item -LiteralPath $BaseDoneFile -Force -ErrorAction SilentlyContinue }

Start-TicketNotes $(if ($DeployDesktop) { 'Desktop [D] - stage 1' } elseif ($DeployInPlace) { 'In place [I] - stage 1' } elseif ($DeployBase) { 'Base install [B] - stage 1' } elseif ($DeploySysprepOnly) { 'Sysprep prep [S]' } else { 'Gold image [G] - stage 1' })

if ($DeployDesktop) {
    Write-Host "  desktop: this PC is built for service - normal Office activation, no VDI settings, no sysprep." -ForegroundColor Green
} elseif ($DeployInPlace) {
    Write-Host "  in place: this machine is built for service - no answer file, no sysprep." -ForegroundColor Green
} elseif ($DeployBase) {
    Write-Host "  base install: full build and Arc baseline, then stop - no answer file, appx sweep, BitLocker decrypt or sysprep." -ForegroundColor Green
    Write-Host "  Run this script again with [S] (-SysprepOnly) once your customisations are done." -ForegroundColor Green
    New-Item -ItemType File -Path $BaseMarkerFile -Force | Out-Null
} elseif ($DeploySysprepOnly) {
    Write-Host "  sysprep prep: template/sysprep steps only (no installs or baseline), then the sysprep prompt." -ForegroundColor Green

    # Checks before anything changes: this mode expects a finished [B] VM,
    # out of the domain, with nothing waiting for a reboot and no agent that
    # would give every clone the same identity.
    $issues = @()
    if (-not (Test-Path $BaseDoneFile)) {
        $issues += "No completed [B] base install found on this VM ($BaseDoneFile is missing). [S] does NOT do the installs or the baseline."
    }
    if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
        $issues += "This VM is joined to $((Get-CimInstance Win32_ComputerSystem).Domain). Generalising a domain-joined machine isn't supported - leave the domain (back to a workgroup), reboot, then run [S] again. Delete its computer account in AD afterwards."
    }
    $rebootWhy = @(Get-PendingReboot)
    if ($rebootWhy) {
        $issues += "A reboot is pending ($($rebootWhy -join '; ')). Sysprep can fail or capture a half-finished install - reboot, then run [S] again."
    }
    $agents = @(Get-ImageAgents)
    if ($agents) {
        $issues += "Installed: $($agents -join ', '). Sysprep doesn't reset their IDs, so every clone would share them - uninstall them (or follow the vendor's golden-image steps) and install them on each clone instead."
    }
    if ($issues) {
        $issues | ForEach-Object { Write-BuildWarning "  $_" }
        if ((Read-Host "  Continue anyway? (y/N)") -notmatch '^[Yy]') {
            Write-Host "  Stopped - nothing changed." -ForegroundColor Yellow
            Add-TicketNote "Stopped at the pre-checks - nothing changed."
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
        Write-Host "  User profiles on this VM besides yours (UAT or customisation):" -ForegroundColor Yellow
        $uat | ForEach-Object { Write-Host ("    {0}{1}" -f $_.LocalPath, $(if ($_.Loaded) { '  (signed in - sign that user out first)' })) }
        Write-Host "  Left here, they are copied into every clone, with any cached Office/Teams sign-in." -ForegroundColor Yellow
        if ((Read-Host "  Delete these profiles now? (y/N)") -match '^[Yy]') {
            foreach ($prof in $uat) {
                if ($prof.Loaded) { Write-BuildWarning "Profile $($prof.LocalPath) is in use - not deleted. Sign that user out and delete it before sysprep."; continue }
                try {
                    $prof | Remove-CimInstance -ErrorAction Stop
                    Add-TicketNote "UAT/customisation profile deleted: $($prof.LocalPath)."
                } catch { Write-BuildWarning "Could not delete profile $($prof.LocalPath) - $($_.Exception.Message.Trim())" }
            }
        } else {
            Write-BuildWarning ("User profiles left in the template (copied into every clone): {0}" -f (($uat | ForEach-Object { $_.LocalPath }) -join ', '))
        }
    } else {
        Add-TicketNote "No UAT/customisation user profiles to remove."
    }

    # Defensive: if a [B] stage 2 never ran, its resume task and template
    # auto-logon could still be here - clear them so neither reaches the image.
    Unregister-ScheduledTask -TaskName $ResumeTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Clear-TemplateAutoLogon
    Add-TicketNote "Cleared any leftover stage-2 resume task / temporary auto-logon."
} else {
    Write-Host "  gold image: this VM is prepped as a template and sysprepped at the end." -ForegroundColor Green
}

# ---------------------------------------------------------------
# 0. Standard local admin account - ADOPTS the currently logged-in
#    user as the standing admin; signed in as the built-in
#    Administrator, it CREATES the named admin (e.g. XXXAdmin) instead. Then disables the
#    built-in Administrator (found by SID -500, so renaming doesn't
#    fool it) - unless that's who is running the script.
# ---------------------------------------------------------------
Write-Host "== Configuring standard local admin account ==" -ForegroundColor Cyan

$AdminUser = $env:USERNAME
$cur     = Get-LocalUser -Name $AdminUser -ErrorAction SilentlyContinue
$builtin = Get-LocalUser | Where-Object { $_.SID.Value -like "S-1-5-*-500" }
$StandingAdminReady = $false

if (-not $cur) {
    Write-BuildWarning "'$AdminUser' is not a LOCAL account (domain/Entra?). Log in as the local admin the image should keep and rerun. Continuing without account changes."
} else {
    if ($builtin.Name -eq $AdminUser) {
        # Signed in as the built-in Administrator (a fresh Server install has
        # only that account): create - or adopt, if it already exists - the
        # named standing admin, instead of making the engineer create it, sign
        # out and back in first. Stage 2 then runs as that account.
        Write-Host "  You're signed in as the built-in Administrator, which ends up disabled." -ForegroundColor Cyan
        Write-Host "  The script creates the standing local admin for you (or uses it, if it already exists)." -ForegroundColor Cyan
        $reserved = @($builtin.Name, 'Administrator', 'Guest', 'DefaultAccount', 'WDAGUtilityAccount')
        while ($true) {
            $n = (Read-Host "  Name for the standing local admin account, e.g. XXXAdmin").Trim()
            if ($n -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,19}$' -and $reserved -notcontains $n) { break }
            Write-Warning "'$n' can't be used: 1-20 letters, digits, dots, hyphens or underscores, starting with a letter or digit, and not a built-in account name."   # input retry - not a ticket note
        }
        $AdminUser = $n
    }
    $existing = Get-LocalUser -Name $AdminUser -ErrorAction SilentlyContinue
    Write-Host "  set a password for '$AdminUser' - it becomes the account's real password now," -ForegroundColor Cyan
    if ($DeployInPlace -or $DeployBase) {
        Write-Host "  and it is used once for the automatic logon into stage 2." -ForegroundColor Cyan
    } elseif ($DeploySysprepOnly) {
        Write-Host "  and the same value is declared in unattend.xml so OOBE skips account creation on clones" -ForegroundColor Cyan
        Write-Host "  (if you're keeping the password set by the [B] run, just enter that again)." -ForegroundColor Cyan
    } else {
        Write-Host "  and the same value is declared in unattend.xml later so OOBE skips account creation." -ForegroundColor Cyan
    }
    Write-Host "  Use a password unique to this customer and store it in IT Glue now: LAPS rotates it after deployment, but you need it for console access until then." -ForegroundColor Cyan
    while ($true) {
        $AdminPasswordSecure  = Read-Host -AsSecureString "  Password for $AdminUser"
        $AdminPasswordConfirm = Read-Host -AsSecureString "  Confirm password"
        $p1 = [System.Net.NetworkCredential]::new('', $AdminPasswordSecure).Password
        $p2 = [System.Net.NetworkCredential]::new('', $AdminPasswordConfirm).Password
        if ($p1 -ne $p2) { Write-Warning "Passwords didn't match - try again."; continue }   # input retry - not a ticket note
        try {
            if ($existing) {
                Set-LocalUser -Name $AdminUser -Password $AdminPasswordSecure -PasswordNeverExpires $true -AccountNeverExpires `
                    -Description "Arc standing local admin - LAPS managed" -ErrorAction Stop
            } else {
                New-LocalUser -Name $AdminUser -Password $AdminPasswordSecure -PasswordNeverExpires -AccountNeverExpires `
                    -Description "Arc standing local admin - LAPS managed" -ErrorAction Stop | Out-Null
            }
            break
        } catch {
            # Usually the password policy (length/complexity) - ask again.
            Write-Warning "Couldn't set that password: $($_.Exception.Message.Trim()) - try another."   # input retry - not a ticket note
        }
    }
    $p1 = $null; $p2 = $null; $AdminPasswordConfirm = $null

    if (-not (Get-LocalGroupMember -Group "Administrators" -Member $AdminUser -ErrorAction SilentlyContinue)) {
        Add-LocalGroupMember -Group "Administrators" -Member $AdminUser
    }
    if ($existing) {
        Write-Host "  '$AdminUser' set as standing admin (LAPS rotates the password post-deploy)."
        Add-TicketNote "Standing local admin '$AdminUser' - password set (never expires), member of Administrators."
    } else {
        Write-Host "  '$AdminUser' created as standing admin (LAPS rotates the password post-deploy)." -ForegroundColor Green
        Add-TicketNote "Standing local admin '$AdminUser' - created by the script, password set (never expires), member of Administrators. Store the password in IT Glue."
    }
    if ($builtin.Enabled) {
        Disable-LocalUser -SID $builtin.SID
        Write-Host "  built-in Administrator '$($builtin.Name)' disabled."
        Add-TicketNote "Built-in Administrator '$($builtin.Name)' - disabled."
    } else {
        Write-Host "  built-in Administrator already disabled."
        Add-TicketNote "Built-in Administrator '$($builtin.Name)' - already disabled."
    }
    if ($AdminUser -ne $env:USERNAME) {
        Write-Host "  This session carries on as $env:USERNAME; sign in as '$AdminUser' from now on (stage 2 does so automatically)." -ForegroundColor Yellow
    }
    $StandingAdminReady = $true
}

# ---------------------------------------------------------------
# 1. Domain join + computer naming - gathered interactively now,
#    applied on EACH CLONE's own first logon (not baked as a single
#    static value, which would collide across every clone from this
#    one generalized image). unattend.xml's native ComputerName field
#    only supports a literal "*" for a fully random name, not a prefix
#    pattern, so a custom prefix needs a first-logon script instead of
#    the declarative Microsoft-Windows-UnattendedJoin component - which
#    conveniently also means Add-Computer's -NewName parameter can do
#    the rename AND domain join together in a single reboot, rather
#    than the classic rename-then-join-separately double reboot.
#    Both domain join and the naming prefix are optional/independent.
# ---------------------------------------------------------------
# Base install skips this: the domain/naming answers only matter to the
# answer file, which [S] writes - so [S] asks them instead.
$JoinDomain = $false; $DomainName = $null; $DomainOU = $null; $DomainJoinUser = $null; $DomainJoinPasswordPlain = $null
$NamePrefix = $null; $InPlaceName = $null; $AskCloneName = $false
if ($DeployBase) {
    Write-Host "== Domain join / computer naming - skipped in base install (asked by [S] sysprep prep) ==" -ForegroundColor Cyan
    Add-TicketNote "Domain join / naming: not set by the base install - left in a workgroup (set later by [S] for the clones)."
} else {
    if ($DeployInPlace) {
        Write-Host "== Domain join / computer naming (applied to this machine at the end of stage 2) ==" -ForegroundColor Cyan
        $JoinDomain = (Read-Host "  Join a domain? (y/N)") -match '^[Yy]'
    } else {
        Write-Host "== Domain join / computer naming (applied at first boot on each clone) ==" -ForegroundColor Cyan
        $JoinDomain = (Read-Host "  Join a domain on first boot? (y/N)") -match '^[Yy]'
    }
    if ($JoinDomain) {
        $DomainName     = Read-Host "  Domain FQDN (e.g. corp.contoso.com)"
        $DomainOU       = Read-Host "  Target OU distinguished name (blank = default Computers container)"
        $DomainJoinUser = Read-Host "  Domain join account username (e.g. svc-join)"
        do {
            $joinPwSecure  = Read-Host -AsSecureString "  Password for $DomainJoinUser"
            $joinPwConfirm = Read-Host -AsSecureString "  Confirm password"
            $p1 = [System.Net.NetworkCredential]::new('', $joinPwSecure).Password
            $p2 = [System.Net.NetworkCredential]::new('', $joinPwConfirm).Password
            if ($p1 -ne $p2) { Write-Warning "Passwords didn't match - try again." }   # input retry - not a ticket note
        } while ($p1 -ne $p2)
        $DomainJoinPasswordPlain = $p1
        $p1 = $null; $p2 = $null; $joinPwSecure = $null; $joinPwConfirm = $null
        # Validate the target OU actually exists in AD before baking it into every
        # clone. A typo here (e.g. "U=Single" for "OU=Single") is otherwise embedded
        # verbatim and fails the domain join on EVERY clone at first boot with an
        # opaque 0x2 "cannot find the file specified" (LDAP_NO_SUCH_OBJECT on the
        # missing container) - discovered only hours later, per clone. Bind with the
        # join creds: first to the domain root (proves AD is reachable AND the creds
        # are valid), then to the OU. If AD can't be reached from this build network,
        # warn and continue rather than block an offline prep.
        while ($DomainOU) {
            try {
                $rootDe = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$DomainName", $DomainJoinUser, $DomainJoinPasswordPlain)
                $rootDe.RefreshCache()   # force a real server read - .Guid/.NativeObject do NOT validate existence
            } catch {
                Write-BuildWarning "  Couldn't reach or authenticate to '$DomainName' from this build VM to validate the OU: $($_.Exception.Message.Trim())"
                Write-BuildWarning "  Skipping OU validation - DOUBLE-CHECK this DN is exactly right, the join uses it as typed: $DomainOU"
                break
            }
            try {
                $ouDe = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$DomainName/$DomainOU", $DomainJoinUser, $DomainJoinPasswordPlain)
                $ouDe.RefreshCache()     # force a real server read - throws "no such object" if the OU is missing
                Write-Host "  OU verified in AD: $DomainOU" -ForegroundColor Green
                break
            } catch {
                Write-Warning "  OU '$DomainOU' not found in '$DomainName' (AD reached and credentials OK, so that container does not exist - check for a typo, e.g. 'U=' instead of 'OU=')."
                $DomainOU = Read-Host "  Re-enter target OU distinguished name (blank = default Computers container)"
            }
        }
        Write-Host "  will join '$DomainName'$(if ($DomainOU) { " (OU: $DomainOU)" }) $(if ($DeployInPlace) { 'at the end of stage 2' } else { "on each clone's first boot" })." -ForegroundColor Green
        Add-TicketNote ("Domain join: {0}{1} using account '{2}' - {3}." -f $DomainName, $(if ($DomainOU) { " (OU: $DomainOU)" } else { ' (default Computers container)' }), $DomainJoinUser, $(if ($DeployInPlace) { 'applied at the end of stage 2' } else { "applied on each clone's first boot" }))
    } else {
        Write-Host "  skipping domain join - $(if ($DeployInPlace) { 'this machine stays' } else { 'clones stay' }) in a workgroup unless joined manually." -ForegroundColor Yellow
        Add-TicketNote "Domain join: none requested - $(if ($DeployInPlace) { 'this machine stays' } else { 'clones stay' }) in a workgroup."
    }

    if ($DeployInPlace) {
        $InPlaceName = Read-InPlaceComputerName
        if ($InPlaceName) {
            Write-Host "  will be renamed to $InPlaceName at the end of stage 2." -ForegroundColor Green
            Add-TicketNote "Computer name: will be renamed to $InPlaceName at the end of stage 2."
        } else {
            Write-Host "  keeping the current name, $env:COMPUTERNAME." -ForegroundColor Yellow
            Add-TicketNote "Computer name: keeping $env:COMPUTERNAME."
        }
        # Hand the name/join details to stage 2 (see $InPlaceStateFile). The join
        # password is DPAPI-encrypted to this MACHINE, not to the signed-in user
        # (Export-Clixml's own encryption): stage 2 can run as a standing admin
        # this run created, which couldn't read the signed-in user's key. The
        # file is then locked to Administrators and SYSTEM.
        $joinPw = $null
        if ($JoinDomain) {
            Add-Type -AssemblyName System.Security
            $joinPw = [Convert]::ToBase64String([System.Security.Cryptography.ProtectedData]::Protect(
                [System.Text.Encoding]::UTF8.GetBytes($DomainJoinPasswordPlain), $null, 'LocalMachine'))
        }
        @{ ComputerName = $InPlaceName; DomainName = $DomainName; OUPath = $DomainOU; JoinUser = $DomainJoinUser; JoinPassword = $joinPw; Desktop = $DeployDesktop } |
            Export-Clixml -Path $InPlaceStateFile -Force
        & icacls.exe $InPlaceStateFile /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F' | Out-Null
        $joinPw = $null; $DomainJoinPasswordPlain = $null
    } else {
        $NamePrefix = (Read-Host "  Computer name prefix, e.g. XXX-VDI (blank = Windows' random name; ? = type each clone's name at its first boot)").Trim()
        if ($NamePrefix -eq '?') {
            # Specific names (e.g. XXX-VDI01, XXX-VDI02): each clone's first boot
            # opens a window asking for its name before the rename/join.
            $NamePrefix = $null; $AskCloneName = $true
            Write-Host "  each clone asks for its computer name at its first boot (someone types it at the console), then renames$(if ($JoinDomain) { ' and joins' })." -ForegroundColor Green
            Add-TicketNote "Clone naming: name typed at each clone's first boot (console), not automatic."
        } elseif ($NamePrefix) {
            $maxPrefixLen = 15 - 1 - 6   # 15-char NetBIOS limit, minus "-" separator and a 6-char random suffix
            if ($NamePrefix.Length -gt $maxPrefixLen) {
                Write-BuildWarning "Prefix '$NamePrefix' too long to fit a 15-char computer name with a random suffix - truncating to '$($NamePrefix.Substring(0, $maxPrefixLen))'."
                $NamePrefix = $NamePrefix.Substring(0, $maxPrefixLen)
            }
            Write-Host "  each clone will get its own random suffix, e.g. $NamePrefix-A1B2C3 (computed fresh at that clone's first boot, not this run)." -ForegroundColor Green
            Add-TicketNote "Clone naming: $NamePrefix-XXXXXX (random 6-character suffix per clone, set at first boot)."
        } else {
            Write-Host "  no prefix given - clones keep Windows' own randomly-generated name$(if ($JoinDomain) { ' when joining the domain' })." -ForegroundColor Yellow
            Add-TicketNote "Clone naming: no prefix - clones keep Windows' random name."
        }
    }
}

# ---------------------------------------------------------------
# Optional common apps (7-Zip, SumatraPDF via winget). Asked with the other
# questions so stage 1 then runs unattended. [S] installs nothing.
# ---------------------------------------------------------------
$InstallCommonApps = $false
if (-not $DeploySysprepOnly) {
    Write-Host "== Optional apps ==" -ForegroundColor Cyan
    if ($CommonApps -eq 'Ask') {
        $InstallCommonApps = (Read-Host "  Install 7-Zip and SumatraPDF (via winget)? (Y/n)") -notmatch '^[Nn]'
    } else {
        $InstallCommonApps = ($CommonApps -eq 'Yes')
    }
    Write-Host ("  7-Zip and SumatraPDF: {0}." -f $(if ($InstallCommonApps) { 'will be installed' } else { 'not installed' })) -ForegroundColor Green
}

# ---------------------------------------------------------------
# Install block (steps 2-8): every mode EXCEPT [S] sysprep prep, which runs
# on a VM [B] has already built. The block down to "end install block" is
# NOT indented: its Office here-string must keep "@ in column 0.
# ---------------------------------------------------------------
if ($DeploySysprepOnly) {
    Write-Host "== Sysprep prep - installs, hardening and tuning skipped (done by the [B] base install) ==" -ForegroundColor Cyan
    Add-TicketNote "Installs, hardening and tuning not re-run (done by the [B] base install)."
    # In case the [B] stage 2 never ran: installs it if missing, skips if present.
    Install-WebRtcRedirector
} else {

# ---------------------------------------------------------------
# 2. VMware platform check - detected via BIOS/SMBIOS-reported
#    manufacturer (the same data the hypervisor presents to the guest
#    that Win32_ComputerSystem/Win32_BIOS read). Compares the installed
#    version against the current version on VMware's public package feed
#    and only downloads/installs if they differ - rather than relying on
#    the in-guest "self-service upgrade" command, which only works if the
#    ESXi/vCenter host already has newer tools mounted as virtual media
#    (not guaranteed - e.g. Workstation/Fusion, or standalone ESXi) and
#    silently no-ops otherwise. The feed's filename is versioned (e.g.
#    VMware-tools-13.1.0-25218885-x64.exe), so both the filename and its
#    version are discovered from the directory listing, not hardcoded.
# ---------------------------------------------------------------
Write-Host "== Checking VMware platform / tools ==" -ForegroundColor Cyan

$biosMfr = (Get-CimInstance Win32_ComputerSystem).Manufacturer
if ($biosMfr -match 'VMware') {
    Write-Host "  VMware platform detected (BIOS manufacturer: $biosMfr)."
    $toolboxCmd   = "$env:ProgramFiles\VMware\VMware Tools\VMwareToolboxCmd.exe"
    $installedVer = $null
    if (Test-Path $toolboxCmd) {
        # try/catch: under 'Stop', a native exe's stderr with 2>&1 throws. A failed
        # version read just leaves $installedVer null, so the install runs.
        try { $toolsVer = (& $toolboxCmd -v 2>&1) -join ' ' } catch { $toolsVer = "unknown ($($_.Exception.Message))" }
        Write-Host "  VMware Tools currently installed: $toolsVer"
        if ($toolsVer -match '(\d+\.\d+\.\d+)') { $installedVer = [version]$Matches[1] }
    } else {
        Write-Host "  VMware Tools not currently installed."
    }

    Write-Host "  checking latest VMware Tools version at packages.vmware.com..."
    $toolsIndexUrl = "https://packages.vmware.com/tools/releases/latest/windows/x64/"
    $exeName = $null
    try {
        $html    = (Invoke-WebRequest -Uri $toolsIndexUrl -UseBasicParsing).Content
        $exeName = [regex]::Match($html, 'href="([^"/]+\.exe)"').Groups[1].Value
    } catch { }

    if (-not $exeName) {
        Write-BuildWarning "Could not reach $toolsIndexUrl to check for updates - install/upgrade manually from vCenter/ESXi if needed (Guest > Install VMware Tools)."
    } else {
        $latestVer = $null
        if ($exeName -match '-(\d+\.\d+\.\d+)-') { $latestVer = [version]$Matches[1] }
        Write-Host "  latest available: $exeName$(if ($latestVer) { " (version $latestVer)" })"

        if ($installedVer -and $latestVer -and $installedVer -ge $latestVer) {
            Write-Host "  already up to date - skipping download/install." -ForegroundColor Green
            Add-TicketNote "VMware Tools - already up to date."
        } else {
            $toolsExe = "$Work\$exeName"
            Invoke-WebRequest -Uri "$toolsIndexUrl$exeName" -OutFile $toolsExe
            Write-Host "  installing $exeName silently (upgrades in place if already installed; reboot before sysprep once this completes)..."
            $code = Start-ProcessWithHeartbeat -FilePath $toolsExe -ArgumentList '/S /v"/qn REBOOT=ReallySuppress"' -Label "VMware Tools install"
            Write-InstallResult -ExitCode $code -Label "VMware Tools install/upgrade"
        }
    }
} else {
    Write-Host "  not running on VMware (BIOS manufacturer: $biosMfr) - skipping."
    Add-TicketNote "VMware Tools - not a VMware VM ($biosMfr), skipped."
}

# ---------------------------------------------------------------
# 3. Microsoft 365 Apps via Office Deployment Tool
# ---------------------------------------------------------------
Write-Host "== Installing Microsoft 365 Apps ==" -ForegroundColor Cyan

$cfg      = "HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration"
$existing = Get-ItemProperty -Path $cfg -ErrorAction SilentlyContinue
if ($existing -and $existing.ProductReleaseIds -match 'O365ProPlusRetail') {
    Write-Host "  Microsoft 365 Apps already installed (version $($existing.VersionToReport)) - skipping (Click-to-Run keeps itself updated)." -ForegroundColor Green
    Add-TicketNote "Microsoft 365 Apps - already installed ($($existing.VersionToReport))."
} else {
    # ODT config: shared computer licensing ON (required for non-persistent/multi-user VDI)
    # except in desktop mode, where a personal PC uses normal per-user activation.
    # OneDrive Groove/legacy Skype excluded. Change Channel to "Current" if preferred.
    $sclXml = if ($DeployDesktop) { '' } else { '<Property Name="SharedComputerLicensing" Value="1" />' }
    @"
<Configuration>
  <Add OfficeClientEdition="64" Channel="MonthlyEnterprise">
    <Product ID="O365ProPlusRetail">
      <Language ID="en-gb" />
      <ExcludeApp ID="Groove" />
      <ExcludeApp ID="Lync" />
    </Product>
  </Add>
  $sclXml
  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />
  <Property Name="AUTOACTIVATE" Value="0" />
  <Updates Enabled="TRUE" />
  <Display Level="None" AcceptEULA="TRUE" />
</Configuration>
"@ | Set-Content "$Work\office.xml" -Encoding UTF8

    # Evergreen ODT link (redirects to latest setup.exe)
    $odt = "$Work\odt.exe"
    Invoke-WebRequest -Uri "https://officecdn.microsoft.com/pr/wsus/setup.exe" -OutFile $odt
    # ODT's setup.exe doesn't reliably exit on all builds, so don't wait on the process
    # at all. Launch it, then poll Click-to-Run's registry. ProductReleaseIds is the
    # completion signal; VersionToReport is NOT - it appears partway through the
    # install, and treating it as done let the stage-1 reboot cut Office off mid-install.
    Start-Process $odt -ArgumentList "/configure `"$Work\office.xml`"" -NoNewWindow -WorkingDirectory $Work
    $deadline = (Get-Date).AddMinutes(40)
    do {
        Start-Sleep -Seconds 20
        $c2r = Get-ItemProperty -Path $cfg -ErrorAction SilentlyContinue
        Write-Host "  waiting for Office install to complete..."
    } until ($c2r.ProductReleaseIds -match 'O365ProPlusRetail' -or (Get-Date) -gt $deadline)
    $ver = if ($c2r.ProductReleaseIds -match 'O365ProPlusRetail') { $c2r.VersionToReport }

    if ($ver) {
        Write-Host "  Office $ver installed." -ForegroundColor Green
        Add-TicketNote "Microsoft 365 Apps $ver - installed (64-bit, Monthly Enterprise$(if (-not $DeployDesktop) { ', shared computer licensing' }))."
    }
    else      { Write-BuildWarning "Timed out after 40 min waiting for Office to finish - the stage-1 reboot may cut it off. Check the Click-to-Run log in C:\Windows\Temp and verify Office before sysprep; continuing anyway." }

    # Kill any lingering ODT process so it can't hold things up or interfere with sysprep
    Get-Process -Name odt, setup -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -like "$Work*" } |
        Stop-Process -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------
# 4. New Teams (machine-wide provisioning, VDI optimised)
# ---------------------------------------------------------------
Write-Host "== Installing Teams (new) ==" -ForegroundColor Cyan

# Tell Teams it's running in a VDI/AVD environment (enables media optimisation path).
# Not on a physical desktop: there it would send Teams down the VDI media path.
if ($DeployDesktop) {
    Write-Host "  physical desktop - Teams not marked as VDI."
} else {
    Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Teams" -Name "IsWVDEnvironment" -Value 1
}

if (Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq 'MSTeams') {
    Write-Host "  Teams (new) already provisioned - skipping." -ForegroundColor Green
    Add-TicketNote "Teams (new) - already provisioned."
} else {
    $boot = "$Work\teamsbootstrapper.exe"
    Invoke-WebRequest -Uri "https://go.microsoft.com/fwlink/?linkid=2243204" -OutFile $boot
    $code = Start-ProcessWithHeartbeat -FilePath $boot -ArgumentList "-p" -Label "Teams bootstrapper"   # -p provisions for all users
    Write-InstallResult -ExitCode $code -Label "Teams provisioning"
}

# Remote Desktop WebRTC Redirector Service: installed in STAGE 2, after the
# reboot (see Install-WebRtcRedirector). Its MSI starts the RDWebRTCSvc service,
# which fails here on a fresh build (error 1920, install rolled back) until the
# stage-1 reboot has happened.

# ---------------------------------------------------------------
# 5. Common third-party apps via winget - OPTIONAL (asked at the start,
#    or -CommonApps Yes/No). No hardcoded download URLs to go stale:
#    winget always resolves the current published version. Requires
#    winget (App Installer) on the image; if it's missing this just
#    warns and skips rather than guessing a URL.
# ---------------------------------------------------------------
function Test-WingetInstalled {
    param([string]$Id)
    # try/catch: under 'Stop', winget's stderr throws despite 2>$null. Treat
    # that as "not installed" and let Install-WingetApp attempt the install.
    try { $result = winget list --id $Id -e --accept-source-agreements 2>$null } catch { return $false }
    return ($LASTEXITCODE -eq 0) -and ($result -match [regex]::Escape($Id))
}

function Install-WingetApp {
    param([string]$Id, [string]$Name, [int]$TimeoutSec = 300, [int]$HeartbeatSec = 30)
    if (Test-WingetInstalled -Id $Id) {
        Write-Host "  $Name already installed - skipping." -ForegroundColor Green
        Add-TicketNote "$Name - already installed."
        return
    }
    Write-Host "  installing $Name ($Id)..."
    $proc = Start-Process winget -ArgumentList @(
        "install", "--id", $Id, "-e", "--silent",
        "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"
    ) -PassThru -WindowStyle Hidden -WorkingDirectory $Work
    $null = $proc.Handle   # cache the handle now, or PS 5.1 returns a null ExitCode

    $elapsed = 0
    while (-not $proc.HasExited -and $elapsed -lt $TimeoutSec) {
        if ($proc.WaitForExit($HeartbeatSec * 1000)) { break }
        $elapsed += $HeartbeatSec
        if ($elapsed -lt $TimeoutSec) { Write-Host "  still installing $Name... (${elapsed}s elapsed)" }
    }

    if (-not $proc.HasExited) {
        # Some winget packages (Foxit.FoxitReader in particular - see
        # microsoft/winget-pkgs #10072 and #364274) hang indefinitely mid-install
        # with no CPU or network activity, stuck behind a hidden installer dialog
        # that never surfaces under --disable-interactivity. Kill the whole process
        # tree and move on rather than blocking the rest of image prep forever.
        Write-BuildWarning "$Name install via winget did not finish within $TimeoutSec s - likely hung (known issue with some winget packages, e.g. Foxit.FoxitReader). Killed it and continuing; install manually if needed."
        Start-Process taskkill -ArgumentList "/PID", $proc.Id, "/T", "/F" -Wait -NoNewWindow -WorkingDirectory $Work | Out-Null
        return
    }

    if ($proc.ExitCode -eq 0) {
        Write-Host "  $Name installed." -ForegroundColor Green
        Add-TicketNote "$Name - installed (winget)."
    }
    else { Write-BuildWarning "$Name install via winget exited with code $($proc.ExitCode) - verify manually." }
}

if ($InstallCommonApps) {
    Write-Host "== Installing common apps (7-Zip, SumatraPDF) ==" -ForegroundColor Cyan
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Install-WingetApp -Id "7zip.7zip" -Name "7-Zip"
        Install-WingetApp -Id "SumatraPDF.SumatraPDF" -Name "SumatraPDF"
    } else {
        Write-BuildWarning "winget not found on this image - skipping 7-Zip/SumatraPDF install. Install manually or add winget (App Installer) to the base image first."
    }
} else {
    Write-Host "== Common apps (7-Zip, SumatraPDF) - not selected, skipping ==" -ForegroundColor Cyan
    Add-TicketNote "7-Zip and SumatraPDF - not installed (not selected)."
}

# ---------------------------------------------------------------
# 6. FSLogix agent - DORMANT install. Completely inert without the
#    Enabled=1 config key, so persistent Discrete PCs behave exactly
#    as before (local profiles + OneDrive KFM). Enabling later for
#    pooled/non-persistent use is just GPO or the reg keys below.
# ---------------------------------------------------------------
Write-Host "== Installing FSLogix agent (dormant) ==" -ForegroundColor Cyan

if ($DeployDesktop) {
    Write-Host "  physical desktop - FSLogix skipped (profile containers are for virtual desktops)."
    Add-TicketNote "FSLogix - not installed (physical desktop)."
} elseif (Test-InstalledProduct -NameLike "Microsoft FSLogix Apps*") {
    Write-Host "  FSLogix already installed - skipping." -ForegroundColor Green
    Add-TicketNote "FSLogix agent - already installed (dormant)."
} else {
    $fsl = "$Work\fslogix.zip"
    Invoke-WebRequest -Uri "https://aka.ms/fslogix_download" -OutFile $fsl
    Expand-Archive $fsl -DestinationPath "$Work\fslogix" -Force
    $fslSetup = Get-ChildItem "$Work\fslogix" -Recurse -Filter "FSLogixAppsSetup.exe" |
        Where-Object FullName -like "*x64*" | Select-Object -First 1
    # Another install still finishing (Teams provisioning, a Store or Office
    # update) holds Windows Installer, and FSLogix then fails with 1618 /
    # 0x80070652. Wait and retry rather than skip it.
    for ($try = 1; $try -le 5; $try++) {
        $code = Start-ProcessWithHeartbeat -FilePath $fslSetup.FullName -ArgumentList "/install /quiet /norestart" -Label "FSLogix agent install"
        if ($code -ne 1618 -and $code -ne -2147023278) { break }
        if ($try -lt 5) { Write-Host "  another installation is in progress - retrying FSLogix in 60 seconds ($try of 4)..." -ForegroundColor Yellow; Start-Sleep -Seconds 60 }
    }
    Write-InstallResult -ExitCode $code -Label "FSLogix agent install (dormant until profile containers are enabled)"
}

# --- To ACTIVATE profile containers later (per environment, not in the image) ---
# $fslKey = "HKLM:\SOFTWARE\FSLogix\Profiles"
# New-Item -Path $fslKey -Force | Out-Null
# Set-ItemProperty $fslKey -Name "Enabled"      -Value 1 -Type DWord
# Set-ItemProperty $fslKey -Name "VHDLocations" -Value "\\SERVER\Profiles$" -Type MultiString
# Set-ItemProperty $fslKey -Name "SizeInMBs"    -Value 30720 -Type DWord
# Set-ItemProperty $fslKey -Name "IsDynamic"    -Value 1 -Type DWord
# Set-ItemProperty $fslKey -Name "VolumeType"   -Value "VHDX" -Type String
# Set-ItemProperty $fslKey -Name "DeleteLocalProfileWhenVHDShouldApply" -Value 1 -Type DWord
# Set-ItemProperty $fslKey -Name "FlipFlopProfileDirectoryName"         -Value 1 -Type DWord

# ---------------------------------------------------------------
# 7. Remove bloatware (provisioned = future users, installed = current)
# ---------------------------------------------------------------
Write-Host "== Removing bloatware ==" -ForegroundColor Cyan

$Bloat = @(
    "Microsoft.549981C3F5F10"          # Cortana
    "Microsoft.BingNews"
    "Microsoft.BingWeather"
    "Microsoft.BingSearch"
    "Microsoft.GamingApp"
    "Microsoft.GetHelp"
    "Microsoft.Getstarted"             # Tips
    "Microsoft.Microsoft3DViewer"
    "Microsoft.MicrosoftOfficeHub"     # "Office" ad hub (not M365 Apps)
    "Microsoft.MicrosoftSolitaireCollection"
    "Microsoft.MixedReality.Portal"
    "Microsoft.People"
    "Microsoft.PowerAutomateDesktop"
    "Microsoft.SkypeApp"
    "Microsoft.Todos"
    "Microsoft.WindowsFeedbackHub"
    "Microsoft.WindowsMaps"
    "Microsoft.Xbox.TCUI"
    "Microsoft.XboxGameOverlay"
    "Microsoft.XboxGamingOverlay"
    "Microsoft.XboxIdentityProvider"
    "Microsoft.XboxSpeechToTextOverlay"
    "Microsoft.YourPhone"              # Phone Link
    "Microsoft.ZuneMusic"              # Media Player promo
    "Microsoft.ZuneVideo"              # Movies & TV
    "Microsoft.OutlookForWindows"      # New Outlook stub (remove if deploying classic Outlook from M365)
    "MicrosoftTeams"                   # Old personal/consumer Teams
    "Clipchamp.Clipchamp"
    "MicrosoftCorporationII.QuickAssist"
    "MicrosoftCorporationII.MicrosoftFamily"
    "Microsoft.WindowsCommunicationsApps"  # Old Mail & Calendar
)

foreach ($app in $Bloat) {
    Get-AppxProvisionedPackage -Online |
        Where-Object DisplayName -eq $app |
        ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null }
    Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue |
        Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
    Write-Host "  removed: $app"
}
Add-TicketNote "Bloatware appx removed (provisioned + installed): $($Bloat.Count) consumer apps (Xbox, Bing, Clipchamp, Solitaire, new Outlook stub, etc.)."

# ---------------------------------------------------------------
# 8. Stop Windows re-adding junk on new profiles
# ---------------------------------------------------------------
Write-Host "== Disabling consumer features/suggestions ==" -ForegroundColor Cyan

Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -Name "DisableWindowsConsumerFeatures" -Value 1
Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -Name "DisableConsumerAccountStateContent" -Value 1

# Kill "Chat"/widgets taskbar promos for all new users via default profile policy keys
Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Dsh" -Name "AllowNewsAndInterests" -Value 0

# Skip the "Choose privacy settings" screen on every future new user's first
# sign-in - a machine-wide policy, so unlike the sysprep unattend.xml (which
# only covers this image's own first boot) this keeps working for every user
# who ever logs into a clone made from this image.
Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE" -Name "DisablePrivacyExperience" -Value 1
Add-TicketNote "Consumer features, suggested apps, widgets news and the first-sign-in privacy screen - disabled."

}   # end install block

# ---------------------------------------------------------------
# 9. Sysprep-readiness sweep: remove appx packages that are installed
#    for a user but NOT provisioned for all users. These are the classic
#    "Sysprep was not able to validate your Windows installation" cause
#    (Store auto-updates and per-user installs create them silently).
#    Gold image and sysprep prep only - in place and base install have
#    no sysprep to fail (yet - [S] runs it after the customisations).
# ---------------------------------------------------------------
if (-not ($DeployInPlace -or $DeployBase)) { Invoke-AppxSweep }

# ---------------------------------------------------------------
# 10. BitLocker: decrypt OS volume (sysprep refuses encrypted volumes)
#    and stop clones from silently self-encrypting on first sign-in
# ---------------------------------------------------------------
Write-Host "== Disabling BitLocker/device encryption ==" -ForegroundColor Cyan

# In place: leave BitLocker as it is. The decrypt and the device-encryption
# block only exist because sysprep refuses an encrypted C: and clones must
# not self-encrypt.
if ($DeployInPlace) {
    Write-Host "  in place - BitLocker left as it is (no decrypt, device encryption not blocked)."
    Add-TicketNote "BitLocker - left as it is (in-place build)."
} elseif ($DeployBase) {
    # Block device encryption now, so C: doesn't encrypt itself while the VM
    # is customised; the [S] sysprep prep decrypts anything that did.
    Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker" -Name "PreventDeviceEncryption" -Value 1
    Write-Host "  base install - device encryption blocked, nothing decrypted; the [S] sysprep prep decrypts C: if needed."
    Add-TicketNote "BitLocker - automatic device encryption blocked; C: not decrypted (done by [S] before sysprep)."
} else {
    $blv = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
    if ($blv -and $blv.VolumeStatus -ne 'FullyDecrypted') {
        Disable-BitLocker -MountPoint C: -ErrorAction SilentlyContinue | Out-Null
        $deadline = (Get-Date).AddMinutes(60)
        do {
            Start-Sleep -Seconds 15
            $blv = Get-BitLockerVolume -MountPoint C:
            Write-Host "  decrypting C: ... $($blv.EncryptionPercentage)% encrypted remaining status: $($blv.VolumeStatus)"
        } until ($blv.VolumeStatus -eq 'FullyDecrypted' -or (Get-Date) -gt $deadline)
        if ($blv.VolumeStatus -ne 'FullyDecrypted') { Write-BuildWarning "C: still not fully decrypted - do NOT sysprep until it is." }
        else {
            Write-Host "  C: fully decrypted." -ForegroundColor Green
            Add-TicketNote "BitLocker - C: decrypted."
        }
    } else {
        Write-Host "  C: already fully decrypted."
        Add-TicketNote "BitLocker - C: already fully decrypted."
    }

    Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker" -Name "PreventDeviceEncryption" -Value 1
    Add-TicketNote "Automatic device encryption blocked on clones."
}

# ---------------------------------------------------------------
# Baseline block (steps 11-12b): every mode EXCEPT [S], whose VM already
# has them from [B]. Not indented, like the install block, so the two
# read the same.
# ---------------------------------------------------------------
if (-not $DeploySysprepOnly) {

# ---------------------------------------------------------------
# 11. UK regional and time settings (applied to system, welcome screen,
#     and the default profile so every clone/new user inherits them)
# ---------------------------------------------------------------
Write-Host "== Setting UK regional/time settings ==" -ForegroundColor Cyan

Set-TimeZone -Id "GMT Standard Time"
Set-Culture en-GB
Set-WinSystemLocale en-GB              # needs a reboot to fully apply
Set-WinHomeLocation -GeoId 242         # 242 = United Kingdom
Set-WinUserLanguageList en-GB -Force
# Push current user's international settings to welcome screen, system
# accounts, and the default user profile (new users inherit UK settings)
Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
Add-TicketNote "UK regional settings - GMT time zone, en-GB culture/locale/keyboard, applied to welcome screen and new users."

# ---------------------------------------------------------------
# 12. CE+ / ISO 27001 baseline hardening - image-safe defaults.
#     Domain/Intune policy will override any of these on managed
#     machines, which is fine; these are the floor, not the ceiling.
#     NOTE: TLS 1.0/1.1 disable is the only item with app-compat risk
#     (ancient LOB apps) - remove that block for a legacy-app image.
# ---------------------------------------------------------------
Write-Host "== Applying CE+/ISO 27001 baseline hardening ==" -ForegroundColor Cyan

# Remove legacy attack surface: SMBv1 and PowerShell v2. Disable-WindowsOptionalFeature
# throws a hard COMException for a feature name that doesn't exist on this build/edition
# (e.g. PowerShell v2 has been trimmed from newer Windows 11 images) - -ErrorAction
# SilentlyContinue does NOT suppress that, so each feature needs an actual try/catch.
Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force
if (Get-Command Get-WindowsFeature -ErrorAction SilentlyContinue) {
    Remove-WindowsFeature FS-SMB1 -ErrorAction SilentlyContinue | Out-Null
} else {
    foreach ($feat in "SMB1Protocol", "MicrosoftWindowsPowerShellV2Root", "MicrosoftWindowsPowerShellV2") {
        try {
            Disable-WindowsOptionalFeature -Online -FeatureName $feat -NoRestart -ErrorAction Stop | Out-Null
            Write-Host "  disabled: $feat"
        } catch {
            Write-Host "  '$feat' not present on this image/edition - skipping."
        }
    }
}

# SMB signing required both directions (default on newest builds; enforce anyway)
Set-SmbServerConfiguration -RequireSecuritySignature $true -Force
Set-SmbClientConfiguration -RequireSecuritySignature $true -Force

# Firewall on for all profiles
Set-NetFirewallProfile -Profile Domain, Private, Public -Enabled True

# Defender: PUA blocking + cloud protection
Set-MpPreference -PUAProtection Enabled -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples -ErrorAction SilentlyContinue

# Disable TLS 1.0/1.1 and SSL 3.0 (server and client roles)
foreach ($proto in "SSL 3.0", "TLS 1.0", "TLS 1.1") {
    foreach ($role in "Server", "Client") {
        $k = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$proto\$role"
        Set-RegistryValue -Path $k -Name "Enabled" -Value 0
        Set-RegistryValue -Path $k -Name "DisabledByDefault" -Value 1
    }
}

# NTLMv2 only, refuse LM/NTLMv1; WDigest plaintext creds off
Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Lsa" -Name "LmCompatibilityLevel" -Value 5
Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest" -Name "UseLogonCredential" -Value 0

# LLMNR off (name-resolution poisoning mitigation)
Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient" -Name "EnableMulticast" -Value 0

# AutoRun/AutoPlay off for all drive types
Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer" -Name "NoDriveTypeAutoRun" -Value 255
Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer" -Name "NoAutorun" -Value 1

# UAC fully on with secure desktop; 15-minute machine inactivity lock
$sys = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"
Set-RegistryValue -Path $sys -Name "EnableLUA" -Value 1
Set-RegistryValue -Path $sys -Name "ConsentPromptBehaviorAdmin" -Value 5
Set-RegistryValue -Path $sys -Name "PromptOnSecureDesktop" -Value 1
Set-RegistryValue -Path $sys -Name "InactivityTimeoutSecs" -Value 900

# Enable Remote Desktop - the standard LAN remote-admin path. fDenyTSConnections=0
# is the "Allow remote connections to this computer" switch; then open the Remote
# Desktop firewall group so the listener is actually reachable. The group is
# enabled by its locale-independent resource string (@FirewallAPI.dll,-28752)
# rather than the English "Remote Desktop" display name, so it works on any OS
# language. NLA/TLS/high-encryption are enforced immediately below, so remote
# access is on but hardened.
# Desktop mode: Remote Desktop stays OFF (fDenyTSConnections=1, firewall rules
# left as Windows has them) - a physical PC or laptop roams onto networks where
# an open RDP listener is a risk, not an admin convenience. The NLA/TLS/
# encryption settings below still apply, so it's hardened if someone turns it on.
if ($DeployDesktop) {
    Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server" -Name "fDenyTSConnections" -Value 1
    Write-Host "  physical desktop - Remote Desktop left OFF."
} else {
    Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server" -Name "fDenyTSConnections" -Value 0
    try {
        Enable-NetFirewallRule -Group "@FirewallAPI.dll,-28752" -ErrorAction Stop
        Write-Host "  Remote Desktop enabled (firewall rules opened)."
    } catch {
        Write-BuildWarning "  Could not open the Remote Desktop firewall rules - $($_.Exception.Message). Enable manually if RDP access is needed."
    }
}

# RDP: require NLA, TLS security layer, high encryption (also in desktop mode,
# so the settings are already hardened if RDP is turned on later)
$rdp = "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp"
Set-RegistryValue -Path $rdp -Name "UserAuthentication" -Value 1
Set-RegistryValue -Path $rdp -Name "SecurityLayer" -Value 2
Set-RegistryValue -Path $rdp -Name "MinEncryptionLevel" -Value 3

# Local account lockout policy (matters on standalone/Entra-only; GPO overrides on domain)
net accounts /lockoutthreshold:10 /lockoutduration:15 /lockoutwindow:15 | Out-Null

# Guest account disabled. try/catch: under 'Stop', net.exe's stderr (Guest
# renamed or missing) throws despite 2>$null - note it and carry on.
try { net user Guest /active:no 2>$null | Out-Null } catch { Write-Host "  no account named Guest - skipping." }
Add-TicketNote "CE+/ISO 27001 baseline applied:"
Add-TicketNote -NoTime "       - SMBv1 and PowerShell v2 removed; SMB signing required (server and client)"
Add-TicketNote -NoTime "       - Firewall on (all profiles); Defender PUA blocking + cloud protection"
Add-TicketNote -NoTime "       - SSL 3.0 / TLS 1.0 / TLS 1.1 disabled; NTLMv2 only; WDigest off; LLMNR off; AutoRun off"
Add-TicketNote -NoTime "       - UAC with secure desktop; 15-minute inactivity lock; lockout 10 attempts / 15 min; Guest disabled"
Add-TicketNote -NoTime ("       - Remote Desktop {0}; NLA, TLS and high encryption required" -f $(if ($DeployDesktop) { 'left OFF (physical desktop)' } else { 'enabled' }))

# ---------------------------------------------------------------
# 12b. VDI/RDSH performance optimisations - the OS-level tuning the vendor
#      optimisers (Omnissa OSOT, Citrix Optimizer, Microsoft VDOT/WDOT) apply:
#      trim background work that wastes shared-host CPU/IO, and disable the
#      visual effects that cost the most over a remote display protocol.
#      Deliberately conservative: Windows Search, OneDrive, Print Spooler,
#      Windows Update (UsoSvc), CDPSvc and Themes are LEFT ON so the Office/
#      Teams/FSLogix/OneDrive stack keeps working - those are the classic
#      "optimisations" that backfire. Per-user settings are written to the
#      DEFAULT profile so every clone/new user inherits them.
# ---------------------------------------------------------------
Write-Host "== Applying VDI/RDSH performance optimisations ==" -ForegroundColor Cyan
# Desktop mode keeps only the privacy/telemetry part (the scheduled tasks below,
# minus defrag, and the first-logon animation). The power, hibernation, NTFS,
# Storage Sense, service, NIC and default-profile UI changes are for VMs and
# would hurt a laptop's battery, sleep and offline use.
if ($DeployDesktop) { Write-Host "  physical desktop - privacy/telemetry tasks only; power, service and UI tuning skipped." }

if (-not $DeployDesktop) {
    # Power: high performance, no hibernation - a VM has no business power-saving,
    # and hiberfil.sys just bloats the clone source.
    powercfg /setactive SCHEME_MIN | Out-Null
    powercfg /hibernate off        | Out-Null

    # Filesystem: stop last-access timestamp writes and 8dot3 short-name creation
    # (metadata IO with no benefit on a server/VDI volume).
    fsutil behavior set disablelastaccess 1 | Out-Null
    fsutil 8dot3name set 1                  | Out-Null

    # Storage Sense off (unpredictable background cleanup on shared hosts).
    Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\StorageSense" -Name "AllowStorageSenseGlobal" -Value 0

    # Services that are pure overhead on a shared/non-persistent VM.
    Disable-VDIServices
}

# Scheduled tasks: telemetry/CEIP, disk diagnostics, Maps, error-report queue,
# and the scheduled defrag (harmful on thin-provisioned / SSD-backed volumes).
@(
    @('\Microsoft\Windows\Defrag\','ScheduledDefrag'),
    @('\Microsoft\Windows\Application Experience\','Microsoft Compatibility Appraiser'),
    @('\Microsoft\Windows\Application Experience\','ProgramDataUpdater'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\','Consolidator'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\','UsbCeip'),
    @('\Microsoft\Windows\DiskDiagnostic\','Microsoft-Windows-DiskDiagnosticDataCollector'),
    @('\Microsoft\Windows\Maps\','MapsUpdateTask'),
    @('\Microsoft\Windows\Maps\','MapsToastTask'),
    @('\Microsoft\Windows\Windows Error Reporting\','QueueReporting'),
    @('\Microsoft\Windows\Feedback\Siuf\','DmClient'),
    @('\Microsoft\Windows\Feedback\Siuf\','DmClientOnScenarioDownload')
) | Where-Object { -not ($DeployDesktop -and $_[1] -eq 'ScheduledDefrag') } |
    ForEach-Object { Disable-ScheduledTaskSafe -TaskPath $_[0] -TaskName $_[1] }

# Faster logon: skip the first-sign-in animation (machine policy, all users).
Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name "EnableFirstLogonAnimation" -Value 0

if (-not $DeployDesktop) {
    # NIC: stop Windows powering the adapter down (avoids session blips on VDI).
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        ForEach-Object { Disable-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue }

    # Per-user UI settings written to the DEFAULT profile so every future user on a
    # clone (incl. a fresh FSLogix container, which seeds from the default profile)
    # inherits them. The PRIMARY win is transparency off - the effect that costs the
    # most bandwidth/latency over a remote display protocol, and it reliably persists.
    # The Performance-Options animation values (VisualFXSetting=3 custom to keep
    # drop-shadows, MinAnimate, TaskbarAnimations) are cheap best-effort.
    # NOTE: we deliberately do NOT try to preset the Accessibility "Animation effects"
    # master toggle. It's backed by UserPreferencesMask, which Windows RE-INITIALISES
    # at each new profile's first logon (an OS-managed/SPI-backed value, same class as
    # SysMain) - seeding it in the default profile does not hold, confirmed on a real
    # fresh FSLogix profile. The residual gain is marginal and would need a per-user
    # logon script / Active Setup to enforce - not worth it.
    $defaultHive = "$env:SystemDrive\Users\Default\NTUSER.DAT"
    $mount = "ArcDefaultUser"
    & reg.exe load "HKLM\$mount" $defaultHive | Out-Null
    if ($LASTEXITCODE -eq 0) {
        # Write these with reg.exe (write-through) NOT the PS registry provider: the
        # provider caches key handles, which both blocks the unload and can leave
        # the edits unflushed to NTUSER.DAT - a silent no-op that still looks fine
        # on the template but never reaches the clone. reg.exe flushes on exit, so
        # the settings actually persist into the default profile and the unload is
        # clean (no [gc]::Collect() dance needed).
        $vfx = "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects"
        $adv = "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
        $per = "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
        $ser = "HKLM\$mount\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize"
        $wmx = "HKLM\$mount\Control Panel\Desktop\WindowMetrics"
        & reg.exe add $per /v EnableTransparency /t REG_DWORD /d 0 /f | Out-Null   # primary win - persists reliably
        & reg.exe add $vfx /v VisualFXSetting    /t REG_DWORD /d 3 /f | Out-Null   # 3 = Custom (keeps drop-shadows/borders)
        & reg.exe add $wmx /v MinAnimate         /t REG_SZ    /d 0 /f | Out-Null
        & reg.exe add $adv /v TaskbarAnimations  /t REG_DWORD /d 0 /f | Out-Null
        & reg.exe add $ser /v StartupDelayInMSec /t REG_DWORD /d 0 /f | Out-Null
        & reg.exe unload "HKLM\$mount" | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-BuildWarning "  default user hive did not unload cleanly - it will release on reboot." }
    } else {
        Write-BuildWarning "  could not load the default user hive ($defaultHive) - per-user UI optimisations skipped."
    }
}
if ($DeployDesktop) {
    Add-TicketNote "Tuning (physical desktop) - telemetry/CEIP/Maps/error-report scheduled tasks and the first-logon animation disabled."
} else {
    Add-TicketNote "VDI tuning - high-performance power plan, no hibernation, Storage Sense off, overhead services and telemetry/defrag tasks disabled, NIC power saving off, default-profile UI effects reduced."
}

}   # end baseline block

# ---------------------------------------------------------------
# 13. Clear temp + Windows Update download cache to slim the clone source
# ---------------------------------------------------------------
Write-Host "== Clearing temp and WU cache ==" -ForegroundColor Cyan

Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
Get-ChildItem $env:TEMP, "C:\Windows\Temp", "C:\Windows\SoftwareDistribution\Download" -Recurse -Force -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Start-Service wuauserv -ErrorAction SilentlyContinue
Add-TicketNote "Temp folders and Windows Update download cache cleared."

# ---------------------------------------------------------------
# 14. Sysprep answer file - skips the entire OOBE (region, keyboard,
#     EULA, account creation, privacy screens). Clones boot straight
#     to the sign-in screen with the accounts baked into the image.
#     NOTE: if the image was built from a US ISO, change UILanguage
#     to en-US (display language can't be set to a pack that isn't
#     installed); everything else stays en-GB.
#
#     HideLocalAccountScreen alone is NOT reliable on Windows 11 - OOBE's
#     CloudExperienceHost still prompts to create an account unless one is
#     explicitly declared in the answer file. So when a standing admin was
#     set up in step 0, this declares that SAME account using the password
#     you set there (never a randomly generated one - a random password
#     nobody knows caused a real lockout the first time this was tried).
#
#     If step 1 collected domain-join details and/or a naming prefix, a
#     helper script is written to C:\Windows\Setup\Scripts\ArcDomainJoin.ps1
#     (survives generalize/sysprep fine, same location Microsoft documents
#     for SetupComplete.cmd) that computes its own random suffix at THAT
#     clone's first boot - a static value here would collide across every
#     clone made from this one generalized image - then renames the machine
#     and/or joins the domain using Add-Computer's -NewName parameter, which
#     does both in a single reboot. A second FirstLogonCommand just invokes
#     it with "-File <path>" rather than embedding the script inline as a
#     base64 blob, keeping the CommandLine short and the script itself
#     readable on the clone for troubleshooting. It deletes itself when done;
#     results are logged to C:\Windows\Temp\ArcDomainJoin.log on the clone.
#
#     Whichever commands are present, Order 1 always deletes this answer
#     file immediately after first boot, so no plaintext credential in it
#     lingers on disk - but since you already know both passwords from when
#     you typed them, that's just cleanup, not your only copy.
# ---------------------------------------------------------------
# In place there is no sysprep, so no answer file: the name/domain join is
# done by stage 2 on this machine instead. Base install has no answer file
# either - [S] writes it after the customisations, so the plaintext
# credentials in it aren't left on disk while the VM is being worked on.
# The block down to "end gold-image answer file" is NOT indented: its
# here-strings must keep "@ in column 0.
if ($DeployInPlace) {
    Write-Host "== In place - no sysprep unattend.xml ==" -ForegroundColor Cyan
    Add-TicketNote "Sysprep answer file - not needed (in-place build)."
} elseif ($DeployBase) {
    Write-Host "== Base install - no sysprep unattend.xml (written by the [S] sysprep prep) ==" -ForegroundColor Cyan
    Add-TicketNote "Sysprep answer file - not written (done by [S] when ready to template)."
} else {
Write-Host "== Writing sysprep unattend.xml ==" -ForegroundColor Cyan

$userAccountsXml = ""
$autoLogonXml    = ""
if ($StandingAdminReady) {
    $AdminPasswordPlain = [System.Net.NetworkCredential]::new('', $AdminPasswordSecure).Password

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

    # One-shot AutoLogon so the first-logon rename/domain-join runs HANDS-FREE.
    # FirstLogonCommands only fire at the first INTERACTIVE logon - without this
    # the clone sits at the sign-in screen until someone logs in. LogonCount=1
    # means Windows auto-logs-in as the standing admin exactly once; the join
    # reboot then lands on the normal sign-in screen. ArcDomainJoin.ps1 scrubs
    # the plaintext DefaultPassword + AutoAdminLogon from the registry before it
    # reboots, so no auto-logon credential lingers. Only added when there is
    # actual hands-free first-logon work (a rename and/or domain join) to run.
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
    Write-Host "  no standing admin was set up in step 0 - skipping account declaration (the account-creation screen may still appear on first boot)." -ForegroundColor Yellow
    if ($JoinDomain -or $NamePrefix -or $AskCloneName) {
        Write-BuildWarning "  no standing admin means no AutoLogon - the rename/domain join will NOT run until someone logs in interactively on the clone."
    }
}

# FirstLogonCommands are ALWAYS emitted: every clone must delete the plaintext
# answer file, and must defensively remove the stage-2 build resume task in
# case it survived generalize (a scheduled task under \System32\Tasks does
# survive) - otherwise a leaked task could pop an elevated "sysprep now?"
# prompt on a production clone. The rename/join command is added on top of
# those two when a prefix and/or domain join was requested.
$firstLogonXml = ""
if ($true) {
    $commands = [System.Collections.Generic.List[string]]::new()
    $order = 1
    $commands.Add(@"
        <SynchronousCommand wcm:action="add">
          <Order>$order</Order>
          <CommandLine>cmd /c del /f /q C:\Windows\Panther\unattend.xml</CommandLine>
          <Description>Remove sysprep answer file (contains plaintext credentials) immediately after first boot</Description>
        </SynchronousCommand>
"@)
    $order++
    $commands.Add(@"
        <SynchronousCommand wcm:action="add">
          <Order>$order</Order>
          <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Unregister-ScheduledTask -TaskName '$ResumeTaskName' -Confirm:`$false -ErrorAction SilentlyContinue; `$w='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'; Set-ItemProperty `$w AutoAdminLogon '0' -ErrorAction SilentlyContinue; Remove-ItemProperty `$w DefaultPassword -ErrorAction SilentlyContinue; Remove-ItemProperty `$w AutoLogonCount -ErrorAction SilentlyContinue"</CommandLine>
          <Description>Defensively remove the stage-2 build resume task and any leftover template auto-logon (in case a bypassed stage 2 let them survive generalize)</Description>
        </SynchronousCommand>
"@)
    $order++

    if ($JoinDomain -or $NamePrefix -or $AskCloneName) {
        # Write the actual rename/join logic to a real .ps1 file (the same
        # C:\Windows\Setup\Scripts location Microsoft documents for
        # SetupComplete.cmd - it survives generalize/sysprep fine) instead of
        # cramming a base64-encoded blob into a single unattend CommandLine
        # value. A short "-File <path>" CommandLine is far less likely to
        # trip whatever the unattend answer-file validator objects to with a
        # very long/complex CommandLine, and the script is readable on the
        # clone afterwards if something needs debugging.
        # NOTE: no -Restart on Add-Computer/Rename-Computer. We reboot explicitly
        # in the finally block, but only AFTER scrubbing the one-shot AutoLogon
        # credential from the registry, so the plaintext DefaultPassword never
        # survives the reboot. On failure we scrub and self-delete but do NOT
        # reboot, so the operator can read the log and the box doesn't loop.
        $scriptLines = [System.Collections.Generic.List[string]]::new()
        $scriptLines.Add('$needReboot = $false')
        $scriptLines.Add('try {')
        $scriptLines.Add('    $suffix  = -join ((48..57) + (65..90) | Get-Random -Count 6 | ForEach-Object { [char]$_ })')
        $scriptLines.Add("    `$prefix  = $(ConvertTo-PSStringLiteral $NamePrefix)")
        $scriptLines.Add('    $newName = if ($prefix) { "$prefix-$suffix" } else { $null }')
        if ($AskCloneName) {
            # Specific naming: ask at the console (this window is visible in
            # that case). NetBIOS rules as for in place; blank keeps the name.
            # The one-shot auto-logon has already happened: clear its plaintext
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
            $scriptLines.Add("    `$params = @{ DomainName = $(ConvertTo-PSStringLiteral $DomainName); Credential = `$cred; Force = `$true }")
            $scriptLines.Add('    if ($newName) { $params.NewName = $newName }')
            if ($DomainOU) {
                $scriptLines.Add("    `$params.OUPath = $(ConvertTo-PSStringLiteral $DomainOU)")
            }
            # Add-Computer at first boot frequently races the network/DNS coming
            # up and returns "The system cannot find the file specified" (0x2 = the
            # DC locator found no domain controller because the domain's SRV records
            # weren't resolvable yet). Wait for a DC to be locatable via nltest,
            # then retry the join itself a few times, before giving up. Emitted only
            # for the join branch - a plain rename needs no DC.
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
            $scriptLines.Add('        catch { if ($j -eq 5) { throw }; "$(Get-Date -Format o) join attempt $j failed: $($_.Exception.Message) - retrying..." | Out-File C:\Windows\Temp\ArcDomainJoin.log -Append; Start-Sleep -Seconds 15 }')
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

        $joinScriptDir  = "C:\Windows\Setup\Scripts"
        $joinScriptPath = Join-Path $joinScriptDir "ArcDomainJoin.ps1"
        New-Item -ItemType Directory -Path $joinScriptDir -Force | Out-Null
        Set-Content -Path $joinScriptPath -Value ($scriptLines -join "`r`n") -Encoding UTF8

        $commands.Add(@"
        <SynchronousCommand wcm:action="add">
          <Order>$order</Order>
          <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass$(if (-not $AskCloneName) { ' -WindowStyle Hidden' }) -File $joinScriptPath</CommandLine>
          <Description>Rename computer$(if ($JoinDomain) { ' and join domain' }) with a value computed fresh on this clone; logs to C:\Windows\Temp\ArcDomainJoin.log</Description>
        </SynchronousCommand>
"@)
    }

    $firstLogonXml = "`n      <FirstLogonCommands>`n" + ($commands -join "`n") + "`n      </FirstLogonCommands>`n"
}
$DomainJoinPasswordPlain = $null

@"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>0809:00000809</InputLocale>
      <SystemLocale>en-GB</SystemLocale>
      <UILanguage>en-GB</UILanguage>
      <UserLocale>en-GB</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideLocalAccountScreen>true</HideLocalAccountScreen>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <NetworkLocation>Work</NetworkLocation>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <TimeZone>GMT Standard Time</TimeZone>$autoLogonXml$userAccountsXml$firstLogonXml
    </component>
  </settings>
</unattend>
"@ | Set-Content "C:\Windows\Panther\unattend.xml" -Encoding UTF8
Write-Host "  written to C:\Windows\Panther\unattend.xml"
Add-TicketNote ("Sysprep answer file written (C:\Windows\Panther\unattend.xml) - OOBE skipped on clones{0}; deleted on each clone's first logon." -f $(if ($JoinDomain -or $NamePrefix -or $AskCloneName) { ', first-boot rename/domain join via C:\Windows\Setup\Scripts\ArcDomainJoin.ps1' } else { '' }))
}   # end gold-image answer file

# ---------------------------------------------------------------
Set-Location -Path $env:SystemDrive\
Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue

# Sysprep prep is a single stage: nothing installed needs a reboot, so go
# straight to the same sysprep prompt as gold-image stage 2.
if ($DeploySysprepOnly) {
    Write-Host "`nSysprep prep complete (answer file, appx sweep, BitLocker, cleanup)." -ForegroundColor Green
    Add-TicketNote "Sysprep prep complete - template ready to generalise."
    Invoke-SysprepPrompt -RerunHint "re-run this script with -SysprepOnly"
    return
}

if ($DeployInPlace -or $DeployBase) {
    Write-Host "`nStage 1 complete (installs, hardening, tuning)." -ForegroundColor Green
} else {
    Write-Host "`nStage 1 complete (installs, answer file, appx sweep, hardening)." -ForegroundColor Green
}
$resumeReady = Register-GoldImageResume
if ($resumeReady) {
    # Set a temporary one-shot auto-logon so the reboot resumes fully hands-free
    # (auto-logon -> resume task fires -> stage 2). Stage 2 scrubs it before the
    # sysprep prompt. Needs the standing-admin password; if there's no standing
    # admin we fall back to a manual login after the reboot to trigger stage 2.
    if ($StandingAdminReady) {
        $alPw = [System.Net.NetworkCredential]::new('', $AdminPasswordSecure).Password
        Set-TemplateAutoLogon -User $AdminUser -PlainPassword $alPw
        $alPw = $null
        Write-Host "This $(if ($DeployInPlace) { 'machine' } else { 'VM' }) will AUTO-LOG-IN as $AdminUser after the reboot and resume stage 2 by itself - no login needed." -ForegroundColor Green
        Add-TicketNote "Stage 1 complete - rebooting; stage 2 resumes automatically (one-time auto-logon as $AdminUser, removed at the start of stage 2)."
    } else {
        Write-BuildWarning "No standing admin, so no auto-logon: after the reboot, log in manually to trigger stage 2."
        Add-TicketNote "Stage 1 complete - rebooting; stage 2 starts at the next manual logon."
    }
    if ($DeployInPlace) {
        if ($DeployDesktop) {
            Write-Host "Stage 2 reminds you to verify Office/Teams, reports BitLocker, then renames/joins this PC and offers the final reboot." -ForegroundColor Green
            Write-Host "If stage 2 doesn't auto-start, run:  & '$PSCommandPath' -Resume -Desktop" -ForegroundColor DarkGray
        } else {
            Write-Host "Stage 2 installs the WebRTC redirector, reminds you to verify Office/Teams, then renames/joins this machine and offers the final reboot." -ForegroundColor Green
            Write-Host "If stage 2 doesn't auto-start, run:  & '$PSCommandPath' -Resume -InPlace" -ForegroundColor DarkGray
        }
    } elseif ($DeployBase) {
        Write-Host "Stage 2 installs the WebRTC redirector and finishes the base install - no sysprep. Then carry on customising." -ForegroundColor Green
        Write-Host "If stage 2 doesn't auto-start, run:  & '$PSCommandPath' -Resume -BaseInstall" -ForegroundColor DarkGray
    } else {
        Write-Host "Stage 2 installs the WebRTC redirector, re-sweeps appx, checks BitLocker, then prompts you before syspreping." -ForegroundColor Green
        Write-Host "If stage 2 doesn't auto-start, run:  & '$PSCommandPath' -Resume" -ForegroundColor DarkGray
    }
    Write-Host "Ticket notes so far are in $TicketNotesFile - the full notes are shown at the end of stage 2." -ForegroundColor DarkGray
    Write-Host "`nRebooting in 15 seconds to flush pending operations (VMware Tools/locale). Press Ctrl+C to cancel..." -ForegroundColor Yellow
    try { Stop-Transcript | Out-Null } catch { }
    Start-Sleep -Seconds 15
    Restart-Computer -Force
} else {
    if ($DeployInPlace) {
        Write-Host "Reboot this machine, then run the downloaded script again with $(if ($DeployDesktop) { '-Resume -Desktop' } else { '-Resume -InPlace' }) to finish it." -ForegroundColor Yellow
    } elseif ($DeployBase) {
        Write-Host "Reboot this VM, then run the downloaded script again with -Resume -BaseInstall to finish the base install." -ForegroundColor Yellow
        Write-Host "When your customisations are done, run it with -SysprepOnly to prep the template and sysprep." -ForegroundColor Yellow
    } else {
        Write-Host "Reboot this VM, then run the downloaded script again with -Resume to finish and sysprep." -ForegroundColor Yellow
        Write-Host "Before syspreping by hand: verify Office/Teams and copy, then delete, $TicketNotesFile. Manual sysprep command (sysprep.exe is NOT on PATH):" -ForegroundColor Green
        Write-Host "  C:\Windows\System32\Sysprep\sysprep.exe /oobe /generalize /shutdown /unattend:C:\Windows\Panther\unattend.xml" -ForegroundColor Green
    }
    Add-TicketNote "Stage 1 complete - stage 2 could not be scheduled; reboot and re-run with -Resume$(if ($DeployDesktop) { ' -Desktop' } elseif ($DeployInPlace) { ' -InPlace' } elseif ($DeployBase) { ' -BaseInstall' }) to finish."
    Complete-Run
}
