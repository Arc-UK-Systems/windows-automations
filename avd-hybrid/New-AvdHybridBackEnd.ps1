<#
.SYNOPSIS
    Builds, or checks, the Azure back end for an Azure Virtual Desktop Hybrid
    customer: resource groups, host pool with managed identity, Reader for that
    identity on the Arc resource group, workspace, desktop application group and
    user assignment. Run by an engineer from their own PC with the customer login.

.DESCRIPTION
    Per customer, once (and again any time, to check it):
     1. Installs or updates the Az modules it needs (current user)
     2. Signs in to the customer tenant (device code), shows the tenant's name to
        confirm it is the right customer, picks the subscription
     3. Settings: names default from a short customer code, every value can be
        changed before anything is built, saved per customer for next time
     4. Checks the account can create resources and assign roles
     5. Reads what already exists and shows a report: OK, Create, Change, Drift
     6. Apply mode: after confirmation, creates what is missing:
        - resource providers
        - resource group(s) for the host pool and the Arc machines
        - host pool (no session hosts) with a system-assigned managed identity
        - Reader for that identity on the Arc resource group
        - workspace, desktop application group, app group linked to the workspace
        - Desktop Virtualization User for an existing Entra group on the app group
        - the standard tags (Customer, Solution, ManagedBy, and DeployedOn on
          what it creates) on the resource groups, host pool, workspace and
          app group
     7. Writes the session host settings file for Install-AvdHybridSessionHost.ps1

    Never deletes anything, never changes an existing host pool's type, and only
    changes load balancing, max sessions or RDP properties of an existing pool
    with -FixDrift. Never creates Entra groups: the user group must exist.
    Adds any standard tag an existing resource is missing, but never changes or
    removes a tag that is already there.

.NOTES
    Runs as the engineer, not elevated. Windows PowerShell 5.1 or PowerShell 7.
    Sign-in is by device code, so the customer account never mixes with the
    engineer's own Windows sign-in (WAM). The Az context is kept to this process
    and signed out at the end, so one customer's sign-in never carries into the
    next run or the engineer's own Az session.
    Settings, logs and the session host file go to
    %USERPROFILE%\ArcLogs\AvdHybrid\BackEnd\ - outside the repository, which is
    public. No secrets are created, printed or saved.

.EXAMPLE
    .\New-AvdHybridBackEnd.ps1
    Asks for the customer code, then everything else.

.EXAMPLE
    .\New-AvdHybridBackEnd.ps1 -CustomerCode abc -Mode Check
    Read-only: reports how the customer's back end compares with the standard.

.EXAMPLE
    .\New-AvdHybridBackEnd.ps1 -CustomerCode abc -TenantId <TENANT_ID> -UserGroup <ENTRA_GROUP_NAME>
#>

[CmdletBinding()]
param(
    # Apply builds what is missing (after confirmation); Check only reports.
    [ValidateSet('Apply','Check')]
    [string]$Mode = 'Apply',

    # Short customer code, 2-10 lower-case letters or digits. Used in the default
    # resource names and the settings file name.
    [string]$CustomerCode,

    # Per-customer settings file. Default:
    # %USERPROFILE%\ArcLogs\AvdHybrid\BackEnd\<code>.backend.json
    [string]$ConfigPath,

    [string]$TenantId,
    [string]$SubscriptionId,

    # Location of the AVD objects (host pool, workspace, app group): AVD metadata
    # region. ArcRegion is where the Arc machine resources go.
    [string]$Location,
    [string]$ArcRegion,

    [string]$HostPoolRG,
    [string]$ArcRG,
    [string]$HostPoolName,
    [ValidateSet('Pooled','Personal')]
    [string]$HostPoolType,
    [ValidateSet('BreadthFirst','DepthFirst','Persistent')]
    [string]$LoadBalancerType,
    [string]$MaxSessionLimit,
    [string]$CustomRdpProperty,

    [string]$WorkspaceName,
    [string]$WorkspaceFriendlyName,
    [string]$AppGroupName,

    # Existing Entra group (display name or object ID) given access to the desktop.
    [string]$UserGroup,

    # Bring an existing host pool's load balancing, max sessions and RDP
    # properties back to the settings. Without it, differences are only reported.
    [switch]$FixDrift,

    # Sign in with a browser window instead of a device code, for customers whose
    # Conditional Access blocks device code flow.
    [switch]$Browser
)

$ScriptVersion = '0.2.1-dev'
$ScriptName    = 'New-AvdHybridBackEnd'

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$WorkRoot = Join-Path $HOME 'ArcLogs\AvdHybrid\BackEnd'
New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null

$script:SignedIn = $false
function Stop-Run {
    if ($script:SignedIn) {
        try { Disconnect-AzAccount -Scope Process -ErrorAction Stop | Out-Null } catch { }
        try { Clear-AzContext -Scope Process -Force -ErrorAction Stop | Out-Null } catch { }
        $script:SignedIn = $false
    }
    try { Stop-Transcript | Out-Null } catch { }
}

# Sign out and close the log on any unhandled error, then let the error stop the
# script. The version goes on the failure line, so a pasted error says which build ran.
trap {
    Write-Host "`n$ScriptName v$ScriptVersion stopped. Log: $WorkRoot" -ForegroundColor Red
    Stop-Run
    break
}

$Banner = "$ScriptName v$ScriptVersion"
try { $Host.UI.RawUI.WindowTitle = $Banner } catch { }
Write-Host ""
Write-Host ("=" * 60) -ForegroundColor Cyan
Write-Host "  $Banner  ($Mode)" -ForegroundColor Cyan
Write-Host "  Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -ForegroundColor Cyan
Write-Host ("=" * 60) -ForegroundColor Cyan

function Write-Step { param([string]$Message) Write-Host "`n==> $Message" -ForegroundColor Cyan }


# ---------------------------------------------------------------------------
# Settings
# Precedence (highest first): parameters, the customer's settings file, then
# defaults built from the customer code. Every value is shown, and can be
# changed, before anything in Azure is changed.
# ---------------------------------------------------------------------------

# Portal default RDP properties for a new host pool.
$DefaultRdp = 'drivestoredirect:s:*;audiomode:i:0;videoplaybackmode:i:1;redirectclipboard:i:1;redirectprinters:i:1;devicestoredirect:s:*;redirectcomports:i:1;redirectsmartcards:i:1;usbdevicestoredirect:s:*;enablecredsspsupport:i:1;redirectwebauthn:i:1;use multimon:i:1'

$Keys = 'TenantId','SubscriptionId','Location','ArcRegion','HostPoolRG','ArcRG',
        'HostPoolName','HostPoolType','LoadBalancerType','MaxSessionLimit','CustomRdpProperty',
        'WorkspaceName','WorkspaceFriendlyName','AppGroupName','UserGroup'

$Labels = @{
    TenantId              = 'Entra tenant ID (GUID)'
    SubscriptionId        = 'Subscription ID (GUID)'
    Location              = 'Region for the AVD objects, e.g. uksouth'
    ArcRegion             = 'Region for the Arc machines, e.g. uksouth'
    HostPoolRG            = 'Resource group for the host pool, workspace and app group'
    ArcRG                 = 'Resource group for the Arc machines'
    HostPoolName          = 'Host pool name'
    HostPoolType          = 'Host pool type (Pooled or Personal)'
    LoadBalancerType      = 'Load balancing (Pooled: BreadthFirst or DepthFirst; Personal: Persistent)'
    MaxSessionLimit       = 'Max sessions per host (Pooled)'
    CustomRdpProperty     = 'RDP properties'
    WorkspaceName         = 'Workspace name'
    WorkspaceFriendlyName = 'Workspace name users see'
    AppGroupName          = 'Desktop application group name'
    UserGroup             = 'Entra group for the users (name or object ID; - for none)'
}

function Test-SettingValue {
    param([string]$Key, [string]$Value)
    switch ($Key) {
        { $_ -in 'TenantId','SubscriptionId' } { return [bool]($Value -as [guid]) }
        { $_ -in 'Location','ArcRegion' }      { return $Value -cmatch '^[a-z0-9]+$' }
        'HostPoolType'     { return $Value -in 'Pooled','Personal' }
        'LoadBalancerType' { return $Value -in 'BreadthFirst','DepthFirst','Persistent' }
        'MaxSessionLimit'  { $n = $Value -as [int]; return ($n -ge 1 -and $n -le 999999) }
        { $_ -in 'CustomRdpProperty','WorkspaceFriendlyName','UserGroup' } { return $true }
        { $_ -in 'HostPoolRG','ArcRG' } { return $Value -match '^[\w\.\-\(\)]{1,90}$' -and $Value -notmatch '\.$' }
        default            { return $Value -match '^[A-Za-z0-9][\w\.\-]{0,63}$' }
    }
}

function Read-SettingValue {
    param([string]$Key, [string]$Default, [switch]$Optional)
    while ($true) {
        $shown = if ($Default) { " [$Default]" } else { '' }
        $answer = (Read-Host "    $($Labels[$Key])$shown").Trim()
        if (-not $answer) { $answer = $Default }
        if ($Optional -and ($answer -eq '-' -or -not $answer)) { return '' }
        if ($answer -and (Test-SettingValue $Key $answer)) { return $answer }
        Write-Host "      Not a valid value, try again." -ForegroundColor Yellow
    }
}

# Numbered pick list. Items are @{ Value; Label }. A single item is taken without asking.
function Select-Item {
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
        if (-not $answer -and $hasDefault) { return $Default }
        $n = $answer -as [int]
        if ($n -ge 1 -and $n -le $Items.Count) { return $Items[$n - 1].Value }
        Write-Host "      Pick a number from the list." -ForegroundColor Yellow
    }
}

function Read-YesNo {
    param([string]$Question, [switch]$DefaultNo)
    $hint = if ($DefaultNo) { '[y/N]' } else { '[Y/n]' }
    $a = (Read-Host "$Question $hint").Trim()
    if (-not $a) { return -not $DefaultNo }
    return $a -match '^(y|yes)$'
}

# Customer code first: it names the settings file and the defaults.
if (-not $CustomerCode) {
    $known = @(Get-ChildItem $WorkRoot -Filter '*.backend.json' -ErrorAction SilentlyContinue |
               ForEach-Object { $_.Name -replace '\.backend\.json$','' })
    if ($known) { Write-Host "`nCustomers with saved settings on this PC: $($known -join ', ')" }
    while (-not $CustomerCode) {
        $c = (Read-Host "Customer code (2-10 lower-case letters/digits, used in resource names)").Trim().ToLower()
        if ($c -match '^[a-z0-9]{2,10}$') { $CustomerCode = $c } else { Write-Host "      Not a valid code." -ForegroundColor Yellow }
    }
}
$CustomerCode = $CustomerCode.ToLower()
if ($CustomerCode -notmatch '^[a-z0-9]{2,10}$') { throw "Customer code '$CustomerCode' is not valid: 2-10 lower-case letters or digits." }
if (-not $ConfigPath) { $ConfigPath = Join-Path $WorkRoot "$CustomerCode.backend.json" }
$HandoffPath = Join-Path $WorkRoot "$CustomerCode.avd-hybrid.config.json"

Start-Transcript -Path (Join-Path $WorkRoot "$CustomerCode-$(Get-Date -Format 'yyyyMMdd-HHmmss').log") | Out-Null
Write-Host "Customer code: $CustomerCode    Settings file: $ConfigPath"

$S      = [ordered]@{}
$Source = @{}
foreach ($k in $Keys) {
    $S[$k] = ''
    if ($PSBoundParameters.ContainsKey($k)) { $S[$k] = "$($PSBoundParameters[$k])"; $Source[$k] = 'parameter' }
}
if (Test-Path $ConfigPath) {
    try   { $cfg = Get-Content $ConfigPath -Raw | ConvertFrom-Json }
    catch { throw "Settings file $ConfigPath is not valid JSON: $($_.Exception.Message)" }
    foreach ($k in $Keys) {
        if (-not $S[$k] -and ($cfg.PSObject.Properties.Name -contains $k) -and "$($cfg.$k)") {
            $S[$k] = "$($cfg.$k)"; $Source[$k] = 'saved'
        }
    }
}

function Set-Default {
    param([string]$Key, [string]$Value)
    if (-not $S[$Key]) { $S[$Key] = $Value; $Source[$Key] = 'default' }
}

# Defaults built from the customer code (Microsoft CAF abbreviations).
function Set-Defaults {
    Set-Default Location              'uksouth'
    Set-Default ArcRegion             $S.Location
    Set-Default HostPoolRG            "rg-$CustomerCode-avd"
    Set-Default ArcRG                 $S.HostPoolRG
    Set-Default HostPoolName          "vdpool-$CustomerCode-hybrid-01"
    Set-Default HostPoolType          'Pooled'
    Set-Default LoadBalancerType      $(if ($S.HostPoolType -eq 'Personal') { 'Persistent' } else { 'BreadthFirst' })
    Set-Default MaxSessionLimit       '10'
    Set-Default CustomRdpProperty     $DefaultRdp
    Set-Default WorkspaceName         "vdws-$CustomerCode-hybrid"
    Set-Default WorkspaceFriendlyName $CustomerCode.ToUpper()
    Set-Default AppGroupName          "vdag-$CustomerCode-hybrid-01-desktop"
}

# Tenant: needed to sign in.
Write-Host "`nCustomer tenant to sign in to - Enter to accept:"
$t = Read-SettingValue TenantId $S.TenantId
if ($t -ne $S.TenantId) { $S.TenantId = $t; $Source.TenantId = 'entered' }


# ---------------------------------------------------------------------------
# 1. Modules
# ---------------------------------------------------------------------------
Write-Step "Checking PowerShell modules"

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
if ($PSVersionTable.PSVersion.Major -lt 6 -and
    -not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
    Write-Host "    Installing NuGet package provider..."
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
}

# Minimum versions: older Az.Resources uses the retired Azure AD Graph for role
# assignments; Az.DesktopVirtualization 6.0.0 has -IdentityType on New- and
# Update-AzWvdHostPool and needs Az.Accounts 5.5.0.
$AzModules = [ordered]@{
    'Az.Accounts'              = '5.5.0'
    'Az.Resources'             = '7.0.0'
    'Az.DesktopVirtualization' = '6.0.0'
    'Az.ConnectedMachine'      = '1.0.0'
}
# Install or update everything first, then import, so an install doesn't warn
# that an already-imported Az.Accounts "is currently in use".
foreach ($m in $AzModules.Keys) {
    $have = Get-Module -ListAvailable -Name $m | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $have -or $have.Version -lt [version]$AzModules[$m]) {
        $what = if ($have) { "Updating $m $($have.Version)" } else { "Installing $m" }
        Write-Host "    $what (minimum $($AzModules[$m]))..."
        Install-Module $m -MinimumVersion $AzModules[$m] -Scope CurrentUser -Repository PSGallery -Force -AllowClobber -WarningAction SilentlyContinue
    }
}
foreach ($m in $AzModules.Keys) {
    $loaded = Get-Module -Name $m
    if ($loaded -and $loaded.Version -lt [version]$AzModules[$m]) {
        throw "An older $m ($($loaded.Version)) is already loaded in this window. Open a new PowerShell window and run the script again."
    }
    Import-Module $m -MinimumVersion $AzModules[$m] -WarningAction SilentlyContinue
    Write-Host "    $m $((Get-Module -Name $m).Version)"
}


# ---------------------------------------------------------------------------
# 2. Sign in to the customer tenant
# ---------------------------------------------------------------------------
Write-Step "Signing in to the customer tenant"

# Keep this sign-in to this window only, and off WAM (the engineer's own Windows
# account), so a customer account never lands in the engineer's saved contexts.
Disable-AzContextAutosave -Scope Process | Out-Null
Update-AzConfig -EnableLoginByWam $false -Scope Process -WarningAction SilentlyContinue | Out-Null
try { Update-AzConfig -LoginExperienceV2 Off -Scope Process -WarningAction SilentlyContinue -ErrorAction Stop | Out-Null } catch { }

Write-Host "    Sign in with the CUSTOMER's admin account (or your account in their tenant)."
if ($Browser) { Connect-AzAccount -TenantId $S.TenantId -Scope Process | Out-Null }
else {
    Write-Host "    (If the customer's Conditional Access blocks device code sign-in, rerun with -Browser.)"
    Connect-AzAccount -UseDeviceAuthentication -TenantId $S.TenantId -Scope Process | Out-Null
}
$script:SignedIn = $true
$Account = (Get-AzContext).Account.Id
Write-Host "    Signed in as $Account"

# Show the tenant's name, so a wrong tenant ID is caught before anything is built.
$tenantName = $null
try { $tenantName = (Get-AzTenant -TenantId $S.TenantId -ErrorAction Stop | Select-Object -First 1).Name } catch { }
if (-not $tenantName) { $tenantName = '(name not readable)' }
Write-Host "    Tenant: $tenantName ($($S.TenantId))" -ForegroundColor Yellow
if (-not (Read-YesNo "    Is this the right customer?")) { throw "Stopped: wrong tenant. Run again with the right tenant ID." }

# Subscription
$subs = @(Get-AzSubscription -TenantId $S.TenantId | Where-Object { $_.State -eq 'Enabled' } | Sort-Object Name)
if (-not $subs) { throw "This account sees no enabled subscriptions in tenant $($S.TenantId)." }
if ($S.SubscriptionId -and -not ($subs | Where-Object { $_.Id -eq $S.SubscriptionId })) {
    Write-Warning "Subscription $($S.SubscriptionId) ($($Source.SubscriptionId)) is not visible to this account. Pick one."
    $S.SubscriptionId = ''
}
function Select-Subscription {
    $items = @($subs | ForEach-Object { [pscustomobject]@{ Value = $_.Id; Label = "$($_.Name)  ($($_.Id))" } })
    $S.SubscriptionId = Select-Item 'Subscription' $items
    $Source.SubscriptionId = 'picked'
}
if (-not $S.SubscriptionId) { Select-Subscription }
Set-AzContext -Tenant $S.TenantId -Subscription $S.SubscriptionId | Out-Null

function Get-RgFromId { param([string]$Id) if ($Id -match '/resourceGroups/([^/]+)/') { $Matches[1] } }

# A customer already running AVD: offer its host pool, so Check compares the real
# deployment and Apply doesn't build a second set beside it. Everything known is
# taken from the pool and what hangs off it; anything not found keeps its default.
function Use-ExistingHostPool {
    param($Pool)
    $from = 'existing'
    $rg = Get-RgFromId $Pool.Id
    $S.HostPoolRG = $rg; $S.HostPoolName = $Pool.Name; $S.Location = ($Pool.Location -replace '\s','').ToLower()
    $S.HostPoolType = "$($Pool.HostPoolType)"; $S.LoadBalancerType = "$($Pool.LoadBalancerType)"
    if ($Pool.MaxSessionLimit) { $S.MaxSessionLimit = "$($Pool.MaxSessionLimit)" }
    $S.CustomRdpProperty = "$($Pool.CustomRdpProperty)"
    foreach ($k in 'HostPoolRG','HostPoolName','Location','HostPoolType','LoadBalancerType','MaxSessionLimit','CustomRdpProperty') { $Source[$k] = $from }

    $ags = @(Get-OrNull { Get-AzWvdApplicationGroup -ErrorAction Stop } | Where-Object { $_ -and "$($_.HostPoolArmPath)" -eq $Pool.Id -and "$($_.ApplicationGroupType)" -eq 'Desktop' })
    $ag = $ags | Select-Object -First 1
    if ($ag) {
        if ((Get-RgFromId $ag.Id) -ne $rg) { Write-Warning "Desktop app group $($ag.Name) is in another resource group ($(Get-RgFromId $ag.Id)); this script expects it beside the host pool and will report it as missing." }
        else { $S.AppGroupName = $ag.Name; $Source.AppGroupName = $from }
        $ws = Get-OrNull { Get-AzWvdWorkspace -ErrorAction Stop } | Where-Object { $_ -and ($_.ApplicationGroupReference -contains $ag.Id) } | Select-Object -First 1
        if ($ws -and (Get-RgFromId $ws.Id) -eq $rg) {
            $S.WorkspaceName = $ws.Name; $S.WorkspaceFriendlyName = "$($ws.FriendlyName)"
            $Source.WorkspaceName = $from; $Source.WorkspaceFriendlyName = $from
        }
        elseif ($ws) { Write-Warning "Workspace $($ws.Name) is in another resource group ($(Get-RgFromId $ws.Id)); this script expects it beside the host pool." }
        $grp = @(Get-OrNull { Get-AzRoleAssignment -Scope $ag.Id -RoleDefinitionName 'Desktop Virtualization User' -ErrorAction Stop } |
                 Where-Object { $_ -and $_.ObjectType -eq 'Group' -and $_.Scope -eq $ag.Id })
        if ($grp.Count -eq 1) { $S.UserGroup = $grp[0].ObjectId; $Source.UserGroup = "$from ($($grp[0].DisplayName))" }
        elseif ($grp.Count -gt 1) { Write-Host "    $($grp.Count) groups have access to the desktop; set UserGroup to the one this script should check." -ForegroundColor Yellow }
    }
    # Arc resource group and region from a session host that is an Arc machine.
    $sh = Get-OrNull { Get-AzWvdSessionHost -ResourceGroupName $rg -HostPoolName $Pool.Name -ErrorAction Stop } |
          Where-Object { "$($_.ResourceId)" -match '/providers/Microsoft.HybridCompute/machines/' } | Select-Object -First 1
    if ($sh) {
        $S.ArcRG = Get-RgFromId $sh.ResourceId; $Source.ArcRG = $from
        $m = Get-OrNull { Get-AzResource -ResourceId $sh.ResourceId -ErrorAction Stop }
        if ($m) { $S.ArcRegion = $m.Location; $Source.ArcRegion = $from }
    }
}

if (-not $S.HostPoolName) {
    $pools = @(Get-OrNull { Get-AzWvdHostPool -ErrorAction Stop } | Where-Object { $_ } | Sort-Object Name)
    if ($pools) {
        Write-Host "`n    This subscription already has host pools. Use one, or build a new one:"
        $items = @([pscustomobject]@{ Value = '+new'; Label = "New host pool (names from the customer code '$CustomerCode')" })
        $items += @($pools | ForEach-Object { [pscustomobject]@{ Value = $_.Id; Label = "$($_.Name)  (resource group $(Get-RgFromId $_.Id), $($_.HostPoolType), $($_.Location))" } })
        $pick = Select-Item 'Host pool' $items
        if ($pick -ne '+new') { Use-ExistingHostPool ($pools | Where-Object { $_.Id -eq $pick } | Select-Object -First 1) }
    }
}

Set-Defaults

# Regions AVD metadata can live in, from the provider (display names, e.g. "UK South").
$AvdLocations = @()
try {
    $AvdLocations = @((Get-AzResourceProvider -ProviderNamespace Microsoft.DesktopVirtualization -ErrorAction Stop).ResourceTypes |
        Where-Object { $_.ResourceTypeName -eq 'hostPools' } | Select-Object -ExpandProperty Locations |
        ForEach-Object { ($_ -replace '\s','').ToLower() } | Select-Object -Unique)
} catch { }

$script:RegionCheckDeferred = $false
function Test-Regions {
    $ok = $true
    if ($AvdLocations -and $S.Location -notin $AvdLocations) {
        Write-Warning "AVD host pools can't be created in '$($S.Location)'. Allowed: $($AvdLocations -join ', ')"
        $ok = $false
    }
    # The CloudDeviceExtension must be published where the Arc machines go.
    try {
        $meta = Get-AzConnectedExtensionMetadata -Location $S.ArcRegion -Publisher 'Microsoft.AzureVirtualDesktop' -ExtensionType 'CloudDeviceExtension' -ErrorAction Stop
        if (-not $meta) { throw 'none' }
    }
    catch {
        if ($_.Exception.Message -match 'MissingSubscriptionRegistration|not registered') {
            # A fresh subscription: Microsoft.HybridCompute isn't registered yet.
            # Checked again once the providers are registered.
            if (-not $script:RegionCheckDeferred) {
                Write-Host "    Arc region not checked yet: Microsoft.HybridCompute isn't registered in this subscription. Checked after registration." -ForegroundColor Yellow
            }
            $script:RegionCheckDeferred = $true
        }
        else {
            Write-Warning "The AVD Hybrid extension (Microsoft.AzureVirtualDesktop/CloudDeviceExtension) is not published in '$($S.ArcRegion)'. Pick another Arc region."
            $ok = $false
        }
    }
    return $ok
}


# ---------------------------------------------------------------------------
# 3. Show the settings and let the engineer change anything
# ---------------------------------------------------------------------------
$Editable = @($Keys | Where-Object { $_ -ne 'TenantId' })
while ($true) {
    $subName = ($subs | Where-Object { $_.Id -eq $S.SubscriptionId }).Name
    Write-Host "`nSettings for $CustomerCode ($tenantName):"
    Write-Host ("       {0,-22} {1}" -f 'Tenant', "$($S.TenantId)  - rerun with -TenantId to change")
    for ($i = 0; $i -lt $Editable.Count; $i++) {
        $k = $Editable[$i]
        $v = $S[$k]
        if ($k -eq 'SubscriptionId') { $v = "$subName ($v)" }
        if ($k -eq 'CustomRdpProperty' -and $v -eq $DefaultRdp) { $v = '(portal defaults)' }
        if ($k -eq 'MaxSessionLimit' -and $S.HostPoolType -eq 'Personal') { $v = "$v (not used: personal)" }
        if (-not $v) { $v = '-' }
        $src = if ($Source[$k]) { "  ($($Source[$k]))" } else { '' }
        Write-Host ("    {0,2}. {1,-22} {2}{3}" -f ($i + 1), $k, $v, $src)
    }
    $problems = @()
    foreach ($k in $Editable) {
        if ($k -ne 'UserGroup' -and -not $S[$k]) { $problems += "$k is empty" }
        elseif ($S[$k] -and -not (Test-SettingValue $k $S[$k])) { $problems += "$k is not valid" }
    }
    if ($S.HostPoolType -eq 'Pooled'   -and $S.LoadBalancerType -eq 'Persistent') { $problems += 'a Pooled host pool needs BreadthFirst or DepthFirst' }
    if ($S.HostPoolType -eq 'Personal' -and $S.LoadBalancerType -ne 'Persistent') { $problems += 'a Personal host pool needs Persistent' }
    if (-not $S.UserGroup) { Write-Host "    No user group: nobody will be given access to the desktop." -ForegroundColor Yellow }
    if (-not $problems -and -not (Test-Regions)) { $problems += 'region' }
    foreach ($p in $problems) { Write-Host "    Fix: $p" -ForegroundColor Yellow }

    $choice = (Read-Host "Press Enter to continue, or type a number to change it").Trim()
    if (-not $choice -and -not $problems) { break }
    if (-not $choice) { continue }
    $n = $choice -as [int]
    if ($n -lt 1 -or $n -gt $Editable.Count) { Write-Host "      Type 1-$($Editable.Count), or press Enter." -ForegroundColor Yellow; continue }
    $k = $Editable[$n - 1]
    switch ($k) {
        'SubscriptionId'   { Select-Subscription; Set-AzContext -Tenant $S.TenantId -Subscription $S.SubscriptionId | Out-Null }
        'HostPoolType'     { $S[$k] = Select-Item 'Host pool type' @([pscustomobject]@{Value='Pooled';Label='Pooled'},[pscustomobject]@{Value='Personal';Label='Personal'}) $S[$k]
                             $S.LoadBalancerType = if ($S[$k] -eq 'Personal') { 'Persistent' } elseif ($S.LoadBalancerType -eq 'Persistent') { 'BreadthFirst' } else { $S.LoadBalancerType }
                             $Source[$k] = 'entered' }
        'CustomRdpProperty' { $v = (Read-Host "    RDP properties (Enter keeps them, 'default' for the portal defaults)").Trim()
                              if ($v -eq 'default') { $S[$k] = $DefaultRdp } elseif ($v) { $S[$k] = $v }
                              $Source[$k] = 'entered' }
        'UserGroup'        { $S[$k] = Read-SettingValue $k $S[$k] -Optional; $Source[$k] = 'entered' }
        default            { $S[$k] = Read-SettingValue $k $S[$k]; $Source[$k] = 'entered' }
    }
}

# Save for next time. Tenant/subscription IDs and resource names: not secrets,
# and the file lives in the engineer's profile, outside the repository.
$toSave = [ordered]@{ CustomerCode = $CustomerCode }
foreach ($k in $Keys) { $toSave[$k] = $S[$k] }
$toSave['SavedBy'] = "$Banner ($Account)"
$toSave['SavedAt'] = (Get-Date).ToString('u')
$toSave | ConvertTo-Json | Set-Content -Path $ConfigPath -Encoding ASCII
Write-Host "    Settings saved to $ConfigPath"


# ---------------------------------------------------------------------------
# 4. Can this account do it?
#    Creating resources needs Contributor (or Desktop Virtualization
#    Contributor); the role assignments need Owner, User Access Administrator
#    or Role Based Access Control Administrator. Warn only: roles inherited
#    from management groups or PIM-eligible roles are not always visible here.
# ---------------------------------------------------------------------------
Write-Step "Checking the account's roles"

$SubScope = "/subscriptions/$($S.SubscriptionId)"
try {
    $meId  = (Get-AzADUser -SignedIn -ErrorAction Stop).Id
    $roles = @(Get-AzRoleAssignment -ObjectId $meId -ExpandPrincipalGroups -ErrorAction Stop |
               Where-Object { $SubScope -like "$($_.Scope)*" -or $_.Scope -eq '/' } |
               Select-Object -ExpandProperty RoleDefinitionName -Unique)
    Write-Host "    Roles on the subscription: $(if ($roles) { $roles -join ', ' } else { 'none found' })"
    if (-not ($roles | Where-Object { $_ -in 'Owner','User Access Administrator','Role Based Access Control Administrator' })) {
        Write-Warning "No Owner, User Access Administrator or Role Based Access Control Administrator found: the role assignments will probably fail. Check PIM if the customer uses it."
    }
    if (-not ($roles | Where-Object { $_ -in 'Owner','Contributor','Desktop Virtualization Contributor' })) {
        Write-Warning "No Owner, Contributor or Desktop Virtualization Contributor found: creating resources will probably fail."
    }
}
catch {
    Write-Warning "Could not read this account's roles ($($_.Exception.Message)). Carrying on; a missing role shows up as AuthorizationFailed."
}


# ---------------------------------------------------------------------------
# 5/6. Report, then (Apply) build.
#     The same pass runs twice: first read-only to show what would change, then,
#     after confirmation, for real. Each step reads current state first.
# ---------------------------------------------------------------------------

$HpRgId  = "$SubScope/resourceGroups/$($S.HostPoolRG)"
$ArcRgId = "$SubScope/resourceGroups/$($S.ArcRG)"
$HpId    = "$HpRgId/providers/Microsoft.DesktopVirtualization/hostPools/$($S.HostPoolName)"
$AgId    = "$HpRgId/providers/Microsoft.DesktopVirtualization/applicationGroups/$($S.AppGroupName)"

$script:Results = @()
function Add-Result {
    param([string]$Item, [ValidateSet('OK','Create','Change','Drift','Warn','Error','Done')][string]$Status, [string]$Detail)
    $colour = @{ OK = 'Green'; Done = 'Green'; Create = 'Cyan'; Change = 'Cyan'; Drift = 'Yellow'; Warn = 'Yellow'; Error = 'Red' }[$Status]
    Write-Host ("    {0,-7} {1,-34} {2}" -f $Status, $Item, $Detail) -ForegroundColor $colour
    $script:Results += [pscustomobject]@{ Item = $Item; Status = $Status; Detail = $Detail }
}

function Get-OrNull {
    param([scriptblock]$Block)
    try { & $Block } catch { $null }
}

# Host pool identity: Az.DesktopVirtualization 6.0.0 exposes it as IdentityType
# and IdentityPrincipalId, and Update-AzWvdHostPool (a PATCH) can turn it on.
function Get-HostPoolIdentity {
    $h = Get-OrNull { Get-AzWvdHostPool -ResourceGroupName $S.HostPoolRG -Name $S.HostPoolName -ErrorAction Stop }
    if ($h -and $h.IdentityPrincipalId) { return $h.IdentityPrincipalId }
    return $null
}

function Enable-HostPoolIdentity {
    Update-AzWvdHostPool -ResourceGroupName $S.HostPoolRG -Name $S.HostPoolName -IdentityType SystemAssigned | Out-Null
    for ($i = 1; $i -le 6; $i++) {
        $principal = Get-HostPoolIdentity
        if ($principal) { return $principal }
        Start-Sleep -Seconds 10
    }
    return $null
}

# Role assignment with retries: a new managed identity takes a while to reach
# the directory, and until then the assignment fails with PrincipalNotFound.
function Grant-Role {
    param([string]$ObjectId, [string]$Role, [string]$Scope, [string]$ObjectType)
    $p = @{ ObjectId = $ObjectId; RoleDefinitionName = $Role; Scope = $Scope; ErrorAction = 'Stop' }
    if ($ObjectType -and (Get-Command New-AzRoleAssignment).Parameters.ContainsKey('ObjectType')) { $p.ObjectType = $ObjectType }
    for ($i = 1; $i -le 12; $i++) {
        try { New-AzRoleAssignment @p | Out-Null; return }
        catch {
            $msg = $_.Exception.Message
            if ($msg -match 'RoleAssignmentExists|already exists') { return }
            if ($msg -match 'AuthorizationFailed|does not have authorization') {
                throw "Not allowed to assign '$Role' on $Scope with $Account. It needs Owner, User Access Administrator or Role Based Access Control Administrator."
            }
            if ($i -lt 12 -and $msg -match 'PrincipalNotFound|does not exist in the directory|not found') {
                Write-Host "      Waiting for the identity to reach the directory ($i/12)..."
                Start-Sleep -Seconds 10
                continue
            }
            throw
        }
    }
}

function Test-HasRole {
    param([string]$ObjectId, [string]$Role, [string]$Scope)
    $a = Get-OrNull { Get-AzRoleAssignment -ObjectId $ObjectId -RoleDefinitionName $Role -Scope $Scope -ErrorAction Stop }
    # Inherited from a parent scope counts.
    [bool]($a | Where-Object { $Scope -like "$($_.Scope)*" })
}

# Standard tags, so a customer's AVD resources can be found, costed and filtered
# by tag. Everything the script creates gets these plus DeployedOn. A resource
# that already exists gets only the ones it is missing (no DeployedOn: the date
# it was really built isn't known); a tag already there is the customer's and is
# never changed or removed.
$StandardTags = @{
    Customer  = $CustomerCode
    Solution  = 'AVD Hybrid'
    ManagedBy = 'Arc (UK) Systems Ltd'
}

function Get-NewResourceTag {
    $t = @{}
    foreach ($k in $StandardTags.Keys) { $t[$k] = $StandardTags[$k] }
    $t['DeployedOn'] = Get-Date -Format 'yyyy-MM-dd'
    return $t
}

# The standard tags a resource doesn't have yet (tag names are case-insensitive
# in Azure). $null if its tags can't be read.
function Get-MissingTag {
    param([string]$ResourceId)
    try { $t = Get-AzTag -ResourceId $ResourceId -ErrorAction Stop } catch { return $null }
    $have = @{}
    if ($t -and $t.Properties -and $t.Properties.TagsProperty) {
        foreach ($k in $t.Properties.TagsProperty.Keys) { $have[$k.ToLower()] = $true }
    }
    $missing = @{}
    foreach ($k in $StandardTags.Keys) { if (-not $have[$k.ToLower()]) { $missing[$k] = $StandardTags[$k] } }
    return $missing
}

function Invoke-BackEnd {
    param([switch]$Apply)
    $script:Results = @()
    # Resources that already existed, checked for the standard tags at the end.
    $tagTargets = @()

    # Resource providers
    $registering = @()
    foreach ($rp in 'Microsoft.DesktopVirtualization','Microsoft.HybridCompute','Microsoft.HybridConnectivity','Microsoft.GuestConfiguration') {
        $state = (Get-AzResourceProvider -ProviderNamespace $rp).RegistrationState | Select-Object -First 1
        if ($state -eq 'Registered') { Add-Result "Provider $rp" OK 'Registered' }
        elseif ($Apply) { Register-AzResourceProvider -ProviderNamespace $rp | Out-Null; $registering += $rp }
        else { Add-Result "Provider $rp" Create "Register (now $state)" }
    }
    # Registration is asynchronous and can take minutes; nothing below works until it's done.
    if ($registering) {
        $deadline = (Get-Date).AddMinutes(10)
        do {
            Start-Sleep -Seconds 15
            $pending = @($registering | Where-Object { ((Get-AzResourceProvider -ProviderNamespace $_).RegistrationState | Select-Object -First 1) -ne 'Registered' })
            if ($pending) { Write-Host "      Waiting for provider registration: $($pending -join ', ')" }
        } while ($pending -and (Get-Date) -lt $deadline)
        if ($pending) { throw "Still not registered after 10 minutes: $($pending -join ', '). Rerun the script later." }
        foreach ($rp in $registering) { Add-Result "Provider $rp" Done 'Registered' }
    }
    if ($Apply -and $script:RegionCheckDeferred) {
        $script:RegionCheckDeferred = $false
        if (-not (Test-Regions)) { throw "Stopped before building anything else: the Arc region '$($S.ArcRegion)' can't take the AVD Hybrid extension. Rerun and pick another." }
        Add-Result "Arc region $($S.ArcRegion)" OK 'AVD Hybrid extension published'
    }

    # Resource groups
    $rgs = [ordered]@{ $S.HostPoolRG = $S.Location }
    if ($S.ArcRG -ne $S.HostPoolRG) { $rgs[$S.ArcRG] = $S.ArcRegion }
    foreach ($name in $rgs.Keys) {
        $rg = Get-OrNull { Get-AzResourceGroup -Name $name -ErrorAction Stop }
        if ($rg) {
            Add-Result "Resource group $name" OK $rg.Location
            $tagTargets += [pscustomobject]@{ Label = "resource group $name"; Id = $rg.ResourceId }
        }
        elseif ($Apply) { New-AzResourceGroup -Name $name -Location $rgs[$name] -Tag (Get-NewResourceTag) | Out-Null; Add-Result "Resource group $name" Done "Created in $($rgs[$name])" }
        else { Add-Result "Resource group $name" Create "In $($rgs[$name])" }
    }

    # Host pool
    $hp = Get-OrNull { Get-AzWvdHostPool -ResourceGroupName $S.HostPoolRG -Name $S.HostPoolName -ErrorAction Stop }
    $item = "Host pool $($S.HostPoolName)"
    if ($hp) {
        $tagTargets += [pscustomobject]@{ Label = 'host pool'; Id = $hp.Id }
        $drift = @()
        if ("$($hp.HostPoolType)" -ne $S.HostPoolType) {
            Add-Result $item Error "Is $($hp.HostPoolType), settings say $($S.HostPoolType). Type can't be changed: fix the settings or use another pool."
        }
        else {
            if ("$($hp.LoadBalancerType)" -ne $S.LoadBalancerType) { $drift += "load balancing $($hp.LoadBalancerType) (settings $($S.LoadBalancerType))" }
            if ($S.HostPoolType -eq 'Pooled' -and "$($hp.MaxSessionLimit)" -ne $S.MaxSessionLimit) { $drift += "max sessions $($hp.MaxSessionLimit) (settings $($S.MaxSessionLimit))" }
            if ("$($hp.CustomRdpProperty)".TrimEnd(';') -ne $S.CustomRdpProperty.TrimEnd(';')) { $drift += 'RDP properties differ' }
        }
        if ($script:Results | Where-Object { $_.Item -eq $item -and $_.Status -eq 'Error' }) { }
        elseif (-not $drift) { Add-Result $item OK "$($hp.HostPoolType), $($hp.LoadBalancerType), $($hp.Location)" }
        elseif (-not $FixDrift) { Add-Result $item Drift (($drift -join '; ') + ' - rerun with -FixDrift to change') }
        elseif ($Apply) {
            $u = @{ ResourceGroupName = $S.HostPoolRG; Name = $S.HostPoolName; LoadBalancerType = $S.LoadBalancerType; CustomRdpProperty = $S.CustomRdpProperty }
            if ($S.HostPoolType -eq 'Pooled') { $u.MaxSessionLimit = [int]$S.MaxSessionLimit }
            Update-AzWvdHostPool @u | Out-Null
            Add-Result $item Done "Changed: $($drift -join '; ')"
        }
        else { Add-Result $item Change ($drift -join '; ') }
    }
    elseif ($Apply) {
        $p = @{
            ResourceGroupName = $S.HostPoolRG; Name = $S.HostPoolName; Location = $S.Location
            HostPoolType = $S.HostPoolType; LoadBalancerType = $S.LoadBalancerType
            CustomRdpProperty = $S.CustomRdpProperty
            Description = "AVD Hybrid (on-premises session hosts via Azure Arc). Built by $Banner."
            Tag = Get-NewResourceTag
        }
        $params = (Get-Command New-AzWvdHostPool).Parameters
        if ($S.HostPoolType -eq 'Pooled') { $p.MaxSessionLimit = [int]$S.MaxSessionLimit } else { $p.PersonalDesktopAssignmentType = 'Automatic' }
        if ($params.ContainsKey('PreferredAppGroupType')) { $p.PreferredAppGroupType = 'Desktop' }
        if ($params.ContainsKey('IdentityType'))          { $p.IdentityType = 'SystemAssigned' }
        New-AzWvdHostPool @p | Out-Null
        Add-Result $item Done "Created: $($S.HostPoolType), $($S.LoadBalancerType), $($S.Location)"
        $hp = Get-AzWvdHostPool -ResourceGroupName $S.HostPoolRG -Name $S.HostPoolName
    }
    else { Add-Result $item Create "$($S.HostPoolType), $($S.LoadBalancerType), $($S.Location), no session hosts" }

    # Host pool managed identity, and Reader for it on the Arc resource group.
    # Microsoft: without Reader there, session hosts will stop becoming available
    # in a future release.
    $principal = $null
    if ($hp) {
        $principal = Get-HostPoolIdentity
        if ($principal) { Add-Result 'Host pool managed identity' OK "System-assigned ($principal)" }
        elseif ($Apply) {
            $principal = Enable-HostPoolIdentity
            if (-not $principal) {
                Add-Result 'Host pool managed identity' Error "Could not turn it on. Portal: host pool > Identity > System assigned > On, then rerun."
            }
            else { Add-Result 'Host pool managed identity' Done "System-assigned ($principal)" }
        }
        else { Add-Result 'Host pool managed identity' Create 'System-assigned' }
    }
    else { Add-Result 'Host pool managed identity' Create 'System-assigned, with the host pool' }

    $item = "Reader on $($S.ArcRG)"
    if ($principal) {
        $arcRgExists = [bool](Get-OrNull { Get-AzResourceGroup -Name $S.ArcRG -ErrorAction Stop })
        if ($arcRgExists -and (Test-HasRole $principal 'Reader' $ArcRgId)) { Add-Result $item OK 'Host pool identity has Reader' }
        elseif ($Apply) { Grant-Role $principal 'Reader' $ArcRgId 'ServicePrincipal'; Add-Result $item Done 'Assigned to the host pool identity' }
        else { Add-Result $item Create 'For the host pool identity' }
    }
    else { Add-Result $item Create 'For the host pool identity, once it exists' }

    # Workspace
    $ws = Get-OrNull { Get-AzWvdWorkspace -ResourceGroupName $S.HostPoolRG -Name $S.WorkspaceName -ErrorAction Stop }
    $item = "Workspace $($S.WorkspaceName)"
    if ($ws) {
        $tagTargets += [pscustomobject]@{ Label = 'workspace'; Id = $ws.Id }
        if ("$($ws.FriendlyName)" -ne $S.WorkspaceFriendlyName) { Add-Result $item Drift "Users see '$($ws.FriendlyName)', settings say '$($S.WorkspaceFriendlyName)' (not changed)" }
        else { Add-Result $item OK "Users see '$($ws.FriendlyName)'" }
    }
    elseif ($Apply) {
        $ws = New-AzWvdWorkspace -ResourceGroupName $S.HostPoolRG -Name $S.WorkspaceName -Location $S.Location -FriendlyName $S.WorkspaceFriendlyName `
                                 -Tag (Get-NewResourceTag)
        Add-Result $item Done "Created; users see '$($S.WorkspaceFriendlyName)'"
    }
    else { Add-Result $item Create "Users see '$($S.WorkspaceFriendlyName)'" }

    # Desktop application group
    $ag = Get-OrNull { Get-AzWvdApplicationGroup -ResourceGroupName $S.HostPoolRG -Name $S.AppGroupName -ErrorAction Stop }
    $item = "App group $($S.AppGroupName)"
    if ($ag) {
        if ("$($ag.HostPoolArmPath)" -ne $HpId) { Add-Result $item Error "Belongs to another host pool: $($ag.HostPoolArmPath)" }
        elseif ("$($ag.ApplicationGroupType)" -ne 'Desktop') { Add-Result $item Error "Is a $($ag.ApplicationGroupType) group, not Desktop" }
        else {
            Add-Result $item OK 'Desktop, on this host pool'
            $tagTargets += [pscustomobject]@{ Label = 'app group'; Id = $ag.Id }
        }
    }
    elseif ($Apply -and $hp) {
        $ag = New-AzWvdApplicationGroup -ResourceGroupName $S.HostPoolRG -Name $S.AppGroupName -Location $S.Location `
                                        -ApplicationGroupType Desktop -HostPoolArmPath $HpId -Tag (Get-NewResourceTag)
        Add-Result $item Done 'Created (Desktop)'
    }
    else { Add-Result $item Create 'Desktop, on this host pool' }

    # Link the app group to the workspace. ApplicationGroupReference is replaced
    # whole, so the new reference is added to what is already there.
    $item = 'App group in workspace'
    if ($ws -and $ag) {
        $refs = @($ws.ApplicationGroupReference | Where-Object { $_ })
        if ($refs | Where-Object { $_ -eq $AgId }) { Add-Result $item OK 'Linked' }
        elseif ($Apply) {
            Update-AzWvdWorkspace -ResourceGroupName $S.HostPoolRG -Name $S.WorkspaceName -ApplicationGroupReference (@($refs) + $AgId) | Out-Null
            Add-Result $item Done 'Linked'
        }
        else { Add-Result $item Create 'Link' }
    }
    else { Add-Result $item Create 'Link, once both exist' }

    # Users: an existing Entra group gets Desktop Virtualization User on the app group.
    $item = 'User access'
    if (-not $S.UserGroup) { Add-Result $item Warn 'No user group set: nobody can use the desktop yet' }
    else {
        # A guest account often can't read the directory. With an object ID the
        # script can still assign the role; with a name it can't find the group.
        $groups = @(); $lookupFailed = $false
        try {
            if ($S.UserGroup -as [guid]) { $groups = @(Get-AzADGroup -ObjectId $S.UserGroup -ErrorAction Stop) }
            else { $groups = @(Get-AzADGroup -DisplayName $S.UserGroup -ErrorAction Stop | Where-Object { $_.DisplayName -eq $S.UserGroup }) }
        }
        catch { $lookupFailed = $true }
        $groups = @($groups | Where-Object { $_ })
        if ($lookupFailed -and ($S.UserGroup -as [guid])) {
            Add-Result 'User group lookup' Warn "Can't read the directory with this account; using object ID $($S.UserGroup) as given"
            $groups = @([pscustomobject]@{ Id = $S.UserGroup; DisplayName = $S.UserGroup })
        }
        if ($lookupFailed -and -not $groups) {
            Add-Result $item Error "Can't read the directory with this account to find '$($S.UserGroup)'. Use the group's object ID instead."
        }
        elseif (-not $groups) { Add-Result $item Error "Entra group '$($S.UserGroup)' not found. Create it first (this script never creates groups)." }
        elseif ($groups.Count -gt 1) { Add-Result $item Error "$($groups.Count) groups are called '$($S.UserGroup)'. Use the object ID instead." }
        elseif ($ag -and (Test-HasRole $groups[0].Id 'Desktop Virtualization User' $AgId)) { Add-Result $item OK "$($groups[0].DisplayName) has Desktop Virtualization User" }
        elseif ($Apply -and $ag) {
            Grant-Role $groups[0].Id 'Desktop Virtualization User' $AgId 'Group'
            Add-Result $item Done "$($groups[0].DisplayName) given Desktop Virtualization User"
        }
        else { Add-Result $item Create "$($groups[0].DisplayName) gets Desktop Virtualization User on the app group" }
    }

    # Standard tags on what already existed: what was created above got them then.
    # A failure here only warns: tags don't stop the desktop working.
    $item = 'Standard tags'
    if (-not $tagTargets) { Add-Result $item Create 'Customer, Solution, ManagedBy, DeployedOn on everything created' }
    else {
        $short = @(); $unread = @()
        foreach ($t in $tagTargets) {
            $missing = Get-MissingTag $t.Id
            if ($null -eq $missing) { $unread += $t.Label }
            elseif ($missing.Count) { $short += [pscustomobject]@{ Label = $t.Label; Id = $t.Id; Tags = $missing } }
        }
        if ($unread) { Add-Result $item Warn "Can't read the tags on: $($unread -join ', ')" }
        if (-not $short) {
            if (-not $unread) { Add-Result $item OK "On all $($tagTargets.Count) existing resources" }
        }
        elseif ($Apply) {
            $added = @(); $failed = @()
            foreach ($s in $short) {
                try { Update-AzTag -ResourceId $s.Id -Tag $s.Tags -Operation Merge -ErrorAction Stop | Out-Null; $added += $s.Label }
                catch { $failed += "$($s.Label) ($($_.Exception.Message))" }
            }
            if ($added)  { Add-Result $item Done "Added to: $($added -join ', ')" }
            if ($failed) { Add-Result $item Warn "Could not add to: $($failed -join '; ')" }
        }
        else {
            $list = @($short | ForEach-Object { "$($_.Label) ($(@($_.Tags.Keys | Sort-Object) -join ', '))" })
            Add-Result $item Change "Add to: $($list -join '; ')"
        }
    }
}

Write-Step "Comparing $CustomerCode with the standard"
Invoke-BackEnd
$errors  = @($script:Results | Where-Object { $_.Status -eq 'Error' })
$changes = @($script:Results | Where-Object { $_.Status -in 'Create','Change' })

$applied = $false
if ($errors) {
    Write-Host "`n    $($errors.Count) problem(s) above must be fixed first. Nothing was changed." -ForegroundColor Red
}
elseif ($Mode -eq 'Check') {
    Write-Host "`n    Check only: nothing was changed. $($changes.Count) item(s) would be created or changed."
}
elseif (-not $changes) {
    Write-Host "`n    Everything is in place. Nothing to change." -ForegroundColor Green
}
elseif (Read-YesNo "`n    Create / change the $($changes.Count) item(s) above in $tenantName?" -DefaultNo) {
    Write-Step "Building"
    Invoke-BackEnd -Apply
    $applied = $true
    Write-Step "Checking the result"
    Invoke-BackEnd
}
else {
    Write-Host "    Nothing was changed."
}


# ---------------------------------------------------------------------------
# 7. Session host settings file, for Install-AvdHybridSessionHost.ps1
# ---------------------------------------------------------------------------
if (Get-OrNull { Get-AzWvdHostPool -ResourceGroupName $S.HostPoolRG -Name $S.HostPoolName -ErrorAction Stop }) {
    Write-Step "Writing the session host settings file"
    [ordered]@{
        TenantId       = $S.TenantId
        SubscriptionId = $S.SubscriptionId
        ArcRG          = $S.ArcRG
        ArcRegion      = $S.ArcRegion
        HostPoolRG     = $S.HostPoolRG
        HostPoolName   = $S.HostPoolName
        ProxyUrl       = ''
    } | ConvertTo-Json | Set-Content -Path $HandoffPath -Encoding ASCII
    Write-Host "    $HandoffPath"
    Write-Host "    On each session host, copy it to C:\ArcLogs\AvdHybrid\avd-hybrid.config.json before"
    Write-Host "    running the Install-AvdHybridSessionHost one-liner; set ProxyUrl in it if the site needs one."
}

$final = @($script:Results | Where-Object { $_.Status -in 'Error','Drift','Warn' })
$doneLine = if ($applied) { 'built' } elseif ($Mode -eq 'Check') { 'checked' } else { 'not changed' }
Write-Step "Done - $Banner"
Write-Host "    $CustomerCode ($tenantName): back end $doneLine; $($final.Count) item(s) to look at."
Write-Host "    Log and settings: $WorkRoot"
Stop-Run
