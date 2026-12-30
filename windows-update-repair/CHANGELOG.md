# Changelog

Changes to the Windows Update repair component. The stub and the script it fetches version
independently; see each header.

## [Unreleased]

### 0.4.0-dev: stops on machines with a backlog of stuck updates

- Three or more cumulative updates staged but never installed: reports it and does nothing else. The
  first pilot server had 23, and every attempt added another. Only updates newer than the installed
  one count, as Windows images ship with an older one staged.
- Reads only the last 50 MB of each `CBS.log`. On that server they had reached 2 GB.
- Job output shows `StuckUpdates`.

### 0.3.0-dev: flags machines that are far behind

- `usrBehindDays`: reports a machine whose last cumulative update is too old, even if nothing has
  failed. Prompted by the first pilot run, on a server last updated three years earlier.
- Reads the install date from Windows' servicing records, including hotpatches, so there is no list of
  builds to maintain. Job output shows it as `LastCumulativeUpdate`.
- `0x80070057` is now explained in the result. Its repair is unchanged.

### 0.2.0-dev: acts on Datto's separate patch statuses

- `usrTrigger`: `AuditError` repairs the scan and never installs; `DeployError` no longer reports
  `HEALTHY` when Datto saw a failed install that Windows didn't record.
- `usrStaleDays`: reports machines where updates are waiting but nothing has been tried, which is a
  patch policy problem and not a Windows fault.
- Scans a second time before resetting anything, as audit errors are often temporary.
- Job output shows `AuditHere`, `DeploymentHere` and `UpdatesWaiting`.
- README: one job per filter. Patch monitors can't run a response component.

### 0.1.0-dev

First version: `Repair-ArcWindowsUpdate.ps1` 0.1.0-dev, `Invoke-ArcWindowsUpdateRepair.ps1` 0.1.0.
Generalised from Arc's one-off patch component for the December 2026 IIS out-of-band update.

### Kept from that component

- `Check` as the default, busy checks before every step, no restart unless asked.
- Windows Update reset, DISM, catalog lookup and older cumulative update as a repair source.

### Changed

- Works from whatever has failed on the machine, not a fixed list of KBs and builds.
- The error code picks the repair. Network and policy errors no longer trigger a reset or DISM.
- Uses the machine's own update source, so WSUS approvals hold, unless `usrBypassWsus` is set.
- Remembers failures and past runs, because a Windows Update reset wipes its history. A run that
  Datto kills part-way counts as a failed one. Stops after
  `usrMaxAttempts` failed runs.
- Fetched from git by a pasted stub, and fails the Datto job when a person is needed.

### Fixed (faults in the original component)

- **Healthy machines were reported as corrupt.** DISM's healthy message, "No component store
  corruption detected", matched the test for `corrupt`.
- `0x800F0831` never triggered the DISM repair and retry.
- COM errors could be recorded as PowerShell's wrapper code instead of the Windows Update one.
