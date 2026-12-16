<#
.SYNOPSIS
    Onboards the local machine as an Azure Virtual Desktop Hybrid session host:
    connects it to Azure Arc and installs the AVD CloudDeviceExtension.

.DESCRIPTION
    0. Windows Server: checks the RDSH role, offers to install it (and reboot) first
    1. Installs required Az modules
    2. Authenticates to Azure (device code by default - WAM-safe), then checks the
       settings against Azure and offers pick lists for anything missing
    3. Registers required resource providers
    4. Installs the Azure Connected Machine agent if not present
    5. Connects the machine to Azure Arc using the existing ARM token
    6. Verifies the Arc resource, waits for it to report Connected, checks its
       region and system-assigned managed identity
    7. Verifies the GA CloudDeviceExtension is published in the region
    8. Moving from another host pool: drains this host in the old pool, waits for
       no sessions, and removes it from the old pool (asked first; unattended runs
       need -MoveHostPool)
    9. Gets the host pool registration token (reuses a valid one - see README)
   10. Cleans up any existing/stale CloudDeviceExtension (GA or -Test, ARM and local)
   11. Installs the AVD CloudDeviceExtension and waits for a final provisioning state.
       If the local agent was registered to another pool, re-registers it with the
       new pool's token when it is still bound to the old one
   12. Confirms the machine is in the host pool as Available (IsRegistered = 1,
       and the agent's HostPoolId is the new pool's)

.NOTES
    Must be run elevated on the target machine.
    Uses the GA extension type, no preview/test overrides.
    Environment values come from parameters, avd-hybrid.config.json (git-ignored),
    the Arc agent if already connected, the machine's Entra/hybrid join (tenant
    only), or - after sign-in - pick lists of the subscriptions, host pools and
    resource groups the account can see. Known values are checked against Azure.
    They are saved per machine in C:\ArcLogs\AvdHybrid\avd-hybrid.config.json
    (Administrators/SYSTEM only) and shown for confirmation on the next run. The
    client secret is never saved. Unattended runs (SYSTEM, -NonInteractive) never
    prompt: every value must already be known, and one Azure doesn't have stops the run.
    Full run is logged to C:\ArcLogs\AvdHybrid\ (transcript, timestamped per run).
    The registration token is never printed.

    One-liner (elevated PowerShell). Downloads to C:\ArcLogs\AvdHybrid and runs
    from there, so put avd-hybrid.config.json in that folder first or pass the
    values as parameters. Not for irm | iex: the config path needs $PSScriptRoot.
    No quote marks on purpose: a VM console typing pasted text can turn ' and "
    into # and ~.

    [Net.ServicePointManager]::SecurityProtocol=3072; $p=Join-Path $env:SystemDrive ArcLogs\AvdHybrid\Install-AvdHybridSessionHost.ps1; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/avd-hybrid/Install-AvdHybridSessionHost.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p

.EXAMPLE
    .\Install-AvdHybridSessionHost.ps1
    Uses avd-hybrid.config.json next to the script.

.EXAMPLE
    .\Install-AvdHybridSessionHost.ps1 -TenantId <TENANT_ID> -SubscriptionId <SUBSCRIPTION_ID> `
        -ArcRG <ARC_RG> -ArcRegion uksouth -HostPoolRG <HOSTPOOL_RG> -HostPoolName <HOSTPOOL_NAME>
#>

#Requires -RunAsAdministrator

[CmdletBinding()]
param(
    # Environment values. Pass as parameters, put them in a JSON file next to
    # the script (default: avd-hybrid.config.json, git-ignored), or answer the
    # prompts. Whatever is used is saved to C:\ArcLogs\AvdHybrid\avd-hybrid.config.json
    # and offered again on the next run. Parameters win.
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'avd-hybrid.config.json'),

    [string]$TenantId,
    [string]$SubscriptionId,

    # Arc
    [string]$ArcRG,
    [string]$ArcRegion,
    [string]$ArcMachine = $env:COMPUTERNAME,

    # AVD
    [string]$HostPoolRG,
    [string]$HostPoolName,

    # Optional
    [string]$ProxyUrl,
    [switch]$UseServicePrincipal,
    [pscredential]$ServicePrincipalCredential,

    # The machine is registered to a different host pool: move it without asking.
    # Required for an unattended move; an attended run asks instead.
    [switch]$MoveHostPool
)

$ScriptVersion = '0.5.2-dev'

$LogRoot = "$env:SystemDrive\ArcLogs\AvdHybrid"
New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null
Start-Transcript -Path (Join-Path $LogRoot "Install-$(Get-Date -Format 'yyyyMMdd-HHmmss').log") | Out-Null
# Close the transcript on any unhandled error, then let the error stop the script.
# The version goes on the failure line too, so a pasted error says which build ran.
trap {
    Write-Host "`nInstall-AvdHybridSessionHost v$ScriptVersion stopped. Log: $LogRoot" -ForegroundColor Red
    try { Stop-Transcript | Out-Null } catch { }
    break
}

# Version banner, and in the window title so it stays visible while the run scrolls.
$Banner = "Install-AvdHybridSessionHost v$ScriptVersion"
try { $Host.UI.RawUI.WindowTitle = "$Banner - $env:COMPUTERNAME" } catch { }
Write-Host ""
Write-Host ("=" * 60) -ForegroundColor Cyan
Write-Host "  $Banner" -ForegroundColor Cyan
Write-Host "  Machine: $env:COMPUTERNAME    Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -ForegroundColor Cyan
Write-Host ("=" * 60) -ForegroundColor Cyan

# ---------------------------------------------------------------------------
# Settings, part 1 (before sign-in): collected once, kept on the machine.
# Precedence (highest first): parameters, the -ConfigPath file, the saved
# machine file, the Arc agent's current connection, the machine's Entra join
# (tenant only), then - after sign-in - pick lists built from Azure.
# ---------------------------------------------------------------------------
$AzcmAgent   = Join-Path $env:ProgramW6432 "AzureConnectedMachineAgent\azcmagent.exe"
$SavedConfig = Join-Path $LogRoot 'avd-hybrid.config.json'

# Saved keys. Secrets are never saved: the service principal's client secret is
# asked for on every run that uses it.
$RequiredKeys = 'TenantId','SubscriptionId','ArcRG','ArcRegion','HostPoolRG','HostPoolName'
$SavedKeys    = $RequiredKeys + 'ProxyUrl','ServicePrincipalAppId'
$Labels = @{
    TenantId              = 'Entra tenant ID (GUID)'
    SubscriptionId        = 'Subscription ID (GUID)'
    ArcRG                 = 'Resource group for the Arc machine'
    ArcRegion             = 'Azure region for the Arc machine, e.g. uksouth'
    HostPoolRG            = 'Resource group of the host pool'
    HostPoolName          = 'Host pool name'
    ProxyUrl              = 'Proxy URL for the Arc agent (Enter keeps it, - clears it)'
    ServicePrincipalAppId = 'Service principal application (client) ID'
}
$ServicePrincipalAppId = $null

function Test-Placeholder {
    param($Value)
    # Empty, or still the example file's placeholder (<...> or the all-zero GUID).
    -not $Value -or "$Value" -like '<*>' -or "$Value" -eq '00000000-0000-0000-0000-000000000000'
}

function Test-SettingValue {
    param([string]$Key, [string]$Value)
    switch ($Key) {
        { $_ -in 'TenantId','SubscriptionId','ServicePrincipalAppId' } { return [bool]($Value -as [guid]) }
        'ArcRegion' { return $Value -match '^[a-z0-9]+$' }
        'ProxyUrl'  { return (-not $Value) -or $Value -match '^https?://' }
        default     { return $Value -match '^[\w\.\-\(\)]+$' }
    }
}

# Someone at the console to answer prompts? Not under RMM/SYSTEM or -NonInteractive.
function Test-CanPrompt {
    if (-not [Environment]::UserInteractive) { return $false }
    if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { return $false }
    if ([Environment]::GetCommandLineArgs() | Where-Object { $_ -like '-NonI*' }) { return $false }
    return $true
}

function Read-SettingValue {
    param([string]$Key, [string]$Default, [switch]$Optional)
    while ($true) {
        $shown = if ($Default) { " [$Default]" } else { '' }
        $answer = (Read-Host "    $($Labels[$Key])$shown").Trim()
        if (-not $answer) { $answer = $Default }
        if ($Optional -and $answer -eq '-') { return '' }   # '-' clears an optional saved value
        if ($Optional -and -not $answer) { return '' }
        if ($answer -and (Test-SettingValue $Key $answer)) { return $answer }
        Write-Host "      Not a valid value for $Key, try again." -ForegroundColor Yellow
    }
}

# Numbered pick list. Items are @{ Value; Label }. Enter takes the default (marked *);
# the value itself can also be typed. A single item is taken without asking.
function Select-SettingItem {
    param([string]$Title, [object[]]$Items, [string]$Default)
    if ($Items.Count -eq 1) {
        Write-Host "    $Title`: $($Items[0].Label) (the only one)"
        return $Items[0].Value
    }
    Write-Host "    $Title`:"
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $mark = if ($Default -and $Items[$i].Value -eq $Default) { '*' } else { ' ' }
        Write-Host ("     {0}{1,3}. {2}" -f $mark, ($i + 1), $Items[$i].Label)
    }
    $hasDefault = $Default -and ($Items | Where-Object { $_.Value -eq $Default })
    while ($true) {
        $prompt = if ($hasDefault) { "    Number (Enter for *)" } else { "    Number" }
        $answer = (Read-Host $prompt).Trim()
        if (-not $answer -and $hasDefault) { return ($Items | Where-Object { $_.Value -eq $Default } | Select-Object -First 1).Value }
        $n = $answer -as [int]
        if ($n -ge 1 -and $n -le $Items.Count) { return $Items[$n - 1].Value }
        $byValue = $Items | Where-Object { $_.Value -eq $answer } | Select-Object -First 1
        if ($byValue) { return $byValue.Value }
        Write-Host "      Pick a number from the list." -ForegroundColor Yellow
    }
}

# Fill a key only if it was not passed as a parameter and is still empty.
function Set-SettingIfEmpty {
    param([string]$Key, $Value, [string]$From)
    if ($script:BoundKeys -contains $Key) { return }
    if ((Test-Placeholder (Get-Variable -Name $Key -Scope Script -ValueOnly)) -and -not (Test-Placeholder $Value)) {
        Set-Variable -Name $Key -Value "$Value" -Scope Script
        $script:Source[$Key] = $From
    }
}

# Set a key from a prompt or pick list and record where it came from.
function Set-Setting {
    param([string]$Key, $Value, [string]$From = 'entered')
    Set-Variable -Name $Key -Value "$Value" -Scope Script
    $script:Source[$Key] = $From
}

# Tenant of the machine's Entra join (hybrid or full), from dsregcmd. $null if not joined.
function Get-EntraJoinTenantId {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try   { $out = @(& dsregcmd.exe /status 2>$null) }
    catch { return $null }
    finally { $ErrorActionPreference = $prev }
    if (-not ($out | Where-Object { $_ -match '^\s*AzureAdJoined\s*:\s*YES' })) { return $null }
    foreach ($line in $out) {
        if ($line -match '^\s*TenantId\s*:\s*([0-9a-fA-F-]{36})\s*$') { return $Matches[1] }
    }
    return $null
}

$script:BoundKeys = @($PSBoundParameters.Keys)
$script:Source    = @{}
foreach ($k in $script:BoundKeys) { $script:Source[$k] = 'parameter' }

# Config file beside the script (or -ConfigPath), then the saved machine file.
# With the one-liner these are the same file.
foreach ($file in @($ConfigPath, $SavedConfig) | Select-Object -Unique) {
    if (-not (Test-Path $file)) { continue }
    try   { $cfg = Get-Content $file -Raw | ConvertFrom-Json }
    catch { Write-Warning "Ignoring $file - not valid JSON: $($_.Exception.Message)"; continue }
    foreach ($k in $SavedKeys) {
        $from = if ($file -eq $SavedConfig) { 'saved' } else { 'config file' }
        if ($cfg.PSObject.Properties.Name -contains $k) { Set-SettingIfEmpty $k $cfg.$k $from }
    }
}

# A machine already connected to Arc knows its tenant, subscription, RG and region.
if (Test-Path $AzcmAgent) {
    try {
        $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $show = (& $AzcmAgent show --json 2>$null | Out-String) | ConvertFrom-Json
    }
    catch { $show = $null }
    finally { $ErrorActionPreference = $prev }
    if ($show -and $show.status -eq 'Connected') {
        Set-SettingIfEmpty TenantId       $show.tenantId       'Arc agent'
        Set-SettingIfEmpty SubscriptionId $show.subscriptionId 'Arc agent'
        Set-SettingIfEmpty ArcRG          $show.resourceGroup  'Arc agent'
        Set-SettingIfEmpty ArcRegion      $show.location       'Arc agent'
    }
}

# An Entra-joined (or hybrid-joined) machine knows its tenant - nothing else.
Set-SettingIfEmpty TenantId (Get-EntraJoinTenantId) 'Entra join'

# A machine registered to a host pool before keeps the pool's object ID; used
# after sign-in to pre-select that pool.
$PriorHostPoolId = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name HostPoolId -ErrorAction SilentlyContinue).HostPoolId

$canPrompt = Test-CanPrompt
$missing   = @($RequiredKeys | Where-Object { Test-Placeholder (Get-Variable -Name $_ -ValueOnly) })

# Unattended runs never prompt and never guess: every value must already be known.
if ($missing -and -not $canPrompt) {
    throw "Missing required values: $($missing -join ', '). Pass them as parameters or set them in $SavedConfig (see avd-hybrid.config.example.json). No prompt: this run has no one at the console."
}

# The tenant is needed to sign in, so it is settled first. Anything else missing
# is picked from Azure after sign-in.
if ($canPrompt -and $script:BoundKeys -notcontains 'TenantId') {
    $from = if ($script:Source['TenantId']) { " (from $($script:Source['TenantId']))" } else { '' }
    Write-Host "`nTenant to sign in to$from - Enter to accept:"
    $t = Read-SettingValue TenantId $TenantId
    if ($t -ne $TenantId) { Set-Setting TenantId $t }
}
if (-not (Test-SettingValue TenantId $TenantId)) { throw "Value for TenantId is not valid: '$TenantId'." }

# Service principal: the app ID is saved, the client secret never is.
if ($UseServicePrincipal -and -not $ServicePrincipalCredential) {
    if (-not $canPrompt) { throw "-UseServicePrincipal needs -ServicePrincipalCredential when no one is at the console." }
    $appId = Read-SettingValue ServicePrincipalAppId $ServicePrincipalAppId
    $ServicePrincipalCredential = Get-Credential -UserName $appId -Message "Client secret for service principal $appId"
    if (-not $ServicePrincipalCredential) { throw "No service principal credential entered." }
}
if ($ServicePrincipalCredential) { $ServicePrincipalAppId = $ServicePrincipalCredential.UserName }

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # speeds up Invoke-WebRequest considerably

# GA extension - no "-Test" suffix. The preview type is only published in a
# handful of preview regions and is not available in uksouth.
$ExtType      = "CloudDeviceExtension"
$ExtPublisher = "Microsoft.AzureVirtualDesktop"
$ExtName      = "$ExtPublisher.$ExtType"

function Write-Step { param([string]$Message) Write-Host "`n==> $Message" -ForegroundColor Cyan }

# Runs azcmagent and returns its output as strings. Native stderr would throw
# under EAP=Stop in Windows PowerShell 5.1, so relax it for the call.
function Invoke-Azcm {
    param([string[]]$Arguments)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try   { & $AzcmAgent @Arguments 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $prev }
}

# Names of any CloudDeviceExtension variants (GA or -Test) installed locally.
# Note: 'azcmagent extension list' briefly stops the Extension Service, so call sparingly.
function Get-LocalCdeExtensions {
    Invoke-Azcm @('extension','list') |
        Select-String -Pattern '^Extension:\s+(\S*CloudDeviceExtension\S*)' |
        ForEach-Object { $_.Matches[0].Groups[1].Value }
}

function Get-ArmCdeExtensions {
    Get-AzConnectedMachineExtension -ResourceGroupName $ArcRG -MachineName $ArcMachine -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like "*CloudDeviceExtension*" }
}


# ---------------------------------------------------------------------------
# 0. Windows Server: Remote Desktop Session Host role
#    Without it the extension installs the role itself and reboots the machine
#    mid-install. Installing it first puts the reboot under the engineer's control.
#    Done before any Azure work, so a reboot here costs nothing.
# ---------------------------------------------------------------------------
$RdshRebootExpected = $false
$os = Get-CimInstance Win32_OperatingSystem
if ($os.ProductType -ne 1) {
    Write-Step "Checking Remote Desktop Session Host role ($($os.Caption))"
    $rdsh = Get-WindowsFeature -Name RDS-RD-Server
    if ($rdsh.Installed) {
        Write-Host "    Installed"
        if ($rdsh.InstallState -eq 'InstallPending') {
            throw "The RDSH role is installed but waiting for a reboot. Restart the machine, then run the one-liner again (the settings are saved)."
        }
    }
    else {
        $install = $false
        if ($canPrompt) {
            Write-Host "    Not installed. The AVD extension would install it and reboot this machine during the install."
            $answer = (Read-Host "    Install the RDSH role now, then reboot and run the script again? [Y/n]").Trim()
            $install = $answer -notmatch '^(n|no)$'
        }
        if ($install) {
            Write-Host "    Installing RDS-RD-Server..."
            $result = Install-WindowsFeature -Name RDS-RD-Server
            if (-not $result.Success) { throw "Installing the RDSH role failed (exit code $($result.ExitCode))." }
            if ("$($result.RestartNeeded)" -eq 'Yes') {
                Write-Host "    Installed. A reboot is needed before the AVD extension goes on." -ForegroundColor Yellow
                Write-Host "    After the reboot, run the one-liner again: the settings are saved, so it only needs Enter to confirm."
                $answer = (Read-Host "    Reboot now? [Y/n]").Trim()
                try { Stop-Transcript | Out-Null } catch { }
                if ($answer -notmatch '^(n|no)$') { Restart-Computer -Force }
                return
            }
            Write-Host "    Installed, no reboot needed"
        }
        else {
            Write-Warning "The RDSH role is not installed. The AVD extension will install it and REBOOT this machine during the install; the host registers after that reboot."
            $RdshRebootExpected = $true
        }
    }
}


# ---------------------------------------------------------------------------
# 1. Modules
# ---------------------------------------------------------------------------
Write-Step "Checking PowerShell modules"

# Windows PowerShell 5.1 defaults to TLS 1.0/1.1, which PSGallery and aka.ms refuse,
# and a fresh install has no NuGet provider, so Install-Module would prompt for it.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
    Write-Host "    Installing NuGet package provider..."
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
}

# Install everything first, then import. Importing Az.Accounts before the other
# modules are installed makes each later install (which pulls Az.Accounts in as a
# dependency) warn that Az.Accounts "is currently in use".
$AzModules = @('Az.Accounts','Az.Resources','Az.DesktopVirtualization','Az.ConnectedMachine')
foreach ($m in $AzModules) {
    if (-not (Get-Module -ListAvailable -Name $m)) {
        Write-Host "    Installing $m..."
        Install-Module $m -Scope CurrentUser -Repository PSGallery -Force -AllowClobber -WarningAction SilentlyContinue
    }
}
foreach ($m in $AzModules) { Import-Module $m }


# ---------------------------------------------------------------------------
# 2. Authenticate
# ---------------------------------------------------------------------------
Write-Step "Authenticating to Azure"

# WAM needs a parent window handle, which doesn't exist over SSH / PSRemoting /
# Server Core / VS Code terminal. Disable it and fall back to device code.
# Newer Az.Accounts also asks for a subscription during sign-in; the script picks
# the subscription itself below, so turn that off where the setting exists.
# Update-AzConfig's settings are dynamic parameters, so Get-Command can't be used
# to test for LoginExperienceV2: try it and ignore an older module that lacks it.
# Its "You may need to log in again" warnings don't apply to a fresh sign-in.
Update-AzConfig -EnableLoginByWam $false -Scope Process -WarningAction SilentlyContinue | Out-Null
try { Update-AzConfig -LoginExperienceV2 Off -Scope Process -WarningAction SilentlyContinue -ErrorAction Stop | Out-Null } catch { }

# No -Subscription here: a saved subscription the account can't see would fail
# the sign-in itself. It is checked, or picked, in the next step.
if ($UseServicePrincipal) {
    Connect-AzAccount -ServicePrincipal -TenantId $TenantId -Credential $ServicePrincipalCredential | Out-Null
}
else {
    Connect-AzAccount -UseDeviceAuthentication -TenantId $TenantId | Out-Null
}
Write-Host "    Signed in as $((Get-AzContext).Account.Id)"


# ---------------------------------------------------------------------------
# Settings, part 2 (after sign-in): check every known value against Azure and
# pick anything missing from lists. Unattended runs only check: a value Azure
# doesn't know stops the run.
# ---------------------------------------------------------------------------
Write-Step "Checking settings against Azure"

function Get-RgFromId { param([string]$Id) if ($Id -match '/resourceGroups/([^/]+)/') { $Matches[1] } }

# A known value that Azure doesn't have: stop if unattended, otherwise warn and re-pick.
function Clear-BadSetting {
    param([string[]]$Keys, [string]$Message)
    if (-not $canPrompt) { throw $Message }
    Write-Warning $Message
    foreach ($k in $Keys) { Set-Variable -Name $k -Value '' -Scope Script }
}

function Resolve-AzureSettings {
    # Subscription
    $subs = @(Get-AzSubscription -TenantId $TenantId | Where-Object { $_.State -eq 'Enabled' } | Sort-Object Name)
    if (-not $subs) { throw "This account sees no enabled subscriptions in tenant $TenantId." }
    if (-not (Test-Placeholder $SubscriptionId) -and -not ($subs | Where-Object { $_.Id -eq $SubscriptionId })) {
        Clear-BadSetting SubscriptionId "Subscription $SubscriptionId ($($script:Source['SubscriptionId'])) is not visible to this account in tenant $TenantId."
    }
    if (Test-Placeholder $SubscriptionId) {
        $items = @($subs | ForEach-Object { [pscustomobject]@{ Value = $_.Id; Label = "$($_.Name)  ($($_.Id))" } })
        Set-Setting SubscriptionId (Select-SettingItem 'Subscription' $items) 'picked'
    }
    Set-AzContext -Tenant $TenantId -Subscription $SubscriptionId | Out-Null

    # Host pool (gives HostPoolRG too)
    if (-not (Test-Placeholder $HostPoolName) -and -not (Test-Placeholder $HostPoolRG)) {
        $hp = $null; try { $hp = Get-AzWvdHostPool -ResourceGroupName $HostPoolRG -Name $HostPoolName -ErrorAction Stop } catch { }
        if (-not $hp) {
            Clear-BadSetting HostPoolName,HostPoolRG "Host pool '$HostPoolName' not found in resource group '$HostPoolRG' ($($script:Source['HostPoolName']))."
        }
    }
    if ((Test-Placeholder $HostPoolName) -or (Test-Placeholder $HostPoolRG)) {
        $pools = @(Get-AzWvdHostPool | Sort-Object Name | ForEach-Object {
            $rg = Get-RgFromId $_.Id
            [pscustomobject]@{ Value = "$rg/$($_.Name)"; Label = "$($_.Name)  (resource group $rg, $($_.Location))"; Name = $_.Name; Rg = $rg; ObjectId = $_.ObjectId }
        })
        # Only the name known (no RG): narrow to pools of that name.
        if (-not (Test-Placeholder $HostPoolName)) {
            $named = @($pools | Where-Object { $_.Name -eq $HostPoolName })
            if ($named) { $pools = $named }
        }
        if (-not $pools) { throw "No host pools visible in subscription $SubscriptionId. Create the host pool first, or check the account's access." }
        $default = ($pools | Where-Object { $PriorHostPoolId -and $_.ObjectId -eq $PriorHostPoolId } | Select-Object -First 1).Value
        if ($default) { Write-Host "    This machine was registered to a host pool before; it is marked *." }
        $pick = Select-SettingItem 'Host pool' $pools $default
        $sel  = $pools | Where-Object { $_.Value -eq $pick } | Select-Object -First 1
        Set-Setting HostPoolName $sel.Name 'picked'
        Set-Setting HostPoolRG   $sel.Rg   'picked'
    }

    # Arc resource group (gives the default region)
    $rgObj = $null
    if (-not (Test-Placeholder $ArcRG)) {
        try { $rgObj = Get-AzResourceGroup -Name $ArcRG -ErrorAction Stop } catch { }
        if (-not $rgObj) { Clear-BadSetting ArcRG "Resource group '$ArcRG' ($($script:Source['ArcRG'])) not found in subscription $SubscriptionId." }
    }
    if (Test-Placeholder $ArcRG) {
        $items = @(Get-AzResourceGroup | Sort-Object ResourceGroupName | ForEach-Object {
            [pscustomobject]@{ Value = $_.ResourceGroupName; Label = "$($_.ResourceGroupName)  ($($_.Location))" }
        })
        if (-not $items) { throw "No resource groups visible in subscription $SubscriptionId." }
        Write-Host "    The host pool's resource group is marked *."
        Set-Setting ArcRG (Select-SettingItem 'Resource group for the Arc machine' $items $HostPoolRG) 'picked'
        $rgObj = Get-AzResourceGroup -Name $ArcRG
    }

    # Region: defaults to the Arc resource group's location
    if (Test-Placeholder $ArcRegion) {
        $region = Read-SettingValue ArcRegion $rgObj.Location
        Set-Setting ArcRegion $region $(if ($region -eq $rgObj.Location) { 'from resource group' } else { 'entered' })
    }
}

Resolve-AzureSettings

# Show what will be used and let the engineer change anything before Azure is changed.
if ($canPrompt) {
    while ($true) {
        $subName = (Get-AzContext).Subscription.Name
        $src = { param($k) if ($script:Source[$k]) { "  ($($script:Source[$k]))" } else { '' } }
        Write-Host "`nSettings for this run:"
        Write-Host "       Tenant           $TenantId$(& $src TenantId)  - rerun with -TenantId to change"
        Write-Host "    1. Subscription     $subName ($SubscriptionId)$(& $src SubscriptionId)"
        Write-Host "    2. Host pool        $HostPoolName in $HostPoolRG$(& $src HostPoolName)"
        Write-Host "    3. Arc RG           $ArcRG$(& $src ArcRG)"
        Write-Host "    4. Arc region       $ArcRegion$(& $src ArcRegion)"
        Write-Host "    5. Proxy URL        $(if ($ProxyUrl) { $ProxyUrl } else { '-' })$(& $src ProxyUrl)"
        $choice = (Read-Host "Press Enter to continue, or type a number to change it").Trim()
        if (-not $choice) { break }
        switch ($choice) {
            '1' { foreach ($k in 'SubscriptionId','HostPoolName','HostPoolRG','ArcRG','ArcRegion') { Set-Variable -Name $k -Value '' }; Resolve-AzureSettings }
            '2' { foreach ($k in 'HostPoolName','HostPoolRG') { Set-Variable -Name $k -Value '' }; Resolve-AzureSettings }
            '3' { foreach ($k in 'ArcRG','ArcRegion') { Set-Variable -Name $k -Value '' }; Resolve-AzureSettings }
            '4' { Set-Setting ArcRegion (Read-SettingValue ArcRegion $ArcRegion) }
            '5' { Set-Setting ProxyUrl (Read-SettingValue ProxyUrl $ProxyUrl -Optional) }
            default { Write-Host "      Type 1-5, or press Enter." -ForegroundColor Yellow }
        }
    }
}

foreach ($k in $RequiredKeys + 'ProxyUrl') {
    $v = Get-Variable -Name $k -ValueOnly
    if ((Test-Placeholder $v) -and $k -ne 'ProxyUrl') { throw "No value for $k." }
    if ($v -and -not (Test-SettingValue $k $v)) { throw "Value for $k is not valid: '$v'." }
}

# This machine's session host object in a pool. Session host names are
# '<pool>/<fqdn>'; match on the short computer name. -Strict makes a failed
# query stop the run: where the answer decides whether a host is removed, an
# error must not read as "not there".
# Not '| Select-Object -First 1': in Windows PowerShell 5.1 that stops the
# cmdlet feeding it, and the transcript logs the stop as
# 'TerminatingError(): "The pipeline has been stopped."'. Same for host pools below.
function Get-PoolSessionHost {
    param([string]$ResourceGroup, [string]$PoolName, [switch]$Strict)
    $ea = if ($Strict) { 'Stop' } else { 'SilentlyContinue' }
    $all = @(Get-AzWvdSessionHost -ResourceGroupName $ResourceGroup -HostPoolName $PoolName -ErrorAction $ea)
    @($all | Where-Object { ((($_.Name -split '/')[-1]) -split '\.')[0] -eq $env:COMPUTERNAME })[0]
}

function Get-LocalHostPoolId {
    (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name HostPoolId -ErrorAction SilentlyContinue).HostPoolId
}


# ---------------------------------------------------------------------------
# Host pool move check
#   A session host can't be moved between pools in place: there is no move API.
#   The documented route is to remove it from the old pool and register it again
#   with the new pool's token. The local agent records the pool it is registered
#   to (HostPoolId); if that isn't the chosen pool, the agent must be rebound
#   (step 11b). It is only a real move, asked for first, when the old pool
#   still holds a session host with this computer name: HostPoolId survives
#   sysprep, so a host built from an image that was once registered carries a
#   pool it was never in. Decided here, before Azure is changed; the old pool is
#   changed at step 8.
# ---------------------------------------------------------------------------
$TargetPool     = Get-AzWvdHostPool -ResourceGroupName $HostPoolRG -Name $HostPoolName
$IsMove         = [bool]($PriorHostPoolId -and $PriorHostPoolId -ne $TargetPool.ObjectId)
$OldPool        = $null
$OldPoolRG      = $null
$OldPoolHasHost = $false

if ($IsMove) {
    Write-Step "Checking the host pool this machine was registered to"
    $allPools = @(Get-AzWvdHostPool -ErrorAction Stop)
    $OldPool  = @($allPools | Where-Object { $_.ObjectId -eq $PriorHostPoolId })[0]
    if ($OldPool) {
        $OldPoolRG      = Get-RgFromId $OldPool.Id
        $OldPoolHasHost = [bool](Get-PoolSessionHost $OldPoolRG $OldPool.Name -Strict)
    }

    if ($OldPoolHasHost) {
        Write-Host "    This machine is a session host in host pool $($OldPool.Name) ($OldPoolRG)."
        Write-Host "    Moving it to $HostPoolName ($HostPoolRG): it will take no new sessions in"
        Write-Host "    $($OldPool.Name), and be removed from it once no sessions are left."
        if (-not $MoveHostPool) {
            if (-not $canPrompt) {
                throw "This machine is a session host in host pool $($OldPool.Name), not $HostPoolName. Moving it needs -MoveHostPool when no one is at the console."
            }
            $answer = (Read-Host "    Move this machine to $HostPoolName? [y/N]").Trim()
            if ($answer -notmatch '^(y|yes)$') {
                Write-Host "    Not moved, nothing changed. Rerun and pick $($OldPool.Name) to keep it where it is."
                try { Stop-Transcript | Out-Null } catch { }
                return
            }
        }
    }
    elseif ($OldPool) {
        Write-Host "    The AVD agent records host pool $($OldPool.Name), which has no session host"
        Write-Host "    named $env:COMPUTERNAME (removed already, or carried over from the image)."
        Write-Host "    Nothing to remove; the agent is registered to $HostPoolName."
    }
    else {
        Write-Host "    The AVD agent records host pool ID $PriorHostPoolId, which isn't in this"
        Write-Host "    subscription (deleted, in another subscription, or carried over from the image)."
        Write-Host "    The agent is registered to $HostPoolName. If that pool still lists this machine,"
        Write-Host "    remove it there in the portal."
    }
}

# Save the settings for the next run, readable only by Administrators and SYSTEM.
# Saved after the move check, so a declined move doesn't save the other pool.
# The file holds tenant/subscription IDs and resource names: not secrets, but not
# for ordinary users either. The transcripts in the same folder get the same ACL.
$toSave = [ordered]@{}
foreach ($k in $SavedKeys) { $toSave[$k] = "$(Get-Variable -Name $k -ValueOnly)" }
$toSave['SavedBy'] = "Install-AvdHybridSessionHost v$ScriptVersion"
$toSave['SavedAt'] = (Get-Date).ToString('u')
$toSave | ConvertTo-Json | Set-Content -Path $SavedConfig -Encoding ASCII
# Files in the folder inherit the new ACL.
& icacls.exe $LogRoot /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' /Q | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Warning "Could not restrict $LogRoot to Administrators and SYSTEM (icacls exit $LASTEXITCODE)." }
Write-Host "    Settings saved to $SavedConfig"
Write-Host "    Context: $((Get-AzContext).Account.Id) / $((Get-AzContext).Subscription.Name)"


# ---------------------------------------------------------------------------
# 3. Resource providers
# ---------------------------------------------------------------------------
Write-Step "Registering resource providers"

foreach ($rp in @('Microsoft.HybridCompute','Microsoft.HybridConnectivity','Microsoft.GuestConfiguration','Microsoft.DesktopVirtualization')) {
    $state = (Get-AzResourceProvider -ProviderNamespace $rp).RegistrationState | Select-Object -First 1
    if ($state -ne 'Registered') {
        Write-Host "    Registering $rp (currently $state)..."
        Register-AzResourceProvider -ProviderNamespace $rp | Out-Null
    }
    else {
        Write-Host "    $rp already registered"
    }
}


# ---------------------------------------------------------------------------
# 4. Install the Connected Machine agent
# ---------------------------------------------------------------------------
Write-Step "Checking Azure Connected Machine agent"

if (-not (Test-Path $AzcmAgent)) {
    Write-Host "    Agent not present - downloading..."
    $msi = Join-Path $env:TEMP "AzureConnectedMachineAgent.msi"
    Invoke-WebRequest -Uri "https://aka.ms/AzureConnectedMachineAgent" -OutFile $msi -UseBasicParsing

    $log     = Join-Path $env:TEMP "arc-agent-install.log"
    $msiArgs = @("/i", "`"$msi`"", "/qn", "/l*v", "`"$log`"")   # not $args - that's an automatic variable
    if ($ProxyUrl) { $msiArgs += "PROXY_URL=`"$ProxyUrl`"" }

    $p = Start-Process msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Agent install failed with exit code $($p.ExitCode). See $log" }

    Write-Host "    Agent installed"
}
else {
    Write-Host "    Agent already installed: $(& $AzcmAgent version)"
}


# ---------------------------------------------------------------------------
# 5. Connect to Azure Arc
# ---------------------------------------------------------------------------
Write-Step "Connecting machine to Azure Arc"

$agentState = (& $AzcmAgent show --json | ConvertFrom-Json)

if ($agentState.status -eq 'Connected') {
    Write-Host "    Already connected as '$($agentState.resourceName)' in $($agentState.resourceGroup) ($($agentState.location))"
    # Check the existing connection against the configured target instead of
    # adopting it: a machine connected elsewhere would otherwise either pass the
    # region check against itself or fail later with a misleading "not found".
    $mismatch = @()
    if ($agentState.tenantId       -and $agentState.tenantId       -ne $TenantId)       { $mismatch += "tenant '$($agentState.tenantId)' (expected '$TenantId')" }
    if ($agentState.subscriptionId -and $agentState.subscriptionId -ne $SubscriptionId) { $mismatch += "subscription '$($agentState.subscriptionId)' (expected '$SubscriptionId')" }
    if ($agentState.resourceGroup  -ne $ArcRG)     { $mismatch += "resource group '$($agentState.resourceGroup)' (expected '$ArcRG')" }
    if ($agentState.location       -ne $ArcRegion) { $mismatch += "region '$($agentState.location)' (expected '$ArcRegion')" }
    if ($mismatch) {
        throw "This machine is already connected to Arc, but to a different target: $($mismatch -join '; '). Disconnect it (azcmagent disconnect) and rerun, or correct the configured values."
    }
    $ArcMachine = $agentState.resourceName
}
else {
    # Reuse the ARM token from the Az session rather than authenticating twice.
    # Az.Accounts 5.x returns a SecureString by default, older versions a plain string.
    $tokenObj = Get-AzAccessToken -ResourceUrl "https://management.azure.com/"
    $armToken = if ($tokenObj.Token -is [System.Security.SecureString]) {
        [System.Net.NetworkCredential]::new("", $tokenObj.Token).Password
    } else {
        $tokenObj.Token
    }

    # azcmagent's output goes through Invoke-Azcm so it lands in the transcript
    # (called directly, a native program's output skips the log). It does not
    # echo the access token.
    if ($ProxyUrl) {
        Invoke-Azcm @('config','set','proxy.url',$ProxyUrl) | ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) { throw "azcmagent config set proxy.url failed with exit code $LASTEXITCODE" }
    }

    $connectOut = Invoke-Azcm @('connect',
        '--access-token',    $armToken,
        '--tenant-id',       $TenantId,
        '--subscription-id', $SubscriptionId,
        '--resource-group',  $ArcRG,
        '--location',        $ArcRegion,
        '--resource-name',   $ArcMachine,
        '--cloud',           'AzureCloud')
    $connectExit = $LASTEXITCODE
    $armToken = $null
    $connectOut | Where-Object { $_ -and $_.Trim() } | ForEach-Object { Write-Host "    $_" }

    if ($connectExit -ne 0) { throw "azcmagent connect failed with exit code $connectExit (output above)." }
    Write-Host "    Connected"
}


# ---------------------------------------------------------------------------
# 6. Confirm the Arc resource exists in ARM, is in the expected region,
#    and has a system-assigned managed identity (required by the GA extension)
# ---------------------------------------------------------------------------
Write-Step "Verifying Arc resource in ARM"

$arc = $null
for ($i = 1; $i -le 12; $i++) {
    $arc = Get-AzConnectedMachine -ResourceGroupName $ArcRG -Name $ArcMachine -ErrorAction SilentlyContinue
    if ($arc) { break }
    Write-Host "    Waiting for resource to surface ($i/12)..."
    Start-Sleep -Seconds 10
}

if (-not $arc) { throw "Arc resource '$ArcMachine' not found in '$ArcRG' after 2 minutes." }

if ($arc.Location -ne $ArcRegion) {
    throw "Arc resource '$($arc.Name)' is in '$($arc.Location)' but this deployment expects '$ArcRegion'. Offboard and reconnect in the correct region."
}

Write-Host "    Found '$($arc.Name)' in $($arc.Location) (status $($arc.Status))"

# Straight after 'azcmagent connect' the resource shows AwaitingConnection until
# the agent's first heartbeat. Extensions go on only once it reports Connected.
$deadline = (Get-Date).AddMinutes(5)
while ($arc.Status -ne 'Connected' -and (Get-Date) -lt $deadline) {
    Write-Host "    Waiting for the agent to report Connected (now $($arc.Status))..."
    Start-Sleep -Seconds 15
    $arc = Get-AzConnectedMachine -ResourceGroupName $ArcRG -Name $ArcMachine -ErrorAction SilentlyContinue
}
if ($arc.Status -ne 'Connected') {
    throw "Arc resource '$ArcMachine' is '$($arc.Status)' after 5 minutes, not Connected. Check 'azcmagent show' and the agent's network access, then rerun."
}
Write-Host "    Connected (agent $($arc.AgentVersion))"

if ($arc.IdentityType -ne 'SystemAssigned' -or -not $arc.IdentityPrincipalId) {
    throw "Arc resource '$($arc.Name)' has no system-assigned managed identity. The GA CloudDeviceExtension requires one - enable it on the Arc machine resource and rerun."
}
Write-Host "    System-assigned managed identity present ($($arc.IdentityPrincipalId))"


# ---------------------------------------------------------------------------
# 7. Confirm the GA extension is published in the region
# ---------------------------------------------------------------------------
Write-Step "Verifying $ExtPublisher/$ExtType is available in $ArcRegion"

$meta = Get-AzConnectedExtensionMetadata -Location $ArcRegion `
                                         -Publisher $ExtPublisher `
                                         -ExtensionType $ExtType `
                                         -ErrorAction SilentlyContinue
if (-not $meta) {
    throw "Extension '$ExtPublisher/$ExtType' is not published in '$ArcRegion'. Check: Get-AzConnectedExtensionMetadata -Location $ArcRegion -Publisher $ExtPublisher"
}

# Version lives in .Version on current Az.ConnectedMachine; fall back to .Name.
$latest = $meta |
    ForEach-Object { if ($_.Version) { $_.Version } else { $_.Name } } |
    Where-Object   { $_ -as [version] } |
    Sort-Object    { [version]$_ } -Descending |
    Select-Object  -First 1
Write-Host "    Available (latest version $latest)"


# ---------------------------------------------------------------------------
# 8. Host pool move: drain and remove this host from the old pool
#    Done before the extension is reinstalled, so the machine is never in two
#    pools. Users are never logged off: the run waits for the sessions to end,
#    or stops and leaves the host draining. Done before the token is fetched,
#    so a long wait for sessions can't leave it to expire before step 11.
# ---------------------------------------------------------------------------
if ($OldPoolHasHost) {
    Write-Step "Removing this machine from host pool $($OldPool.Name)"

    $oldSh = Get-PoolSessionHost $OldPoolRG $OldPool.Name -Strict
    if (-not $oldSh) {
        Write-Host "    Not in $($OldPool.Name) any more: nothing to remove"
    }
    else {
        $oldShName = ($oldSh.Name -split '/')[-1]
        if ($oldSh.AllowNewSession) {
            Update-AzWvdSessionHost -ResourceGroupName $OldPoolRG -HostPoolName $OldPool.Name -Name $oldShName -AllowNewSession:$false | Out-Null
            Write-Host "    Drain mode on: no new sessions in $($OldPool.Name)"
        }
        else {
            Write-Host "    Already in drain mode"
        }

        while ($true) {
            $sessions = @(Get-AzWvdUserSession -ResourceGroupName $OldPoolRG -HostPoolName $OldPool.Name -SessionHostName $oldShName -ErrorAction Stop)
            if (-not $sessions) { break }
            Write-Host "    $($sessions.Count) session(s) still on this host in $($OldPool.Name):" -ForegroundColor Yellow
            $sessions | ForEach-Object { Write-Host "      $($_.ActiveDirectoryUserName)  $($_.SessionState)" }
            if (-not $canPrompt) {
                throw "Sessions are still active on this host in $($OldPool.Name). It is left in drain mode; rerun once the users have signed off (or log them off in the portal)."
            }
            $answer = (Read-Host "    Ask them to sign off (or log them off in the portal), then press Enter to check again, or type N to stop").Trim()
            if ($answer -match '^(n|no)$') {
                throw "Stopped with sessions still on this host. It is left in drain mode in $($OldPool.Name); rerun to finish the move, or turn drain mode off in the portal to cancel it."
            }
        }

        Remove-AzWvdSessionHost -ResourceGroupName $OldPoolRG -HostPoolName $OldPool.Name -Name $oldShName
        for ($i = 1; $i -le 6 -and (Get-PoolSessionHost $OldPoolRG $OldPool.Name -Strict); $i++) { Start-Sleep -Seconds 5 }
        if (Get-PoolSessionHost $OldPoolRG $OldPool.Name -Strict) {
            throw "Session host $oldShName is still in $($OldPool.Name) after removal. Remove it in the portal and rerun."
        }
        Write-Host "    Removed from $($OldPool.Name)"
    }
}


# ---------------------------------------------------------------------------
# 9. AVD registration token
# ---------------------------------------------------------------------------
Write-Step "Getting host pool registration token"

# A host pool has ONE registration token. Generating a new one invalidates the
# previous token, breaking any other host still registering with it. Reuse the
# current token if it has at least 2 hours left; only generate when needed.
$regInfo = Get-AzWvdRegistrationInfo -ResourceGroupName $HostPoolRG `
                                     -HostPoolName $HostPoolName `
                                     -ErrorAction SilentlyContinue

if ($regInfo.Token -and $regInfo.ExpirationTime -and
    $regInfo.ExpirationTime.ToUniversalTime() -gt (Get-Date).ToUniversalTime().AddHours(2)) {
    $token = $regInfo.Token
    Write-Host "    Reusing existing token, expires $($regInfo.ExpirationTime.ToUniversalTime().ToString('u'))"
}
else {
    $expiresUtc = (Get-Date).ToUniversalTime().AddHours(24).ToString("yyyy-MM-ddTHH:mm:ss.fffffffZ")
    $regInfo    = New-AzWvdRegistrationInfo -ResourceGroupName $HostPoolRG `
                                            -HostPoolName $HostPoolName `
                                            -ExpirationTime $expiresUtc
    $token = $regInfo.Token
    Write-Host "    Token issued, expires $expiresUtc"
}

if (-not $token) { throw "No registration token returned for host pool '$HostPoolName'." }


# ---------------------------------------------------------------------------
# 10. Clean up any existing CloudDeviceExtension (GA or -Test), ARM and local
# ---------------------------------------------------------------------------
Write-Step "Cleaning up existing CloudDeviceExtension installs"

# 10a. ARM side - remove every variant and wait until ARM confirms they're gone.
$armExts = @(Get-ArmCdeExtensions)
foreach ($e in $armExts) {
    Write-Warning "Removing ARM extension '$($e.Name)' (state: $($e.ProvisioningState))"
    Remove-AzConnectedMachineExtension -ResourceGroupName $ArcRG -MachineName $ArcMachine -Name $e.Name
}

if ($armExts.Count -gt 0) {
    $deadline = (Get-Date).AddMinutes(10)
    do {
        Start-Sleep -Seconds 10
        $remaining = @(Get-ArmCdeExtensions)
        if ($remaining.Count -gt 0) { Write-Host "    Waiting for ARM delete: $($remaining.Name -join ', ')" }
    } while ($remaining.Count -gt 0 -and (Get-Date) -lt $deadline)

    if ($remaining.Count -gt 0) { throw "ARM still shows $($remaining.Name -join ', ') after 10 minutes. Check the Arc resource in the portal." }

    # Give the agent time to act on the delete before we inspect local state.
    Start-Sleep -Seconds 60
}

# 10b. Local side - anything left (e.g. a -Test extension baked into the image,
#     or a copy ARM no longer knows about) is removed directly via the agent.
$localExts = @(Get-LocalCdeExtensions)
foreach ($n in $localExts) {
    Write-Warning "Removing local extension '$n'"
    $out = Invoke-Azcm @('extension','remove','--name',$n)
    if ($LASTEXITCODE -ne 0) { throw "azcmagent extension remove '$n' failed (exit $LASTEXITCODE):`n$($out -join "`n")" }
}

if ($localExts.Count -gt 0) {
    $still = @(Get-LocalCdeExtensions)
    if ($still.Count -gt 0) { throw "Local extensions still present after removal: $($still -join ', ')" }
}

$leftover = Get-ChildItem 'C:\Packages\Plugins' -Directory -Filter "*CloudDeviceExtension*" -ErrorAction SilentlyContinue
if ($leftover) {
    Write-Warning "Leftover plugin folders (agent no longer tracks them; delete if install fails): $($leftover.FullName -join ', ')"
}
Write-Host "    Clean"


# ---------------------------------------------------------------------------
# 11. Install the AVD extension and wait for a final state
# ---------------------------------------------------------------------------
Write-Step "Installing $ExtName"

$settings          = @{ isCloudDevice = $false }
$protectedSettings = @{ registrationToken = $token }

try {
    New-AzConnectedMachineExtension -Name $ExtName `
                                    -ResourceGroupName $ArcRG `
                                    -MachineName $ArcMachine `
                                    -Location $ArcRegion `
                                    -Publisher $ExtPublisher `
                                    -ExtensionType $ExtType `
                                    -Setting $settings `
                                    -ProtectedSetting $protectedSettings `
                                    -EnableAutomaticUpgrade | Out-Null
}
catch {
    # The cmdlet's LRO polling can throw even when the PUT was accepted.
    # Don't trust the error - check what ARM actually has.
    Write-Warning "New-AzConnectedMachineExtension reported: $($_.Exception.Message)"
    Write-Warning "Checking actual extension state in ARM..."
}
finally {
    $token = $null
    $protectedSettings = $null
}

$start = Get-Date
$ext   = $null
do {
    $ext = Get-AzConnectedMachineExtension -ResourceGroupName $ArcRG -MachineName $ArcMachine -Name $ExtName -ErrorAction SilentlyContinue
    if ($ext -and $ext.ProvisioningState -in 'Succeeded','Failed') { break }
    if (-not $ext -and ((Get-Date) - $start).TotalMinutes -gt 2) { break }
    Write-Host "    State: $(if ($ext) { $ext.ProvisioningState } else { 'not yet visible' })"
    Start-Sleep -Seconds 15
} while (((Get-Date) - $start).TotalMinutes -lt 15)

if (-not $ext) {
    throw "Extension '$ExtName' is not present in ARM after the install attempt. Rerun the script."
}
if ($ext.ProvisioningState -ne 'Succeeded') {
    throw "Extension state: $($ext.ProvisioningState). Status: $($ext.InstanceViewStatusMessage). Logs: C:\ProgramData\GuestConfig\extension_logs\$ExtName"
}

Write-Host "    Extension state: Succeeded"

# 11b. Host pool move: the reinstalled extension leaves the AVD agent bound to
#      the old pool (IsRegistered = 1 with the old HostPoolId). Seen on the first
#      real move (0.5.0-dev): the agent still held the old pool 5 minutes after
#      the extension succeeded, and this re-registration is what moved it; the
#      host was Available in the new pool about 20 seconds later. Microsoft
#      documents no pool change for hybrid hosts, so the agent gets a minute in
#      case a later extension version does rebind it, then is re-registered the
#      documented way: the new pool's token in RegistrationToken, IsRegistered = 0,
#      restart the boot loader. The extension is still reinstalled first, so its
#      settings in Azure carry the new pool's token, not the old one.
if ($IsMove) {
    Write-Step "Checking the local AVD agent is bound to $HostPoolName"
    $deadline = (Get-Date).AddMinutes(1)
    do {
        $localPool = Get-LocalHostPoolId
        if ($localPool -eq $TargetPool.ObjectId -or (Get-Date) -ge $deadline) { break }
        Start-Sleep -Seconds 15
    } while ($true)
    Write-Host "    Agent HostPoolId: $(if (-not $localPool) { '-' } elseif ($localPool -eq $TargetPool.ObjectId) { 'this pool' } elseif ($localPool -eq $PriorHostPoolId) { 'old pool' } else { $localPool })"

    if ($localPool -eq $TargetPool.ObjectId) {
        Write-Host "    Bound to $HostPoolName"
    }
    elseif ($localPool -ne $PriorHostPoolId) {
        Write-Host "    Not bound to the old pool; registration is checked next"
    }
    elseif (-not (Get-Service RDAgentBootLoader -ErrorAction SilentlyContinue)) {
        Write-Warning "The agent still records the old pool, but the RDAgentBootLoader service isn't installed, so it can't be re-registered here. Registration is checked next."
    }
    else {
        Write-Host "    Still bound to the old pool: re-registering the agent with the token for $HostPoolName"
        $reg = Get-AzWvdRegistrationInfo -ResourceGroupName $HostPoolRG -HostPoolName $HostPoolName
        if (-not $reg.Token) { throw "No registration token for host pool '$HostPoolName' to re-register the agent with." }
        Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name RegistrationToken -Value $reg.Token -Force
        Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name IsRegistered -Value 0 -Type DWord -Force
        $reg = $null
        Restart-Service RDAgentBootLoader
        Write-Host "    Token written, agent restarted"
    }
}


# ---------------------------------------------------------------------------
# 12. Confirm the host registered to the pool
#     'Succeeded' means the extension installed, not that the AVD agent joined
#     the pool. Wait for this machine to show in the pool's session hosts as
#     Available, and for the local agent to record IsRegistered = 1 against this
#     pool's HostPoolId (an IsRegistered = 1 left from an old pool doesn't count).
# ---------------------------------------------------------------------------
Write-Step "Checking registration to host pool $HostPoolName"

if ($RdshRebootExpected) {
    Write-Warning "The extension is installing the RDSH role and will reboot this machine; registration completes after that. If this window closes, check the session hosts in the portal after the reboot."
}

$registered = $false
$sh         = $null
$deadline   = (Get-Date).AddMinutes(10)
do {
    $local     = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\RDInfraAgent' -Name IsRegistered -ErrorAction SilentlyContinue).IsRegistered
    $localPool = Get-LocalHostPoolId
    $poolOk    = (-not $localPool) -or ($localPool -eq $TargetPool.ObjectId)
    $sh        = Get-PoolSessionHost $HostPoolRG $HostPoolName
    if ($local -eq 1 -and $poolOk -and $sh -and $sh.Status -eq 'Available') { $registered = $true; break }
    $poolState = if ($sh) { $sh.Status } else { 'not in pool yet' }
    $agentPool = if (-not $localPool) { '-' } elseif ($poolOk) { 'this pool' } else { 'another pool' }
    Write-Host "    Local agent IsRegistered: $(if ($null -ne $local) { $local } else { '-' }), HostPoolId: $agentPool; session host: $poolState"
    Start-Sleep -Seconds 20
} while ((Get-Date) -lt $deadline)

if ($registered) {
    Write-Host "    Session host '$($sh.Name)' is Available (agent $($sh.AgentVersion))"
    Write-Step "Done - $Banner"
    Write-Host "    $ArcMachine onboarded to Arc in $ArcRG ($ArcRegion) and registered to $HostPoolName (Available)"
}
else {
    $state = if ($sh) { "in the pool as '$($sh.Status)'" } else { 'not in the pool' }
    Write-Warning "The extension installed, but after 10 minutes this machine is $state. Registration may still finish; check the session hosts in the portal."
    Write-Host "    To see why, on this machine:"
    Write-Host "      Get-ItemProperty HKLM:\SOFTWARE\Microsoft\RDInfraAgent | Select HostPoolId, IsRegistered"
    Write-Host "      Get-WinEvent -LogName Application -MaxEvents 200 | Where ProviderName -eq WVD-Agent | Select -First 20 TimeCreated, Id, Message | Format-List"
    Write-Host "      Extension logs: C:\ProgramData\GuestConfig\extension_logs\$ExtName"
    Write-Host "    INVALID_REGISTRATION_TOKEN in those events means another host was given a new token meanwhile: rerun this script."
    Write-Step "Done (registration not confirmed) - $Banner"
    Write-Host "    $ArcMachine onboarded to Arc in $ArcRG ($ArcRegion); registration to $HostPoolName not confirmed"
}
Write-Host "    Log: $LogRoot"
Stop-Transcript | Out-Null
