# Windows Update repair

A Datto RMM component for machines that Datto shows with a Windows Update error. It finds out why
updates are failing, repairs only what that failure needs, and can retry the updates that failed.
It isn't tied to any KB or CVE. It covers Windows 10, Windows 11 and Windows Server 2016 or later.

**Status:** first version, not yet run on a real machine. Pilot it before targeting a filter.

| Script | Pasted into Datto? | Purpose |
| --- | --- | --- |
| `Invoke-ArcWindowsUpdateRepair.ps1` | **Yes** | Stub: fetches the real script from git and runs it |
| `Repair-ArcWindowsUpdate.ps1` | No, fetched on every run | Diagnosis, repair and retry |

## Modes

| `usrMode` | What it does |
| --- | --- |
| `Check` (default) | Diagnoses only. Changes nothing except the UDF and its own log and state files |
| `Repair` | Repairs, but installs nothing. Datto installs at its next patch window |
| `Active` | Repairs, and retries the updates that failed |

`Active` installs only updates that have **already failed on that machine** and are still offered.
It doesn't check Datto approvals: the earlier attempt may have been Datto, a person or automatic
updates. If a newer update has replaced the failed one, the newer one is left for the patch window.
Drivers, previews, feature updates and Defender definitions are never touched. Failed SQL Server or
Exchange updates can be retried, and those restart services, so run `Active` out of hours.

## How it uses Datto's patch status

Datto now tracks the audit (scan) and the deployment (install) separately. The older single status,
"Legacy Patch Policy Status", shows only the first problem it finds. Datto doesn't pass either to a
component, so the script works out the same answers on the machine:

| What it finds | What it does |
| --- | --- |
| Restart pending | Nothing else until the machine has restarted |
| Audit failing | Scans a second time, then repairs the scan before anything else |
| Deployment failing | Repairs by error code; retries in `Active` |
| Datto says an install failed, Windows has no record (`usrTrigger=DeployError`) | Resets the cache once. If Datto still reports it after 35 days, a full monthly patch cycle, `BLOCKED` |
| Updates waiting, none tried for `usrStaleDays` | `BLOCKED`: Windows is fine; check the patch policy, approvals and window |
| Three or more cumulative updates stuck half-installed | `BLOCKED`, and nothing is repaired or installed. The machine needs an in-place repair upgrade or a rebuild |
| Last cumulative update installed more than `usrBehindDays` ago | Added to whatever else it finds. `BLOCKED` if that's the only problem, as there's nothing to repair |

The log and job output show the machine's side as `AuditHere`, `DeploymentHere`, `UpdatesWaiting`,
`LastCumulativeUpdate` and `StuckUpdates`, to compare with Datto. `LastCumulativeUpdate` is the install date, not the release date,
so a machine that has just installed an old update looks current until the next patch cycle.

## How it chooses a repair

It reads failed installs from the Windows Update history and the System event log, then runs a live
scan. The scan matters because Datto's error can be a failed audit rather than a failed install.

| Type of error | Examples | What happens |
| --- | --- | --- |
| Download or cache | `0x80240022`, `0x8024001E`, `0x8007000D` | Reset the Windows Update cache; if that isn't enough, repair the component store |
| Component store | `0x800F081F`, `0x800F0831`, `0x80073712` | DISM RestoreHealth and sfc; then `usrRepairSource`, if given |
| Disk full | `0x80070070` | Component cleanup, update downloads, old temp files |
| Service disabled, clock wrong | `0x80070422`, `0x80072F8F` | Fix that one thing |
| Network, proxy, WSUS | `0x80072EE2`, `0x80244022` | Report only, and say whether WSUS or the wider connection is at fault |
| Needs a person | `0x800F0922`, `0x80070005` | One retry in `Active`, then report |

In `Active` it tries the install first, so DISM only runs on machines that need it.

## Component variables

Create these in Datto. All are optional.

| Variable | Default | Purpose |
| --- | --- | --- |
| `usrMode` | `Check` | `Check`, `Repair` or `Active` |
| `usrTrigger` | `Auto` | Why this job picked the device: `Auto`, `AuditError` (never installs) or `DeployError` |
| `usrStaleDays` | `45` | Report machines with updates waiting and no install tried for this long. `0` turns it off; raise it for machines patched less than monthly |
| `usrBehindDays` | `90` | Report machines whose last cumulative update went on longer ago than this. `0` turns it off |
| `usrUdf` | `92` | UDF for the result, labelled `WU: Repair Status` |
| `usrReboot` | `false` | Restart if needed, with 5 minutes' warning. Never in `Check`, never on a cluster node |
| `usrBypassWsus` | `false` | Go direct to Microsoft instead of the machine's configured source. This also bypasses WSUS approvals |
| `usrLookbackDays` | `45` | How far back a failed install counts |
| `usrMaxAttempts` | `2` | Failed runs on the same fault within 30 days before it stops and reports `ESCALATE` |
| `usrForce` | `false` | Ignore that limit, and the stop for stuck updates, for one run |
| `usrRepairSource` | blank | For damage DISM can't fix online: `auto`, a KB number, a link or path to a `.msu`, or an expanded folder |
| `usrBranch` | `main` | Branch to fetch from; `develop` for pilots |

`usrRepairSource` can download several GB and needs 15 GB free. It can't open the newer `.msu`
format, which is a WIM image; expand those by hand and give the folder.

## Results

The UDF reads `STATE | detail | time`.

| State | Meaning | Datto job |
| --- | --- | --- |
| `HEALTHY` | Scan works, no failed updates outstanding | Success |
| `FAULT FOUND` | `Check` found something to repair | Success |
| `REPAIRED` | Repaired; the next patch window installs | Success |
| `INSTALLED` | The failed updates are installed | Success |
| `REBOOT REQUIRED` | Restart, then run again to confirm | Success |
| `BUSY` | Something else is updating the machine; nothing further changed | Success |
| `BLOCKED` | Needs a person: network, policy, disk space | Fail |
| `FAILED` | Repair was tried and didn't work | Fail |
| `ESCALATE` | Reached `usrMaxAttempts`; no more automatic attempts | Fail |
| `RUNNING` | Still running. If it's hours old, the job was killed or timed out | n/a |

A failed job therefore always needs a person. Logs are in `C:\ProgramData\Arc\WindowsUpdateRepair\`,
readable by administrators only.

Datto's own status doesn't clear straight away: it is worked out again at the next audit. Use
**Request Device Audit** on the device to refresh it.

## Setting it up in Datto

1. Create a PowerShell component named `Arc - Windows Update Repair` and paste in the stub. Add the
   variables above. Set the timeout to at least 3 hours, as DISM and an install can both be slow.
2. **Pilot:** run it with `usrBranch=develop` and `usrMode=Check` on a few devices showing an error.
   Compare the UDF with the error in the device's Activities card (StdOut).
3. On a WSUS-managed device, check in the log that DISM RestoreHealth succeeds. It may look to WSUS
   for its files and not find them there.
4. Run `Repair`, then `Active`, on the same devices out of hours. Then release to `main`.
5. **Make it proactive:** create one job per filter, each with its own `usrTrigger`:

   | Filter criteria | `usrTrigger` | Suggested mode |
   | --- | --- | --- |
   | `Patch Status` is `Install Error` | `DeployError` | `Active` for workstations, `Repair` for servers |
   | `Last Successful Patch Audit` older than 7 days | `AuditError` | `Repair` |
   | `Last Patching` older than 60 days | `Auto` | `Check` |

   These names are from
   Datto's [filter criteria list](https://rmm.datto.com/help/en/Content/3NEWUI/FiltersGroups/FilterCriteriaDefinitions.htm),
   which doesn't list the newer status fields. If your filter builder offers `Last Patch Deployment
   Status` or `Last Patch Audit Status`, use those with `Error` instead: `Install Error` is hidden
   when the device also needs a restart. Kaseya says
   [Last Patch Audit Error Code](https://www.kaseya.com/platform/innovations/datto-rmm-last-patch-audit-error-code/)
   is in custom filters too.

Schedule jobs away from the patch window; if they overlap, the result is `BUSY`. Use jobs, not a
Patch monitor: Datto's [monitor page](https://rmm.datto.com/help/en/Content/3NEWUI/Monitors/Monitors.htm)
says response components don't work on Patch monitors.

To find machines that need a repair upgrade or rebuild, run `Check` widely and filter on UDF 92
contains `stuck half-installed`.

## Testing

`tests/vm` can run `Check` in the test VM. The other modes need component variables, which the
harness can't set, so test those on pilot devices.

## References

- [Windows Update common errors](https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/common-windows-update-errors)
- [Windows Update error reference](https://learn.microsoft.com/en-us/windows/deployment/update/windows-update-error-reference)
- [Fix Windows Update errors](https://learn.microsoft.com/en-us/troubleshoot/windows-server/installing-updates-features-roles/fix-windows-update-errors)
- [Datto: "No Data" or "Install Error"](https://rmm.datto.com/help/en/Content/Troubleshooting/GeneralTroubleshooting/PatchStatusNoData.htm)
