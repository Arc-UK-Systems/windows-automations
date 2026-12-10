<#
================================================================
 BEFORE YOU RUN THIS SCRIPT
================================================================
 LITE standardisation for an EXISTING Windows machine that is already in
 service: a Windows 11 PC or virtual desktop, an RD Session Host, or a
 Windows Server. It checks the machine against the same security baseline
 the Windows build standard scripts apply to a fresh install, and applies
 what's missing only when you say so. Unlike the build scripts, it:

   - NEVER reboots, signs in by itself or installs anything - anything that
     needs a reboot is listed for a maintenance window;
   - never touches accounts, the computer name, domain membership, apps
     (Office, Teams, FSLogix, WebRTC), BitLocker or Remote Desktop on/off;
   - asks for anything that can interrupt service on its own, with the
     risk stated, and every question defaults to No;
   - only removes Defender (RDSH and Server) once an EDR agent such as
     SentinelOne or Sophos is installed and running. Defender always stays
     on Windows 11;
   - leaves app removal on Windows 11 to the Windows debloat script.

 It refuses domain controllers (lockout, NTLM and SMB signing there hit the
 whole domain), Hyper-V hosts (use hyperv-standalone\ArcHyperVHost-Lite.ps1)
 and failover cluster nodes (use hyperv-cluster\ArcHyperVCluster.ps1).

 Built for Windows 11 and Windows Server 2025. Older versions (Windows 10,
 Server 2016-2022) get a warning, not a refusal - run Check first and read
 the plan carefully. The one-liner forces TLS 1.2 so the download works.

 1. Log on as an administrator and open an elevated PowerShell prompt.
    For Apply on a server, prefer the console (VM console or iLO): the
    firewall item can cut off traffic nobody knew about.
 2. DOWNLOAD-THEN-RUN (single line). Check is read-only:

       [Net.ServicePointManager]::SecurityProtocol='Tls12'; $p="$env:SystemDrive\ArcLogs\WindowsStandard\ArcWindowsStandard-Lite.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/gold-image/ArcWindowsStandard-Lite.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p -Phase Check

 3. Read the plan. When the change is approved, run the saved copy with Apply:

       Set-ExecutionPolicy Bypass -Scope Process -Force; & "$env:SystemDrive\ArcLogs\WindowsStandard\ArcWindowsStandard-Lite.ps1" -Phase Apply

 4. On a domain-joined or Intune-enrolled machine, a GPO or Intune policy can
    put a value back at its next refresh. Run gpupdate /target:computer /force,
    then Check again: anything still listed is being set by policy - fix it there.
================================================================

.SYNOPSIS
    Checks an existing Windows 11, RDSH or Server machine against the Windows
    build standard's security baseline, and applies the missing items on
    request. Never reboots.

.DESCRIPTION
    Phases:
      Check   Read-only. Detects the machine type, shows every item that
              differs from the standard and when it would take effect (Now,
              At reboot, or Ask: the risk question it falls under), the
              endpoint protection state, and reports Remote Desktop and
              BitLocker. Changes nothing.
      Apply   Shows the same plan, then asks: once for the live-safe items,
              once for the items that take effect at the next reboot, and
              once per risk group (firewall, UAC, NTLM, TLS, SMB signing,
              SMBv1, Remote Desktop security, account lockout). Then the
              Defender question, on RDSH and Server only. Applies what was
              chosen, checks again and lists anything still different.

    The standard checked (from the Windows build standard scripts):
      Security: SMBv1 off; SMB signing required both ways; firewall on for
      every profile; SSL 3.0, TLS 1.0 and TLS 1.1 off; NTLMv2 only; WDigest
      off; LLMNR off; AutoRun/AutoPlay off; UAC on with the secure desktop;
      15-minute inactivity lock (a shorter one is kept); Remote Desktop
      security (NLA, TLS, high encryption); lockout after 10 bad passwords
      (a lower threshold is kept); Guest off. On Windows 11 also Defender's
      PUA blocking and cloud protection (when Defender is the antivirus).
      Tuning: only the telemetry, CEIP, Maps, error-report and feedback
      scheduled tasks (defrag stays on), the first sign-in animation and the
      "Choose privacy settings" screen. Power, service and display tuning is
      for fresh builds only.

.NOTES
    Version is shared with the three Prep-* build scripts.
    Each run is logged to C:\ArcLogs\WindowsStandard\.
    Engineer guide: gold-image/docs/GoldImage-Confluence-Guide.md (Confluence:
    "Windows build standard: gold image or in place").
#>

#Requires -RunAsAdministrator
param(
    [ValidateSet('Check', 'Apply')]
    [string]$Phase = 'Check'
)

# Version of this script, surfaced in the banner/transcript. Shared with the
# three Prep-* build scripts; '-dev' suffix while work accumulates under [Unreleased].
$ScriptVersion = '1.8.0-dev'

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$LogRoot = "$env:SystemDrive\ArcLogs\WindowsStandard"
New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null
Start-Transcript -Path (Join-Path $LogRoot ("Lite-{0}-{1}.log" -f $Phase, (Get-Date -Format 'yyyyMMdd-HHmmss'))) | Out-Null

Write-Host ("ArcWindowsStandard-Lite.ps1  v{0}  -  phase: {1}  -  {2}" -f $ScriptVersion, $Phase, $env:COMPUTERNAME) -ForegroundColor Cyan

# Keep a local copy, so Apply can be run later from the same place.
$ScriptCopy = Join-Path $LogRoot 'ArcWindowsStandard-Lite.ps1'
if ($PSCommandPath -and $PSCommandPath -ne $ScriptCopy) { Copy-Item $PSCommandPath $ScriptCopy -Force }

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Write-Step { param([string]$Text) Write-Host "`n== $Text ==" -ForegroundColor Cyan }

# Every question defaults to No: on a live machine, nothing changes unless asked for.
function Confirm-Action {
    param([string]$Prompt)
    return ((Read-Host "$Prompt [y/N]") -match '^[Yy]')
}

function Set-RegistryValue {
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

$Sys     = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$Rdp     = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
$Explore = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'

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
Add-Reg 'Sec.NoDriveTypeAutoRun'     'Security' 'AutoRun off for every drive type'         $Explore 'NoDriveTypeAutoRun' 255
Add-Reg 'Sec.NoAutorun'              'Security' 'AutoPlay off'                             $Explore 'NoAutorun' 1
Add-Reg 'Sec.UAC.EnableLUA'          'Security' 'UAC on'                                   $Sys 'EnableLUA' 1 $true
Add-Reg 'Sec.UAC.ConsentPrompt'      'Security' 'UAC prompts admins for consent'          $Sys 'ConsentPromptBehaviorAdmin' 5
Add-Reg 'Sec.UAC.SecureDesktop'      'Security' 'UAC uses the secure desktop'             $Sys 'PromptOnSecureDesktop' 1
Add-Reg 'Sec.InactivityTimeoutSecs'  'Security' 'Screen locks after 15 minutes idle'      $Sys 'InactivityTimeoutSecs' 900
Add-Reg 'Rdp.UserAuthentication'     'Security' 'Remote Desktop requires NLA'             $Rdp 'UserAuthentication' 1
Add-Reg 'Rdp.SecurityLayer'          'Security' 'Remote Desktop uses TLS'                 $Rdp 'SecurityLayer' 2
Add-Reg 'Rdp.MinEncryptionLevel'     'Security' 'Remote Desktop high encryption'          $Rdp 'MinEncryptionLevel' 3
Add-Reg 'Opt.FirstLogonAnimation'    'Tuning'   'First sign-in animation off'             $Sys 'EnableFirstLogonAnimation' 0
Add-Reg 'Opt.PrivacyExperience'      'Tuning'   '"Choose privacy settings" screen skipped for new users' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' 'DisablePrivacyExperience' 1

$LockoutThreshold = 10

# Telemetry/CEIP/Maps/error-report/feedback tasks. The build scripts also turn
# off scheduled defrag on VMs; on an existing machine (often physical) it stays on.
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
        'Registry'               { Set-RegistryValue -Path $a.Path -Name $a.Name -Value $a.Value }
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
    } else { Write-Host '  This machine matches the security baseline.' -ForegroundColor Green }
    Write-Step 'Endpoint protection'
    Show-Endpoint $M (Get-EndpointState $M)
    Write-Step 'For information'
    Show-Info $M
    Show-PolicyNote $M
    Write-Host "`n  Nothing was changed. When the change is approved, run:  -Phase Apply" -ForegroundColor Cyan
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
        return
    }

    Write-Step 'Applying'
    $failed = 0
    foreach ($i in @($chosen | Sort-Object Area, Id)) {
        try { Invoke-PlanItem $i $M; Write-Host "  OK   $($i.Desc)" -ForegroundColor Green }
        catch { $failed++; Write-Host "  FAIL $($i.Desc) - $($_.Exception.Message)" -ForegroundColor Red }
    }
    if ($removeDefender) {
        try {
            $r = Uninstall-WindowsFeature -Name Windows-Defender
            if (-not $r.Success) { throw "Uninstall-WindowsFeature reported no success (exit code $($r.ExitCode))." }
            Write-Host '  OK   Microsoft Defender removed - completes at the next reboot. If the EDR is ever uninstalled, put Defender back first: Install-WindowsFeature Windows-Defender' -ForegroundColor Green
        } catch { $failed++; Write-Host "  FAIL Defender removal - $($_.Exception.Message)" -ForegroundColor Red }
    }

    # Check again. Items that wait for a reboot are expected to still show (feature
    # removals); registry items should have changed unless a policy set them back.
    $after = @(Get-Plan $M)
    $ids = @($chosen | ForEach-Object Id)
    $still = @($after | Where-Object { $_.Id -in $ids -and $_.Kind -ne 'RemoveFeature' -and $_.Kind -ne 'DisableOptionalFeature' })
    if ($still) {
        Write-Host "`n  Still different after applying (a GPO or Intune policy may be setting these - policy wins; fix it there):" -ForegroundColor Yellow
        Show-Plan $still
    }
    if ($failed) { Write-Warning "$failed change(s) failed - see above." }
    if ($declined.Count) { Write-Host "  Left as they were (declined): $($declined -join '; ')" -ForegroundColor Yellow }
    if (@($chosen | Where-Object Restart).Count -or $removeDefender -or (Test-PendingReboot)) {
        Write-Host "`nREBOOT NEEDED for some changes to take effect. Plan it in a maintenance window - this script does not reboot." -ForegroundColor Yellow
    }
    Show-PolicyNote $M
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

try {
    $machine = Get-MachineInfo
    Assert-Supported $machine
    if ($Phase -eq 'Check') { Invoke-Check $machine } else { Invoke-Apply $machine }
} catch {
    Write-Host "`nSTOPPED: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log: $LogRoot" -ForegroundColor DarkGray
    Stop-Transcript | Out-Null
    exit 1
}
Write-Host "`nLog: $LogRoot" -ForegroundColor DarkGray
Stop-Transcript | Out-Null
