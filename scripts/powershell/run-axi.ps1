[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @(),
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
$demoScript = Join-Path $root 'fixtures/axi-demo/bin/axi-demo.mjs'
if (-not (Test-Path $demoScript)) {
    throw "AXI demo script not found at $demoScript"
}

# Build the argv for the demo CLI. The lab does not ship a separate
# `axi` binary; the practical interactive surface is the bundled demo
# which imports the actual axi-sdk-js from the cloned AXI repo.
$argv = @($demoScript) + $Arguments
$cmdPreview = "node $demoScript $($Arguments -join ' ')"

$axiEntry = Get-ToolEntryFast -Id 'axi'
$axiCommit = if ($axiEntry) { $axiEntry.commit_sha } else { 'unknown' }
$versionLine = "0.1.0-demo (axisdk @ $($axiCommit.Substring(0, [Math]::Min(7, $axiCommit.Length))))"

$logFile = New-RunSession -Tool 'axi' `
    -Executable "node $demoScript" `
    -Version $versionLine `
    -Mode 'native (node)' `
    -Workspace $root `
    -Backend 'sdk (local)' `
    -Model 'n/a' `
    -CommandLine $cmdPreview

Write-Host ""
Write-Host "  tip       : pass no args for top-level help, 'hello' for a success, 'fail' for an error path" -ForegroundColor Gray
Write-Host ""

if ($DryRun) {
    Write-Host "[dry-run] no AXI invocation performed." -ForegroundColor Yellow
    Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] dry-run: skipped actual axi invocation"
    exit 0
}

Push-Location (Split-Path $demoScript -Parent)
try {
    & node $demoScript @Arguments
    $code = $LASTEXITCODE
} finally { Pop-Location }
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] axi exit code: $code"
exit $code
