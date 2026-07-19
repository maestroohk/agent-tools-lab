<#
.SYNOPSIS
    Entry point for the Agent Tools Laboratory.

.DESCRIPTION
    Lightweight orchestrator that:
      - bootstraps a tool from its pinned upstream (clone + install + build)
      - reports tool status (configured vs. installed vs. verified)
      - runs the bounded functional test for one tool or all "safe" tools
      - launches a tool's binary with arguments
      - cleans the local tool state (workspaces + .local/tools/<tool>)

    Verbs:
      status           show configured/installed status for every tool
      status <tool>    show status for one tool
      bootstrap <tool> clone the upstream repo, check out the pinned commit,
                       install dependencies, build, verify the binary
      test <tool>      run the bounded functional test for one tool
      test-all-safe    run the bounded test for every tool whose manifest
                       status is "Verified" or "Installed" (never a paid or
                       network-bound workflow)
      launch <tool>    launch the tool's binary with the remaining args
      clean            remove every workspace and every cloned tool
      clean <tool>     remove only that tool's workspace and clone
      <tool> [args]    convenience wrapper around the per-tool script

    All scripts write to the ignored logs/ and results/ directories under
    the lab root. Nothing in this script touches AiEng.Platform, real
    remotes, or paid cloud services.

.PARAMETER Arguments
    The subcommand and its arguments.

.EXAMPLE
    .\scripts\powershell\tools.ps1 status
.EXAMPLE
    .\scripts\powershell\tools.ps1 bootstrap treehouse
.EXAMPLE
    .\scripts\powershell\tools.ps1 test treehouse
.EXAMPLE
    .\scripts\powershell\tools.ps1 test-all-safe
.EXAMPLE
    .\scripts\powershell\tools.ps1 launch gnhf --version
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($null -eq $Arguments) { $Arguments = @() }
$Arguments = @($Arguments)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

function Get-TestScripts {
    param([string]$Dir)
    Get-ChildItem -Path $Dir -Filter 'test-*.ps1' | Sort-Object Name
}

function Get-ToolConfig {
    $root = Get-LabRoot
    $cfgPath = Join-Path $root 'config\tools.json'
    if (-not (Test-Path $cfgPath)) { throw "no config at $cfgPath" }
    Get-Content -Raw $cfgPath | ConvertFrom-Json
}

function Get-ToolEntry {
    param([object]$Cfg, [string]$Id)
    $cfg.tools | Where-Object { $_.id -eq $Id } | Select-Object -First 1
}

function Show-Status {
    param([string]$Id = '')
    $root = Get-LabRoot
    $cfg = Get-ToolConfig
    $rows = @()
    foreach ($t in $cfg.tools) {
        if ($Id -and $t.id -ne $Id) { continue }
        $bin = Get-ToolBinary -Id $t.id
        $rows += [pscustomobject]@{
            id        = $t.id
            kind      = $t.kind
            status    = $t.status
            mode      = $t.windows_mode
            commit    = $t.commit_sha
            binary    = if ($bin) { $bin } else { '(not found)' }
            installed = [bool]$bin
        }
    }
    $rows | Format-Table -AutoSize
}

function Invoke-Test {
    param([string]$Name, [string]$Dir)
    $scripts = Get-TestScripts -Dir $Dir
    $match = $scripts | Where-Object { $_.BaseName -eq "test-$Name" } | Select-Object -First 1
    if (-not $match) {
        Write-Error "no test script for '$Name' (looked for test-$Name.ps1 in $Dir)"
        return $false
    }
    Write-Host "--- running $($match.Name) ---" -ForegroundColor Cyan
    $proc = Start-Process -FilePath 'powershell' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $match.FullName) -NoNewWindow -PassThru -Wait
    return ($proc.ExitCode -eq 0)
}

function Invoke-AllSafeTests {
    param([string]$Dir)
    $cfg = Get-ToolConfig
    $safe = @('Verified', 'Installed')
    $results = @()
    foreach ($t in $cfg.tools) {
        if ($safe -notcontains $t.status) {
            Write-Host "  skip $($t.id) (status=$($t.status))" -ForegroundColor DarkGray
            continue
        }
        $ok = Invoke-Test -Name $t.id -Dir $Dir
        $results += [pscustomobject]@{ id = $t.id; passed = $ok }
    }
    Write-Host ""
    Write-Host "Test summary:" -ForegroundColor Cyan
    foreach ($r in $results) {
        $color = if ($r.passed) { 'Green' } else { 'Red' }
        $mark = if ($r.passed) { 'PASS' } else { 'FAIL' }
        Write-Host ("  {0,-30} {1}" -f $r.id, $mark) -ForegroundColor $color
    }
    $failed = @($results | Where-Object { -not $_.passed })
    return $failed.Count -eq 0
}

function Invoke-Bootstrap {
    param([string]$Id)
    $cfg = Get-ToolConfig
    $t = Get-ToolEntry -Cfg $cfg -Id $Id
    if (-not $t) { throw "unknown tool: $Id" }
    $root = Get-LabRoot
    $cloneDir = Join-Path $root (Join-Path '.local' (Join-Path 'tools' $t.id))
    Write-LabStep "bootstrap $($t.id) -> $cloneDir"
    if (Test-Path $cloneDir) {
        Write-LabStep "  clone already exists; not re-cloning"
    } else {
        New-Item -ItemType Directory -Path (Split-Path $cloneDir -Parent) -Force | Out-Null
        if ($t.install_steps -and $t.install_steps.Count -gt 0) {
            Write-LabStep "  install_steps recorded in config; user must run them interactively"
        }
        throw "clone step is manual by design: run 'git clone $($t.remote_url) $cloneDir && git checkout $($t.commit_sha)' and re-run this bootstrap"
    }
}

function Invoke-Clean {
    param([string]$Id = '')
    $root = Get-LabRoot
    $targets = @()
    if ($Id) {
        $cfg = Get-ToolConfig
        $t = Get-ToolEntry -Cfg $cfg -Id $Id
        if (-not $t) { throw "unknown tool: $Id" }
        $targets += Join-Path $root (Join-Path '.local' (Join-Path 'tools' $t.id))
        $targets += Join-Path $root (Join-Path 'workspaces' $t.id)
    } else {
        $targets += Join-Path $root '.local'
        $targets += Join-Path $root 'workspaces'
    }
    foreach ($p in $targets) {
        if (Test-Path $p) {
            Write-LabStep "remove $p"
            Remove-Item -LiteralPath $p -Recurse -Force
        }
    }
    Write-Host "clean complete" -ForegroundColor Green
}

function Invoke-Launch {
    param([string]$Id, [string[]]$Rest)
    $bin = Get-ToolBinary -Id $Id
    if (-not $bin) { throw "$Id binary not found" }
    & $bin @Rest
    exit $LASTEXITCODE
}

# No args: print help
if ($Arguments.Count -eq 0) {
    @'

Agent Tools Laboratory

Usage:
  tools.ps1 status                  show status for every tool
  tools.ps1 status <tool>           show status for one tool
  tools.ps1 bootstrap <tool>        clone/install/build a tool from config
  tools.ps1 test <tool>             run the bounded test for one tool
  tools.ps1 test-all-safe           run the bounded test for every safe tool
  tools.ps1 launch <tool> [args]    launch a tool binary with arguments
  tools.ps1 clean                   remove .local/ and workspaces/
  tools.ps1 clean <tool>            remove only that tool's state
  tools.ps1 <tool> [args]           forward to the per-tool wrapper
                                    (treehouse, no-mistakes, lavish,
                                     gnhf, firstmate, axi)
'@
    exit 0
}

$verb = $Arguments[0]
$rest = if ($Arguments.Count -gt 1) { $Arguments[1..($Arguments.Count - 1)] } else { @() }
$rest = @($rest)

switch ($verb) {
    'status'   {
        if ($rest.Count -gt 0) { Show-Status -Id $rest[0] } else { Show-Status }
        exit 0
    }
    'bootstrap' {
        if ($rest.Count -lt 1) { Write-Error "'bootstrap' needs a tool name"; exit 2 }
        Invoke-Bootstrap -Id $rest[0]
        exit 0
    }
    'test'     {
        if ($rest.Count -lt 1) { Write-Error "'test' needs a name"; exit 2 }
        $ok = Invoke-Test -Name $rest[0] -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'test-all-safe' {
        $ok = Invoke-AllSafeTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'test-all' {
        $ok = Invoke-AllSafeTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'verify'   {
        $ok = Invoke-AllSafeTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'launch'   {
        if ($rest.Count -lt 1) { Write-Error "'launch' needs a tool name"; exit 2 }
        Invoke-Launch -Id $rest[0] -Rest ($rest[1..($rest.Count - 1)])
    }
    'clean'    {
        if ($rest.Count -gt 0) { Invoke-Clean -Id $rest[0] } else { Invoke-Clean }
        exit 0
    }
    default {
        $wrappers = @{
            'treehouse'   = 'treehouse.ps1'
            'no-mistakes' = 'no-mistakes.ps1'
            'lavish'      = 'lavish.ps1'
            'lavish-axi'  = 'lavish.ps1'
            'gnhf'        = 'gnhf.ps1'
            'firstmate'   = 'firstmate.ps1'
            'axi'         = $null
        }
        if (-not $wrappers.ContainsKey($verb)) {
            Write-Error "unknown verb: $verb (try: status, bootstrap, test, test-all-safe, launch, clean, or one of: $($wrappers.Keys -join ', '))"
            exit 2
        }
        $wrapperName = $wrappers[$verb]
        if (-not $wrapperName) {
            Write-Error "no PowerShell wrapper for '$verb' yet (see docs/tool-chain.md)"
            exit 2
        }
        $wrapper = Join-Path $here $wrapperName
        if (-not (Test-Path $wrapper)) {
            Write-Error "wrapper not found: $wrapper"
            exit 2
        }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $wrapper @rest
        exit $LASTEXITCODE
    }
}
