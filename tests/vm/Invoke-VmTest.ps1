<#
.SYNOPSIS
    Runs one repository script inside a throwaway Hyper-V test VM and brings back its output.

.DESCRIPTION
    For scripts that change the machine they run on. Each run:

      1. Reverts the VM to its clean checkpoint (default name 'clean').
      2. Starts it and waits for PowerShell Direct (no network or WinRM needed).
      3. Copies the script's tool folder into the VM, to C:\ArcTest\<folder>.
      4. Runs the script inside the VM by path, with a transcript, unattended.
      5. If the script restarts the VM, waits for it to come back.
      6. Copies the transcript and C:\ArcLogs back to tests\vm\results\<time>-<script>\.
      7. Turns the VM off and reverts it to the clean checkpoint again (unless -KeepVm).

    The script file is only copied as bytes; it is parsed and run inside the VM, never on
    this machine. Run this harness from an elevated Windows PowerShell on the Hyper-V host,
    as a member of Hyper-V Administrators.

    Scripts that prompt cannot be answered through PowerShell Direct: pass the parameters
    that make them run unattended, or use -Attended to run them at the VM's console.

    See tests\vm\README.md for building the VM, its checkpoint and its saved credential.

.PARAMETER Script
    Repository-relative path of the script to run, e.g. windows-debloat\Debloat-Windows.ps1.

.PARAMETER Arguments
    Named parameters for the script, as a hashtable, e.g. @{ Mode = 'Check'; Target = 'Server' }.

.PARAMETER VMName
    The test VM. Default: ArcScriptTest.

.PARAMETER Checkpoint
    The clean checkpoint to revert to before and after the run. Default: clean.

.PARAMETER CredentialPath
    The VM's local administrator credential, saved by you with Export-Clixml (see README).
    Default: %LOCALAPPDATA%\ArcVmTest\<VMName>.cred.xml

.PARAMETER TimeoutMinutes
    How long the script may run, restarts included. Default: 60.

.PARAMETER Attended
    For scripts that ask questions. The harness reverts, starts and copies as usual, opens
    VMConnect and shows the command to run there; you run it and answer its prompts, then
    press Enter in the harness, which collects C:\ArcLogs and reverts the VM. There is no
    harness transcript in this mode: the script's own log in C:\ArcLogs is the record.

.PARAMETER KeepVm
    Leave the VM running after the run instead of reverting it, to look around in VMConnect.

.EXAMPLE
    .\tests\vm\Invoke-VmTest.ps1 -Script windows-debloat\Debloat-Windows.ps1

.EXAMPLE
    .\tests\vm\Invoke-VmTest.ps1 -VMName ArcScriptTestW11 -Script windows-build\Prep-Windows.ps1 -Arguments @{ Target = 'W11'; Mode = 'InPlace'; CommonApps = 'No' } -Attended

.EXAMPLE
    .\tests\vm\Invoke-VmTest.ps1 -Script windows-build\Prep-Windows.ps1 -Arguments @{ Target = 'Server'; Mode = 'Check' }
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Script,
    [hashtable]$Arguments = @{},
    [string]$VMName = 'ArcScriptTest',
    [string]$Checkpoint = 'clean',
    [string]$CredentialPath,
    [ValidateRange(1, 600)][int]$TimeoutMinutes = 60,
    [switch]$Attended,
    [switch]$KeepVm
)

$ErrorActionPreference = 'Stop'
$repoRoot  = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$guestRoot = 'C:\ArcTest'
$started   = Get-Date

function Write-Step([string]$Text) { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $Text) -ForegroundColor Cyan }

# ---- checks before touching the VM ----------------------------------------------
$scriptFull = Join-Path $repoRoot $Script
if (-not (Test-Path -LiteralPath $scriptFull -PathType Leaf)) { throw "Script not found: $scriptFull" }
$scriptRel  = $scriptFull.Substring($repoRoot.Length).TrimStart('\')
$toolFolder = $scriptRel.Split('\')[0]
if ($toolFolder -in @('tests', '.github', '.git')) { throw "Not a tool script: $scriptRel" }

if (-not $CredentialPath) { $CredentialPath = Join-Path $env:LOCALAPPDATA "ArcVmTest\$VMName.cred.xml" }
if (-not (Test-Path -LiteralPath $CredentialPath)) {
    throw "No saved credential at $CredentialPath. Save the VM's local admin once (see tests\vm\README.md)."
}
$cred = Import-Clixml -LiteralPath $CredentialPath
if ($cred -isnot [System.Management.Automation.PSCredential]) { throw "$CredentialPath does not hold a credential." }

$vm = Get-VM -Name $VMName
if (-not (Get-VMSnapshot -VM $vm -Name $Checkpoint -ErrorAction SilentlyContinue)) {
    throw "VM '$VMName' has no checkpoint named '$Checkpoint'. Take it once the VM is clean (see README)."
}

$stamp      = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDir = Join-Path $PSScriptRoot ("results\{0}-{1}" -f $stamp, [IO.Path]::GetFileNameWithoutExtension($scriptRel))
New-Item -ItemType Directory -Path $resultsDir -Force | Out-Null

function Restore-Clean {
    Write-Step "Reverting '$VMName' to checkpoint '$Checkpoint'"
    if ((Get-VM -Name $VMName).State -ne 'Off') { Stop-VM -Name $VMName -TurnOff -Force }
    Restore-VMSnapshot -VMName $VMName -Name $Checkpoint -Confirm:$false
}

function Wait-Guest([int]$Seconds) {
    # Waits until PowerShell Direct answers, and returns a session.
    $deadline = (Get-Date).AddSeconds($Seconds)
    $lastError = ''; $lastShown = [datetime]::MinValue
    while ((Get-Date) -lt $deadline) {
        if ((Get-VM -Name $VMName).State -eq 'Off') { Start-VM -Name $VMName }
        try {
            $s = New-PSSession -VMName $VMName -Credential $cred -ErrorAction Stop
            if (Invoke-Command -Session $s -ScriptBlock { $true }) { return $s }
        }
        catch {
            # Say why once a minute, so a wrong user name or password shows up early.
            if ($_.Exception.Message -ne $lastError -or ((Get-Date) - $lastShown).TotalSeconds -ge 60) {
                Write-Host "  waiting for PowerShell Direct: $($_.Exception.Message.Trim())" -ForegroundColor DarkYellow
                $lastError = $_.Exception.Message; $lastShown = Get-Date
            }
            Start-Sleep -Seconds 10
        }
    }
    throw "PowerShell Direct to '$VMName' did not answer within $Seconds s. Last error: $lastError"
}

$outcome  = 'not run'
$exitCode = $null
$session  = $null
try {
    # ---- 1-2. clean VM, started -------------------------------------------------
    Restore-Clean
    Write-Step "Starting '$VMName'"
    Start-VM -Name $VMName
    $session = Wait-Guest 600

    # ---- 3. copy the tool folder in ----------------------------------------------
    Write-Step "Copying $toolFolder into the VM"
    Invoke-Command -Session $session -ScriptBlock {
        param($root) New-Item -ItemType Directory -Path $root -Force | Out-Null
    } -ArgumentList $guestRoot
    Copy-Item -Path (Join-Path $repoRoot $toolFolder) -Destination $guestRoot -ToSession $session -Recurse -Force

    # ---- 4. run it inside the VM ---------------------------------------------------
    $argText = ($Arguments.GetEnumerator() | Sort-Object Key | ForEach-Object {
            if ("$($_.Value)" -match '\s') { "-$($_.Key) '$($_.Value)'" } else { "-$($_.Key) $($_.Value)" } }) -join ' '
    $guestScript = Join-Path $guestRoot $scriptRel
    $transcript  = Join-Path $guestRoot 'transcript.txt'

    if ($Attended) {
        # The engineer runs it at the VM's console, where prompts can be answered.
        Remove-PSSession $session; $session = $null
        $cmd = "powershell -ExecutionPolicy Bypass -File $guestScript $argText".TrimEnd()
        Write-Step "Attended run. Opening the VM's console."
        Start-Process vmconnect.exe -ArgumentList 'localhost', $VMName
        Write-Host ''
        Write-Host '  In the VM, sign in as the local admin, open PowerShell as administrator and run:' -ForegroundColor Yellow
        Write-Host "    $cmd" -ForegroundColor White
        Write-Host '  Answer its prompts. If it restarts the VM and carries on, let it finish.' -ForegroundColor Yellow
        Write-Host ''
        [void](Read-Host '  Press Enter HERE when the script has finished (the VM may stay on)')
        $outcome = 'attended - read the logs'
    }
    else {
        # As a background job, so a restart can't hang the harness.
        Write-Step "Running $scriptRel $argText"
        $runner = {
            param($Path, $ScriptArgs, $Transcript)
            Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
            Start-Transcript -Path $Transcript -Force | Out-Null
            $code = 0
            try {
                & $Path @ScriptArgs
                if ($LASTEXITCODE) { $code = $LASTEXITCODE }
            }
            catch { Write-Host "Script threw: $_"; $code = 1 }
            finally { Stop-Transcript | Out-Null }
            $code
        }
        $job = Invoke-Command -Session $session -ScriptBlock $runner -ArgumentList $guestScript, $Arguments, $transcript -AsJob

        $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
        while ($job.State -eq 'Running' -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 5 }

        if ($job.State -eq 'Running') {
            $outcome = "timed out after $TimeoutMinutes min"
            Stop-Job $job
        }
        elseif ($job.State -eq 'Completed') {
            # [int]: a value back from a remote session carries PSComputerName and the like.
            $exitCode = [int]"$(@(Receive-Job $job -ErrorAction SilentlyContinue)[-1])"
            $outcome  = if ($exitCode -eq 0) { 'passed' } else { "failed (exit $exitCode)" }
        }
        else {
            # The session broke: most likely the script restarted the VM.
            Write-Step 'Session ended before the script finished (restart?). Waiting for the VM.'
            Receive-Job $job -ErrorAction SilentlyContinue | Out-Null
            $outcome = 'session lost (VM restarted?) - read the transcript and logs'
        }
        Remove-Job $job -Force
    }

    # ---- 6. collect output --------------------------------------------------------
    Write-Step 'Collecting transcript and C:\ArcLogs'
    if ($session) { Remove-PSSession $session -ErrorAction SilentlyContinue }
    $session = Wait-Guest 900
    foreach ($src in @($transcript, 'C:\ArcLogs')) {
        $exists = Invoke-Command -Session $session -ScriptBlock { param($p) Test-Path $p } -ArgumentList $src
        if ($exists) { Copy-Item -Path $src -Destination $resultsDir -FromSession $session -Recurse -Force }
    }
}
catch {
    $outcome = "harness error: $($_.Exception.Message)"
    throw
}
finally {
    if ($session) { Remove-PSSession $session -ErrorAction SilentlyContinue }
    $summary = [ordered]@{
        Script    = $scriptRel
        Arguments = $argText
        VM        = $VMName
        Started   = $started.ToString('s')
        Finished  = (Get-Date).ToString('s')
        Outcome   = $outcome
        ExitCode  = $exitCode
        Results   = $resultsDir
    }
    [pscustomobject]$summary | ConvertTo-Json | Set-Content -Path (Join-Path $resultsDir 'summary.json') -Encoding UTF8

    if ($KeepVm) { Write-Step "Leaving '$VMName' running (-KeepVm). Revert it yourself when done." }
    else { Restore-Clean }

    $colour = if ($outcome -eq 'passed') { 'Green' } else { 'Yellow' }
    Write-Host ''
    Write-Host "Outcome: $outcome" -ForegroundColor $colour
    Write-Host "Results: $resultsDir"
}
