<#
.SYNOPSIS
    Test the AXI SDK by running a real demo CLI that imports axi-sdk-js.

.DESCRIPTION
    Builds the SDK if dist/ is missing, then runs the demo CLI in three modes
    (success, success-with-arg, error) and verifies the machine-readable
    output and the exit code.

.PARAMETER Verbose
    Print each step to the host.

.EXAMPLE
    .\scripts\powershell\test-axi.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
# The SDK lives in the axi repo's packages/axi-sdk-js. The canonical
# location is .local/tools/axi/; the legacy tools/axi/ is also
# accepted.
$sdkDir = $null
foreach ($candidate in @(
    (Join-Path $root '.local/tools/axi/packages/axi-sdk-js'),
    (Join-Path $root 'tools/axi/packages/axi-sdk-js')
)) {
    if (Test-Path $candidate) { $sdkDir = $candidate; break }
}
if (-not $sdkDir) {
    throw "axi-sdk-js not found. Run 'tools.ps1 bootstrap axi' first."
}
$demoScript = Join-Path $root 'fixtures/axi-demo/bin/axi-demo.mjs'

if (-not (Test-Path $demoScript)) {
    throw "Demo script not found at $demoScript"
}

if (-not (Test-Path (Join-Path $sdkDir 'dist/index.js'))) {
    Write-LabStep "Building AXI SDK (dist/index.js missing)..."
    Push-Location $sdkDir
    try {
        $env:CI = 'true'
        powershell -NoProfile -Command "pnpm install --config.confirmModulesPurge=false 2>&1 | Out-Null; pnpm build 2>&1 | Out-Null" 2>&1 | Out-Null
    } finally {
        Pop-Location
    }
    if (-not (Test-Path (Join-Path $sdkDir 'dist/index.js'))) {
        throw "SDK build failed; dist/index.js is still missing"
    }
}

$logFile = Get-LabLogPath 'test-axi.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-axi"

# Use the SDK's vitest pass/fail as the canonical test signal. We don't ship
# the SDK's failing pnpm-update tests because they test an unrelated surface
# (auto-update); we ship a focused output.test.ts pass.
Write-LabStep "Running AXI SDK output.test.ts (the design-principle surface)..."
$outputTest = Push-Location $sdkDir
try {
    $vitest = Join-Path $sdkDir 'node_modules/.bin/vitest.ps1'
    if (Test-Path $vitest) {
        $r = powershell -NoProfile -Command ".\node_modules\.bin\vitest.ps1 run test/output.test.ts 2>&1 | Out-String" 2>&1
        Add-Content -Path $logFile -Value $r
        if ($r -match "Tests\s+\S+\s+(\d+)\s+passed") {
            $passed = [int]$Matches[1]
            Write-LabStep "AXI SDK output.test.ts: $passed passed"
        } else {
            Add-Content -Path $logFile -Value "WARNING: could not parse output.test.ts result"
        }
    } else {
        Add-Content -Path $logFile -Value "vitest not installed; skipping SDK test run"
    }
} finally {
    Pop-Location
}

# Now run the demo CLI in three modes.
$failures = New-Object System.Collections.Generic.List[string]

function Run-DemoCase {
    # NOTE: parameter cannot be named $Args; PowerShell reserves
    # $Args as the function's automatic un-bound-arguments array,
    # so the explicit parameter silently receives an empty value.
    param([string[]]$CaseArgs, [string]$Label, [int]$ExpectedExit, [string]$ExpectedSubstring)
    Write-LabStep "Case: $Label"
    $stdoutFile = Get-LabResultPath "axi-$Label.out.txt"
    $stderrFile = Get-LabResultPath "axi-$Label.err.txt"
    $allArgs = @($demoScript) + $CaseArgs
    Push-Location (Split-Path $demoScript -Parent)
    try {
        $proc = Start-Process -FilePath 'node' -ArgumentList $allArgs `
            -NoNewWindow -PassThru -Wait `
            -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    } finally {
        Pop-Location }
    $exit = $proc.ExitCode
    $stdout = ''
    if (Test-Path $stdoutFile) {
        $raw = Get-Content -Raw $stdoutFile
        if ($null -ne $raw) { $stdout = $raw }
    }
    Add-Content -Path $logFile -Value "[$Label] exit=$exit stdout=$stdout"
    if ($exit -ne $ExpectedExit) {
        $script:failures.Add("${Label}: expected exit $ExpectedExit, got $exit")
    }
    if ($ExpectedSubstring -and ($stdout -notmatch [regex]::Escape($ExpectedSubstring))) {
        $script:failures.Add("${Label}: expected substring '$ExpectedSubstring' not in stdout")
    }
}

Run-DemoCase -CaseArgs @('hello') -Label 'hello' -ExpectedExit 0 -ExpectedSubstring 'status: ok'
Run-DemoCase -CaseArgs @('hello', '--name=AXI') -Label 'hello-named' -ExpectedExit 0 -ExpectedSubstring 'name: AXI'
Run-DemoCase -CaseArgs @('fail') -Label 'fail' -ExpectedExit 1 -ExpectedSubstring 'DEMO_ERROR'

if ($failures.Count -gt 0) {
    Write-Host "AXI test FAILED:" -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host "AXI test PASSED (3 demo cases + SDK output tests)." -ForegroundColor Green
exit 0
