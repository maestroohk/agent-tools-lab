<#
.SYNOPSIS
    Convenience wrapper around the no-mistakes binary.

.DESCRIPTION
    Resolves the no-mistakes binary via config/tools.json and forwards
    arguments to it.

.PARAMETER Arguments
    Arguments to pass through to no-mistakes. Example: -Arguments status.

.EXAMPLE
    .\scripts\powershell\no-mistakes.ps1 status
.EXAMPLE
    .\scripts\powershell\no-mistakes.ps1 runs
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$bin = Get-ToolBinary -Id 'no-mistakes'
if (-not $bin) { throw 'no-mistakes binary not found in config/tools.json' }

& $bin @Arguments
exit $LASTEXITCODE
