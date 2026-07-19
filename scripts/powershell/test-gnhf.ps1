<#
.SYNOPSIS
    Run a real gnhf workflow against a disposable Go fixture.

.DESCRIPTION
    Creates a fresh Go project under workspaces/gnhf-real, runs a real
    gnhf invocation with the claude backend (not --mock), waits for the
    iteration to finish, and asserts a commit was made on the gnhf branch.

.PARAMETER FixturePath
    Optional override for the fixture path.

.PARAMETER Prompt
    Optional override for the prompt text. Default is a small change that
    fits within the test token budget.

.PARAMETER MaxTokens
    Token cap for the gnhf run. Default 500000.

.EXAMPLE
    .\scripts\powershell\test-gnhf.ps1
#>

[CmdletBinding()]
param(
    [string]$FixturePath,
    [string]$Prompt,
    [int]$MaxTokens = 500000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $FixturePath) { $FixturePath = Join-Path $root 'workspaces/gnhf-real' }
if (-not $Prompt) { $Prompt = 'Add the line "// Package lib provides basic arithmetic." as a comment at the top of src/lib.go' }

# Find gnhf via the wrapper to keep resolution logic in one place.
$gnhfScript = Join-Path $here 'gnhf.ps1'
$gnhfVersion = (& powershell -NoProfile -File $gnhfScript --version 2>&1 | Select-Object -First 1).Trim()
Add-Content -Path (Get-LabLogPath 'test-gnhf.log') -Value "[$(Get-Date -Format o)] gnhf version: $gnhfVersion"

$logFile = Get-LabLogPath 'test-gnhf.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-gnhf (fixture=$FixturePath maxTokens=$MaxTokens)"

$failures = New-Object System.Collections.Generic.List[string]

function Step {
    param([string]$Name, [scriptblock]$Action)
    Write-LabStep "Step: $Name"
    try { & $Action } catch {
        $script:failures.Add("${Name}: $($_.Exception.Message)")
        Add-Content -Path $logFile -Value "[$Name] EXCEPTION: $($_.Exception.Message)"
    }
}

# 1. Recreate the fixture
Step 'reset-fixture' {
    if (Test-Path $FixturePath) { Remove-Item -LiteralPath $FixturePath -Recurse -Force }
    New-Item -ItemType Directory -Path $FixturePath -Force | Out-Null
    Push-Location $FixturePath
    try {
        git init -b main 2>&1 | Out-Null
        git config user.email 'lab@local' | Out-Null
        git config user.name 'Lab' | Out-Null
        git config commit.gpgsign false | Out-Null

        New-Item -ItemType Directory -Path 'src' -Force | Out-Null
        Set-Content -LiteralPath 'src/lib.go' -Value "package lib`n`nfunc Add(a, b int) int { return a + b }`n"
        Set-Content -LiteralPath 'README.md' -Value "# gnhf-real`nDisposable repo for a real gnhf run.`n"
        Set-Content -LiteralPath '.gitignore' -Value ".gnhf/`n"
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
        Add-Content -Path $logFile -Value "[reset-fixture] ok"
    } finally { Pop-Location }
}

# 2. Run gnhf
Step 'gnhf-run' {
    Push-Location $FixturePath
    try {
        $stdout = & powershell -NoProfile -File $gnhfScript `
            --agent claude `
            --max-iterations 1 `
            --max-tokens $MaxTokens `
            $Prompt 2>&1
        Add-Content -Path $logFile -Value "[gnhf-run] tail=$($stdout | Select-Object -Last 25 | Out-String)"
        if ($stdout -notmatch 'gnhf stopped|gnhf ended') {
            throw "gnhf did not emit a normal end/stop line"
        }
        if ($stdout -notmatch '1 good') {
            throw "expected '1 good' iteration; gnhf did not commit the change"
        }
    } finally { Pop-Location }
}

# 3. Verify the commit
Step 'commit-recorded' {
    Push-Location $FixturePath
    try {
        $log = git log --oneline 2>&1
        Add-Content -Path $logFile -Value "[commit-recorded] log=$log"
        if ($log -notmatch 'initial') {
            throw "no commits at all on this fixture"
        }
        $logLines = ($log -split "`n").Count
        if ($logLines -lt 2) {
            throw "expected at least 2 commits (initial + gnhf), got $logLines"
        }
    } finally { Pop-Location }
}

# 4. Clean up the gnhf branch so re-runs do not collide
Step 'cleanup-branch' {
    Push-Location $FixturePath
    try {
        $currentBranch = git branch --show-current 2>&1
        if ($currentBranch -ne 'main') {
            git checkout -q main 2>&1 | Out-Null
            git branch -qD $currentBranch 2>&1 | Out-Null
        }
        if (Test-Path '.gnhf') { Remove-Item -LiteralPath '.gnhf' -Recurse -Force }
        Add-Content -Path $logFile -Value "[cleanup-branch] ok"
    } finally { Pop-Location }
}

if ($failures.Count -gt 0) {
    Write-Host 'gnhf test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'gnhf test PASSED (real claude backend, 1 iteration, 1 commit).' -ForegroundColor Green
exit 0
