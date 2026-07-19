# AgentToolsLab.psm1
# Shared helpers for the Agent Tools Laboratory PowerShell scripts.
# All scripts import this module with: Import-Module (Join-Path $PSScriptRoot 'AgentToolsLab.psm1')

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Resolve the lab root from any nested script location.
function Get-LabRoot {
    [CmdletBinding()]
    param()
    $here = $PSScriptRoot
    if (-not $here) { $here = Split-Path -Parent $MyInvocation.MyCommand.Path }
    # here = agent-tools-lab/scripts/powershell
    Resolve-Path (Join-Path $here '..\..') | Select-Object -ExpandProperty Path
}

function Get-LabLogPath {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Name)
    $root = Get-LabRoot
    $logDir = Join-Path $root 'logs'
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    Join-Path $logDir $Name
}

function Get-LabResultPath {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Name)
    $root = Get-LabRoot
    $resultDir = Join-Path $root 'results'
    if (-not (Test-Path $resultDir)) { New-Item -ItemType Directory -Path $resultDir -Force | Out-Null }
    Join-Path $resultDir $Name
}

# Convert a Windows path to a WSL path. Idempotent for already-WSL paths.
function ConvertTo-WslPath {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$WindowsPath)
    if ($WindowsPath -match '^/mnt/[a-z]/') { return $WindowsPath }
    $full = (Resolve-Path -LiteralPath $WindowsPath).Path
    if ($full -match '^([A-Z]):\\(.*)$') {
        $drive = $Matches[1].ToLower()
        $rest = $Matches[2] -replace '\\', '/'
        return "/mnt/$drive/$rest"
    }
    $full
}

# Run a process and capture PID, exit code, stdout, stderr. The PID is exposed
# for callers that need to terminate the exact process without broad kills.
function Start-TrackedProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter()][string[]]$ArgumentList = @(),
        [Parameter()][string]$WorkingDirectory,
        [Parameter()][string]$LogPrefix,
        [Parameter()][switch]$PassThru
    )
    $logFile = $null
    if ($LogPrefix) { $logFile = Get-LabLogPath "$LogPrefix.log" }

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    foreach ($a in $ArgumentList) { [void]$psi.ArgumentList.Add($a) }
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = [System.Diagnostics.Process]::Start($psi)
    if (-not $proc) { throw "Failed to start process: $FilePath" }

    if ($logFile) {
        Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] PID=$($proc.Id) $FilePath $($ArgumentList -join ' ')"
        # Async drain to file
        $proc.add_OutputReceived({
            if ($EventArgs.Data) { Add-Content -Path $logFile -Value $EventArgs.Data }
        })
        $proc.add_ErrorReceived({
            if ($EventArgs.Data) { Add-Content -Path $logFile -Value "[stderr] $($EventArgs.Data)" }
        })
        $proc.BeginOutputReadLine()
        $proc.BeginErrorReadLine()
    }

    if ($PassThru) { $proc } else { $null }
}

# Stop an exact PID tracked earlier. Refuses to kill anything else.
function Stop-TrackedProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][System.Diagnostics.Process]$Process,
        [Parameter()][int]$GracefulMs = 2000
    )
    if (-not $Process -or $Process.HasExited) { return }
    try {
        $Process.CloseMainWindow() | Out-Null
        if ($Process.WaitForExit($GracefulMs)) { return }
    } catch { }
    if (-not $Process.HasExited) {
        $Process.Kill($true)
    }
}

# Resolve the path to a tool's binary. Supports pre-installed Windows binaries
# (no-mistakes, treehouse) and tool-local builds.
function Get-ToolBinary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Id
    )
    $configPath = Join-Path (Get-LabRoot) 'config\tools.json'
    $cfg = Get-Content -Raw $configPath | ConvertFrom-Json
    $tool = $cfg.tools | Where-Object { $_.id -eq $Id } | Select-Object -First 1
    if (-not $tool) { throw "Unknown tool id: $Id" }
    if ($tool.PSObject.Properties['pre_installed_path'] -and $tool.pre_installed_path -and (Test-Path $tool.pre_installed_path)) {
        return $tool.pre_installed_path
    }
    $local = Join-Path (Get-LabRoot) (Join-Path $tool.clone_path 'bin/')
    if (Test-Path $local) {
        $exe = Get-ChildItem -Path $local -Filter "$Id*" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) { return $exe.FullName }
    }
    $null
}

# Print verbose step info only when -Verbose is passed.
function Write-LabStep {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Message)
    if ($VerbosePreference -ne 'SilentlyContinue') {
        Write-Host "[lab] $Message" -ForegroundColor Cyan
    }
}

# Convert a CLI-style boolean / path argument to a CLI invocation. Returns
# a flat array that callers splat into Start-TrackedProcess / & { }.
function New-CLIInvocation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter()][string[]]$Flags = @(),
        [Parameter()][hashtable]$Options = @{}
    )
    $args = @()
    foreach ($f in $Flags) { $args += $f }
    foreach ($k in $Options.Keys) {
        $v = $Options[$k]
        if ($null -eq $v) { continue }
        if ($v -is [bool]) {
            if ($v) { $args += "--$k" }
        } else {
            $args += "--$k"; $args += [string]$v
        }
    }
    ,@($Command) + $args
}

Export-ModuleMember -Function `
    Get-LabRoot, Get-LabLogPath, Get-LabResultPath, `
    ConvertTo-WslPath, Start-TrackedProcess, Stop-TrackedProcess, `
    Get-ToolBinary, Write-LabStep, New-CLIInvocation
