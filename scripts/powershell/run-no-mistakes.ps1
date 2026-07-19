[CmdletBinding()]
param(
    [string]$Workspace,
    [ValidateSet('status', 'start', 'validate', 'stop', 'logs', 'doctor', 'runs')][string]$Action = 'status',
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
$bin = Get-ToolBinary -Id 'no-mistakes'
if (-not $bin) { throw 'no-mistakes binary not found in config/tools.json' }

# No workspace required for `doctor` or `status` from anywhere, but
# for `start`, `validate`, `stop`, and `logs` we need a real Git repo.
$needRepo = $Action -in @('start', 'validate', 'stop', 'logs', 'runs')
if ($needRepo) {
    if (-not $Workspace) {
        Write-Host "ERROR: -Workspace <repo-path> is required for action '$Action'." -ForegroundColor Red
        exit 2
    }
    $resolved = Resolve-Path -LiteralPath $Workspace -ErrorAction SilentlyContinue
    if ($resolved) { $Workspace = $resolved.Path }
    if (-not (Test-Path (Join-Path $Workspace '.git'))) {
        throw "Workspace $Workspace is not a Git repository (no .git directory)."
    }
    if (Test-PathIsLab $Workspace) {
        throw "Refusing to run no-mistakes against the agent-tools-lab repo. Pass -Workspace <other-path>."
    }
}

# Translate action into argv. no-mistakes is a cobra CLI; we map our
# friendly verbs onto its subcommands.
$argv = switch ($Action) {
    'status'   { @('status') }
    'start'    { @('daemon', 'start') }
    'stop'     { @('daemon', 'stop') }
    'validate' { @('doctor') }   # closest bounded read-only validator
    'logs'     { @('runs') }
    'doctor'   { @('doctor') }
    'runs'     { @('runs') }
}

# For `start` we explicitly confirm because it launches a long-lived
# daemon. The lab never auto-runs a daemon on a human's behalf.
if ($Action -eq 'start' -and -not $DryRun) {
    Write-Host "no-mistakes 'start' will launch a long-lived daemon process." -ForegroundColor Yellow
    $ans = Read-Host "Proceed? [y/N]"
    if ($ans -ne 'y' -and $ans -ne 'Y') {
        Write-Host "aborted." -ForegroundColor Yellow
        exit 1
    }
}

$cmdPreview = "$bin $($argv -join ' ')"
# no-mistakes prints an "update available" notice to stderr and exits
# non-zero; that stderr line is *not* a fatal error. Capture
# --version output to a file so the native stderr write does not
# become a terminating exception under $ErrorActionPreference='Stop'.
$nmVersion = 'unknown'
$verOut = New-TemporaryFile
$verErr = New-TemporaryFile
try {
    $verProc = Start-Process -FilePath $bin -ArgumentList @('--version') `
        -NoNewWindow -PassThru -Wait `
        -RedirectStandardOutput $verOut.FullName -RedirectStandardError $verErr.FullName
    $rawVer = ''
    if (Test-Path $verOut.FullName) { $rawVer += (Get-Content -Raw $verOut.FullName) }
    if (Test-Path $verErr.FullName) { $rawVer += (Get-Content -Raw $verErr.FullName) }
    $first = ($rawVer -split "`n") | Where-Object { $_ -match 'version' } | Select-Object -First 1
    if ($first) { $nmVersion = $first.Trim() }
} catch { $nmVersion = 'unknown' }
finally {
    Remove-Item -LiteralPath $verOut.FullName -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $verErr.FullName -Force -ErrorAction SilentlyContinue
}
$wsLabel = if ($Workspace) { $Workspace } else { '(none)' }
$logFile = New-RunSession -Tool 'no-mistakes' `
    -Executable $bin `
    -Version $nmVersion `
    -Mode 'native (Go binary)' `
    -Workspace $wsLabel `
    -Backend 'local daemon' `
    -Model 'n/a' `
    -CommandLine $cmdPreview

if ($DryRun) {
    Write-Host "[dry-run] no no-mistakes invocation performed." -ForegroundColor Yellow
    Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] dry-run: skipped actual no-mistakes invocation"
    exit 0
}

if ($Workspace) {
    Push-Location $Workspace
    try {
        & $bin @argv
        $code = $LASTEXITCODE
    } finally { Pop-Location }
} else {
    & $bin @argv
    $code = $LASTEXITCODE
}
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] no-mistakes exit code: $code"
exit $code
