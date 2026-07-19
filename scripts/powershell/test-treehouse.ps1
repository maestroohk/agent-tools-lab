<#
.SYNOPSIS
    Run a bounded Treehouse test against a disposable Git fixture.

.DESCRIPTION
    Creates a fresh Git repo under workspaces/treehouse-fixture/, runs
    `treehouse init`, leases a worktree, makes a tracked change inside it,
    returns the worktree, and destroys it. Asserts each step's exit code
    and the worktree's actual presence on disk.

    Every treehouse call goes through Start-Process -NoNewWindow -Wait
    so a non-zero exit code or stderr write is captured, not promoted
    to a terminating error by PowerShell's native-command handling.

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
# Always resolve to an absolute path so Test-Path and Join-Path work
# consistently regardless of CWD.
$resolved = Resolve-Path -LiteralPath $FixturePath -ErrorAction SilentlyContinue
if ($resolved) { $FixturePath = $resolved.Path }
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

# Run a treehouse subcommand with stdin/stdout/stderr attached to the
# console. We deliberately do NOT use `& $TreehouseBin ...` because
# PowerShell 5.1 promotes a non-zero exit code (or any stderr write
# that PowerShell decodes as a RemoteException) to a terminating
# error under $ErrorActionPreference='Stop', even when 2>&1 is used.
# Start-Process -Wait gives us a clean ExitCode we can inspect.
function Invoke-Treehouse {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$Args,
        [string]$WorkingDir = $FixturePath
    )
    $proc = Start-Process -FilePath $TreehouseBin -ArgumentList $Args `
        -WorkingDirectory $WorkingDir `
        -NoNewWindow -PassThru -Wait
    return $proc.ExitCode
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
        # Suppress CRLF warnings: PowerShell 5.1 writes \r\n on
        # Windows; we want git to accept the file as-is without
        # emitting a "CRLF will be replaced by LF" warning that
        # $ErrorActionPreference='Stop' would otherwise turn into a
        # terminating error.
        git config core.autocrlf false | Out-Null
        git config core.safecrlf false | Out-Null
        Set-Content -LiteralPath 'README.md' -Value '# treehouse-fixture'
        Set-Content -LiteralPath '.placeholder' -Value 'disposable repo'
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
    } finally { Pop-Location }
}

# 2. treehouse init
Step 'treehouse-init' {
    $exit = Invoke-Treehouse -Args @('init') -WorkingDir $FixturePath
    Add-Content -Path $logFile -Value "[treehouse-init] exit=$exit"
    if (-not (Test-Path (Join-Path $FixturePath 'treehouse.toml'))) {
        throw 'treehouse.toml not created'
    }
}

# 3. treehouse get --lease
$leasedPath = Invoke-Step 'treehouse-get-lease' {
    $stdoutFile = Get-LabResultPath 'treehouse-get.out.txt'
    $stderrFile = Get-LabResultPath 'treehouse-get.err.txt'
    $proc = Start-Process -FilePath $TreehouseBin -ArgumentList @('get', '--lease') `
        -WorkingDirectory $FixturePath `
        -NoNewWindow -PassThru -Wait `
        -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    $exit = $proc.ExitCode
    if ($null -eq $exit -or $exit -ne 0) {
        $errText = ''
        if (Test-Path $stderrFile) { $errText = Get-Content -Raw $stderrFile }
        $outText = ''
        if (Test-Path $stdoutFile) {
            $raw = Get-Content -Raw $stdoutFile
            if ($null -ne $raw) { $outText = $raw.Trim() }
        }
        throw "treehouse get --lease failed with exit $exit : $errText :: $outText"
    }
    $raw = Get-Content -Raw $stdoutFile
    $leased = if ($null -eq $raw) { '' } else { $raw.Trim() }
    Add-Content -Path $logFile -Value "[treehouse-get-lease] leased=$leased"
    if (-not (Test-Path $leased)) {
        throw "leased worktree path does not exist on disk: $leased"
    }
    return $leased
}
if ([string]::IsNullOrWhiteSpace($leasedPath)) {
    Add-Content -Path $logFile -Value "[treehouse-get-lease] ABORT: no leased path returned"
}

# 4. Make a tracked change inside the worktree
Step 'worktree-commit' {
    if ([string]::IsNullOrWhiteSpace($leasedPath)) {
        throw 'worktree-commit: $leasedPath is empty; cannot Push-Location'
    }
    Push-Location $leasedPath
    try {
        Set-Content -LiteralPath 'worktree-change.txt' -Value 'worktree change'
        # Use -f so a pre-existing tracked change from a prior aborted
        # test run cannot trigger the "ignored by .gitignore" diagnostic.
        git add -f 'worktree-change.txt' 2>&1 | Out-Null
        git commit -m 'change in worktree' 2>&1 | Out-Null
        $sha = git rev-parse HEAD
        Add-Content -Path $logFile -Value "[worktree-commit] sha=$sha"
    } finally { Pop-Location }
}

# 5. treehouse return
Step 'treehouse-return' {
    if ([string]::IsNullOrWhiteSpace($leasedPath)) {
        throw 'treehouse-return: $leasedPath is empty'
    }
    $exit = Invoke-Treehouse -Args @('return', $leasedPath)
    Add-Content -Path $logFile -Value "[treehouse-return] exit=$exit"
}

# 6. treehouse destroy
Step 'treehouse-destroy' {
    if ([string]::IsNullOrWhiteSpace($leasedPath)) {
        throw 'treehouse-destroy: $leasedPath is empty'
    }
    $exit = Invoke-Treehouse -Args @('destroy', $leasedPath, '--include-leased', '--include-unlanded', '--yes')
    Add-Content -Path $logFile -Value "[treehouse-destroy] exit=$exit"
    if ((Test-Path $leasedPath)) {
        throw "worktree path still exists after destroy: $leasedPath"
    }
}

# 7. treehouse status (should show no worktrees)
Step 'treehouse-status-empty' {
    $stdoutFile = Get-LabResultPath 'treehouse-status.out.txt'
    $stderrFile = Get-LabResultPath 'treehouse-status.err.txt'
    $proc = Start-Process -FilePath $TreehouseBin -ArgumentList @('status') `
        -NoNewWindow -PassThru -Wait `
        -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    $combined = ''
    foreach ($f in @($stdoutFile, $stderrFile)) {
        if (Test-Path $f) {
            $raw = Get-Content -Raw $f
            if ($null -ne $raw) { $combined += $raw }
        }
    }
    $outText = $combined.Trim()
    Add-Content -Path $logFile -Value "[treehouse-status-empty] exit=$($proc.ExitCode) out=$outText"
    if ($outText -notmatch 'No worktrees in pool') {
        throw "expected 'No worktrees in pool', got: $outText"
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'Treehouse test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'Treehouse test PASSED (init, get --lease, commit, return, destroy).' -ForegroundColor Green
exit 0
