<#
.SYNOPSIS
    Run a bounded lavish-axi test against a self-contained HTML fixture.

.DESCRIPTION
    Builds the lavish-axi dist/ if missing, opens the sample.html fixture,
    verifies the session JSON envelope is well-formed, confirms the
    express server actually returns the file over HTTP, then ends the
    session and stops the server.

    Each node invocation goes through Invoke-NodeWithTimeout, which uses
    [System.Diagnostics.Process] directly with a hard timeout. This is
    required because lavish-axi's `open` command spawns a detached
    express server in the same process tree, and PowerShell 5.1's
    Start-Process -Wait hangs on inherited file handles from such
    spawn patterns.

.PARAMETER FixturePath
    Optional override for the sample HTML file path.

.PARAMETER NodeTimeoutSeconds
    Hard timeout per node invocation. Default 30.

.EXAMPLE
    .\scripts\powershell\test-lavish.ps1
#>

[CmdletBinding()]
param(
    [string]$FixturePath,
    [int]$NodeTimeoutSeconds = 30
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $FixturePath) { $FixturePath = Join-Path $root 'fixtures/lavish-demo/sample.html' }
if (-not (Test-Path $FixturePath)) { throw "Fixture not found at $FixturePath" }

$lavishRoot = $null
foreach ($candidate in @(
    (Join-Path $root '.local/tools/lavish-axi'),
    (Join-Path $root 'tools/lavish-axi')
)) {
    if (Test-Path $candidate) { $lavishRoot = $candidate; break }
}
if (-not $lavishRoot) {
    throw "lavish-axi clone not found under .local/tools/ or tools/. Run 'tools.ps1 bootstrap lavish-axi' first."
}
$entry = Join-Path $lavishRoot 'dist/cli.mjs'

if (-not (Test-Path $entry)) {
    Write-LabStep "Building lavish-axi (dist/cli.mjs missing)..."
    Push-Location $lavishRoot
    try {
        $env:CI = 'true'
        powershell -NoProfile -Command "pnpm install --config.confirmModulesPurge=false 2>&1 | Out-Null; pnpm build 2>&1 | Out-Null" 2>&1 | Out-Null
    } finally {
        Pop-Location
    }
    if (-not (Test-Path $entry)) {
        throw "lavish-axi build failed; dist/cli.mjs is still missing"
    }
}

$logFile = Get-LabLogPath 'test-lavish.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-lavish (entry=$entry fixture=$FixturePath)"

# Run node with a hard timeout. Returns hashtable: exit, stdout, stderr.
# This is the only reliable pattern on PowerShell 5.1 + Windows for
# commands that spawn detached children; Start-Process -Wait hangs.
function Invoke-NodeWithTimeout {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$NodeArgs,
        [int]$TimeoutSeconds = $NodeTimeoutSeconds
    )
    # Build a quoted command line. PowerShell 5.1's ProcessStartInfo
    # only exposes `Arguments` (a single string), not `ArgumentList`.
    $argString = ''
    for ($i = 0; $i -lt $NodeArgs.Count; $i++) {
        $a = [string]$NodeArgs[$i]
        if ($i -gt 0) { $argString += ' ' }
        $needsQuotes = $a.Contains(' ') -or $a.Contains('"') -or $a.Contains('\')
        if ($needsQuotes) {
            $argString += '"' + ($a -replace '"', '""') + '"'
        } else {
            $argString += $a
        }
    }
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'node'
    $psi.Arguments = $argString
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
        try { $proc.Kill($true) } catch { }
        throw "node $($NodeArgs -join ' ') timed out after ${TimeoutSeconds}s"
    }
    return @{
        exit   = $proc.ExitCode
        stdout = $stdoutTask.GetAwaiter().GetResult()
        stderr = $stderrTask.GetAwaiter().GetResult()
    }
}

$failures = New-Object System.Collections.Generic.List[string]

function Step {
    param([string]$Name, [scriptblock]$Action)
    Write-LabStep "Step: $Name"
    try { & $Action } catch {
        $script:failures.Add("${Name}: $($_.Exception.Message)")
        Add-Content -Path $logFile -Value "[$Name] EXCEPTION: $($_.Exception.Message)"
    }
}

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
    $result = Invoke-NodeWithTimeout -NodeArgs @($entry, 'open', $FixturePath)
    $stdoutFile = Get-LabResultPath 'lavish-open.out.txt'
    $stderrFile = Get-LabResultPath 'lavish-open.err.txt'
    [System.IO.File]::WriteAllText($stdoutFile, $result.stdout)
    [System.IO.File]::WriteAllText($stderrFile, $result.stderr)
    if ($result.exit -ne 0) {
        throw "lavish-axi open exited with $($result.exit): $($result.stderr)"
    }
    Add-Content -Path $logFile -Value "[open-envelope] stdout=$($result.stdout)"
    if ($result.stdout -notmatch 'status: opened') {
        throw "expected 'status: opened' in lavish-axi open output. got: $($result.stdout)"
    }
    if ($result.stdout -notmatch 'url:\s*"(http://[^"]+)"') {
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
    if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Force }
    # Use curl.exe (Windows-bundled) explicitly. PowerShell 5.1's `curl`
    # is an alias for Invoke-WebRequest which has a -SessionVariable
    # conflict; we want the real curl binary.
    $curlExe = (Get-Command curl.exe -ErrorAction SilentlyContinue).Source
    if (-not $curlExe) { $curlExe = 'curl.exe' }
    $code = & $curlExe -s -o $tmp -w '%{http_code}' --max-time 5 $sessionUrl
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
    $result = Invoke-NodeWithTimeout -NodeArgs @($entry, 'end', $FixturePath)
    $stdoutFile = Get-LabResultPath 'lavish-end.out.txt'
    $stderrFile = Get-LabResultPath 'lavish-end.err.txt'
    [System.IO.File]::WriteAllText($stdoutFile, $result.stdout)
    [System.IO.File]::WriteAllText($stderrFile, $result.stderr)
    Add-Content -Path $logFile -Value "[end-session] stdout=$($result.stdout) exit=$($result.exit)"
    if ($result.stdout -notmatch 'status: ended') {
        throw "expected 'status: ended' from end command. stdout=$($result.stdout) stderr=$($result.stderr)"
    }
}

# 4. Stop the server
Step 'stop-server' {
    $result = Invoke-NodeWithTimeout -NodeArgs @($entry, 'stop')
    $stdoutFile = Get-LabResultPath 'lavish-stop.out.txt'
    $stderrFile = Get-LabResultPath 'lavish-stop.err.txt'
    [System.IO.File]::WriteAllText($stdoutFile, $result.stdout)
    [System.IO.File]::WriteAllText($stderrFile, $result.stderr)
    Add-Content -Path $logFile -Value "[stop-server] stdout=$($result.stdout) exit=$($result.exit)"
    if ($result.stdout -notmatch 'status: stopped') {
        throw "expected 'status: stopped' from stop command. stdout=$($result.stdout) stderr=$($result.stderr)"
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'lavish test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'lavish test PASSED (open, serve, end, stop).' -ForegroundColor Green
exit 0
