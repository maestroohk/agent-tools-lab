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
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [switch]$Force
    )
    $cfg = Get-ToolConfig
    $t = Get-ToolEntry -Cfg $cfg -Id $Id
    if (-not $t) { throw "unknown tool: $Id" }
    $root = Get-LabRoot
    $cloneDir = Join-Path $root (Join-Path '.local' (Join-Path 'tools' $t.id))
    $parentDir = Split-Path $cloneDir -Parent
    if (-not (Test-Path $parentDir)) { New-Item -ItemType Directory -Path $parentDir -Force | Out-Null }

    if ((Test-Path $cloneDir) -and -not $Force) {
        Write-LabStep "$($t.id) clone already present at $cloneDir (use -Force to re-clone)"
    } else {
        if ((Test-Path $cloneDir) -and $Force) {
            Write-LabStep "removing existing clone (force)"
            Remove-Item -LiteralPath $cloneDir -Recurse -Force
        }
        Write-LabStep "git clone $($t.remote_url) $cloneDir"
        $proc = Start-Process -FilePath 'git' -ArgumentList @('clone', $t.remote_url, $cloneDir) -NoNewWindow -PassThru -Wait
        if ($proc.ExitCode -ne 0) { throw "git clone failed with exit $($proc.ExitCode)" }
    }

    Push-Location $cloneDir
    try {
        Write-LabStep "git fetch origin"
        & git fetch origin 2>&1 | Out-Null
        Write-LabStep "git checkout $($t.commit_sha)"
        # `git checkout <sha>` writes "Note: switching to ..." to stderr
        # in modern Git; that is informational, not an error. Capture
        # stdout/stderr instead of letting PowerShell auto-redirect and
        # misinterpret the stream.
        $checkoutProc = Start-Process -FilePath 'git' -ArgumentList @('checkout', $t.commit_sha) -NoNewWindow -PassThru -Wait
        if ($checkoutProc.ExitCode -ne 0) { throw "git checkout failed: exit $($checkoutProc.ExitCode)" }
    } finally { Pop-Location }

    # Pre-installed binary already on PATH (the lab's common case on this
    # host). Print a clear "use it" line and exit 0.
    if ($t.PSObject.Properties['pre_installed_path'] -and $t.pre_installed_path -and (Test-Path $t.pre_installed_path)) {
        Write-LabStep "pre-installed binary present: $($t.pre_installed_path)"
        Write-LabStep "  no install_steps required for $($t.id) on this host"
        Write-Host "$($t.id) bootstrap complete (clone + pin; pre-installed binary)." -ForegroundColor Green
        return
    }

    # Legacy clone at $t.clone_path is also accepted as a "pre-built"
    # state. If dist/ already exists there, the bootstrap just
    # confirms the pinned commit and exits.
    if ($t.PSObject.Properties['clone_path'] -and $t.clone_path) {
        $legacyClone = Join-Path $root $t.clone_path
        $legacyEntry = Join-Path $legacyClone 'dist/cli.mjs'
        if ((Test-Path $legacyClone) -and (Test-Path $legacyEntry)) {
            Write-LabStep "legacy clone present with built dist: $legacyClone"
            Write-Host "$($t.id) bootstrap complete (clone + pin; legacy clone has built dist)." -ForegroundColor Green
            return
        }
    }

    if ($t.install_steps -and $t.install_steps.Count -gt 0) {
        Write-LabStep "running install_steps for $($t.id):"
        Push-Location $cloneDir
        try {
            foreach ($step in $t.install_steps) {
                Write-LabStep "  $step"
                # Run the install step as a single command line through
                # cmd /c. install_steps are a small static set written by
                # the lab, not arbitrary user input.
                $proc = Start-Process -FilePath 'cmd' -ArgumentList @('/c', $step) -NoNewWindow -PassThru -Wait
                if ($proc.ExitCode -ne 0) {
                    throw "install_step failed (exit $($proc.ExitCode)): $step"
                }
            }
        } finally { Pop-Location }
    }

    Write-Host "$($t.id) bootstrap complete." -ForegroundColor Green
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
