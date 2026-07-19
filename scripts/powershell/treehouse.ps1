<#
.SYNOPSIS
    Convenience wrapper around the treehouse binary.

.DESCRIPTION
    Resolves the treehouse binary via config/tools.json and forwards
    arguments to it. Use this when you want to avoid typing the full
    path to the pre-installed treehouse.exe on every command.

.PARAMETER Arguments
    The arguments to pass to the treehouse binary. They are forwarded
    verbatim. Example: -Arguments init

.EXAMPLE
    .\scripts\powershell\treehouse.ps1 init
.EXAMPLE
    .\scripts\powershell\treehouse.ps1 status
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$bin = Get-ToolBinary -Id 'treehouse'
if (-not $bin) { throw 'treehouse binary not found in config/tools.json or under tools/treehouse/bin/' }

& $bin @Arguments
exit $LASTEXITCODE
