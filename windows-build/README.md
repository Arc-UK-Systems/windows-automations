# Windows build standard

Arc's standard Windows build, as PowerShell scripts. Every build ends with the same security baseline. There are three ways to use them:

- **Gold image:** turn a fresh install into a sysprep-ready template, then clone it. Each clone renames itself and joins the domain on first boot. See [Gold image: run order](#gold-image-run-order). If the template has to be customised and signed off first (customer apps, UAT), split it into a base install and a later sysprep prep: see [Customise, then sysprep](#customise-then-sysprep-b-then-s).
- **In place:** build one fresh machine and put it straight into service, with no sysprep. It gets its final name and domain join at the end of the build. On W11 there's also a **desktop** mode for physical PCs and laptops, without the VDI-only steps. See [In-place deploy](#in-place-deploy-no-sysprep).
- **Already in service:** check a live machine against the security baseline and apply what's missing on request, without rebuilding or rebooting it. See [Existing machines](#existing-machines-lite).

New to the scripts? The engineer guide, [`docs/GoldImage-Confluence-Guide.md`](docs/GoldImage-Confluence-Guide.md), starts with a short step-by-step quick start for each of these jobs.

| Script | For |
| --- | --- |
| `Prep-W11.ps1` | Windows 11: VDI desktops (gold image or in place), or a physical PC or laptop (desktop mode) |
| `Prep-WS2025-RDSH.ps1` | Windows Server 2025 RD Session Hosts (gold image or in place) |
| `Prep-WS2025-Server.ps1` | Windows Server 2025 member, application and file servers (gold image or in place) |
| `Prep-Lite.ps1` | Machines **already in service** (W11, RDSH or Server): check against the security baseline, apply on request, never reboots |

The three build scripts run on a fresh install, in an elevated PowerShell session, in **two stages**. **Stage 1** asks its questions, installs the standard app set, debloats, applies the security baseline and tunes performance, then **reboots itself**. **Stage 2** starts on its own after an automatic sign-in and finishes off: for a gold image it **asks before running sysprep /generalize**; in place it renames the machine and joins the domain. 7-Zip and SumatraPDF come from winget (skipped with a warning if winget isn't on the image); Office, Teams, the WebRTC redirector and FSLogix come from Microsoft's evergreen links.

7-Zip and SumatraPDF are optional: the build scripts ask at the start (default yes on W11 and RDSH, no on Server), or add `-CommonApps Yes` / `-CommonApps No`.

Every run also writes **ticket notes**, a short plain-text summary of what it did, skipped or warned about, to `C:\ArcLogs\GoldImagePrep\TicketNotes.txt` and prints them at the end for the Autotask ticket. On a template the file is deleted when sysprep starts, so copy the notes at the sysprep prompt.

Each script's full step list, in run order, is in its header: `Get-Help .\Prep-W11.ps1 -Full` (from v1.8; earlier versions' help block wasn't picked up by `Get-Help`, so read the top of the file instead).

See `CHANGELOG.md` for version history. The engineer guide (Confluence source, "Windows build standard: gold image or in place" in the Data Center space) is `docs/GoldImage-Confluence-Guide.md`.

## Branching & releases

The download one-liners below are **live**: whatever sits on the branch they point at is what runs on a template. So the repo uses two branches:

- **`main` — production.** The one-liners here and in each script header fetch from `.../main/...`; `main` is what operators build from. Only validated releases land here, and it is **branch-protected** — changes arrive by pull request, not direct push.
- **`develop` — work in progress.** On `develop` the same one-liners point at `.../develop/...` and `$ScriptVersion` carries a `-dev` suffix (e.g. `1.8.0-dev`), so a dev build's start-up banner is obviously not production. Do all WIP here (or on short-lived feature branches off it).

**Cutting a release:** `develop` also carries other tools' unreleased work, so cut a release branch from `main`, take `windows-build/` from `develop` (`git checkout develop -- windows-build`), and land it on `main` by PR. As part of the cut, revert the one-liner URLs to `/main/`, drop the `-dev` suffix from `$ScriptVersion` (e.g. `1.8.0-dev` → `1.8`), move `CHANGELOG` `[Unreleased]` → `[vX.Y] - <date>`, and tag `vX.Y`. All four scripts share one version — bump in lockstep.

## Gold image: run order

All three build scripts use the same **two-stage, download-then-run** flow. This section is the gold-image path; for a single machine, see [In-place deploy](#in-place-deploy-no-sysprep).

**Before you start:** begin from a fresh Windows install on the template VM (Server templates: Desktop Experience, not Server Core) and sign in as the local admin account the image should keep (e.g. XXXAdmin), **not** the built-in Administrator and not a domain account. The script adopts that account as the standing admin and disables the built-in Administrator; run as anyone else, it skips the account step. From v1.9 you can also run it as the built-in Administrator (all a fresh Server install has): it then asks for the admin account's name and creates it, and stage 2 signs in as that account. Use a password unique to the customer, stored in IT Glue. Snapshot/checkpoint the VM first so a failed step is cheap to retry.

1. **Download then run** the prep script on the template VM (elevated) — do *not* pipe it with `irm | iex`, because the auto-reboot needs a script file on disk to resume from. Paste as a **single line** (multi-line paste breaks in the console); it saves the script next to the logs and runs it. Swap the filename for the template you're building:

   | Template | Script |
   |---|---|
   | W11 VDI | `Prep-W11.ps1` |
   | WS2025 RDSH | `Prep-WS2025-RDSH.ps1` |
   | WS2025 Server | `Prep-WS2025-Server.ps1` |

   ```powershell
   $p="$env:SystemDrive\ArcLogs\GoldImagePrep\Prep-W11.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-W11.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p
   ```
   At the start it asks for the **standing-admin password** (unique to the customer and stored in IT Glue: LAPS rotates it after deployment, but you need it for console access until then), whether clones should **join a domain** (domain, OU and join account; the OU is checked against AD before it's baked in), and a **computer-name prefix** (up to 8 characters; each clone gets a random 6-character suffix at its own first boot; or `?` for specific names, typed at each clone's console at its first boot). **Stage 1** installs/configures/writes the answer file, sets a temporary one-shot auto-logon, then reboots automatically. The VM **auto-logs-in** and **stage 2** resumes by itself (via a one-time elevated scheduled task): installs the Remote Desktop WebRTC redirector (W11/RDSH - it can't install until after the reboot), re-sweeps appx, checks BitLocker, and **prompts yes/no before syspreping**. Each stage is logged to `C:\ArcLogs\GoldImagePrep\`. If a step fails, the script stops, closes the log and shows the error; fix the cause and run it again (work already done is skipped). Optional steps such as the winget apps and the WebRTC redirector warn and carry on instead.

2. **On RDSH/Server**, stage 2 pauses at a reminder to **install/enrol Sentinel** (Defender is removed on those templates) and — on RDSH — verify Office/Teams, before you answer yes. The prompt waits, so do those in another window first. RDS licensing mode/server is **not** set by the RDSH script: set it by GPO on the clones, or uncomment the registry block in the script's session-host tweaks section.

3. **Validate the answer file in WSIM** (below) any time before the stage-2 sysprep prompt.

4. Answer **yes** at the stage-2 prompt to generalize + shut down, then clone. On first boot of a clone confirm:
   - OOBE is fully skipped (boots straight to sign-in).
   - The rename/domain-join fired — check `C:\Windows\Temp\ArcDomainJoin.log` on the clone.
   - No leftover `DefaultPassword` under `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon`.

## In-place deploy (no sysprep)

From v1.8, each script can build **this** machine for service instead of making a template. The first question at the start of stage 1 is the build mode: **G** gold image (the default) or **I** in place. To skip the question, add `-InPlace` to the end of the one-liner (`... & $p -InPlace`).

The starting point is the same as for a gold image: a fresh Windows install, with you signed in as the local admin to keep. For a machine that's already in use, use the Lite script below. W11 in place is still the VDI build, for virtual desktops.

**W11 on a physical PC or laptop:** answer **D** (desktop) to the build-mode question, or add `-Desktop`. It's in place, but without the VDI-only steps: Office uses normal activation instead of shared computer licensing, Teams isn't marked as VDI, FSLogix and the WebRTC redirector are skipped, Remote Desktop is left off, and the tuning keeps only the privacy/telemetry tasks. BitLocker is left for Intune or GPO to turn on and back up; stage 2 reports whether C: is encrypted.

In place, the script:

- **does the same** admin setup, installs, Defender removal (RDSH/Server), hardening and performance tuning, with the same two-stage auto-reboot;
- **skips** the unprovisioned-appx sweep, the BitLocker decrypt and device-encryption block, the `unattend.xml` answer file and sysprep;
- **asks for the machine's full computer name** (blank keeps the current one) instead of a clone prefix, plus the same optional domain join (OU checked against AD).

The name and join details are saved for stage 2 in `C:\ArcLogs\GoldImagePrep\InPlaceDeploy.clixml`, with the join password DPAPI-encrypted to the machine and the file locked to Administrators and SYSTEM. Stage 2 installs the WebRTC redirector (W11/RDSH) and shows the reminders (enrol Sentinel on RDSH/Server, verify Office/Teams on W11/RDSH). It then renames the machine and joins the domain in one step (`Add-Computer -NewName`), deletes the settings file, and asks before the final reboot. The join runs at the end of stage 2 rather than in stage 1 because a domain join before the reboot would break the automatic logon into stage 2. If the join fails, the script warns, still renames the machine, and leaves the join for you to do by hand. If stage 2 doesn't start by itself, run the saved script with `-Resume -InPlace`.

## Customise, then sysprep ([B] then [S])

From v1.9. For a template that has to be customised, tested and signed off before it's sysprepped, split the gold-image build in two. All three build scripts have both modes.

1. **[B] base install** (`-BaseInstall`, or answer B): on a fresh install, the full build and baseline, without the sysprep-only parts: no domain or naming questions, appx sweep, BitLocker decrypt, answer file or sysprep. It reboots into stage 2 as usual, then stops and leaves a marker that [S] looks for. On W11 it blocks automatic device encryption, so C: isn't encrypted while you work on it.
2. **Customise and UAT.** Install the customer's apps and test. If UAT needs domain users, join the VM for UAT, then leave the domain and reboot before step 3, and delete its computer account in AD afterwards. Don't install agents with their own identity (Sentinel, Sophos, Datto RMM, backup): they go on each clone.
3. **[S] sysprep prep** (`-SysprepOnly`, or answer S): one stage, no reboot. Run the saved script on the customised VM:

   ```powershell
   Set-ExecutionPolicy Bypass -Scope Process -Force; & "$env:SystemDrive\ArcLogs\GoldImagePrep\Prep-WS2025-RDSH.ps1" -SysprepOnly
   ```

   Before changing anything it checks for a completed [B] run, domain membership, a pending reboot, SentinelOne, Sophos or the Datto RMM agent, and (RDSH) the RD Session Host role, and asks before carrying on if any is found. It lists user profiles left by UAT and offers to delete them. Then it asks for the admin password again (it goes into the answer file) and the domain and naming questions, sweeps appx, decrypts BitLocker, writes the answer file and gives the usual sysprep prompt, with the ticket notes to copy first.

Clones from a [B] then [S] template behave exactly like gold-image clones.

## Existing machines (Lite)

`Prep-Lite.ps1` brings a machine that's **already in service** up to the same security baseline, without rebuilding it. One script for W11 (PCs and virtual desktops), RDSH and Server; it detects which. Check is read-only:

```powershell
[Net.ServicePointManager]::SecurityProtocol='Tls12'; $p="$env:SystemDrive\ArcLogs\WindowsStandard\Prep-Lite.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-Lite.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p -Phase Check
```

When the change is approved, run the saved copy with `-Phase Apply`. It asks once for the live-safe items, once for the items that wait for a reboot, and once per risk group (firewall, UAC, NTLM, TLS, SMB signing, SMBv1, Remote Desktop security, lockout), with the risk stated. Every question defaults to No.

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
