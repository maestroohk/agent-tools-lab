[CmdletBinding()]
param(
    [string]$Workspace,
    [string]$Runtime = 'claude',
    [string]$Model = 'qwen3.5:cloud',
    [string]$Task,
    [string]$Distribution = 'Ubuntu',
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
$fmPath = Join-Path $root 'tools/firstmate'
if (-not (Test-Path $fmPath)) {
    throw "firstmate clone not found at $fmPath. Run 'tools.ps1 bootstrap firstmate' first."
}
$wslFm = ConvertTo-WslPath $fmPath

# WSL must be installed and the distribution must be present. We do
# not attempt to launch WSL ourselves; we just probe the version.
$wslStatus = & wsl --status 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) {
    throw "WSL is not available on this host. Firstmate requires WSL on Windows."
}
$distros = & wsl -l -q 2>&1 | Out-String
$hasDist = $false
foreach ($line in ($distros -split "`n")) {
    $name = ($line -replace '\x00', '').Trim()
    if ($name -and ($name -eq $Distribution -or $name -ieq $Distribution)) {
        $hasDist = $true; break
    }
}
if (-not $hasDist) {
    Write-Host "WARNING: distribution '$Distribution' not found in 'wsl -l'." -ForegroundColor Yellow
    Write-Host "Available:" -ForegroundColor Yellow
    Write-Host $distros
}

# Workspace. Firstmate typically wants FIRSTMATE_HOME set.
if (-not $Workspace) {
    Write-Host "ERROR: -Workspace <repo-path> is required." -ForegroundColor Red
    exit 2
}
$resolved = Resolve-Path -LiteralPath $Workspace -ErrorAction SilentlyContinue
if ($resolved) { $Workspace = $resolved.Path }
if (-not (Test-Path $Workspace)) { New-Item -ItemType Directory -Path $Workspace -Force | Out-Null }
$wslWorkspace = ConvertTo-WslPath $Workspace

# If -Task is not provided we default to a bounded no-cloud probe so
# the run is safe by default. The firstmate wrapper accepts the task
# as a positional arg.
if (-not $Task) { $Task = 'bootstrap' }

# Compose the WSL bash command line. We do not Invoke-Expression; we
# build an argument array and pass it to `wsl -e bash -c`.
$bashCmd = "FIRSTMATE_HOME='$wslWorkspace/.firstmate' FIRSTMATE_RUNTIME='$Runtime' FIRSTMATE_MODEL='$Model' bash '$wslFm/bin/firstmate' $Task"

$logFile = New-RunSession -Tool 'firstmate' `
    -Executable 'wsl -e bash (firstmate via WSL)' `
    -Version 'lab clone (tools/firstmate)' `
    -Mode 'WSL bridge' `
    -Workspace $Workspace `
    -Backend $Runtime `
    -Model $Model `
    -CommandLine "wsl -e bash -c `"$bashCmd`""

Write-Host ""
Write-Host "  wsl distro : $Distribution" -ForegroundColor Gray
Write-Host "  task       : $Task" -ForegroundColor Gray
Write-Host ""
Write-Host "Firstmate may spawn tmux / zellij / multi-pane sessions itself." -ForegroundColor Gray
Write-Host "If the firstmate bash shim opens a TUI, attach to it directly in this terminal." -ForegroundColor Gray
Write-Host ""

if ($DryRun) {
    Write-Host "[dry-run] no firstmate invocation performed." -ForegroundColor Yellow
    Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] dry-run: skipped actual firstmate invocation"
    exit 0
}

# Confirmation gate for cloud-backed runs. firstmate with a non-local
# runtime / model is an outbound cloud workflow.
$cloudy = ($Runtime -ne 'local' -and $Runtime -ne 'offline') -or ($Model -match 'cloud|gpt-|claude|qwen3.5:cloud|sonnet|opus|haiku')
if ($cloudy) {
    Write-Host "firstmate will use runtime='$Runtime' model='$Model' which may invoke a cloud backend." -ForegroundColor Yellow
    $ans = Read-Host "Proceed? [y/N]"
    if ($ans -ne 'y' -and $ans -ne 'Y') {
        Write-Host "aborted." -ForegroundColor Yellow
        exit 1
    }
}

# Strip CR from a small set of firstmate scripts so WSL bash can
# execute them. The lab's clone ships with CRLF on this host; without
# the strip, `env bash` resolution fails.
foreach ($script in @('bin/firstmate', 'lib/firstmate.sh')) {
    $p = Join-Path $fmPath $script
    if (Test-Path $p) {
        $bytes = [System.IO.File]::ReadAllBytes($p)
        $cleaned = [System.Collections.Generic.List[byte]]::new()
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if ($bytes[$i] -ne 0x0D) { [void]$cleaned.Add($bytes[$i]) }
        }
        [System.IO.File]::WriteAllBytes($p, $cleaned.ToArray())
    }
}

# Dispatch through wsl with the bash command as a single argument.
# We do not use the .firstmate-dispatch.sh file pattern from the
# per-tool wrapper because the run-mode experience wants a single
# visible command.
& wsl -e bash -c $bashCmd
$code = $LASTEXITCODE
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] firstmate exit code: $code"
exit $code
