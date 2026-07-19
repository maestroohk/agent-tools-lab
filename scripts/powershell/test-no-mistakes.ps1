<#
.SYNOPSIS
    Run a bounded no-mistakes gate test against a disposable Git fixture.

.DESCRIPTION
    Creates a fresh bare upstream repo and a working clone under
    workspaces/, runs `no-mistakes init`, makes a change, pushes it
    through the gate (`git push no-mistakes main`), waits for the
    pipeline to complete, and asserts the commit lands in the upstream.

.PARAMETER UpstreamPath
    Optional override for the bare upstream repo path.

.PARAMETER FixturePath
    Optional override for the working clone path.

.PARAMETER NoMistakesBin
    Optional override for the no-mistakes binary path.

.PARAMETER PipelineTimeoutSeconds
    Maximum seconds to wait for the no-mistakes pipeline to finish.

.EXAMPLE
    .\scripts\powershell\test-no-mistakes.ps1
#>

[CmdletBinding()]
param(
    [string]$UpstreamPath,
    [string]$FixturePath,
    [string]$NoMistakesBin,
    [int]$PipelineTimeoutSeconds = 120
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $UpstreamPath) { $UpstreamPath = Join-Path $root 'workspaces/no-mistakes-upstream.git' }
if (-not $FixturePath) { $FixturePath = Join-Path $root 'workspaces/no-mistakes-fixture' }
if (-not $NoMistakesBin) { $NoMistakesBin = Get-ToolBinary -Id 'no-mistakes' }
if (-not $NoMistakesBin) { throw 'no-mistakes binary not found' }

$logFile = Get-LabLogPath 'test-no-mistakes.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-no-mistakes (bin=$NoMistakesBin fixture=$FixturePath)"

$failures = New-Object System.Collections.Generic.List[string]

function Step {
    param([string]$Name, [scriptblock]$Action)
    Write-LabStep "Step: $Name"
    try { & $Action } catch {
        $script:failures.Add("${Name}: $($_.Exception.Message)")
        Add-Content -Path $logFile -Value "[$Name] EXCEPTION: $($_.Exception.Message)"
    }
}

# 1. Recreate the bare upstream and the working clone
Step 'reset-fixture' {
    if (Test-Path $UpstreamPath) { Remove-Item -LiteralPath $UpstreamPath -Recurse -Force }
    if (Test-Path $FixturePath) { Remove-Item -LiteralPath $FixturePath -Recurse -Force }
    git init --bare -b main $UpstreamPath 2>&1 | Out-Null

    New-Item -ItemType Directory -Path $FixturePath -Force | Out-Null
    Push-Location $FixturePath
    try {
        git init -b main 2>&1 | Out-Null
        git config user.email 'lab@local' | Out-Null
        git config user.name 'Lab' | Out-Null
        git config commit.gpgsign false | Out-Null
        Set-Content -LiteralPath 'README.md' -Value '# no-mistakes-fixture'
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
        git remote add origin $UpstreamPath 2>&1 | Out-Null
        git push -u origin main 2>&1 | Out-Null
    } finally { Pop-Location }
    Add-Content -Path $logFile -Value "[reset-fixture] upstream=$UpstreamPath clone=$FixturePath"
}

# 2. no-mistakes init
Step 'no-mistakes-init' {
    Push-Location $FixturePath
    try {
        $output = & $NoMistakesBin init 2>&1
        Add-Content -Path $logFile -Value "[no-mistakes-init] $output"
        if ($output -notmatch 'Gate initialized') {
            throw "expected 'Gate initialized' in init output, got: $output"
        }
    } finally { Pop-Location }
}

# 3. Make a change and push it through the gate
$expectedHead = $null
Step 'gate-push' {
    Push-Location $FixturePath
    try {
        Set-Content -LiteralPath 'gate-test.txt' -Value 'gate test change'
        git add . 2>&1 | Out-Null
        git commit -m 'gate test change' 2>&1 | Out-Null
        $expectedHead = (git rev-parse HEAD).Trim()
        Add-Content -Path $logFile -Value "[gate-push] head=$expectedHead"
        $output = git push no-mistakes main 2>&1
        Add-Content -Path $logFile -Value "[gate-push] $output"
        if ($output -notmatch 'Pipeline started') {
            throw "expected 'Pipeline started' in push output, got: $output"
        }
    } finally { Pop-Location }
}

# 4. Wait for the pipeline to finish
Step 'pipeline-wait' {
    $deadline = (Get-Date).AddSeconds($PipelineTimeoutSeconds)
    $sawCompleted = $false
    while ((Get-Date) -lt $deadline) {
        $runsOutput = & $NoMistakesBin runs 2>&1
        Add-Content -Path $logFile -Value "[pipeline-wait] $runsOutput"
        if ($runsOutput -match 'completed') { $sawCompleted = $true; break }
        if ($runsOutput -match 'failed|aborted') { break }
        Start-Sleep -Seconds 3
    }
    if (-not $sawCompleted) {
        throw "no-mistakes pipeline did not complete within $PipelineTimeoutSeconds seconds"
    }
}

# 5. Assert the upstream received the commit
Step 'upstream-received' {
    Push-Location $UpstreamPath
    try {
        $heads = git rev-list --all 2>&1
        Add-Content -Path $logFile -Value "[upstream-received] heads=$heads"
        if ($heads -notmatch [regex]::Escape($expectedHead)) {
            throw "upstream did not receive expected head $expectedHead"
        }
    } finally { Pop-Location }
}

if ($failures.Count -gt 0) {
    Write-Host 'no-mistakes test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'no-mistakes test PASSED (init, push, pipeline completed, upstream received).' -ForegroundColor Green
exit 0
