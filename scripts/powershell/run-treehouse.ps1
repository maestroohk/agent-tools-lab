[CmdletBinding()]
param(
    [string]$Workspace,
    [ValidateSet('status', 'get', 'return', 'destroy', 'shell')][string]$Action = 'status',
    [string]$Name,
    [switch]$Lease,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
$bin = Get-ToolBinary -Id 'treehouse'
if (-not $bin) { throw 'treehouse binary not found in config/tools.json or under tools/treehouse/bin/' }

if (-not $Workspace) {
    Write-Host "ERROR: -Workspace <repo-path> is required." -ForegroundColor Red
    Write-Host "Example: .\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action status" -ForegroundColor Yellow
    exit 2
}
$resolved = Resolve-Path -LiteralPath $Workspace -ErrorAction SilentlyContinue
if ($resolved) { $Workspace = $resolved.Path }
if (-not (Test-Path (Join-Path $Workspace '.git'))) {
    throw "Workspace $Workspace is not a Git repository (no .git directory)."
}

# Build argv.
$argv = @($Action)
switch ($Action) {
    'get' {
        if ($Name) { $argv += $Name }
        if ($Lease) { $argv += '--lease' }
    }
    'return' {
        if (-not $Name) { throw "treehouse return requires -Name <worktree-path>." }
        $argv += $Name
    }
    'destroy' {
        if (-not $Name) { throw "treehouse destroy requires -Name <worktree-path>." }
        $argv += $Name
        $argv += '--include-leased'
        $argv += '--include-unlanded'
        $argv += '--yes'
    }
    'shell' {
        if (-not $Name) { throw "treehouse shell requires -Name <worktree-path>." }
        $argv += $Name
    }
}

$cmdPreview = "treehouse $($argv -join ' ')"
$treeVersion = (& $bin --version 2>&1 | Select-Object -First 1)
if (-not $treeVersion) { $treeVersion = 'unknown' }
$logFile = New-RunSession -Tool 'treehouse' `
    -Executable $bin `
    -Version $treeVersion `
    -Mode 'native (Go binary)' `
    -Workspace $Workspace `
    -Backend 'none' `
    -Model 'n/a' `
    -CommandLine $cmdPreview

if ($DryRun) {
    Write-Host "[dry-run] no treehouse invocation performed." -ForegroundColor Yellow
    Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] dry-run: skipped actual treehouse invocation"
    exit 0
}

Push-Location $Workspace
try {
    & $bin @argv
    $code = $LASTEXITCODE
} finally { Pop-Location }

Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] treehouse exit code: $code"
exit $code
