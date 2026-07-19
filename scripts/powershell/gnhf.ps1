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

# If the caller passed --prompt-file <path>, read the prompt from the
# file and substitute it for the final positional argument. This
# avoids PowerShell 5.1's Start-Process argument-quoting bug, which
# would otherwise split a prompt that contains spaces into multiple
# argv entries before the gnhf CLI sees them.
$processed = @()
for ($i = 0; $i -lt $Arguments.Count; $i++) {
    $a = $Arguments[$i]
    if ($a -eq '--prompt-file' -and ($i + 1) -lt $Arguments.Count) {
        $path = $Arguments[$i + 1]
        if (-not (Test-Path -LiteralPath $path)) {
            throw "--prompt-file path not found: $path"
        }
        $prompt = Get-Content -Raw -LiteralPath $path
        if ($null -ne $prompt) { $prompt = $prompt.TrimEnd("`r", "`n") }
        $processed += $prompt
        $i++   # skip the path
    } else {
        $processed += $a
    }
}

# PowerShell 5.1 + Windows PowerShell compatibility: .NET Framework
# 4.x ProcessStartInfo does not expose ArgumentList. We must
# hand-build the Arguments string and quote any element that
# contains whitespace, double-quote, or backslash. This is the
# only way to pass a single argv entry that itself contains
# spaces (the gnhf test prompt is a multi-word sentence).
function Format-ArgvString {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string[]]$Elements)
    $sb = [System.Text.StringBuilder]::new()
    for ($i = 0; $i -lt $Elements.Count; $i++) {
        $e = [string]$Elements[$i]
        if ($i -gt 0) { [void]$sb.Append([string]' ') }
        $needsQuotes = $e.Contains(' ') -or $e.Contains('"') -or $e.Contains('\') -or $e.Contains('&') -or $e.Contains('|') -or $e.Contains('<') -or $e.Contains('>') -or $e.Contains('^')
        if ($needsQuotes) {
            [void]$sb.Append([string]'"')
            [void]$sb.Append([string]($e -replace '"', '""'))
            [void]$sb.Append([string]'"')
        } else {
            [void]$sb.Append([string]$e)
        }
    }
    return $sb.ToString()
}

$allArgs = @($entry) + $processed
$argString = Format-ArgvString -Elements $allArgs
[Console]::Error.WriteLine("[gnhf.ps1 debug] argString: $argString")

$psi = [System.Diagnostics.ProcessStartInfo]::new()
$psi.FileName = 'node'
$psi.Arguments = $argString
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.CreateNoWindow = $true

$proc = [System.Diagnostics.Process]::Start($psi)
$stdout = $proc.StandardOutput.ReadToEnd()
$stderr = $proc.StandardError.ReadToEnd()
$proc.WaitForExit()
[Console]::Out.Write($stdout)
[Console]::Error.Write($stderr)
exit $proc.ExitCode
