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
    # Normalize tool aliases so `test lavish-axi` resolves to
    # test-lavish.ps1, `test no-mistakes` resolves to test-no-mistakes.ps1,
    # and the convenience alias `no_mistakes` resolves to the same.
    $aliasMap = @{
        'lavish-axi'   = 'lavish'
        'no_mistakes'  = 'no-mistakes'
    }
    $resolved = if ($aliasMap.ContainsKey($Name)) { $aliasMap[$Name] } else { $Name }
    $match = $scripts | Where-Object { $_.BaseName -eq "test-$resolved" } | Select-Object -First 1
    if (-not $match) {
        Write-Error "no test script for '$Name' (looked for test-$resolved.ps1 in $Dir)"
        return $false
    }
    Write-Host "--- running $($match.Name) ---" -ForegroundColor Cyan
    $proc = Start-Process -FilePath 'powershell' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $match.FullName) -NoNewWindow -PassThru -Wait
    return ($proc.ExitCode -eq 0)
}

# Tools whose test is purely local (no outbound cloud, no long
# detached daemons). test-all-safe includes only these.
$script:SafeTestIds = @('axi', 'treehouse', 'lavish', 'no-mistakes', 'firstmate')

# Tools whose test is cloud-backed or long-running. test-all-cloud
# includes these. The run-mode (`tools.ps1 run <tool>`) is always
# available regardless of this classification.
$script:CloudTestIds = @('gnhf')

function Invoke-AllSafeTests {
    param([string]$Dir)
    $results = @()
    Write-Host "test-all-safe: local tests only (excluding cloud-backed workflows)" -ForegroundColor Cyan
    foreach ($id in $script:SafeTestIds) {
        $ok = Invoke-Test -Name $id -Dir $Dir
        $results += [pscustomobject]@{ id = $id; passed = $ok }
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

function Invoke-AllCloudTests {
    param([string]$Dir)
    Write-Host "test-all-cloud: the following cloud-backed tests are queued:" -ForegroundColor Cyan
    foreach ($id in $script:CloudTestIds) {
        $entry = Get-ToolEntryFast -Id $id
        Write-Host ("  - {0,-12} ({1})" -f $entry.id, $entry.kind) -ForegroundColor Gray
    }
    Write-Host ""
    Write-Host "These tests run real agent backends and may consume cloud tokens." -ForegroundColor Yellow
    $ans = Read-Host "Continue? [y/N]"
    if ($ans -ne 'y' -and $ans -ne 'Y') {
        Write-Host "aborted." -ForegroundColor Yellow
        return $true
    }
    $results = @()
    foreach ($id in $script:CloudTestIds) {
        $ok = Invoke-Test -Name $id -Dir $Dir
        $results += [pscustomobject]@{ id = $id; passed = $ok }
        if (-not $ok) {
            Write-Host "test-all-cloud: stopping on first failure ($id)" -ForegroundColor Red
            break
        }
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

function Invoke-Run {
    param([string]$Name, [string]$Dir, [string[]]$Rest)
    $aliasMap = @{ 'lavish-axi' = 'lavish'; 'no_mistakes' = 'no-mistakes' }
    $resolved = if ($aliasMap.ContainsKey($Name)) { $aliasMap[$Name] } else { $Name }
    $runScript = Join-Path $Dir "run-$resolved.ps1"
    if (-not (Test-Path $runScript)) {
        Write-Error "no run script for '$Name' (looked for $runScript)"
        exit 2
    }
    # Splat directly: Start-Process -ArgumentList re-tokenizes strings
    # that already contain spaces, which would break
    # `-Objective "Refactor src/lib.go to use generics"`. Calling
    # powershell.exe with the script and the array as native args
    # preserves each element as a single argv entry.
    & powershell -NoProfile -ExecutionPolicy Bypass -File $runScript @Rest
    exit $LASTEXITCODE
}

function Show-Help {
    param([string]$Topic = '')
    $root = Get-LabRoot
    if (-not $Topic) {
        @'

Agent Tools Laboratory

Usage:
  tools.ps1 status                  show status for every tool
  tools.ps1 status <tool>           show status for one tool
  tools.ps1 bootstrap <tool>        clone/install/build a tool from config
  tools.ps1 test <tool>             run the bounded test for one tool
  tools.ps1 test-all-safe           local tests only (no cloud, no daemons)
  tools.ps1 test-all-cloud          cloud-backed tests; confirms before running
  tools.ps1 run <tool> [args]       launch a tool interactively for a human
  tools.ps1 help                    show this banner
  tools.ps1 help <verb>             show help for a specific verb
  tools.ps1 help run                show help for the 'run' verb
  tools.ps1 help <tool>             show the run-mode help for a tool
  tools.ps1 launch <tool> [args]    launch a tool binary with arguments
  tools.ps1 clean                   remove .local/ and workspaces/
  tools.ps1 clean <tool>            remove only that tool's state
  tools.ps1 <tool> [args]           forward to the per-tool wrapper

Run vs Test:
  test  : automated, bounded, non-interactive, suitable for regression
  run   : interactive, observable, for a human; streams output live

Run-mode tools:
  axi         demo CLI (axisdk)
  gnhf        bounded agent workflow (use -DryRun first; consumes cloud)
  treehouse   init / get / return / destroy / shell
  lavish      open an HTML file in the Lavish review editor
  no-mistakes status / start / validate / stop / logs / doctor
  firstmate   WSL bridge to the firstmate bash shim
'@
        return
    }
    $aliasMap = @{ 'lavish-axi' = 'lavish'; 'no_mistakes' = 'no-mistakes' }
    $resolved = if ($aliasMap.ContainsKey($Topic)) { $aliasMap[$Topic] } else { $Topic }
    switch ($Topic) {
        'run' {
            @'

tools.ps1 run <tool> [args]

Run-mode is for humans. It prints a banner describing the executable,
the working directory, the backend and the model, then launches the
real tool with output streamed live. Ctrl+C works because we do not
detach.

Examples:
  tools.ps1 run axi
  tools.ps1 run treehouse -Workspace . -Action status
  tools.ps1 run treehouse -Workspace . -Action get -Lease
  tools.ps1 run lavish -Path fixtures/lavish-demo/sample.html
  tools.ps1 run gnhf -Workspace . -Objective "Refactor src/lib.go"
  tools.ps1 run no-mistakes -Workspace . -Action status
  tools.ps1 run firstmate -Workspace . -Task bootstrap

Every run-mode script supports -DryRun which prints the exact command
that would be executed and exits 0.
'@
        }
        { $_ -in @('axi', 'gnhf', 'treehouse', 'lavish', 'no-mistakes', 'firstmate') } {
            switch ($resolved) {
                'axi' {
                    @'

tools.ps1 run axi [args]

Runs the AXI demo CLI (axisdk) interactively. The demo imports the
real axi-sdk-js from the cloned AXI repo and emits machine-readable
JSON following AXI's design principles.

Required parameters: none
Optional parameters:
  -Arguments <string[]>   forwarded to axi-demo (e.g. 'hello', 'fail')
  -DryRun                 print the command and exit 0

Example:
  tools.ps1 run axi
  tools.ps1 run axi -Arguments hello
  tools.ps1 run axi -Arguments 'hello','--name=AI'
  tools.ps1 run axi -Arguments fail

Interactive: yes
Cloud:       no
WSL:         no
Logs:        logs/run-axi.log
'@
                }
                'gnhf' {
                    @'

tools.ps1 run gnhf

Launches a real gnhf workflow against a disposable Git workspace. Use
-DryRun first to inspect the exact command and the model before
consuming any cloud tokens.

Required parameters:
  -Objective <string>     the prompt the agent will work on
Optional parameters:
  -Workspace <path>       disposable repo (default: workspaces/gnhf-run)
  -Agent <name>           claude, codex, rovodev, opencode (default: claude)
  -Model <name>           model name; surfaced in the banner (default: qwen3.5:cloud)
  -MaxIterations <n>      default 1; gnhf aborts after N
  -MaxTokens <n>          default 50000 (not 500000)
  -CurrentBranch          run on the current branch instead of a gnhf branch
  -DryRun                 print the command and exit 0

Interactive: yes (Ctrl+C terminates the run)
Cloud:       yes — gnhf invokes a real agent backend
WSL:         no
Logs:        logs/run-gnhf.log
'@
                }
                'treehouse' {
                    @'

tools.ps1 run treehouse

Drives a single treehouse subcommand interactively against a Git
workspace. You stay in control: pass -Action and -Name explicitly.

Required parameters:
  -Workspace <path>       Git repo to operate on
Optional parameters:
  -Action <verb>          status | get | return | destroy | shell
                          (default: status)
  -Name <worktree-path>   for get/return/destroy/shell
  -Lease                  pass --lease to `treehouse get`
  -DryRun                 print the command and exit 0

Example:
  tools.ps1 run treehouse -Workspace . -Action status
  tools.ps1 run treehouse -Workspace . -Action get -Lease
  tools.ps1 run treehouse -Workspace . -Action shell -Name <path-from-get>

Interactive: yes
Cloud:       no
WSL:         no
Logs:        logs/run-treehouse.log
'@
                }
                'lavish' {
                    @'

tools.ps1 run lavish

Opens an HTML file in the Lavish review editor. The express server
runs in the foreground; Ctrl+C stops it.

Required parameters: none (defaults to fixtures/lavish-demo/sample.html)
Optional parameters:
  -Path <html-file>       HTML file or directory
  -Port <n>               port for the express server (default: 0 = auto)
  -OpenBrowser            open the browser to the session URL
  -DryRun                 print the command and exit 0

Example:
  tools.ps1 run lavish
  tools.ps1 run lavish -Path fixtures/lavish-demo/sample.html
  tools.ps1 run lavish -Path my-report.html

Interactive: yes (Ctrl+C stops the server)
Cloud:       no
WSL:         no
Logs:        logs/run-lavish.log
'@
                }
                'no-mistakes' {
                    @'

tools.ps1 run no-mistakes

Drives a single no-mistakes subcommand interactively. The `start`
action confirms before launching a long-lived daemon; everything else
is read-only.

Required parameters:
  -Workspace <path>       Git repo (required for start/validate/stop/logs/runs)
Optional parameters:
  -Action <verb>          status | start | validate | stop | logs | doctor | runs
                          (default: status)
  -DryRun                 print the command and exit 0

Example:
  tools.ps1 run no-mistakes -Workspace . -Action status
  tools.ps1 run no-mistakes -Workspace . -Action doctor
  tools.ps1 run no-mistakes -Workspace . -Action runs

Interactive: yes
Cloud:       no
WSL:         no
Logs:        logs/run-no-mistakes.log
'@
                }
                'firstmate' {
                    @'

tools.ps1 run firstmate

Bridges to the firstmate bash shim via WSL. The shim may itself open
tmux, zellij, or multi-pane sessions; we let it.

Required parameters:
  -Workspace <path>       Git repo (or firstmate home)
  -Task <verb>            bootstrap | start | resume | etc.
                          (default: bootstrap)
Optional parameters:
  -Runtime <name>         runtime name forwarded as FIRSTMATE_RUNTIME
  -Model <name>           model name forwarded as FIRSTMATE_MODEL
                          (default: qwen3.5:cloud)
  -Distribution <name>    WSL distribution (default: Ubuntu)
  -DryRun                 print the WSL command and exit 0

Example:
  tools.ps1 run firstmate -Workspace . -Task bootstrap
  tools.ps1 run firstmate -Workspace . -Task start -Runtime local
  tools.ps1 run firstmate -Workspace . -DryRun

Interactive: yes
Cloud:       confirms before any cloud-backed run
WSL:         yes
Logs:        logs/run-firstmate.log
'@
                }
            }
        }
        'test' {
            @'

tools.ps1 test <tool>

Test-mode is automated, bounded, and non-interactive. It writes to
logs/test-<tool>.log and returns 0 on pass / non-zero on fail. The
fixture it uses is a fresh disposable Git repo (or HTML file for
lavish) so re-runs are deterministic.

For cloud-backed tools (gnhf) prefer `tools.ps1 run <tool> -DryRun`
first to inspect the planned invocation; then `tools.ps1 test <tool>`
only when you are sure the model + token cap are within budget.
'@
        }
        'test-all-safe' {
            @'

tools.ps1 test-all-safe

Runs every local-only test. Excludes cloud-backed workflows (gnhf)
and long-running daemon workflows. Safe to invoke unattended.

Includes: axi, treehouse, lavish, no-mistakes, firstmate.
'@
        }
        'test-all-cloud' {
            @'

tools.ps1 test-all-cloud

Lists the cloud-backed tests that would run, requires explicit
confirmation, then runs them one at a time and stops on first failure.
Use `tools.ps1 test-all-cloud` only when you have budget for the
selected model.

Includes: gnhf (with the configured claude backend and qwen3.5:cloud
model by default).
'@
        }
        default {
            Write-Host "no help topic: $Topic" -ForegroundColor Red
        }
    }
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
    Show-Help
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
    'test-all-cloud' {
        $ok = Invoke-AllCloudTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'verify'   {
        $ok = Invoke-AllSafeTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'run'      {
        if ($rest.Count -lt 1) { Write-Error "'run' needs a tool name"; exit 2 }
        Invoke-Run -Name $rest[0] -Dir $here -Rest ($rest[1..($rest.Count - 1)])
    }
    'help'     {
        if ($rest.Count -gt 0) { Show-Help -Topic $rest[0] } else { Show-Help }
        exit 0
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
            'no_mistakes' = 'no-mistakes.ps1'
            'lavish'      = 'lavish.ps1'
            'lavish-axi'  = 'lavish.ps1'
            'gnhf'        = 'gnhf.ps1'
            'firstmate'   = 'firstmate.ps1'
            'axi'         = $null
        }
        if (-not $wrappers.ContainsKey($verb)) {
            Write-Error "unknown verb: $verb (try: status, bootstrap, test, test-all-safe, test-all-cloud, run, help, launch, clean, or one of: $($wrappers.Keys -join ', '))"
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
