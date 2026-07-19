<#
.SYNOPSIS
    Run a bounded lavish-axi test against a self-contained HTML fixture.

.DESCRIPTION
    Builds the lavish-axi dist/ if missing, opens the sample.html fixture,
    verifies the session JSON envelope is well-formed, confirms the
    express server actually returns the file over HTTP, then ends the
    session and stops the server.

.PARAMETER FixturePath
    Optional override for the sample HTML file path.

.EXAMPLE
    .\scripts\powershell\test-lavish.ps1
#>

[CmdletBinding()]
param(
    [string]$FixturePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $FixturePath) { $FixturePath = Join-Path $root 'fixtures/lavish-demo/sample.html' }
if (-not (Test-Path $FixturePath)) { throw "Fixture not found at $FixturePath" }

$lavishRoot = Join-Path $root 'tools/lavish-axi'
$entry = Join-Path $lavishRoot 'dist/cli.mjs'

if (-not (Test-Path $entry)) {
    Write-LabStep "Building lavish-axi (dist/cli.mjs missing)..."
    Push-Location $lavishRoot
    try {
        powershell -NoProfile -Command "pnpm install 2>&1 | Out-Null; pnpm build 2>&1 | Out-Null" 2>&1 | Out-Null
    } finally {
        Pop-Location
    }
    if (-not (Test-Path $entry)) {
        throw "lavish-axi build failed; dist/cli.mjs is still missing"
    }
}

$logFile = Get-LabLogPath 'test-lavish.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-lavish (entry=$entry fixture=$FixturePath)"

$failures = New-Object System.Collections.Generic.List[string]

function Step {
    param([string]$Name, [scriptblock]$Action)
    Write-LabStep "Step: $Name"
    try { & $Action } catch {
        $script:failures.Add("${Name}: $($_.Exception.Message)")
        Add-Content -Path $logFile -Value "[$Name] EXCEPTION: $($_.Exception.Message)"
    }
}

# Same wrapper as Step but returns the action's output so the caller
# can capture a value into the script's own scope. The standard Step
# helper runs the action in a child scope, so `$var = ...` inside an
# action never escapes.
function Invoke-Step {
    param([string]$Name, [scriptblock]$Action)
    Write-LabStep "Step: $Name"
    try {
        return & $Action
    } catch {
        $script:failures.Add("${Name}: $($_.Exception.Message)")
        Add-Content -Path $logFile -Value "[$Name] EXCEPTION: $($_.Exception.Message)"
    }
}

# 1. Open the fixture; assert envelope. Returns the session URL.
$sessionUrl = Invoke-Step 'open-envelope' {
    $stdoutFile = Get-LabResultPath 'lavish-open.out.txt'
    $stderrFile = Get-LabResultPath 'lavish-open.err.txt'
    $proc = Start-Process -FilePath 'node' `
        -ArgumentList @($entry, 'open', $FixturePath) `
        -NoNewWindow -PassThru -Wait `
        -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    if ($proc.ExitCode -ne 0) {
        $err = ''
        if (Test-Path $stderrFile) {
            $raw = Get-Content -Raw $stderrFile
            if ($null -ne $raw) { $err = $raw }
        }
        throw "lavish-axi open exited with $($proc.ExitCode): $err"
    }
    $stdout = ''
    if (Test-Path $stdoutFile) {
        $raw = Get-Content -Raw $stdoutFile
        if ($null -ne $raw) { $stdout = $raw }
    }
    Add-Content -Path $logFile -Value "[open-envelope] stdout=$stdout"
    if ($stdout -notmatch 'status: opened') {
        throw "expected 'status: opened' in lavish-axi open output. got: $stdout"
    }
    if ($stdout -notmatch 'url:\s*"(http://[^"]+)"') {
        throw "expected URL in lavish-axi open output"
    }
    $url = $Matches[1]
    Add-Content -Path $logFile -Value "[open-envelope] sessionUrl=$url"
    return $url
}

# 2. Verify the express server actually serves the page
Step 'server-serves' {
    if ([string]::IsNullOrWhiteSpace($sessionUrl)) {
        throw "sessionUrl is empty; cannot verify"
    }
    $tmp = Get-LabResultPath 'lavish-served.html'
    $code = (curl -s -o $tmp -w '%{http_code}' --max-time 5 $sessionUrl)
    Add-Content -Path $logFile -Value "[server-serves] http=$code url=$sessionUrl"
    if ($code -ne '200') {
        throw "expected HTTP 200 from $sessionUrl, got $code"
    }
    if (-not (Test-Path $tmp)) { throw "served body not written" }
    $body = ''
    $raw = Get-Content -Raw $tmp
    if ($null -ne $raw) { $body = $raw }
    if ($body -notmatch 'Lavish demo artifact') {
        throw "served body did not contain the expected fixture title"
    }
}

# 3. End the session
Step 'end-session' {
    $stdoutFile = Get-LabResultPath 'lavish-end.out.txt'
    $stderrFile = Get-LabResultPath 'lavish-end.err.txt'
    $proc = Start-Process -FilePath 'node' `
        -ArgumentList @($entry, 'end', $FixturePath) `
        -NoNewWindow -PassThru -Wait `
        -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    $stdout = ''
    if (Test-Path $stdoutFile) {
        $raw = Get-Content -Raw $stdoutFile
        if ($null -ne $raw) { $stdout = $raw }
    }
    Add-Content -Path $logFile -Value "[end-session] stdout=$stdout exit=$($proc.ExitCode)"
    if ($stdout -notmatch 'status: ended') {
        throw "expected 'status: ended' from end command"
    }
}

# 4. Stop the server
Step 'stop-server' {
    $stdoutFile = Get-LabResultPath 'lavish-stop.out.txt'
    $stderrFile = Get-LabResultPath 'lavish-stop.err.txt'
    $proc = Start-Process -FilePath 'node' `
        -ArgumentList @($entry, 'stop') `
        -NoNewWindow -PassThru -Wait `
        -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    $stdout = ''
    if (Test-Path $stdoutFile) {
        $raw = Get-Content -Raw $stdoutFile
        if ($null -ne $raw) { $stdout = $raw }
    }
    Add-Content -Path $logFile -Value "[stop-server] stdout=$stdout exit=$($proc.ExitCode)"
    if ($stdout -notmatch 'status: stopped') {
        throw "expected 'status: stopped' from stop command"
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'lavish test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'lavish test PASSED (open, serve, end, stop).' -ForegroundColor Green
exit 0
