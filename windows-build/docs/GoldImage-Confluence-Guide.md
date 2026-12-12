# Windows build standard: gold image or in place.

> **What this guide covers**
>
> Three PowerShell scripts apply Arc's standard build to a fresh Windows install: Windows 11 VDI desktops, Windows Server 2025 RD Session Hosts (RDSH) and general Windows Server 2025 servers. Each can make a sysprep-ready template for cloning (gold image) or, from v1.8, build a single machine in place.
>
> → **Two stages, mostly hands-free:** stage 1 installs and configures, then reboots and signs back in by itself. Stage 2 finishes off and asks before it runs sysprep.
>
> → **Clones set themselves up:** on first boot each clone skips the Windows setup screens, renames itself with your prefix and a random suffix, and joins the domain if you asked it to.
>
> → **A few questions at the start:** the standing admin password, whether clones join a domain, and a computer name prefix. After that, stage 1 runs to the end without stopping.
>
> → **Or build one machine in place (from v1.8):** the same build on a single machine that goes straight into service, with no sysprep and no cloning. It gets its final name and domain join at the end of stage 2.
>
> → **The build scripts are for fresh installs only:** the server scripts remove Defender and every script changes security settings, so never run one on a machine already in service.
>
> → **For a machine already in service (from v1.8):** a separate Lite script checks it against the same security baseline and applies what's missing only when you say so, without rebuilding it or rebooting. See "Existing machines: the Lite check".

> **Status:** version 1.9 on the main branch, released 12 December 2026. Tested on Hyper-V lab VMs for all three build scripts: gold image, in place, base install and sysprep prep, and the script creating the admin account; on RDSH a real sysprep and cloned first boot after sysprep prep. Desktop mode and the Lite check were tested at v1.8. Not yet tested: a real customer build with base install and sysprep prep, typing a name at a clone's first boot, an in-place join to a real domain, desktop mode on a physical PC or laptop, the Lite check on older or domain-joined servers and Intune-managed PCs, and VMware. Check those on first use and report anything unexpected to the script owner.

> **New names in v1.8:** the scripts moved from the `gold-image/` folder to `windows-build/`, and `Prep-W11-VDI-GoldenImage.ps1` became `Prep-W11.ps1`, `Prep-WS2025-RDSH-Template.ps1` became `Prep-WS2025-RDSH.ps1`, and `Prep-WS2025-Server-Template.ps1` became `Prep-WS2025-Server.ps1`. A one-liner saved before v1.8 no longer works: use the ones on this page.

## Quick start

Pick the job, follow the steps, and read the linked section only if something's unclear. Every password you set goes in IT Glue.

### Make a gold image to clone

1. Install Windows on the VM. For Server, choose Desktop Experience. Don't join a domain. Take a checkpoint or snapshot.
2. Sign in as the admin account to keep, for example XXXAdmin. On a fresh Server install you can stay signed in as the built-in Administrator: the script creates the admin account for you.
3. Open PowerShell as Administrator and paste the one-liner for your template from "Running it".
4. Press Enter for G, gold image.
5. Answer the questions: the admin password, whether clones join a domain (with the domain details), a name prefix such as XXX-VDI (or ? to type each clone's name yourself), and 7-Zip and SumatraPDF.
6. Wait. Stage 1 reboots by itself and stage 2 starts on its own.
7. In stage 2: check that Office and Teams open (W11 and RDSH), copy the ticket notes into the Autotask ticket, then answer y to sysprep. The VM shuts down.
8. Clone it. On each RDSH or Server clone, deploy SentinelOne from Datto RMM.

### Build one machine in place

1. Start the same way: fresh install, sign in as the admin account (or the built-in Administrator on Server), take a checkpoint, paste the one-liner.
2. Answer I, in place. For a W11 physical PC or laptop, answer D, desktop.
3. Answer the questions: the admin password, whether to join a domain (with the details), and the machine's full name, for example XXX-RDS01.
4. Wait for stage 2. Deploy SentinelOne from Datto RMM (RDSH and Server) and check that Office and Teams open (W11 and RDSH).
5. Copy the ticket notes, then answer Y to reboot. The machine comes back renamed and joined. If stage 2 said the join failed, join it by hand.

More in "Deploying one machine in place".

### Customise a template, then sysprep

1. Start as for a gold image, but answer B, base install.
2. Wait. It reboots, then stage 2 stops with "Base install complete".
3. Install the customer's apps, run UAT and get sign-off. Don't install SentinelOne, Sophos, the Datto RMM agent or a backup agent. If you joined a domain for UAT, leave it and reboot.
4. Run the saved script with `-SysprepOnly` (the command is in "Customising a template before sysprep").
5. Answer the password, domain and naming questions. If a check warns, answer n, fix it and run again. Delete the UAT profiles when it offers.
6. Copy the ticket notes, answer y to sysprep, then clone as for a gold image.

### Check a machine already in service

1. Paste the Lite one-liner from "Existing machines: the Lite check". It only checks and changes nothing.
2. Agree any changes with the customer, especially the items marked Ask.
3. Run the saved script with `-Phase Apply` and answer each question. It never reboots: if it lists At reboot items, plan a reboot.

## Which script

| Template | Script | Use for |
|---|---|---|
| W11 VDI | `Prep-W11.ps1` | Windows 11 virtual desktops |
| WS2025 RDSH | `Prep-WS2025-RDSH.ps1` | Windows Server 2025 multi-user session hosts |
| WS2025 Server | `Prep-WS2025-Server.ps1` | Windows Server 2025 member, application and file servers. No Office, Teams or FSLogix |
| Existing machine | `Prep-Lite.ps1` | A W11 PC or virtual desktop, RDSH or server already in service (from v1.8) |

## Scope

| Item | Supported |
|---|---|
| Operating system | Windows 11 (lab-tested on 25H2 Enterprise). Windows Server 2025 Standard or Datacenter with Desktop Experience; not Server Core |
| Platform | VMware or Hyper-V, detected automatically. VMware Tools is installed or updated on VMware only |
| Run by | An engineer at the VM console. Not for Datto RMM: it asks questions and reboots part-way through |
| Needs | An elevated PowerShell session, internet access, and being signed in as the local admin account the image should keep |
| Time | In the lab, stage 1 took about 2 minutes for Server, 12 for W11 and 16 for RDSH, mostly the Microsoft 365 Apps install. Add decryption time if the drive is BitLocker-encrypted |
| Reboots | One automatic reboot between stage 1 and stage 2. Sysprep then shuts the VM down |

## Before you run it

→ **Start from a fresh install.** Install Windows on the VM; for Server, choose Desktop Experience. Don't join the domain: the clones do that.

→ **Sign in as the admin account the image should keep,** for example XXXAdmin. Not the built-in Administrator, and not a domain account. The script adopts the signed-in account as the standing admin and disables the built-in Administrator. Run as anyone else, it skips the account step. From v1.9 you can also stay signed in as the built-in Administrator, which is all a fresh Server install has: the script asks for the admin account's name and creates it (or uses it, if it already exists), and stage 2 signs in as that account. Either way, use a password unique to this customer and store it in IT Glue.

→ **Have the domain details ready** if clones should join a domain: the domain name, the OU distinguished name, and a join account and its password.

→ **Decide how clones are named.** Either a prefix of up to 8 characters, for example XXX-VDI, so each clone becomes the prefix plus 6 random characters, such as XXX-VDI-A1B2C3. Or, from v1.9, specific names such as XXX-RDS01 to XXX-RDS08: answer ? to the prefix question, and each clone asks for its name when it first boots.

→ **Plan Sentinel enrolment for RDSH and Server.** Defender is removed, so a clone has no antivirus until Sentinel is enrolled. Deploy it from Datto RMM. If the customer's Datto site isn't set up to deploy SentinelOne, ask the security team to set it up before you start.

→ **Snapshot or checkpoint the VM first,** so you can go back if a step fails.

## Running it

Open PowerShell as Administrator on the template VM and paste this as a single line. It saves the script next to the logs and runs it. Change both filenames for the template you're building.

```
$p="$env:SystemDrive\ArcLogs\GoldImagePrep\Prep-W11.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-W11.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p
```

Use this download-then-run form, not `irm | iex`. The automatic reboot needs a script file on disk to resume from; a piped run warns that it can't resume, and you then reboot by hand and run the saved script with `-Resume`.

The first line of the output and of the log shows the script name and version, for example `Prep-W11.ps1  v1.9`.

### The questions

The first question is the build mode: G gold image, I in place, and on W11 D desktop. From v1.9 there are also B base install and S sysprep prep, for a template that's customised before sysprep. Press Enter or G for a template; the rest of this section and "Stage 1" and "Stage 2" describe that. For I, see "Deploying one machine in place". For D, see "W11 on a physical PC or laptop: desktop mode". For B and S, see "Customising a template before sysprep".

| Question | What to enter |
|---|---|
| Name for the standing local admin account (from v1.9, only when signed in as the built-in Administrator) | The admin account to keep, for example XXXAdmin. The script creates it, or uses it if it already exists |
| Password for the account, then Confirm password | The standing admin password. It becomes the account's real password straight away, and the clones use it too. Use a password unique to this customer and store it in IT Glue: LAPS rotates it after deployment, but you need it for console access until then |
| Join a domain on first boot? | y or n. For y: the domain name (for example corp.contoso.com), the OU distinguished name (blank for the default Computers container), the join account, and its password twice |
| Computer name prefix | Up to 8 characters; a longer prefix is shortened. Leave it blank to keep Windows' own random name. From v1.9, enter ? for specific names: each clone then opens a window at its first boot asking for its name (1 to 15 letters, digits or hyphens), so someone has to type it at the console |
| Install 7-Zip and SumatraPDF? (from v1.9) | Enter for the default: yes on W11 and RDSH, no on Server. Or add `-CommonApps Yes` or `-CommonApps No` to the one-liner |

The script checks the OU before going on. It signs in to the domain with the join account: if the OU doesn't exist it asks again, which catches typos such as U= for OU=. If the domain can't be reached from the build network, it warns and carries on without checking, so double-check the OU, because every clone uses it.

### Stage 1

Stage 1 runs the build steps in "What the script does", writes the answer file, sets a one-time automatic sign-in and reboots after 15 seconds. Press Ctrl+C in those 15 seconds to stop the reboot.

### Stage 2

After the reboot the VM signs in by itself and stage 2 opens in a PowerShell window. It:

→ removes the resume task and the temporary automatic sign-in, so neither ends up in the image;

→ installs the Remote Desktop WebRTC redirector (W11 and RDSH), which can't install until after the reboot;

→ removes again any per-user apps the Store added during the reboot, because they would stop sysprep;

→ checks that the C: drive is decrypted;

→ on W11 and RDSH, reminds you to check that Office and Teams open. The prompt waits, so do this in another window first;

→ on RDSH and Server, reminds you that Sentinel is enrolled on each clone after deployment, not in the image: an agent in the image gives every clone the same identity. From v1.9 it warns if SentinelOne, Sophos or the Datto RMM agent is installed;

→ from v1.9, shows the ticket notes for the Autotask ticket. Copy them now: the notes file is deleted when sysprep starts, so it isn't copied into every clone;

→ asks "Run sysprep /generalize /shutdown now? (y/N)".

Answer y and the VM generalises and shuts down. Snapshot it or clone it in that state. Answer n to leave it for now; later, run the sysprep command the script prints, or run the saved script again with `-Resume`. Sysprep is not on the path, so use the full command:

```
C:\Windows\System32\Sysprep\sysprep.exe /oobe /generalize /shutdown /unattend:C:\Windows\Panther\unattend.xml
```

If stage 2 hasn't started within two minutes of the automatic sign-in, run it by hand, changing the filename for your template:

```
& 'C:\ArcLogs\GoldImagePrep\Prep-W11.ps1' -Resume
```

## Deploying one machine in place

From v1.8, each script can build the machine it runs on and put it straight into service, instead of making a template. Use it for a one-off server, session host or virtual desktop that won't be cloned. It runs the same build, so the machine ends up to the same standard as a clone.

### When to use it

| Situation | Use |
|---|---|
| Several machines from one build, or a pool you'll grow later | Gold image |
| A single machine, built once | In place |
| A machine already in service | Neither: use the Lite check, below |

Start from a fresh install, signed in as the admin account to keep, the same as for a gold image. In place works on VMs and on physical servers and session hosts. For W11, in place is the VDI build (shared computer activation, Teams for virtual desktops, FSLogix), for virtual desktops. For a physical PC or laptop, use desktop mode, below.

### Running it in place

Use the same one-liner, then answer I to the first question. To skip the question, add `-InPlace` to the end of the line: `... & $p -InPlace`.

| Question | What to enter |
|---|---|
| Gold image or in place? | I |
| Password for the account, then Confirm password | The standing admin password, used once for the automatic sign-in into stage 2. Note it down: LAPS rotates it after deployment |
| Join a domain? | y or n. For y, the same details as for a gold image; the OU is checked the same way |
| Computer name for this machine | The machine's full name, up to 15 letters, digits or hyphens. Blank keeps the current name |

### What changes in place

→ **The same:** the admin setup, every install, Defender removal on RDSH and Server, the security baseline, performance tuning and the automatic reboot into stage 2.

→ **Skipped:** the per-user app sweep, the BitLocker decryption and the setting that keeps clones from encrypting, the answer file, and sysprep. They only exist to make a template generalise. BitLocker is left as it is.

→ **The name and domain join** are saved for stage 2 in `C:\ArcLogs\GoldImagePrep\InPlaceDeploy.clixml`. The join password is encrypted to this machine, never in plain text, and only Administrators can read the file.

### Stage 2 in place

After the reboot the machine signs in by itself and stage 2:

→ removes the resume task and the temporary automatic sign-in;

→ installs the Remote Desktop WebRTC redirector (W11 and RDSH);

→ reminds you to enrol Sentinel (RDSH and Server) and to check that Office and Teams open (W11 and RDSH);

→ renames the machine and joins the domain in one step, making up to 3 join attempts. If the join fails, it warns, renames the machine anyway and leaves the join for you to do by hand;

→ deletes the saved settings file;

→ asks "Reboot now to finish the rename/domain join? (Y/n)". With no rename or join to do, it says the build is complete and doesn't reboot.

The domain join waits until the end of stage 2 on purpose: joining earlier would stop the automatic sign-in into stage 2. If stage 2 doesn't start, run the saved script with `-Resume -InPlace`.

### W11 on a physical PC or laptop: desktop mode

The W11 script has a third answer to the first question: D, desktop. To skip the question, add `-Desktop` to the end of the line. It builds the PC in place, the same as I, but without the settings that only make sense on a virtual desktop.

| Step | In place (I) | Desktop (D) |
|---|---|---|
| Microsoft 365 Apps | Shared computer activation | Normal activation, per user |
| Teams | Marked as running on a virtual desktop | Normal desktop install |
| FSLogix agent | Installed, turned off | Not installed |
| WebRTC redirector, in stage 2 | Installed | Not installed |
| Performance tuning | Full set | Telemetry, error-report, Maps and feedback tasks off, and the first sign-in animation off. Power plan, hibernation, services, network adapter power saving and display settings are left alone, so battery life, sleep and offline files work as normal |
| Remote Desktop | On, with Network Level Authentication | Off, because laptops roam onto untrusted networks. Its security settings are still applied, in case it's turned on later |
| BitLocker | Left as it is | Left as it is. Stage 2 says whether C: is encrypted |

Everything else is the same: the standing admin, consumer apps removed, the security baseline, UK settings, the rename and domain join at the end of stage 2. Defender stays on, as on every W11 build.

The script doesn't turn on BitLocker, so it never handles a recovery key. Intune or GPO should turn it on and back the key up to AD or Entra; check that before the PC goes to its user.

### Checking an in-place machine

| Check | Expected |
|---|---|
| Computer name | The name you entered |
| Domain membership | Joined, in the right OU, if you asked for a join |
| `C:\ArcLogs\GoldImagePrep\InPlaceDeploy.clixml` | Gone |
| `DefaultPassword` under `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon` | Not present |
| `C:\Windows\Panther\unattend.xml` | Not present |
| Sentinel (RDSH and Server) | Enrolled before the machine goes into service |
| BitLocker (desktop mode) | On, with the recovery key backed up to AD or Entra |

## Customising a template before sysprep

From v1.9. Use this when a template has to be customised, tested and signed off before it's sysprepped, for example the customer's apps and a short UAT. The gold-image build is split in two, with your customisation in the middle. All three build scripts have both modes, and the clones behave exactly like gold-image clones.

Tested on Hyper-V lab VMs for all three scripts (base install, sysprep prep with a pending reboot, a test Datto RMM agent and a UAT profile in place, and on RDSH a real sysprep and clone boot); not yet on a real customer build.

### The steps

→ **B, base install.** On a fresh install, answer B to the first question, or add `-BaseInstall` to the one-liner. It runs the full build and baseline, without the parts that only prepare for sysprep: no domain or naming questions, no per-user app sweep, no BitLocker decryption, no answer file and no sysprep. It reboots into stage 2 as usual, then stops. On W11 it stops Windows encrypting C: in the meantime.

→ **Customise and test.** Install the customer's apps and run UAT. If UAT needs domain users, join the VM for UAT, then leave the domain and reboot before the next step, and delete its computer account in AD afterwards. Don't install Sentinel, Sophos, the Datto RMM agent or a backup agent: each registers its own identity, which sysprep doesn't reset, so they go on each clone.

→ **S, sysprep prep.** On the customised VM, run the saved script with `-SysprepOnly`, changing the filename for your template:

```
Set-ExecutionPolicy Bypass -Scope Process -Force; & "$env:SystemDrive\ArcLogs\GoldImagePrep\Prep-WS2025-RDSH.ps1" -SysprepOnly
```

It runs in one go, with no reboot. It asks for the standing admin password again, because it goes into the answer file, then the domain and naming questions. It removes per-user apps, decrypts C:, writes the answer file and gives the same sysprep prompt as stage 2.

### What sysprep prep checks first

Before it changes anything, S checks the VM. If any of these is found it explains, and asks before carrying on; the answer defaults to no.

| Check | Why |
| --- | --- |
| No completed base install | S doesn't do the installs or the baseline. Run B first |
| Joined to a domain | Sysprep doesn't support a domain-joined machine. Leave the domain and reboot first |
| A reboot is pending | Windows servicing, Windows Update or an installer is waiting for a restart. Sysprep can fail or capture a half-finished install. Reboot first |
| SentinelOne, Sophos or the Datto RMM agent installed | Every clone would share its identity. Uninstall it, or follow the vendor's golden-image steps |
| RD Session Host role missing (RDSH) | This doesn't look like an RDSH base install |

It then lists any user profiles left from UAT and offers to delete them. Left in place, they're copied into every clone, with any cached Office or Teams sign-in.

## Existing machines: the Lite check

From v1.8, `Prep-Lite.ps1` brings a machine that's already in service up to the build standard's security baseline, without rebuilding it. One script covers W11 PCs and virtual desktops, RDSH and servers; it detects which from the operating system and the RD Session Host role.

### What it changes, and what it never touches

→ **Checks and applies:** the security baseline (see "Security baseline", below) and a small, safe part of the tuning: the telemetry, error-report, Maps and feedback tasks, the first sign-in animation and the privacy settings screen. A stricter setting already in place, such as a shorter screen lock or a lower lockout threshold, is kept.

→ **Never touches:** accounts, the computer name, domain membership, apps (Office, Teams, FSLogix, WebRTC), BitLocker or whether Remote Desktop is on. It reports Remote Desktop and BitLocker, and changes neither.

→ **Never reboots** or signs in by itself. Anything that needs a reboot is listed, for you to plan.

→ **Defender:** stays on W11. On RDSH and servers it's removed only once SentinelOne or Sophos is installed and running, so a live server is never left without antivirus.

→ **W11 apps:** removing consumer apps stays with "Windows debloat and cleanup".

→ **Refuses** domain controllers, because lockout, NTLM and SMB signing changes there affect the whole domain. It also refuses Hyper-V hosts and cluster nodes, which have their own scripts.

### Running it

Open PowerShell as Administrator on the machine and paste this as a single line. It saves the script next to its logs and runs a read-only check:

```
[Net.ServicePointManager]::SecurityProtocol='Tls12'; $p="$env:SystemDrive\ArcLogs\WindowsStandard\Prep-Lite.ps1"; md (Split-Path $p) -Force|Out-Null; irm https://raw.githubusercontent.com/Arc-UK-Systems/windows-automations/develop/windows-build/Prep-Lite.ps1 -OutFile $p; Set-ExecutionPolicy Bypass -Scope Process -Force; & $p -Phase Check
```

Check lists every setting that differs from the standard, with its current and wanted value, and when it takes effect:

| When | Meaning |
|---|---|
| Now | Safe to apply on a machine in use |
| At reboot | Set now, takes effect at the next reboot |
| Ask | Can interrupt service, so Apply asks about it on its own, with the risk |

When the change is approved, run the saved script with Apply. On a server, use the console if you can, in case the firewall item cuts off something unexpected:

```
Set-ExecutionPolicy Bypass -Scope Process -Force; & "$env:SystemDrive\ArcLogs\WindowsStandard\Prep-Lite.ps1" -Phase Apply
```

Apply asks once for the Now items, once for the At reboot items, then about each risk on its own. Every question defaults to no.

| Risk question | What can break |
|---|---|
| Turn the firewall on | Inbound traffic without a rule: line-of-business apps, agents, backup and monitoring on their own ports. It lists the listening ports first, and on servers opens the Remote Desktop, WinRM, file sharing and WMI rules before turning the firewall on |
| UAC turned back on | Apps and scripts that expect to run elevated without a prompt |
| NTLMv2 only | Old NAS boxes, scanners and copiers, and legacy apps using LM or NTLMv1 |
| SSL 3.0, TLS 1.0 and TLS 1.1 off | Software that only speaks TLS 1.0 or 1.1, including older .NET apps, old SQL Server clients and old agents. The change most likely to break a line-of-business app |
| SMB signing required | Older NAS boxes, scan-to-folder copiers and old Samba clients |
| SMBv1 (and PowerShell 2.0 on W11) removed | Anything still using SMBv1 or PowerShell 2.0 |
| Remote Desktop security | Old thin clients and RDP clients without Network Level Authentication |
| Account lockout | Local service accounts still using an old password |

It then checks again and lists anything still different. On a domain-joined or Intune-enrolled machine, a policy can put a value back at its next refresh: run `gpupdate /target:computer /force`, then Check again. Anything still listed is set by GPO or Intune, so change it there.

The log is in `C:\ArcLogs\WindowsStandard\`.

## What the script does

| Step | W11 VDI | RDSH | Server |
|---|---|---|---|
| Standing admin set up; built-in Administrator disabled | Yes | Yes | Yes |
| Domain join and naming questions, applied on each clone | Yes | Yes | Yes |
| RD Session Host role installed | No | Yes | No |
| VMware Tools installed or updated (on VMware) | Yes | Yes | Yes |
| Windows Defender removed; Sentinel replaces it | No | Yes | Yes |
| Microsoft 365 Apps | Yes | Yes | No |
| New Teams, for all users | Yes | Yes | No |
| 7-Zip and SumatraPDF, through winget | Optional, default yes | Optional, default yes | Optional, default no |
| FSLogix agent, installed but not turned on | Yes, not in desktop mode | Yes | No |
| Consumer apps removed | Yes | No | No |
| Consumer content, Widgets and suggestions turned off | Yes | No | No |
| "Choose privacy settings" screen skipped for new users | Yes | Yes | Yes |
| BitLocker off, and kept off on clones (gold image only) | Yes | Yes | Yes |
| UK regional and time settings | Yes | Yes | Yes |
| Security baseline | Yes | Yes | Yes |
| Performance tuning | Full | Full | Server set |
| Server Manager doesn't open at sign-in | No | Yes | Yes |
| Temporary files and Windows Update cache cleared | Yes | Yes | Yes |
| Sysprep answer file written (gold image only) | Yes | Yes | Yes |
| WebRTC redirector, in stage 2 | Yes, not in desktop mode | Yes | No |

### Apps

→ **Microsoft 365 Apps:** 64-bit, Monthly Enterprise Channel, English (UK), with shared computer activation on, which multi-user and non-persistent desktops need. Skype for Business and the old OneDrive for Business sync app are left out, and on RDSH so is OneDrive. Updates stay on. The script waits up to 40 minutes for the install to finish before it carries on.

→ **New Teams:** provisioned for every user, and marked as running on a virtual desktop so it uses media optimisation.

→ **Remote Desktop WebRTC redirector:** gives Teams media optimisation in Azure Virtual Desktop and Windows 365 sessions. It does nothing on plain Remote Desktop Services, but does no harm.

→ **7-Zip and SumatraPDF:** installed through winget, so they're always the current version. If winget isn't on the image, which is common on Server 2025, the script warns and skips them; install them by hand. An install that hangs is stopped after 5 minutes. Office, Teams, the WebRTC redirector and FSLogix also install the current version, downloaded from Microsoft's own links.

→ **FSLogix:** the agent is installed but stays off until profile containers are turned on for the environment, by GPO or registry. That configuration doesn't belong in the image.

→ **RDS licensing (RDSH):** the script doesn't set the Remote Desktop licensing mode or licence server. Set them by GPO on the clones. The alternative is the commented-out registry block in the script's session-host tweaks section.

### Consumer apps removed (W11)

Cortana, News, Weather, Bing Search, the Xbox apps and overlays, Get Help, Tips, 3D Viewer, the Office hub app, Solitaire, Mixed Reality Portal, People, Power Automate Desktop, Skype, To Do, Feedback Hub, Maps, Phone Link, Media Player, Films & TV, new Outlook, personal Teams, Clipchamp, Quick Assist, Family, and Mail and Calendar. Each is removed for current and future users. New Outlook goes because the image uses classic Outlook from Microsoft 365 Apps.

### Security baseline

These are the floor, not the ceiling: domain policy or Intune can tighten or override any of them.

→ SMBv1 off. On W11, PowerShell 2.0 is removed as well.

→ SMB signing required in both directions.

→ Windows Firewall on for every profile.

→ TLS 1.0, TLS 1.1 and SSL 3.0 turned off. This is the one setting that can break very old line-of-business applications.

→ NTLMv2 only, with LM and NTLMv1 refused. WDigest plain-text credentials off.

→ LLMNR off, and AutoRun and AutoPlay off for every drive type.

→ UAC on, using the secure desktop. The screen locks after 15 minutes idle.

→ Remote Desktop on, requiring Network Level Authentication, TLS and high encryption. In W11 desktop mode it stays off, with the same security settings.

→ Accounts lock for 15 minutes after 10 wrong passwords. The Guest account is off.

→ On W11, Defender blocks potentially unwanted apps and uses cloud protection.

### Performance tuning

W11 and RDSH get the full set. Server gets the same apart from the display settings for new users.

→ High performance power plan, and hibernation off.

→ NTFS last-access timestamps and 8.3 short names off. Storage Sense off.

→ Services that only cost resources on a shared VM turned off: Windows Error Reporting, Maps, Offline Files and the Xbox services.

→ Scheduled tasks for defragmentation, compatibility telemetry, the Customer Experience Improvement Program, disk diagnostics, Maps, error reporting and feedback turned off.

→ The first sign-in animation and network adapter power saving off.

→ For new users (W11 and RDSH): transparency off, which matters most over a remote session, and fewer animations.

Windows Search, OneDrive, Print Spooler, Windows Update and Themes are left on on purpose, because Office, Teams and FSLogix rely on them.

### The answer file and the clone's first boot

The answer file is written to `C:\Windows\Panther\unattend.xml`. When a clone first boots, it:

→ skips the Windows setup screens, with a UK keyboard, UK locale and the GMT time zone;

→ creates the standing admin with its password, so setup doesn't ask for an account;

→ signs in once automatically, when there's a rename or domain join to do;

→ at that sign-in, deletes the answer file, which holds passwords in plain text, and removes any leftover resume task or automatic sign-in;

→ runs `C:\Windows\Setup\Scripts\ArcDomainJoin.ps1`, which picks the random suffix and renames the clone. If joining a domain, it waits up to 5 minutes for a domain controller to answer and makes up to 5 join attempts. It then clears the automatic sign-in password, deletes itself and reboots once. If the join fails, it doesn't reboot, so you can read the log.

The answer file sets the display language to English (UK). If you build from an English (US) ISO, which doesn't include it, speak to the script owner first.

## Checking a clone

After the first boot, sign in as the standing admin and check:

| Check | Expected |
|---|---|
| Computer name | The prefix plus 6 random characters |
| `C:\Windows\Temp\ArcDomainJoin.log` | A line ending `OK:` and the new name |
| `C:\Windows\Panther\unattend.xml` | Gone |
| `DefaultPassword` under `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon` | Not present |
| Domain membership | Joined, in the right OU, if you asked for a domain join |
| Sentinel (RDSH and Server) | Enrolled before the server goes into service |

## Logs

| Log | Where |
|---|---|
| Template build, one per stage | `C:\ArcLogs\GoldImagePrep\<script>_<date-time>.log` on the template |
| Ticket notes (from v1.9) | `C:\ArcLogs\GoldImagePrep\TicketNotes.txt`, one block per run. Deleted when sysprep starts; kept on an in-place machine |
| Clone rename and domain join | `C:\Windows\Temp\ArcDomainJoin.log` on the clone |
| Microsoft 365 Apps install | `C:\Windows\Temp\<computer>-<date>-<time>.log` on the template |
| Sysprep | `C:\Windows\System32\Sysprep\Panther\setuperr.log` on the template |

If a step fails, the script stops, closes the log and shows the error. Fix the cause and run the same command again: steps that already finished are skipped. Optional steps, such as a winget app or the WebRTC redirector, warn and carry on instead of stopping.

## Checking the answer file before sysprep

When you move to a new Windows build, check the answer file with Windows System Image Manager (WSIM) before the first sysprep. Windows setup reports only the first setting it doesn't recognise, so each problem otherwise costs a full sysprep and boot. WSIM lists them all at once. The steps are in the README in the repository.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| An error about `#Requires` and running as Administrator | PowerShell isn't elevated. Open it with Run as Administrator and run the command again |
| "No script file on disk ... cannot auto-resume" | The script was piped instead of downloaded. Reboot, then run the saved script with `-Resume`, and use the one-line command next time |
| Stage 2 doesn't start after the reboot | Run the saved script with `-Resume` (see "Stage 2") |
| "is not a LOCAL account" or "logged in as the BUILT-IN Administrator" | The account step was skipped. Sign in as the named local admin and run the script again |
| "OU ... not found" | The OU doesn't exist in that domain, usually a typo. Enter it again when asked |
| "Couldn't reach or authenticate to" the domain | The build network can't reach a domain controller, or the join account details are wrong. The OU wasn't checked, so check it by hand |
| "Timed out after 40 min waiting for Office to finish" | Slow download or failed install. Check the Microsoft 365 Apps log, and make sure Office works before sysprep |
| "... failed (exit code N)" for an installer | That install failed. Install it by hand before sysprep |
| "winget not found on this image" | Install 7-Zip and SumatraPDF by hand |
| "C: is not fully decrypted" | Wait for decryption to finish. Sysprep refuses an encrypted drive |
| Sysprep fails: "Sysprep was not able to validate your Windows installation" | Usually a per-user app. Find it in `setuperr.log`, remove it, then run the script with `-Resume`, which clears these again |
| A clone stops at "Windows could not parse or process unattend answer file" | The answer file has a setting this Windows build doesn't support. Check it in WSIM and tell the script owner |
| A clone sits at the sign-in screen without renaming | No standing admin was set up, so there's no automatic sign-in. Sign in once and the rename runs |
| A clone didn't join the domain | Read `ArcDomainJoin.log`: the FAILED line gives the reason. Join it by hand |
| In place: "domain join FAILED" in stage 2 | The domain couldn't be reached or the join account was refused. The machine was still renamed. Reboot, then join it by hand |
| In place: stage 2 doesn't start | Run the saved script with `-Resume -InPlace`, or `-Resume -Desktop` for desktop mode |
| Sysprep prep stops at "Continue anyway?" | One of its checks found a problem: see "What sysprep prep checks first". Fix it and run `-SysprepOnly` again |
| "Profile ... is in use - not deleted" | That user is still signed in. Sign them out, delete the profile in System Properties, User Profiles, then sysprep |
| In place: "Couldn't read the saved name/domain settings" | The settings file was missing or unreadable, for example after signing in as a different account. Rename and join the machine by hand |

## What's new in v1.9

| Item | Where it's described |
|---|---|
| Base install [B] and sysprep prep [S]: customise, test and sign off a template before sysprep | "Customising a template before sysprep" |
| The script creates the standing admin account when you run it as the built-in Administrator | "Before you run it" |
| Specific clone names: answer ? to the prefix question and type each clone's name at its first boot | "Before you run it" and the questions table |
| Ticket notes for the Autotask ticket, shown at the end of each run | "Stage 2" and "Logs" |
| 7-Zip and SumatraPDF are optional | The questions table |
| Gold image removes the built-in Administrator's profile and the leftover defaultuser0 account | "Stage 2" |

## What's new in v1.8

| Item | Where it's described |
|---|---|
| In-place deploy for fresh installs: VMs, physical servers and session hosts | "Deploying one machine in place" |
| `Get-Help .\<script>.ps1 -Full` shows each script's full step list | Each script's help |
| W11 desktop mode for physical PCs and laptops: no shared computer activation, Teams VDI setting, FSLogix or VDI tuning | "W11 on a physical PC or laptop: desktop mode" |
| Lite check for machines already in service: W11, RDSH and servers | "Existing machines: the Lite check" |

## Reference

| Item | Location |
|---|---|
| Scripts | [windows-build on GitHub](https://github.com/Arc-UK-Systems/windows-automations/tree/main/windows-build), in the Arc-UK-Systems/windows-automations repository, main branch |
| Change history | [CHANGELOG.md](https://github.com/Arc-UK-Systems/windows-automations/blob/main/windows-build/CHANGELOG.md) |
| Branching, release process and WSIM steps | [README.md](https://github.com/Arc-UK-Systems/windows-automations/blob/main/windows-build/README.md) |
| This guide's source | [docs/GoldImage-Confluence-Guide.md](https://github.com/Arc-UK-Systems/windows-automations/blob/main/windows-build/docs/GoldImage-Confluence-Guide.md) |
| For consumer apps on PCs already in use | "Windows debloat and cleanup" in this space |
