[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)][string]$Path,
    [int]$Port = 0,
    [switch]$OpenBrowser,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot

# Resolve the lavish-axi entry point. The canonical location is
# .local/tools/lavish-axi/dist/cli.mjs (the bootstrap target). The
# legacy tools/lavish-axi/ working copy is also accepted.
$entry = $null
foreach ($candidate in @(
    (Join-Path $root '.local/tools/lavish-axi/dist/cli.mjs'),
    (Join-Path $root 'tools/lavish-axi/dist/cli.mjs')
)) {
    if (Test-Path $candidate) { $entry = $candidate; break }
}
if (-not $entry) { throw "lavish-axi entry not found. Run 'tools.ps1 bootstrap lavish-axi' first." }

# Default: open the canonical demo fixture so a human can try the
# editor with no setup.
if (-not $Path) {
    $demo = Join-Path $root 'fixtures/lavish-demo/sample.html'
    if (Test-Path $demo) { $Path = $demo }
}
if (-not $Path) {
    Write-Host "ERROR: -Path <html-file> is required (no default demo fixture present)." -ForegroundColor Red
    exit 2
}
$resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
if ($resolved) { $Path = $resolved.Path }
if (-not (Test-Path $Path)) { throw "Path not found: $Path" }

# lavish-axi auto-starts an express server. We default to `open` so
# the user can interact; they can pass other verbs by editing this
# script or calling the per-tool wrapper directly.
$argv = @('open', $Path)
$cmdPreview = "node $entry $($argv -join ' ')"
$logFile = New-RunSession -Tool 'lavish' `
    -Executable "node $entry" `
    -Version '0.x' `
    -Mode 'native (node)' `
    -Workspace $Path `
    -Backend 'local express server' `
    -Model 'n/a' `
    -CommandLine $cmdPreview

if ($DryRun) {
    Write-Host "[dry-run] no lavish invocation performed." -ForegroundColor Yellow
    Write-Host "The real command would start the express server and open a session." -ForegroundColor Gray
    Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] dry-run: skipped actual lavish invocation"
    exit 0
}

# For the interactive run we want live output and Ctrl+C. lavish
# inherits stdin/stdout/stderr from the wrapper.
& node $entry @argv
$code = $LASTEXITCODE
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] lavish exit code: $code"
exit $code
