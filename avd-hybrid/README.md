# AVD Hybrid session host onboarding

`Install-AvdHybridSessionHost.ps1` turns an on-premises Windows machine into an
Azure Virtual Desktop Hybrid session host. It connects the machine to Azure Arc,
then installs the `Microsoft.AzureVirtualDesktop.CloudDeviceExtension`, which
installs the AVD agent and registers the machine into a host pool.

Version: see `$ScriptVersion` in the script and [CHANGELOG.md](CHANGELOG.md).

## Usage

Run elevated on the target machine.

Run the one-liner below and answer the prompts. The script asks only for what it
doesn't already know, then shows every value and lets you change any of them
before Azure is touched.

### Settings

| Value | Required | Notes |
|---|---|---|
| `TenantId` | Yes | Entra tenant ID (GUID) |
| `SubscriptionId` | Yes | Subscription holding the Arc machines and the host pool (GUID) |
| `ArcRG` | Yes | Resource group for the Arc machine resources |
| `ArcRegion` | Yes | e.g. `uksouth`; must be a region where the extension is published |
| `HostPoolRG` | Yes | Defaults to `ArcRG` when prompted |
| `HostPoolName` | Yes | |
| `ProxyUrl` | No | Proxy for the Connected Machine agent |
| `ArcMachine` | No | Parameter only; defaults to the computer name |
| `-UseServicePrincipal` | No | Parameter only, for unattended runs. The app ID is saved; the client secret is asked for every time and never saved |

Where each value comes from, highest first:

1. Parameters.
2. `avd-hybrid.config.json` beside the script, or `-ConfigPath`. Copy
   `avd-hybrid.config.example.json` to start one.
3. The saved machine file, `C:\ArcLogs\AvdHybrid\avd-hybrid.config.json`.
4. The Arc agent, if the machine is already connected (tenant, subscription,
   resource group, region).
5. A prompt.

Whatever is used is saved to the machine file, so a rerun only needs Enter to
confirm. With the one-liner, files 2 and 3 are the same file. The folder is
restricted to Administrators and SYSTEM: the file holds tenant and subscription
IDs and resource names, which aren't secrets but aren't for ordinary users.
Real config files are git-ignored and never committed: this repository is public.

A run with no one at the console (SYSTEM, RMM, `powershell -NonInteractive`)
never prompts. It uses parameters and saved values, and stops if any required
value is missing.

### Running it

One-liner (elevated PowerShell). It downloads the script to `C:\ArcLogs\AvdHybrid\`
and runs it from there. Values can also be added as parameters after `& $p`:

```powershell
$p="$env:SystemDrive\ArcLogs\AvdHybrid\Install-AvdHybridSessionHost.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/avd-hybrid/Install-AvdHybridSessionHost.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p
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

## What it does

1. Installs the Az modules it needs (and TLS 1.2 / the NuGet provider on Windows PowerShell 5.1).
2. Signs in to Azure (device code, or service principal).
3. Registers the resource providers.
4. Installs the Connected Machine agent if missing.
5. Connects the machine to Arc. If it is already connected, checks that the
   tenant, subscription, resource group and region match the configured values
   and stops if they don't.
6. Checks the Arc resource: region and system-assigned managed identity.
7. Checks the extension is published in the region.
8. Gets a host pool registration token.
9. Removes any existing CloudDeviceExtension, including `-Test` variants, from
   ARM and from the local agent, and waits for ARM to confirm the delete.
10. Installs the extension and waits for `Succeeded` or `Failed`.

## Things that will catch you out

- **One token per host pool.** Generating a new registration token invalidates
  the previous one. Any host still registering with the old token fails with
  `INVALID_REGISTRATION_TOKEN`. The script reuses the current token if it has at
  least 2 hours left, so several hosts can be onboarded in parallel.
- **`-Test` extension in the image.** If a preview `CloudDeviceExtension-Test`
  is present in the gold image, every host built from it will conflict with the
  GA extension. Step 9 removes it, but it should be removed from the image.
- **`New-AzConnectedMachineExtension` can throw `ResourceNotFound` even when the
  install worked.** The script ignores the cmdlet's error and checks the real
  state in ARM instead.
- **Host pool identity needs Reader** on the resource group holding the Arc
  machines. The script does not check this yet.
- **Windows Server hosts reboot** during install if the RDSH role isn't already
  installed. Install RDSH first to avoid it.
- AVD Hybrid has no power management, autoscale, Start VM on Connect or Session
  Host Configuration.

## Troubleshooting a host that doesn't appear in the pool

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

## Known gaps

- No check that the host pool's managed identity has Reader on the Arc resource
  group (planned: warn, don't fail).
- Not yet run through PSScriptAnalyzer.

## References

- [Azure Virtual Desktop Hybrid overview](https://learn.microsoft.com/azure/virtual-desktop/hybrid-overview)
- [Deploy Azure Virtual Desktop Hybrid](https://learn.microsoft.com/azure/virtual-desktop/deploy-azure-virtual-desktop-hybrid)
