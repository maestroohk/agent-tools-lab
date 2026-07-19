<#
.SYNOPSIS
    Entry point for the Agent Tools Laboratory.

.DESCRIPTION
    Provides:
      status        - show which tools are installed and where
      test          - run a single test (e.g. 'test treehouse')
      test-all      - run every test-*.ps1 in scripts/powershell/
      verify        - run every test, then summarise, fail if any fails
      <tool>        - convenience wrapper for a single tool

.PARAMETER Arguments
    The subcommand and its arguments.

.EXAMPLE
    .\scripts\powershell\tools.ps1 status
.EXAMPLE
    .\scripts\powershell\tools.ps1 test treehouse
.EXAMPLE
    .\scripts\powershell\tools.ps1 test-all
.EXAMPLE
    .\scripts\powershell\tools.ps1 treehouse status
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($null -eq $Arguments) { $Arguments = @() }

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

function Get-TestScripts {
    param([string]$Dir)
    Get-ChildItem -Path $Dir -Filter 'test-*.ps1' | Sort-Object Name
}

function Show-Status {
    $root = Get-LabRoot
    $cfgPath = Join-Path $root 'config\tools.json'
    if (-not (Test-Path $cfgPath)) { Write-Error "no config at $cfgPath"; return }
    $cfg = Get-Content -Raw $cfgPath | ConvertFrom-Json
    $rows = @()
    foreach ($t in $cfg.tools) {
        $bin = Get-ToolBinary -Id $t.id
        $rows += [pscustomobject]@{
            id        = $t.id
            kind      = $t.kind
            status    = $t.status
            bin       = if ($bin) { $bin } else { '(not found)' }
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

function Invoke-AllTests {
    param([string]$Dir)
    $scripts = Get-TestScripts -Dir $Dir
    $results = @()
    foreach ($s in $scripts) {
        $ok = Invoke-Test -Name $s.BaseName.Substring('test-'.Length) -Dir $Dir
        $results += [pscustomobject]@{ name = $s.BaseName; passed = $ok }
    }
    Write-Host ""
    Write-Host "Test summary:" -ForegroundColor Cyan
    foreach ($r in $results) {
        $color = if ($r.passed) { 'Green' } else { 'Red' }
        $mark = if ($r.passed) { 'PASS' } else { 'FAIL' }
        Write-Host ("  {0,-30} {1}" -f $r.name, $mark) -ForegroundColor $color
    }
    $failed = @($results | Where-Object { -not $_.passed })
    return $failed.Count -eq 0
}

# No args: print help
if ($Arguments.Count -eq 0) {
    @'

Agent Tools Laboratory - entry point

Usage:
  tools.ps1 status           Show installed/verified tool status
  tools.ps1 test <name>      Run a single test (e.g. test treehouse)
  tools.ps1 test-all         Run every test-*.ps1 in scripts/powershell/
  tools.ps1 verify           Same as test-all but exits non-zero on failure
  tools.ps1 <tool> [args]    Forward args to a tool wrapper
                             (treehouse, no-mistakes, lavish, gnhf, firstmate, axi)

Examples:
  tools.ps1 status
  tools.ps1 test treehouse
  tools.ps1 test-all
  tools.ps1 treehouse status
  tools.ps1 gnhf --version
  tools.ps1 firstmate bootstrap
'@
    exit 0
}

$verb = $Arguments[0]
$rest = if ($Arguments.Count -gt 1) { $Arguments[1..($Arguments.Count - 1)] } else { @() }
# Force $rest to be a real array (a single-element slice becomes a scalar).
$rest = @($rest)

switch ($verb) {
    'status'   { Show-Status; exit 0 }
    'test'     {
        if ($rest.Count -lt 1) { Write-Error "'test' needs a name"; exit 2 }
        $ok = Invoke-Test -Name $rest[0] -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'test-all' {
        $ok = Invoke-AllTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    'verify'   {
        $ok = Invoke-AllTests -Dir $here
        if ($ok) { exit 0 } else { exit 1 }
    }
    default {
        # Treat as a per-tool wrapper invocation.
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
            Write-Error "unknown verb: $verb (try: status, test, test-all, verify, or one of: $($wrappers.Keys -join ', '))"
            exit 2
        }
        $wrapperName = $wrappers[$verb]
        if (-not $wrapperName) {
            Write-Error "no PowerShell wrapper for '$verb' yet (this is a known gap; see docs/tool-chain.md)"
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
