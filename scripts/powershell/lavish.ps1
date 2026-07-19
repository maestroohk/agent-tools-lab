<#
.SYNOPSIS
    Convenience wrapper around the lavish-axi CLI.

.DESCRIPTION
    Resolves the lavish-axi entry point (tools/lavish-axi/dist/cli.mjs)
    and forwards arguments to it via Node.

.PARAMETER Arguments
    Arguments to pass to lavish-axi. Example: -Arguments open sample.html

.EXAMPLE
    .\scripts\powershell\lavish.ps1 open fixtures/lavish-demo/sample.html
.EXAMPLE
    .\scripts\powershell\lavish.ps1 --version
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
$entry = Join-Path $root 'tools/lavish-axi/dist/cli.mjs'
if (-not (Test-Path $entry)) {
    throw "lavish-axi entry not found at $entry. Run 'pnpm install && pnpm build' under tools/lavish-axi first."
}

& node $entry @Arguments
exit $LASTEXITCODE
