# Windows build standard

Arc's standard Windows build, as one PowerShell script: `Prep-Windows.ps1` (from 2.0; it replaces the v1.x scripts `Prep-W11.ps1`, `Prep-WS2025-RDSH.ps1`, `Prep-WS2025-Server.ps1` and `Prep-Lite.ps1`). Every build ends with the same security baseline. It asks two questions, then lists what the run will do and asks "Go ahead?" before changing anything.

| 1 of 2: what is it? (`-Target`) | |
| --- | --- |
| `W11` | Windows 11: a virtual desktop (VDI) or a physical PC or laptop |
| `RDSH` | Windows Server 2025 RD Session Host |
| `Server` | Windows Server 2025, any other role (file, application, print, FSLogix profile share) |
| `Existing` | A machine **already in service** (W11, RDSH or Server): check against the security baseline, apply on request, never reboots |

| 2 of 2: how is it used? (`-Mode`) | |
| --- | --- |
| `Gold` | Turn a fresh install into a sysprep-ready template, then clone it. Each clone renames itself and joins the domain on first boot. See [Gold image: run order](#gold-image-run-order) |
| `InPlace` | Build this fresh machine and put it straight into service, with no sysprep: optional static IP, then its final name and domain join at the end of the build. See [In-place deploy](#in-place-deploy-no-sysprep) |
| `Desktop` | W11 only: in place on a physical PC or laptop, without the VDI-only steps |
| `Base`, then `Sysprep` | A template that's customised and signed off (customer apps, UAT) before sysprep. See [Customise, then sysprep](#customise-then-sysprep-base-then-sysprep) |
| `Check`, then `Apply` | Existing machines only. See [Existing machines](#existing-machines) |

Add both to the end of the one-liner to skip the questions, for example `-Target RDSH -Mode Base`. Other switches: `-AdminName XXXAdmin` (the standing admin's name), `-CommonApps Yes|No` (7-Zip and SumatraPDF), `-InstallLanguagePack` (en-GB menus).

New to the script? The engineer guide, [`docs/GoldImage-Confluence-Guide.md`](docs/GoldImage-Confluence-Guide.md), starts with a short step-by-step quick start for each job, and "What's new in 2.0" maps the v1.x scripts and switches to the new ones.

Builds run on a fresh install, in an elevated PowerShell session, in **two stages**. **Stage 1** asks its questions, installs the standard app set, debloats, applies the security baseline and tunes performance, then **reboots itself**. **Stage 2** starts on its own after an automatic sign-in and finishes off: for a gold image it **asks before running sysprep /generalize**; in place it sets the static IP, renames the machine and joins the domain. 7-Zip and SumatraPDF come from winget (optional: default yes on W11 and RDSH, no on Server; skipped with a warning if winget isn't there); Office, Teams, the WebRTC redirector and FSLogix come from Microsoft's evergreen links.

Every run also writes **ticket notes**, a short plain-text summary of what it did, skipped or warned about, to `C:\ArcLogs\WindowsBuild\TicketNotes.txt` and prints them at the end for the Autotask ticket. On a template the file is deleted when sysprep starts, so copy the notes at the sysprep prompt.

The full step list, by target and mode, is in the script's header: `Get-Help .\Prep-Windows.ps1 -Full`.

See `CHANGELOG.md` for version history. The engineer guide (Confluence source, "Windows build standard: gold image or in place" in the Data Center space) is `docs/GoldImage-Confluence-Guide.md`.

## Branching & releases

The download one-liners below are **live**: whatever sits on the branch they point at is what runs on a template. So the repo uses two branches:

- **`main` — production.** The one-liners here and in each script header fetch from `.../main/...`; `main` is what operators build from. Only validated releases land here, and it is **branch-protected** — changes arrive by pull request, not direct push.
- **`develop` — work in progress.** On `develop` the same one-liners point at `.../develop/...` and `$ScriptVersion` carries a `-dev` suffix (e.g. `2.1.0-dev`), so a dev build's start-up banner is obviously not production. Do all WIP here (or on short-lived feature branches off it).

**Cutting a release:** `develop` also carries other tools' unreleased work, so cut a release branch from `main`, take `windows-build/` from `develop` with `git checkout --no-overlay develop -- windows-build` (plain `git checkout develop -- windows-build` keeps files deleted on `develop`, such as the v1.x scripts at 2.0), and land it on `main` by PR. As part of the cut, revert the one-liner URLs to `/main/`, drop the `-dev` suffix from `$ScriptVersion` (e.g. `2.1.0-dev` → `2.1`), move `CHANGELOG` `[Unreleased]` → `[vX.Y] - <date>`, and tag `vX.Y`.

## Gold image: run order

This section is the gold-image path; for a single machine, see [In-place deploy](#in-place-deploy-no-sysprep).

**Before you start:** begin from a fresh Windows install on the template VM (Server templates: Desktop Experience, not Server Core), signed in as a local admin, not a domain account. The built-in Administrator is fine (all a fresh Server install has). The script asks for the standing admin account's name: Enter takes the default (the named local admin you're signed in as, otherwise `arc_local_admin`), or type a per-customer name such as XXXAdmin. It creates the account (or resets an existing one's password), disables the built-in Administrator, and stage 2 signs in as that account. Use a password unique to the customer, stored in IT Glue. Snapshot/checkpoint the VM first so a failed step is cheap to retry.

1. **Download then run** the script on the template VM (elevated) — do *not* pipe it with `irm | iex`, because the auto-reboot needs a script file on disk to resume from. Paste as a **single line** (multi-line paste breaks in the console); it saves the script next to the logs and runs it. The commands have no quote marks on purpose: a VM console that types pasted text (Hyper-V's Type clipboard text) can turn `'` and `"` into `#` and `~`, leaving PowerShell at a `>>` prompt:

   ```powershell
   [Net.ServicePointManager]::SecurityProtocol=3072; $p=Join-Path $env:SystemDrive ArcLogs\WindowsBuild\Prep-Windows.ps1; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-Windows.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p
   ```
   Answer the target (1-3) and **G**, read the plan and go ahead. It then asks for the **standing admin's name and password** (unique to the customer and stored in IT Glue: LAPS rotates it after deployment, but you need it for console access until then), whether clones should **join a domain** (domain, OU and join account; the OU is checked against AD before it's baked in), a **computer-name prefix** (up to 8 characters; each clone gets a random 6-character suffix at its own first boot; or `?` for specific names, typed at each clone's console at its first boot), and 7-Zip/SumatraPDF. **Stage 1** installs/configures/writes the answer file, sets a temporary one-shot auto-logon, then reboots automatically. The VM **auto-logs-in** and **stage 2** resumes by itself (via a one-time elevated scheduled task): installs the Remote Desktop WebRTC redirector (W11/RDSH - it can't install until after the reboot), removes the built-in Administrator's profile and `defaultuser0`, re-sweeps appx, checks BitLocker, warns about any SentinelOne/Sophos/Datto RMM agent, shows the ticket notes, and **prompts yes/no before syspreping**. Each stage is logged to `C:\ArcLogs\WindowsBuild\`. If a step fails, the script stops, closes the log and shows the error; fix the cause and run it again (work already done is skipped). Optional steps such as the winget apps and the WebRTC redirector warn and carry on instead. If stage 2 doesn't start, run the saved script with `-Resume`.

2. **On RDSH/Server**, stage 2 pauses at a reminder that Defender was removed and **SentinelOne is deployed from Datto RMM on each clone** (never in the template), and — on RDSH — to verify Office/Teams, before you answer yes. The prompt waits, so do those in another window first. RDS licensing mode/server is **not** set by the script: set it by GPO on the clones, or uncomment the registry block in the script's session-host tweaks section.

3. **Validate the answer file in WSIM** (below) any time before the stage-2 sysprep prompt.

4. Answer **yes** at the stage-2 prompt to generalize + shut down, then clone. On first boot of a clone confirm:
   - OOBE is fully skipped (boots straight to sign-in).
   - The rename/domain-join fired — check `C:\Windows\Temp\ArcDomainJoin.log` on the clone.
   - No leftover `DefaultPassword` under `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon`.

## In-place deploy (no sysprep)

Answer **I** to the second question, or add `-Mode InPlace` (with `-Target`). The starting point is the same as for a gold image: a fresh Windows install. For a machine that's already in use, use `-Target Existing` below. W11 in place is the VDI build, for virtual desktops.

**W11 on a physical PC or laptop:** answer **D** (desktop), or `-Target W11 -Mode Desktop`. It's in place, but without the VDI-only steps: Office uses normal activation instead of shared computer licensing, Teams isn't marked as VDI, FSLogix and the WebRTC redirector are skipped, Remote Desktop is left off, and the tuning keeps only the privacy/telemetry tasks. BitLocker is left for Intune or GPO to turn on and back up; stage 2 reports whether C: is encrypted.

In place, the script:

- **does the same** admin setup, installs, Defender removal (RDSH/Server), hardening and performance tuning, with the same two-stage auto-reboot;
- **skips** the unprovisioned-appx sweep, the BitLocker decrypt and device-encryption block, the `unattend.xml` answer file and sysprep;
- **asks for the machine's full computer name** (blank keeps the current one) instead of a clone prefix, the same optional domain join (OU checked against AD), and an optional **static IPv4** (the adapter's current settings are the defaults; the last number of an IP or gateway can be typed on its own; the gateway's subnet and an address already in use are checked).

The name, join and IP details are saved for stage 2 in `C:\ArcLogs\WindowsBuild\BuildState.clixml`, with the join password DPAPI-encrypted to the machine and the file locked to Administrators and SYSTEM. Stage 2 installs the WebRTC redirector (W11/RDSH) and shows the reminders (SentinelOne from Datto RMM on RDSH/Server, verify Office/Teams on W11/RDSH). It then sets the static IP (back to DHCP if Windows refuses it), renames the machine and joins the domain in one step (`Add-Computer -NewName`), deletes the settings file, and asks before the final reboot. The join runs at the end of stage 2 rather than in stage 1 because a domain join before the reboot would break the automatic logon into stage 2. If the join fails, the script warns, still renames the machine, and leaves the join for you to do by hand.

## Customise, then sysprep (Base then Sysprep)

For a template that has to be customised, tested and signed off before it's sysprepped, split the gold-image build in two. Every build target has both modes.

1. **[B] base install** (`-Mode Base`, or answer B): on a fresh install, the full build and baseline, without the sysprep-only parts: no domain or naming questions, appx sweep, BitLocker decrypt, answer file or sysprep. It reboots into stage 2 as usual, then stops and leaves a marker (`BaseInstall.complete`, with the admin account's name) that [S] looks for. On W11 it blocks automatic device encryption, so C: isn't encrypted while you work on it.
2. **Customise and UAT.** Install the customer's apps and test. If UAT needs domain users, join the VM for UAT, then leave the domain and reboot before step 3, and delete its computer account in AD afterwards. Don't install agents with their own identity (SentinelOne, Sophos, Datto RMM, backup): they go on each clone.
3. **[S] sysprep prep** (`-Mode Sysprep`, or answer S): one stage, no reboot. Run the saved script on the customised VM:

   ```powershell
   Set-ExecutionPolicy Bypass -Scope Process -Force; & (Join-Path $env:SystemDrive ArcLogs\WindowsBuild\Prep-Windows.ps1) -Target RDSH -Mode Sysprep
   ```

   After "Go ahead?", and before changing anything, it checks for a completed [B] run, domain membership, a pending reboot, SentinelOne, Sophos or the Datto RMM agent, and (RDSH) the RD Session Host role, and asks before carrying on if any is found. It lists user profiles left by UAT and offers to delete them. Then it asks for the admin account (Enter keeps the one [B] created) and its password again (it goes into the answer file) and the domain and naming questions, sweeps appx, decrypts BitLocker, writes the answer file and gives the usual sysprep prompt, with the ticket notes to copy first.

Clones from a [B] then [S] template behave exactly like gold-image clones.

## Existing machines

`-Target Existing` brings a machine that's **already in service** up to the same security baseline, without rebuilding it. It covers W11 (PCs and virtual desktops), RDSH and Server, and detects which. Check is read-only:

```powershell
[Net.ServicePointManager]::SecurityProtocol=3072; $p=Join-Path $env:SystemDrive ArcLogs\WindowsBuild\Prep-Windows.ps1; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-Windows.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p -Target Existing -Mode Check
```

When the change is approved, run the saved copy with Apply:

```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force; & (Join-Path $env:SystemDrive ArcLogs\WindowsBuild\Prep-Windows.ps1) -Target Existing -Mode Apply
```

It asks once for the live-safe items, once for the items that wait for a reboot, and once per risk group (firewall, UAC, NTLM, TLS, SMB signing, SMBv1, Remote Desktop security, lockout), with the risk stated. Every question defaults to No.

- **Never** reboots, signs in by itself, installs anything, or changes accounts, the computer name, domain membership, apps, BitLocker or whether Remote Desktop is on.
- **Defender:** stays on W11. On RDSH and Server it's removed only once SentinelOne or Sophos is installed and running.
- **W11 apps:** consumer app removal stays with the Windows debloat script.
- **Refuses** domain controllers, Hyper-V hosts (use `hyperv-standalone/ArcHyperVHost-Lite.ps1`) and cluster nodes.
- **Policy wins:** on a domain-joined or Intune-enrolled machine, run `gpupdate /target:computer /force` after Apply and Check again; anything still listed is set by policy.

## Validating the answer file in WSIM before sysprep

**Why.** The `unattend.xml` the script generates is parsed by Windows Setup at first boot. If it contains a setting that isn't in the target build's schema, OOBE fails with:

> Windows could not parse or process unattend answer file [C:\WINDOWS\Panther\unattend.xml] for pass [oobeSystem]. A component or setting specified in the answer file does not exist.

The parser reports **only the first** offending element, so fixing one and re-syspreping can just surface the next. Windows System Image Manager (WSIM) validates the *whole* file against a catalog built from the actual image, listing every problem at once — a 30-second desk-check instead of a multi-cycle guessing game. (This is how the deprecated `SkipUserOOBE`/`SkipMachineOOBE` and `EnableFirstLogonAnimation` elements were found and removed — see CHANGELOG `[v1.4]`.)

### One-time setup

1. Install the **Windows ADK** and select only **Deployment Tools** (installs WSIM). The other ADK features aren't needed for this.

2. Get the `install.wim` for the **exact Windows build and edition** your image uses (from the mounted ISO, under `\sources\`). WSIM must be able to **write** a catalog next to it, and a mounted ISO is read-only — so copy the wim to a writable local folder first:
   ```powershell
   mkdir C:\wim
   copy D:\sources\install.wim C:\wim\
   ```
   > If the ISO ships `install.esd` instead of `install.wim`, export it to WIM first:
   > ```powershell
   > dism /Get-WimInfo /WimFile:D:\sources\install.esd
   > dism /Export-Image /SourceImageFile:D:\sources\install.esd /SourceIndex:<n> /DestinationImageFile:C:\wim\install.wim /Compress:max /CheckIntegrity
   > ```

3. In WSIM: **File ▸ Select Windows Image** → `C:\wim\install.wim`. Pick the **edition your image uses** (e.g. Pro / Enterprise), and let it build the catalog (a few minutes). Run the **amd64** WSIM against an amd64 image.

> The catalog is **per-build and per-edition** — regenerate it whenever you move to a new ISO/build.

### Each time

1. Copy the generated answer file off the template VM (before or instead of syspreping) — it lives at `C:\Windows\Panther\unattend.xml`.
2. WSIM: **File ▸ Open Answer File** → select it. If prompted to associate it with the open image/catalog, click **Yes** — that binds it to the build's schema.
3. **Tools ▸ Validate Answer File**. Read the **Messages** pane.

### Interpreting the results

| Message | Tab | Meaning | Action |
| --- | --- | --- | --- |
| `The specified setting <X> does not exist` | Validation | `<X>` isn't in this build's catalog — **this will fail OOBE parsing.** | Remove `<X>` (or move it to a pass where it's valid), re-version, push. |
| `Setting <X> is deprecated in the Windows image` | Validation | Still in the catalog and still honoured at boot — noise, not a failure. | Safe to leave. |
| `Cannot find Windows image information in answer file` | XML | The file has no embedded image/servicing metadata. Expected for a sysprep `oobeSystem` answer file — that block is only for full-OS-install (WDS/setup-from-media) files. | Ignore. |

A clean result for these scripts is **zero "does not exist" errors** — the `NetworkLocation` deprecation warning and the "Cannot find Windows image information" note are both expected and harmless.

> WSIM validates **schema** (does the setting exist / belong in this pass), not **apply-time behaviour**. It will not catch things like re-declaring the built-in `Administrator` account (SID-500), which can only misbehave at first logon. Still eyeball the first boot.
