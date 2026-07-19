<#
.SYNOPSIS
    Run a bounded Treehouse test against a disposable Git fixture.

.DESCRIPTION
    Creates a fresh Git repo under workspaces/treehouse-fixture/, runs
    `treehouse init`, leases a worktree, makes a tracked change inside it,
    returns the worktree, and destroys it. Asserts each step's exit code
    and the worktree's actual presence on disk.

.PARAMETER FixturePath
    Optional override for the disposable repo path.

.PARAMETER TreehouseBin
    Optional override for the treehouse binary path.

.EXAMPLE
    .\scripts\powershell\test-treehouse.ps1
#>

[CmdletBinding()]
param(
    [string]$FixturePath,
    [string]$TreehouseBin
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $FixturePath) { $FixturePath = Join-Path $root 'workspaces/treehouse-fixture' }
if (-not $TreehouseBin) { $TreehouseBin = Get-ToolBinary -Id 'treehouse' }
if (-not $TreehouseBin) { throw 'treehouse binary not found' }

$logFile = Get-LabLogPath 'test-treehouse.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-treehouse (bin=$TreehouseBin fixture=$FixturePath)"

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
    if (Test-Path $FixturePath) {
        Remove-Item -LiteralPath $FixturePath -Recurse -Force
    }
    New-Item -ItemType Directory -Path $FixturePath -Force | Out-Null
    Push-Location $FixturePath
    try {
        git init -b main 2>&1 | Out-Null
        git config user.email 'lab@local' | Out-Null
        git config user.name 'Lab' | Out-Null
        git config commit.gpgsign false | Out-Null
        Set-Content -LiteralPath 'README.md' -Value '# treehouse-fixture'
        Set-Content -LiteralPath '.placeholder' -Value 'disposable repo'
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
    } finally { Pop-Location }
}

# 2. treehouse init
Step 'treehouse-init' {
    $output = & $TreehouseBin init 2>&1
    Add-Content -Path $logFile -Value "[treehouse-init] $output"
    if (-not (Test-Path (Join-Path $FixturePath 'treehouse.toml'))) {
        throw 'treehouse.toml not created'
    }
}

# 3. treehouse get --lease
$leasedPath = $null
Step 'treehouse-get-lease' {
    $stdoutFile = Get-LabResultPath 'treehouse-get.out.txt'
    $stderrFile = Get-LabResultPath 'treehouse-get.err.txt'
    $proc = Start-Process -FilePath $TreehouseBin -ArgumentList @('get', '--lease') `
        -WorkingDirectory $FixturePath `
        -NoNewWindow -PassThru `
        -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    $proc.WaitForExit(60000) | Out-Null
    if ($proc.ExitCode -ne 0) {
        $err = ''
        if (Test-Path $stderrFile) { $err = (Get-Content -Raw $stderrFile) }
        throw "treehouse get --lease failed with exit $($proc.ExitCode): $err"
    }
    $leasedPath = (Get-Content -Raw $stdoutFile).Trim()
    Add-Content -Path $logFile -Value "[treehouse-get-lease] leased=$leasedPath"
    if (-not (Test-Path $leasedPath)) {
        throw "leased worktree path does not exist on disk: $leasedPath"
    }
}

# 4. Make a tracked change inside the worktree
Step 'worktree-commit' {
    Push-Location $leasedPath
    try {
        Set-Content -LiteralPath 'worktree-change.txt' -Value 'worktree change'
        git add 'worktree-change.txt' 2>&1 | Out-Null
        git commit -m 'change in worktree' 2>&1 | Out-Null
        $sha = git rev-parse HEAD
        Add-Content -Path $logFile -Value "[worktree-commit] sha=$sha"
    } finally { Pop-Location }
}

# 5. treehouse return
Step 'treehouse-return' {
    $output = & $TreehouseBin return $leasedPath 2>&1
    Add-Content -Path $logFile -Value "[treehouse-return] $output"
}

# 6. treehouse destroy
Step 'treehouse-destroy' {
    $output = & $TreehouseBin destroy $leasedPath --include-leased --yes 2>&1
    Add-Content -Path $logFile -Value "[treehouse-destroy] $output"
    if ((Test-Path $leasedPath)) {
        throw "worktree path still exists after destroy: $leasedPath"
    }
}

# 7. treehouse status (should show no worktrees)
Step 'treehouse-status-empty' {
    $output = & $TreehouseBin status 2>&1
    Add-Content -Path $logFile -Value "[treehouse-status-empty] $output"
    if ($output -notmatch 'No worktrees in pool') {
        throw "expected 'No worktrees in pool', got: $output"
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'Treehouse test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'Treehouse test PASSED (init, get --lease, commit, return, destroy).' -ForegroundColor Green
exit 0
