# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Status

Active. The repository holds Arc Systems internal automation tooling, currently PowerShell:

- `windows-build/` — the Windows build standard (folder was `gold-image/` until v1.8). From 2.0 one script, `Prep-Windows.ps1` (`-Target W11|RDSH|Server|Existing`, `-Mode Gold|InPlace|Desktop|Base|Sysprep|Check|Apply`): turns a fresh install into a sysprep-ready template (gold image, or base install then sysprep prep), builds one machine in place (W11 also has a desktop mode for physical PCs), or checks and applies the security baseline on a machine already in service (never reboots). It replaced `Prep-W11.ps1`, `Prep-WS2025-RDSH.ps1`, `Prep-WS2025-Server.ps1` and `Prep-Lite.ps1` (v1.9 and earlier). See `windows-build/README.md` and `windows-build/CHANGELOG.md`.
- `datto-capacity-sampler/` — Datto RMM components that sample guest RAM/CPU demand across the server estate (15-min on-device buffer, weekly percentile aggregation, plus a same-day screen) and write right-sizing recommendations to UDFs. Delivered by pasting/attaching scripts into Datto Automation components, not a runtime `irm` fetch. Each script versions independently. See `datto-capacity-sampler/README.md` and `datto-capacity-sampler/CHANGELOG.md`.
- `hyperv-standalone/` — `ArcHyperVHost-Workshop.ps1` (at Arc: HPE SPP/iLO, host name, Hyper-V, VM disk, Datto, Windows Update, SET switch on the workshop DHCP, security baseline so hosts ship with the standard; SPP chosen per ProLiant generation from the pen drive) and `ArcHyperVHost-Site.ps1` (on site, also for existing customer hosts: customer static IP on the workshop-built switch, domain/workgroup, EDR question (removes Defender if SentinelOne/Sophos is planned), new local admin + disable built-in, baseline re-check, VM start/stop, unbranded HTML as-built for ITGlue - no logo/brand assets in this public repo), plus `ArcHyperVHost-Lite.ps1` (live host already built: read-only `Check`, then `Apply` of the security + Hyper-V optimisation standard only, risk items asked one by one, always asks about Defender/EDR but removes Defender only once an EDR agent is running, never reboots, refuses cluster nodes). Standalone HPE customer hosts, no SCVMM. Prompt-only (no config file); non-secret answers kept in `C:\ArcLogs\HyperVHost\state.json`. The helper block between the "shared helpers" markers (including the network build and the whole baseline) is duplicated in all three files and must stay identical; the "report helpers" block is duplicated in Site and Lite. All three share one version. See `hyperv-standalone/README.md` and `hyperv-standalone/CHANGELOG.md`.
- `windows-debloat/` — a standalone Windows debloat script.
- `vmware-migration/` — VMware to Hyper-V guest migration (also a Datto RMM component, `Invoke-ArcMigrationPrep.ps1`, that runs the capture and MT-001 fix ahead of time and registers a startup task, `Invoke-ArcMigrationBootTask.ps1`, which removes VMware Tools on the first Hyper-V startup): `Save-PreMigrationConfig.ps1` (on VMware, before the move: records network, routes, disks, volumes and VMware Tools to `C:\ProgramData\Arc\Migration\pre-migration.json`/`.txt`, changes nothing) and `Remove-VMwareTools.ps1` (on Hyper-V, after the move: disables the VMware-only hardware-check actions in the cached Tools MSI so the uninstall doesn't roll back with 1603, backs up/restores that MSI, then reports against the pre-migration capture; `-Inspect` read-only, `-Restart` optional). Run on the VM with a download-then-run one-liner from `/main/` (saves to `C:\ProgramData\Arc\Migration\`, never `irm | iex` because the scripts `exit`), or copied over by hand when the VM has no internet. Each script versions independently. See `vmware-migration/README.md` and `vmware-migration/CHANGELOG.md`.
- `avd-hybrid/` — two scripts, each versioned on its own. `New-AvdHybridBackEnd.ps1`, run once per customer by an engineer from their own PC (not elevated), builds or checks (`-Mode Apply|Check`) the Azure back end: resource groups, host pool with a system-assigned managed identity and Reader for it on the Arc resource group, workspace, desktop app group, Desktop Virtualization User for an existing Entra group, and the standard tags (`Customer`, `Solution`, `ManagedBy`, `DeployedOn`; existing resources only get missing ones, existing tags are never changed). Device-code sign-in kept to the process and signed out at the end; never deletes, never creates Entra groups, changes an existing pool's settings only with `-FixDrift`. Per-customer settings, logs and the session host settings file (`<code>.avd-hybrid.config.json`) go to `%USERPROFILE%\ArcLogs\AvdHybrid\BackEnd\`. Then `Install-AvdHybridSessionHost.ps1`, run elevated on an on-premises Windows machine to make it an Azure Virtual Desktop Hybrid session host: connects it to Azure Arc, then installs the GA `Microsoft.AzureVirtualDesktop/CloudDeviceExtension` with a host pool registration token (reuses a token with 2h+ left, since a new one invalidates the old). Values from parameters, `avd-hybrid.config.json` beside the script (git-ignored; only `avd-hybrid.config.example.json` is committed), the Arc agent, the Entra/hybrid join (tenant only), or pick lists from Azure after sign-in (known values are checked against Azure too); whatever is used is saved per machine in `C:\ArcLogs\AvdHybrid\avd-hybrid.config.json` (Administrators/SYSTEM only, never the client secret) and confirmed on the next run. Unattended runs never prompt. On Windows Server it checks the RDSH role first (the extension otherwise reboots mid-install); it ends by confirming the machine is `Available` in the host pool, not just that the extension `Succeeded`. Logs to `C:\ArcLogs\AvdHybrid\`. Versions independently. See `avd-hybrid/README.md` and `avd-hybrid/CHANGELOG.md`.

## Purpose

Home for Arc Systems internal automation tooling.

## Branching & release workflow

The windows-build scripts are fetched at runtime via an `irm` one-liner, so whatever is on the branch that one-liner points at is **live** on any template building from it. Two branches:

- **`main` = production/live**, and **branch-protected** — changes land via pull request, not direct push. The one-liners in the script headers and `windows-build/README.md` point at `/main/`. Keep it stable; never push work-in-progress here.
- **`develop` = work in progress.** Its one-liners point at `/develop/` and `$ScriptVersion` carries a `-dev` suffix so dev builds are visually distinct. Commit WIP here (or feature branches off it).

**Release cut:** cut a release branch from `main`, take the tool's folder from `develop`, and land it on `main` via PR (a straight `develop` → `main` merge would ship other tools' unreleased work); revert the one-liner URLs to `/main/`; drop the `-dev` suffix from `$ScriptVersion` (e.g. `1.7.0-dev` → `1.7`); move `CHANGELOG` `[Unreleased]` → `[vX.Y]`; tag `vX.Y`. Take the folder with `git checkout --no-overlay develop -- windows-build`, so files removed on `develop` are removed on `main` too.

## Secrets & safety

This repository is public. Never commit credentials, API keys, connection strings, tenant IDs, client names, or customer data.

- Secrets must come from environment variables or a vault — never hardcode them in source, config, or scripts.
- Before committing, check the diff for accidental secrets; if any are found, stop and remove them rather than committing.
- Use placeholder values (e.g. `<API_KEY>`, `<TENANT_ID>`) in examples and documentation.

## Notes for future work

- Once code is added, update this file with actual build/lint/test commands and a description of the architecture — do not rely on this placeholder section.
- Licensed under GPLv3 (see `LICENSE`); keep this in mind when adding dependencies or third-party code.
