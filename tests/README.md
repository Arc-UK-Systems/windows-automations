# Tests

Two tiers. Neither runs the scripts on your own machine.

## Static checks: every push

`Test-Static.ps1` checks every PowerShell file in the repository without running any of them:

1. **Parse:** each file must parse under Windows PowerShell 5.1, the version the scripts target.
2. **Lint:** PSScriptAnalyzer with [`PSScriptAnalyzerSettings.psd1`](PSScriptAnalyzerSettings.psd1),
   including syntax that 5.1 rejects. Any error or warning fails the check. If a finding
   is deliberate, suppress it where it is with its reason
   (`[Diagnostics.CodeAnalysis.SuppressMessageAttribute('<rule>', '', Justification = '<why>')]`)
   rather than excluding the rule for the whole repository.
3. **Shared blocks:** the helper blocks duplicated across the `hyperv-standalone` scripts must
   be identical.

GitHub Actions runs it on every push to `main` and `develop` and on every pull request
([`static-checks.yml`](../.github/workflows/static-checks.yml)), on GitHub's own runners.
Results show on the pull request, with findings marked on the lines.

To run it yourself (Windows PowerShell 5.1; lint is skipped if PSScriptAnalyzer isn't installed):

```powershell
powershell -NoProfile -File tests\Test-Static.ps1
```

## VM tests: by hand

[`vm/Invoke-VmTest.ps1`](vm/Invoke-VmTest.ps1) runs a script inside a Hyper-V test VM that is
reverted to a clean checkpoint before and after. See [`vm/README.md`](vm/README.md).
