# AVD Hybrid

Azure Virtual Desktop Hybrid: AVD session hosts on the customer's own
(on-premises) Windows machines, connected to Azure through Azure Arc. Two
scripts, run in this order:

1. **`New-AvdHybridBackEnd.ps1`**: once per customer, by an engineer on their
   own PC. Builds, or checks, the Azure side: resource groups, host pool,
   workspace, desktop application group and user access. Writes the settings
   file the session hosts use.
2. **`Install-AvdHybridSessionHost.ps1`**: on each session host, elevated.
   Connects the machine to Azure Arc and registers it into the host pool.

Each script has its own version (`$ScriptVersion`); see [CHANGELOG.md](CHANGELOG.md).

## Customer back end: New-AvdHybridBackEnd.ps1

Run from a copy of this folder on the engineer's PC, not elevated, in Windows
PowerShell 5.1 or PowerShell 7:

```powershell
.\New-AvdHybridBackEnd.ps1
```

It asks for a short customer code (2-10 lower-case letters or digits), then
everything else. To report only, with nothing changed:

```powershell
.\New-AvdHybridBackEnd.ps1 -CustomerCode <CODE> -Mode Check
```

Sign-in is by device code with the customer's admin account (or the engineer's
account in the customer's tenant). If the customer's Conditional Access blocks
device code sign-in, add `-Browser`. The sign-in is kept to that PowerShell
window and signed out at the end, so a customer account never carries over
into the next run or the engineer's own Az session.

### What it does

1. Installs or updates the Az modules it needs, for the current user.
2. Signs in to the customer tenant, shows the tenant's name to confirm it is the
   right customer, and picks the subscription. If the subscription already has
   host pools, it offers to use one, so a check compares the real deployment
   and a build doesn't put a second set beside it.
3. Shows every setting with where it came from. Any of them can be changed
   before anything in Azure is changed. The settings are saved per customer.
4. Checks the account's roles and warns if they look too low. Creating
   resources needs Contributor (or Desktop Virtualization Contributor); the
   role assignments need Owner, User Access Administrator or Role Based Access
   Control Administrator. Roles held through PIM may not show.
5. Reports each item as OK, Create, Change, Drift, Warn or Error.
6. Apply mode only, after confirmation, creates what is missing:
   - the resource providers;
   - the resource groups for the host pool and the Arc machines;
   - the host pool, with no session hosts and a system-assigned managed identity;
   - Reader for that identity on the Arc machines' resource group;
   - the workspace and desktop application group, linked;
   - Desktop Virtualization User on the app group for an existing Entra group;
   - the standard tags.

   It then checks everything again.
7. Writes the session host settings file.

It never deletes anything, never changes an existing host pool's type, and
changes an existing pool's load balancing, max sessions or RDP properties only
with `-FixDrift` (otherwise they are reported as Drift). It never creates Entra
groups: the user group must already exist.

### Settings

Defaults are built from the customer code. Parameters win over the saved
settings, which win over the defaults.

| Setting | Default |
|---|---|
| `Location`, `ArcRegion` | `uksouth`. The script checks that host pools can be created in `Location` and that the AVD Hybrid extension is published in `ArcRegion` |
| `HostPoolRG`, `ArcRG` | `rg-<code>-avd` (one resource group for both) |
| `HostPoolName` | `vdpool-<code>-hybrid-01` |
| `HostPoolType`, `LoadBalancerType` | `Pooled`, `BreadthFirst` (`Personal` uses `Persistent`) |
| `MaxSessionLimit` | `10` per host |
| `CustomRdpProperty` | The portal's defaults for a new host pool |
| `WorkspaceName`, `WorkspaceFriendlyName` | `vdws-<code>-hybrid`; users see the code in capitals |
| `AppGroupName` | `vdag-<code>-hybrid-01-desktop` |
| `UserGroup` | None. An existing Entra group, by name or object ID (use the object ID if the account can't read the directory) |

### Tags

Everything the script creates gets `Customer` (the customer code),
`Solution = AVD Hybrid`, `ManagedBy = Arc (UK) Systems Ltd` and `DeployedOn`
(the date). A resource that already exists gets only the standard tags it is
missing, after the same confirmation as any other change, and no `DeployedOn`
because its real build date isn't known. A tag already there is never changed
or removed. A tag that can't be added only warns.

### Files

In `%USERPROFILE%\ArcLogs\AvdHybrid\BackEnd\`, outside the repository:

- `<code>.backend.json`: the customer's settings, offered on the next run.
- `<code>-<date>-<time>.log`: a transcript of each run.
- `<code>.avd-hybrid.config.json`: the session host settings file. Copy it to
  each session host as `C:\ArcLogs\AvdHybrid\avd-hybrid.config.json` before
  running the one-liner below, and set `ProxyUrl` in it if the site needs one.

No secrets are created, printed or saved.

## Session host onboarding: Install-AvdHybridSessionHost.ps1

`Install-AvdHybridSessionHost.ps1` turns an on-premises Windows machine into an
Azure Virtual Desktop Hybrid session host. It connects the machine to Azure Arc,
then installs the `Microsoft.AzureVirtualDesktop.CloudDeviceExtension`, which
installs the AVD agent and registers the machine into a host pool.

### Usage

Run elevated on the target machine.

Run the one-liner below and answer the prompts. On a hybrid-joined machine the
tenant is already filled in: press Enter, sign in with the device code, then
pick the subscription, host pool and Arc resource group from lists. The script
then shows every value and lets you change any of them before Azure is changed.

#### Settings

| Value | Required | Notes |
|---|---|---|
| `TenantId` | Yes | Entra tenant ID (GUID). Read from the machine's Entra/hybrid join if not known; confirmed before sign-in |
| `SubscriptionId` | Yes | Picked from the subscriptions the account can see (taken automatically if there is only one) |
| `HostPoolName` | Yes | Picked from the subscription's host pools, which also sets `HostPoolRG`. A machine registered to a pool before has that pool pre-selected |
| `HostPoolRG` | Yes | Comes with the host pool |
| `ArcRG` | Yes | Resource group for the Arc machine resources. Picked from a list; defaults to the host pool's |
| `ArcRegion` | Yes | e.g. `uksouth`; defaults to the Arc resource group's location. Must be a region where the extension is published |
| `ProxyUrl` | No | Proxy for the Connected Machine agent |
| `ArcMachine` | No | Parameter only; defaults to the computer name |
| `-UseServicePrincipal` | No | Parameter only, for unattended runs. The app ID is saved; the client secret is asked for every time and never saved |
| `-MoveHostPool` | No | Parameter only. Moves a machine registered to another host pool without asking; an unattended move needs it. See [Moving a host to another host pool](#moving-a-host-to-another-host-pool) |

Where each value comes from, highest first:

1. Parameters.
2. `avd-hybrid.config.json` beside the script, or `-ConfigPath`. Copy
   `avd-hybrid.config.example.json` to start one.
3. The saved machine file, `C:\ArcLogs\AvdHybrid\avd-hybrid.config.json`.
4. The Arc agent, if the machine is already connected (tenant, subscription,
   resource group, region).
5. The machine's Entra or hybrid join (`dsregcmd /status`): the tenant only.
   Nothing on a hybrid-joined machine records the subscription, resource groups,
   region or host pool.
6. After sign-in, a pick list built from Azure (region: a prompt with the
   resource group's location as the default).

After sign-in every known value is checked against Azure. If one is wrong (a
subscription the account can't see, a host pool or resource group that no longer
exists), an attended run warns and offers the list; an unattended run stops.

Whatever is used is saved to the machine file, so a rerun only needs Enter to
confirm. With the one-liner, files 2 and 3 are the same file. The folder is
restricted to Administrators and SYSTEM: the file holds tenant and subscription
IDs and resource names, which aren't secrets but aren't for ordinary users.
Real config files are git-ignored and never committed: this repository is public.

A run with no one at the console (SYSTEM, RMM, `powershell -NonInteractive`)
never prompts and never guesses. It uses parameters, saved values, the Arc agent
and the Entra join, and stops before sign-in if any required value is missing.

#### Running it

One-liner (elevated PowerShell). It downloads the script to `C:\ArcLogs\AvdHybrid\`
and runs it from there. Values can also be added as parameters after `& $p`.
Paste it as a single line. It has no quote marks on purpose: a VM console that
types pasted text (Hyper-V's Type clipboard text) can turn `'` and `"` into `#`
and `~`, which breaks the line (`The term '~$env:SystemDrive...' is not recognized`):

```powershell
[Net.ServicePointManager]::SecurityProtocol=3072; $p=Join-Path $env:SystemDrive ArcLogs\AvdHybrid\Install-AvdHybridSessionHost.ps1; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/avd-hybrid/Install-AvdHybridSessionHost.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p
```

Do not run it through `irm | iex`: the config file beside the script can't be
found that way.

With parameters instead of a config file:

```powershell
.\Install-AvdHybridSessionHost.ps1 -TenantId <TENANT_ID> -SubscriptionId <SUBSCRIPTION_ID> `
    -ArcRG <ARC_RG> -ArcRegion uksouth -HostPoolRG <HOSTPOOL_RG> -HostPoolName <HOSTPOOL_NAME>
```

Sign-in is by device code, unless `-UseServicePrincipal` is used. An unattended
service principal run must pass `-ServicePrincipalCredential`.

Each run is logged to `C:\ArcLogs\AvdHybrid\` (transcript, timestamped). The
registration token is never printed.

### What it does

0. On Windows Server, checks the Remote Desktop Session Host role. If it is
   missing, an attended run offers to install it and reboot first (then run the
   one-liner again; the settings are saved). Declined or unattended, it warns
   that the extension will install the role and reboot mid-install.
1. Installs the Az modules it needs (and TLS 1.2 / the NuGet provider on Windows PowerShell 5.1).
2. Signs in to Azure (device code, or service principal), checks the settings
   against Azure, offers pick lists for anything missing, and saves them.
3. Registers the resource providers.
4. Installs the Connected Machine agent if missing.
5. Connects the machine to Arc. If it is already connected, checks that the
   tenant, subscription, resource group and region match the configured values
   and stops if they don't.
6. Checks the Arc resource: waits (up to 5 minutes) for it to report Connected
   rather than AwaitingConnection, then checks region and system-assigned
   managed identity. The `azcmagent connect` output is written to the log.
7. Checks the extension is published in the region.
8. Only when moving from another host pool: drains the machine in the old pool,
   waits for its sessions to end and removes it from the old pool. See below.
9. Gets a host pool registration token. This comes after step 8 so a long wait
   for sessions can't leave the token to expire before the install.
10. Removes any existing CloudDeviceExtension, including `-Test` variants, from
    ARM and from the local agent, and waits for ARM to confirm the delete.
11. Installs the extension and waits for `Succeeded` or `Failed`. If the local
    AVD agent was registered to another pool and still is a minute later, it
    is re-registered with the new pool's token.
12. Confirms registration: waits (up to 10 minutes) for the machine to show in
    the host pool's session hosts as `Available` and for the local agent's
    `IsRegistered` to be 1 with this pool's `HostPoolId`. Only then does the
    last line say "registered". If not, it says "registration not confirmed"
    and prints the commands to find out why. `Succeeded` on the extension alone
    only means it installed.

### Moving a host to another host pool

AVD has no "move" for a session host. Microsoft's documented route is to remove
the host from its pool and register it again with a registration token from
the new pool. The script does this when the pool chosen for the run isn't the
one the machine is registered to (`HostPoolId` under
`HKLM:\SOFTWARE\Microsoft\RDInfraAgent`) and that old pool still lists this
computer as a session host. Run the one-liner as normal and pick the new pool
(option 2 on the settings screen if the old one is saved). Then:

1. It shows the old and new pool and asks to go ahead (default No). A declined
   move changes nothing and doesn't save the new pool. An unattended run stops
   unless `-MoveHostPool` is passed; `-MoveHostPool` also skips the question.
2. In the old pool it turns drain mode on, so no new sessions land there.
3. It waits for the host's sessions to end. It never logs users off: an
   attended run lists them and checks again when you press Enter; an unattended
   run stops. Either way the host is left draining. Rerun to finish, or turn
   drain mode off in the portal to cancel.
4. It removes the session host from the old pool, then reinstalls the extension
   with the new pool's token (steps 9 to 11). Any failed lookup in the old pool
   stops the run rather than being read as "no sessions" or "not there".
5. It re-registers the AVD agent: it writes the new pool's token to
   `RegistrationToken`, sets `IsRegistered` to 0 and restarts
   `RDAgentBootLoader`, the same as the `INVALID_REGISTRATION_TOKEN` fix below.
   It gives the agent a minute first, in case the extension rebinds it.

   **The extension doesn't move the agent.** On the first real move, the agent
   still recorded the old pool 5 minutes after the extension reinstalled
   successfully. The re-registration is what moved it: the host was `Available`
   in the new pool about 20 seconds later, the old pool no longer listed it,
   and it allowed new sessions. The extension is still reinstalled first, so its
   settings in Azure carry the new pool's token rather than the old one.
   Microsoft documents no pool change for hybrid hosts. A whole move takes
   about 15 minutes, most of it the extension reinstall.

Limits:

- The new pool must be in the same subscription as the Arc machine. A move to
  another subscription or tenant needs the machine disconnected from Arc first
  (`azcmagent disconnect`); step 5 stops the run otherwise.
- `HostPoolId` survives sysprep, so a host built from an image that was once
  registered records a pool it was never in. If the recorded pool doesn't list
  this computer, or isn't in the subscription (deleted, in another one, or from
  the image), it isn't treated as a move: nothing is asked or removed, and only
  the agent is rebound (step 11). If such a pool does still list the machine,
  remove it there in the portal.
- The new pool's managed identity needs Reader on the Arc resource group, as for
  any pool. `New-AvdHybridBackEnd.ps1` grants it for the pools it builds.

### Things that will catch you out

- **One token per host pool.** Generating a new registration token invalidates
  the previous one. Any host still registering with the old token fails with
  `INVALID_REGISTRATION_TOKEN`. The script reuses the current token if it has at
  least 2 hours left, so several hosts can be onboarded in parallel.
- **`-Test` extension in the image.** If a preview `CloudDeviceExtension-Test`
  is present in the gold image, every host built from it will conflict with the
  GA extension. Step 10 removes it, but it should be removed from the image.
- **`New-AzConnectedMachineExtension` can throw `ResourceNotFound` even when the
  install worked.** The script ignores the cmdlet's error and checks the real
  state in ARM instead.
- **Host pool identity needs Reader** on the resource group holding the Arc
  machines. `New-AvdHybridBackEnd.ps1` grants it; this script does not check it yet.
- **Windows Server hosts reboot** during install if the RDSH role isn't already
  installed. Step 0 offers to install it first so the reboot happens before the
  extension goes on.
- AVD Hybrid has no power management, autoscale, Start VM on Connect or Session
  Host Configuration.

### Troubleshooting a host that doesn't appear in the pool

```powershell
azcmagent extension list
Get-ItemProperty HKLM:\SOFTWARE\Microsoft\RDInfraAgent | Select HostPoolId, IsRegistered
Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='WVD-Agent'} -MaxEvents 20 |
  Select TimeCreated, Id, Message | Format-List
```

- `IsRegistered` missing or 0 and `RegistrationToken` still set: registration
  failed. Check the WVD-Agent events.
- `INVALID_REGISTRATION_TOKEN`: write the current token in and restart the agent:

```powershell
$t = (Get-AzWvdRegistrationInfo -ResourceGroupName <HOSTPOOL_RG> -HostPoolName <HOSTPOOL_NAME>).Token
Set-ItemProperty HKLM:\SOFTWARE\Microsoft\RDInfraAgent -Name RegistrationToken -Value $t
Set-ItemProperty HKLM:\SOFTWARE\Microsoft\RDInfraAgent -Name IsRegistered -Value 0 -Type DWord
Restart-Service RDAgentBootLoader
```

- Extension logs: `C:\ProgramData\GuestConfig\extension_logs\Microsoft.AzureVirtualDesktop.CloudDeviceExtension\`

### Known gaps

- No check that the host pool's managed identity has Reader on the Arc resource
  group (planned: warn, don't fail).
- Not yet run through PSScriptAnalyzer.

### References

- [Azure Virtual Desktop Hybrid overview](https://learn.microsoft.com/azure/virtual-desktop/hybrid-overview)
- [Deploy Azure Virtual Desktop Hybrid](https://learn.microsoft.com/azure/virtual-desktop/deploy-azure-virtual-desktop-hybrid)
