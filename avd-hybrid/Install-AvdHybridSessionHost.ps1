<#
.SYNOPSIS
    Onboards the local machine as an Azure Virtual Desktop Hybrid session host:
    connects it to Azure Arc and installs the AVD CloudDeviceExtension.

.DESCRIPTION
    1. Installs required Az modules
    2. Authenticates to Azure (device code by default - WAM-safe)
    3. Registers required resource providers
    4. Installs the Azure Connected Machine agent if not present
    5. Connects the machine to Azure Arc using the existing ARM token
    6. Verifies the Arc resource, its region and system-assigned managed identity
    7. Verifies the GA CloudDeviceExtension is published in the region
    8. Gets the host pool registration token (reuses a valid one - see README)
    9. Cleans up any existing/stale CloudDeviceExtension (GA or -Test, ARM and local)
   10. Installs the AVD CloudDeviceExtension and waits for a final provisioning state

.NOTES
    Must be run elevated on the target machine.
    Uses the GA extension type, no preview/test overrides.
    Environment values come from parameters, avd-hybrid.config.json (git-ignored),
    the Arc agent if already connected, or prompts. They are saved per machine in
    C:\ArcLogs\AvdHybrid\avd-hybrid.config.json (Administrators/SYSTEM only) and
    shown for confirmation on the next run. The client secret is never saved.
    Unattended runs (SYSTEM, -NonInteractive) never prompt.
    Full run is logged to C:\ArcLogs\AvdHybrid\ (transcript, timestamped per run).
    The registration token is never printed.

    One-liner (elevated PowerShell). Downloads to C:\ArcLogs\AvdHybrid and runs
    from there, so put avd-hybrid.config.json in that folder first or pass the
    values as parameters. Not for irm | iex: the config path needs $PSScriptRoot.

    $p="$env:SystemDrive\ArcLogs\AvdHybrid\Install-AvdHybridSessionHost.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/avd-hybrid/Install-AvdHybridSessionHost.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p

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
    [pscredential]$ServicePrincipalCredential
)

$ScriptVersion = '0.2.0-dev'

$LogRoot = "$env:SystemDrive\ArcLogs\AvdHybrid"
New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null
Start-Transcript -Path (Join-Path $LogRoot "Install-$(Get-Date -Format 'yyyyMMdd-HHmmss').log") | Out-Null
# Close the transcript on any unhandled error, then let the error stop the script.
trap { try { Stop-Transcript | Out-Null } catch { }; break }

Write-Host "Install-AvdHybridSessionHost v$ScriptVersion on $env:COMPUTERNAME"

# ---------------------------------------------------------------------------
# Settings: collected once, kept on the machine for later runs.
# Precedence (highest first): parameters, the -ConfigPath file, the saved
# machine file, the Arc agent's current connection, then a prompt.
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
    ArcRegion             = 'Azure region, e.g. uksouth'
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

# Fill a key only if it was not passed as a parameter and is still empty.
function Set-SettingIfEmpty {
    param([string]$Key, $Value, [string]$From)
    if ($script:BoundKeys -contains $Key) { return }
    if ((Test-Placeholder (Get-Variable -Name $Key -Scope Script -ValueOnly)) -and -not (Test-Placeholder $Value)) {
        Set-Variable -Name $Key -Value "$Value" -Scope Script
        $script:Source[$Key] = $From
    }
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

$canPrompt = Test-CanPrompt
$missing   = @($RequiredKeys | Where-Object { Test-Placeholder (Get-Variable -Name $_ -ValueOnly) })

if ($missing -and -not $canPrompt) {
    throw "Missing required values: $($missing -join ', '). Pass them as parameters or set them in $SavedConfig (see avd-hybrid.config.example.json). No prompt: this run has no one at the console."
}

if ($canPrompt) {
    if ($missing) {
        Write-Host "`nEnter the AVD Hybrid settings (saved to $SavedConfig for later runs):"
        foreach ($k in $missing) {
            # The host pool usually sits with the Arc machines; offer that as the default.
            $default = if ($k -eq 'HostPoolRG' -and -not (Test-Placeholder $ArcRG)) { $ArcRG } else { '' }
            Set-Variable -Name $k -Value (Read-SettingValue $k $default)
            $script:Source[$k] = 'entered'
        }
    }

    # Show what will be used and let the engineer change anything before Azure is touched.
    while ($true) {
        Write-Host "`nSettings for this run:"
        $i = 0
        $editable = $RequiredKeys + 'ProxyUrl'
        foreach ($k in $editable) {
            $i++
            $v = Get-Variable -Name $k -ValueOnly
            $src = if ($script:Source[$k]) { " ($($script:Source[$k]))" } else { '' }
            Write-Host ("    {0}. {1,-15} {2}{3}" -f $i, $k, $(if ($v) { $v } else { '-' }), $src)
        }
        $choice = (Read-Host "Press Enter to continue, or type a number to change it").Trim()
        if (-not $choice) { break }
        $n = $choice -as [int]
        if ($n -ge 1 -and $n -le $editable.Count) {
            $k = $editable[$n - 1]
            $v = Read-SettingValue $k (Get-Variable -Name $k -ValueOnly) -Optional:($k -eq 'ProxyUrl')
            Set-Variable -Name $k -Value $v
            $script:Source[$k] = 'entered'
        }
    }
}

foreach ($k in $RequiredKeys + 'ProxyUrl') {
    $v = Get-Variable -Name $k -ValueOnly
    if ($v -and -not (Test-SettingValue $k $v)) { throw "Value for $k is not valid: '$v'." }
}

# Service principal: the app ID is saved, the client secret never is.
if ($UseServicePrincipal -and -not $ServicePrincipalCredential) {
    if (-not $canPrompt) { throw "-UseServicePrincipal needs -ServicePrincipalCredential when no one is at the console." }
    $appId = Read-SettingValue ServicePrincipalAppId $ServicePrincipalAppId
    $ServicePrincipalCredential = Get-Credential -UserName $appId -Message "Client secret for service principal $appId"
    if (-not $ServicePrincipalCredential) { throw "No service principal credential entered." }
}
if ($ServicePrincipalCredential) { $ServicePrincipalAppId = $ServicePrincipalCredential.UserName }

# Save the settings for the next run, readable only by Administrators and SYSTEM.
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
Write-Host "Settings saved to $SavedConfig"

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

foreach ($m in @('Az.Accounts','Az.Resources','Az.DesktopVirtualization','Az.ConnectedMachine')) {
    if (-not (Get-Module -ListAvailable -Name $m)) {
        Write-Host "    Installing $m..."
        Install-Module $m -Scope CurrentUser -Repository PSGallery -Force -AllowClobber
    }
    Import-Module $m
}


# ---------------------------------------------------------------------------
# 2. Authenticate
# ---------------------------------------------------------------------------
Write-Step "Authenticating to Azure"

# WAM needs a parent window handle, which doesn't exist over SSH / PSRemoting /
# Server Core / VS Code terminal. Disable it and fall back to device code.
Update-AzConfig -EnableLoginByWam $false -Scope Process | Out-Null

if ($UseServicePrincipal) {
    if (-not $ServicePrincipalCredential) {
        $ServicePrincipalCredential = Get-Credential -Message "Client secret as the password"
    }
    Connect-AzAccount -ServicePrincipal `
                      -TenantId $TenantId `
                      -Credential $ServicePrincipalCredential `
                      -Subscription $SubscriptionId | Out-Null
}
else {
    Connect-AzAccount -UseDeviceAuthentication `
                      -TenantId $TenantId `
                      -Subscription $SubscriptionId | Out-Null
}

Select-AzSubscription -SubscriptionId $SubscriptionId | Out-Null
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

    if ($ProxyUrl) { & $AzcmAgent config set proxy.url $ProxyUrl }

    & $AzcmAgent connect `
        --access-token    $armToken `
        --tenant-id       $TenantId `
        --subscription-id $SubscriptionId `
        --resource-group  $ArcRG `
        --location        $ArcRegion `
        --resource-name   $ArcMachine `
        --cloud           AzureCloud

    if ($LASTEXITCODE -ne 0) { throw "azcmagent connect failed with exit code $LASTEXITCODE" }

    $armToken = $null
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

Write-Host "    Found '$($arc.Name)' in $($arc.Location) (agent $($arc.AgentVersion), status $($arc.Status))"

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
# 8. AVD registration token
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
# 9. Clean up any existing CloudDeviceExtension (GA or -Test), ARM and local
# ---------------------------------------------------------------------------
Write-Step "Cleaning up existing CloudDeviceExtension installs"

# 9a. ARM side - remove every variant and wait until ARM confirms they're gone.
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

# 9b. Local side - anything left (e.g. a -Test extension baked into the image,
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
# 10. Install the AVD extension and wait for a final state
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

Write-Step "Done"
Write-Host "    $ArcMachine onboarded to Arc in $ArcRG ($ArcRegion) and registered to $HostPoolName"
Write-Host "    Log: $LogRoot"
Stop-Transcript | Out-Null
