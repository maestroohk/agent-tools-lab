[CmdletBinding()]
param(
    [string]$Workspace,
    [string]$Objective,
    [string]$Agent = 'claude',
    [string]$Model = 'qwen3.5:cloud',
    [int]$MaxIterations = 1,
    [int]$MaxTokens = 50000,
    [switch]$CurrentBranch,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot

# Resolve the GNHF CLI. gnhf's npm shim is broken under Git Bash on
# this host (MSYS argv-mangling); the per-tool wrapper gnhf.ps1
# invokes the resolved dist/cli.mjs via node directly.
$entry = $null
foreach ($candidate in @(
    (Join-Path $env:APPDATA 'npm/node_modules/gnhf/dist/cli.mjs'),
    (Join-Path $root '.local/tools/gnhf/dist/cli.mjs'),
    (Join-Path $root 'tools/gnhf/dist/cli.mjs')
)) {
    if (Test-Path $candidate) { $entry = $candidate; break }
}
if (-not $entry) { throw "gnhf entry not found. Run 'tools.ps1 bootstrap gnhf' first." }

# Workspace: default to a fresh disposable repo. The test path is
# workspaces/gnhf-real; the interactive default is workspaces/gnhf-run
# so concurrent test + run never collide.
if (-not $Workspace) { $Workspace = Join-Path $root 'workspaces/gnhf-run' }
$resolved = Resolve-Path -LiteralPath $Workspace -ErrorAction SilentlyContinue
if ($resolved) { $Workspace = $resolved.Path }
if (-not (Test-Path $Workspace)) {
    New-Item -ItemType Directory -Path $Workspace -Force | Out-Null
}
# Refuse to run against the lab itself unless -AllowLab is set.
if (Test-PathIsLab $Workspace) {
    throw "Refusing to run GNHF against the agent-tools-lab repo ($Workspace). Pass -Workspace <other-path>."
}
Push-Location $Workspace
try {
    if (-not (Test-Path '.git')) {
        git init -b main 2>&1 | Out-Null
        git config user.email 'lab@local' | Out-Null
        git config user.name 'Lab' | Out-Null
        git config commit.gpgsign false | Out-Null
        git config core.autocrlf false | Out-Null
        Set-Content -LiteralPath 'README.md' -Value "# gnhf-run`nDisposable repo for an interactive gnhf session.`n"
        Set-Content -LiteralPath '.gitignore' -Value ".gnhf/`n"
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
    }
    $branch = (git rev-parse --abbrev-ref HEAD).Trim()
    $dirty = (git status --porcelain) -join ' '
} finally { Pop-Location }

# gnhf does not accept a --model flag; model selection is performed by
# the pre-launched Ollama-backed Claude runtime. The lab surfaces the
# intended model in the banner for honesty. The host already has
# `ollama launch claude --model qwen3.5:cloud` configured.
$backend = if ($Agent -eq 'claude') { 'Claude via Ollama cloud' } else { $Agent }
if (-not $Objective) {
    Write-Host "ERROR: -Objective is required for an interactive gnhf run." -ForegroundColor Red
    Write-Host "Example: .\scripts\powershell\tools.ps1 run gnhf -Objective 'Refactor src/lib.go to use generics'" -ForegroundColor Yellow
    exit 2
}

# Build the gnhf argv as an array. Quoting is handled by the wrapper
# (gnhf.ps1) which uses the Format-ArgvString quoting rules.
$gnhfArgs = @('--agent', $Agent, '--max-iterations', "$MaxIterations", '--max-tokens', "$MaxTokens")
if ($CurrentBranch) { $gnhfArgs += '--current-branch' }
$gnhfArgs += $Objective

# Print the exact line we will hand to the gnhf.ps1 wrapper. This is
# what the user sees; it is the same string the wrapper will build.
$cmdPreview = "node ""$entry"" $($gnhfArgs -join ' ')"
$logFile = New-RunSession -Tool 'gnhf' `
    -Executable "node $entry" `
    -Version '0.1.41' `
    -Mode 'native (npm-global)' `
    -Workspace $Workspace `
    -Backend $backend `
    -Model $Model `
    -CommandLine $cmdPreview

Write-Host ""
Write-Host "  branch    : $branch" -ForegroundColor Gray
Write-Host "  dirty     : $(if ([string]::IsNullOrWhiteSpace($dirty)) { 'clean' } else { $dirty })" -ForegroundColor Gray
Write-Host "  model     : $Model  (set up by the pre-launched Ollama-backed Claude session)" -ForegroundColor Gray
Write-Host "  iterations: $MaxIterations" -ForegroundColor Gray
Write-Host "  tokens    : $MaxTokens (hard cap)" -ForegroundColor Gray
Write-Host ""

if ($DryRun) {
    Write-Host "[dry-run] no gnhf invocation performed." -ForegroundColor Yellow
    Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] dry-run: skipped actual gnhf invocation"
    exit 0
}

# gnhf renders a TUI; the wrapper passes stdout/stderr through node.
# We invoke the wrapper script directly so quoting of $Objective is
# preserved. The wrapper does the work; we just inherit its exit code.
$wrapper = Join-Path $here 'gnhf.ps1'
& powershell -NoProfile -ExecutionPolicy Bypass -File $wrapper --agent $Agent --max-iterations $MaxIterations --max-tokens $MaxTokens $(if ($CurrentBranch) { '--current-branch' }) -- $Objective
$code = $LASTEXITCODE
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] gnhf exit code: $code"
exit $code
