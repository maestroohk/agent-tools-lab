<#
.SYNOPSIS
    Convenience wrapper around the gnhf CLI.

.DESCRIPTION
    gnhf's npm-installed shim is broken under Git Bash (it expands the
    argv path through MSYS argv-mangling, which mangles the absolute
    path to node and produces MODULE_NOT_FOUND). This wrapper invokes
    the gnhf entry point directly with Node, which works correctly.

.PARAMETER Arguments
    Arguments to pass to gnhf. Example: -Arguments @('--version').

.EXAMPLE
    .\scripts\powershell\gnhf.ps1 --version
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

# Resolve the gnhf entry point. We try the global npm install first,
# then fall back to the local clone.
$entry = $null
$npmPrefix = Join-Path $env:APPDATA 'npm'
$candidate = Join-Path $npmPrefix 'node_modules\gnhf\dist\cli.mjs'
if (Test-Path $candidate) { $entry = $candidate }

if (-not $entry) {
    $local = Join-Path (Get-LabRoot) 'tools/gnhf/dist/cli.mjs'
    if (Test-Path $local) { $entry = $local }
}

if (-not $entry) {
    throw "gnhf entry not found. Tried: $candidate and the local clone's dist/cli.mjs."
}

& node $entry @Arguments
exit $LASTEXITCODE
