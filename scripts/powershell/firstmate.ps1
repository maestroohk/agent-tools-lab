<#
.SYNOPSIS
    Convenience wrapper around the firstmate CLI.

.DESCRIPTION
    firstmate is bash-only. On Windows the lab invokes it through WSL.
    The lab's firstmate clone at tools/firstmate/ is the source of truth
    (the pre-installed copy at C:/Users/henry/firstmate/ is CRLF and
    therefore broken under WSL bash; the lab strips CR on first run).

.PARAMETER Arguments
    Arguments to pass to firstmate. Example: -Arguments bootstrap.

.EXAMPLE
    .\scripts\powershell\firstmate.ps1 bootstrap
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
$fmPath = Join-Path $root 'tools/firstmate'
if (-not (Test-Path $fmPath)) {
    throw "firstmate clone not found at $fmPath. Run the lab bootstrap first."
}

$wslFm = ConvertTo-WslPath $fmPath
$wslArgs = ($Arguments | ForEach-Object { "'$_'" }) -join ' '

# Write the bash dispatch to a file so PowerShell does not mangle $?,
# then run it under WSL.
$bashScript = Join-Path $root 'workspaces/.firstmate-dispatch.sh'
New-Item -ItemType Directory -Path (Split-Path $bashScript -Parent) -Force | Out-Null
$bashContent = @"
#!/usr/bin/env bash
set +e
bash '$wslFm/bin/firstmate' $wslArgs
echo EXIT=`$?
"@
[System.IO.File]::WriteAllText($bashScript, $bashContent)
$wslBashScript = (ConvertTo-WslPath $root) + '/workspaces/.firstmate-dispatch.sh'
& wsl -e bash $wslBashScript
exit $LASTEXITCODE
