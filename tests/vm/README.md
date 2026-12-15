# VM tests

`Invoke-VmTest.ps1` runs one script from this repository inside a throwaway Hyper-V VM on
your own machine, collects what it wrote, and reverts the VM to a clean checkpoint. Use it
for anything that changes the machine it runs on: debloat, build prep, baselines, host setup.

The parse and lint checks are separate and run on every push in GitHub Actions; see
[`../README.md`](../README.md).

## Why on a VM, not on your laptop

These scripts change Windows, and several compile .NET code with `Add-Type`. On 14 Dec 2026
SentinelOne flagged PowerShell started by Claude Code for "embedded .NET code", killed the
process tree and rolled back its files. Running the scripts inside a VM that is reverted
after every run keeps that, and the changes themselves, off your machine. The harness only
copies the script into the VM; it is parsed and run there.

Claude Code does not run the harness until the SentinelOne team has confirmed that doing so
from Claude won't be killed and rolled back again. Until then, run it yourself.

## Build the test VM (once)

1. **Create the VM** in Hyper-V Manager: Generation 2, **name `ArcScriptTest`**, 4 GB RAM or
   more, 2+ vCPUs, 80 GB disk, connected to the *Default Switch* (internet through NAT).
   Install Windows Server 2025 (evaluation is fine). Use Windows 11 instead if you mostly
   test workstation scripts; a second VM works too (pass `-VMName`).
2. **Nested virtualisation**, only for the `hyperv-standalone` scripts. With the VM off, in
   an elevated PowerShell on your laptop:

   ```powershell
   Set-VMProcessor -VMName ArcScriptTest -ExposeVirtualizationExtensions $true
   ```

3. **Inside the VM:** set a local administrator password, install Windows updates, and
   leave it in a workgroup (no domain join). Install nothing else.
4. **SentinelOne:** don't install the agent in the VM, or agree an exclusion for it with the
   SentinelOne team. Otherwise the agent inside the VM may kill the scripts under test.
5. **Take the clean checkpoint**, with the VM shut down:

   ```powershell
   Checkpoint-VM -Name ArcScriptTest -SnapshotName clean
   ```

   Every run reverts to this. To refresh it later (new updates), revert, update, shut down,
   remove the old `clean` checkpoint and take it again.
6. **Save the VM's admin credential** for the harness, in your own PowerShell. Type the
   password at the prompt yourself; it is encrypted for your Windows account only and kept
   outside the repository. Use the local admin account you actually sign in with: on
   Windows 11 the built-in `Administrator` is disabled, so use the account made at setup
   (Server's `Administrator` is fine).

   ```powershell
   New-Item -ItemType Directory -Force "$env:LOCALAPPDATA\ArcVmTest" | Out-Null
   Get-Credential -UserName '<local admin>' -Message 'ArcScriptTest local admin' |
       Export-Clixml "$env:LOCALAPPDATA\ArcVmTest\ArcScriptTest.cred.xml"
   ```

## Run a test

From an elevated Windows PowerShell, at the root of the repository:

```powershell
.\tests\vm\Invoke-VmTest.ps1 -Script windows-debloat\Debloat-Windows.ps1
```

```powershell
.\tests\vm\Invoke-VmTest.ps1 -Script windows-build\Prep-Windows.ps1 -Arguments @{ Target = 'Server'; Mode = 'Check' }
```

Results go to `tests\vm\results\<time>-<script>\` (git-ignored):

- `summary.json`: script, arguments, start and end times, outcome and exit code
- `transcript.txt`: everything the script printed
- `ArcLogs\`: the script's own logs from `C:\ArcLogs` in the VM

Options: `-VMName`, `-Checkpoint`, `-LoginFile` (another saved login), `-TimeoutMinutes` (default 60), `-Attended`, and `-KeepVm` to leave the
VM running afterwards so you can look around in VMConnect; revert it yourself when done.

## What it can and can't test

- **Prompts:** PowerShell Direct can't answer prompts. Pass the parameters that make a
  script run unattended, or use `-Attended`: the harness prepares the VM, opens VMConnect
  and shows the command to run there; you answer the prompts, press Enter in the harness,
  and it collects `C:\ArcLogs` and reverts the VM. For example, a Windows 11 build:

  ```powershell
  .\tests\vm\Invoke-VmTest.ps1 -VMName ArcScriptTestW11 -Script windows-build\Prep-Windows.ps1 -Arguments @{ Target = 'W11'; Mode = 'InPlace'; CommonApps = 'No' } -Attended
  ```
- **Restarts:** if the script restarts the VM, the harness waits for it to come back and
  collects the logs. It doesn't follow later phases that run after the restart.
- **Sysprep:** `Prep-Windows.ps1` Gold and Sysprep runs end by generalising the VM, after
  which PowerShell Direct can't sign in again, so the harness can't collect the transcript.
  Use it for Check, Apply and InPlace runs; test sysprep endings with `-Attended -KeepVm`.
- **Out of reach in a standalone VM:** `avd-hybrid` needs a real Azure host pool and an
  attended sign-in; `hyperv-cluster` needs HPE hardware and a cluster; the `windows-build`
  domain join needs AD; HPE SPP/iLO steps in `hyperv-standalone` need real ProLiant hardware.
- **Results may hold machine detail** (names, IPs). They are git-ignored; this repository
  is public, so never commit them.
