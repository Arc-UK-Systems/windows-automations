# PSScriptAnalyzer settings for tests/Test-Static.ps1 and the static-checks workflow.
#
# The scripts in this repository are interactive console tools for Windows PowerShell 5.1
# on Windows 10/11 and Windows Server 2016+, so:
#  - PSUseCompatibleSyntax flags syntax newer than 5.1 (ternaries, ??, &&, ||), which
#    PowerShell 7 would accept but the target machines reject.
#  - Rules that fight the house style of console tools are excluded, each with its reason.
@{
    Severity     = @('Error', 'Warning')

    ExcludeRules = @(
        # Console tools: Write-Host is how they talk to the engineer at the keyboard.
        'PSAvoidUsingWriteHost'
        # Engineer-run scripts with their own prompts and confirmations, not cmdlets.
        'PSUseShouldProcessForStateChangingFunctions'
        # Internal helper names such as Get-Settings read better plural; not exported.
        'PSUseSingularNouns'
        # The scripts are kept ASCII without a BOM, as the irm one-liners fetch them.
        'PSUseBOMForUnicodeEncodedFile'
        # House style: best-effort calls whose failure doesn't matter, such as
        # try { Stop-Transcript } catch { } during cleanup (93 of them at the time).
        'PSAvoidUsingEmptyCatchBlock'
        # Can't see a script parameter used inside the script's own functions, so
        # every finding in this repo was wrong (-SettingsShare, -MediaPath, -Path ...).
        'PSReviewUnusedParameter'
    )

    Rules        = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }
    }
}
