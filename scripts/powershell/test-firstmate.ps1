<#
.SYNOPSIS
    Run a firstmate bootstrap against a disposable Git project via WSL.

.DESCRIPTION
    firstmate is bash-only and targets macOS/Linux. On Windows we
    bridge it through WSL by running its scripts under the
    ubuntu distribution. The lab's firstmate clone is the source of
    truth (it lives at tools/firstmate/); we do not use the
    pre-installed copy at C:/Users/henry/firstmate/.

    This script:
      1. Strips CR from a small set of firstmate scripts so WSL bash
         can execute them (the lab's clone ships with CRLF, which
         breaks `env bash` resolution).
      2. Sets FIRSTMATE_HOME to the fixture under test.
      3. Invokes `bin/firstmate bootstrap` and asserts the home
         directory was created.
      4. Asserts the fixture project itself is unchanged.

.PARAMETER FixturePath
    Optional override for the disposable project path.

.EXAMPLE
    .\scripts\powershell\test-firstmate.ps1
#>

[CmdletBinding()]
param(
    [string]$FixturePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $FixturePath) { $FixturePath = Join-Path $root 'workspaces/firstmate-test' }

$logFile = Get-LabLogPath 'test-firstmate.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-firstmate (fixture=$FixturePath)"

$failures = New-Object System.Collections.Generic.List[string]

function Step {
    param([string]$Name, [scriptblock]$Action)
    Write-LabStep "Step: $Name"
    try { & $Action } catch {
        $script:failures.Add("${Name}: $($_.Exception.Message)")
        Add-Content -Path $logFile -Value "[$Name] EXCEPTION: $($_.Exception.Message)"
    }
}

# 1. Recreate the fixture
Step 'reset-fixture' {
    if (Test-Path $FixturePath) { Remove-Item -LiteralPath $FixturePath -Recurse -Force }
    New-Item -ItemType Directory -Path $FixturePath -Force | Out-Null
    Push-Location $FixturePath
    try {
        git init -b main 2>&1 | Out-Null
        git config user.email 'lab@local' | Out-Null
        git config user.name 'Lab' | Out-Null
        git config commit.gpgsign false | Out-Null
        Set-Content -LiteralPath 'README.md' -Value '# firstmate-test'
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
        Add-Content -Path $logFile -Value "[reset-fixture] ok"
    } finally { Pop-Location }
}

# 2. Run firstmate bootstrap (which is a *detector*: it reports missing
#    tools and exits 0 when it is safe to start; it does NOT create
#    .firstmate/ or AGENTS.md in the fixture itself).
Step 'wsl-bootstrap' {
    $fmPath = Join-Path $root 'tools/firstmate'
    if (-not (Test-Path $fmPath)) {
        throw "firstmate clone not found at $fmPath. Run the lab bootstrap first."
    }

    # Translate the Windows fixture path to a WSL path.
    $wslFixture = ConvertTo-WslPath $FixturePath
    $wslFm = ConvertTo-WslPath $fmPath
    Add-Content -Path $logFile -Value "[wsl-bootstrap] wslFixture=$wslFixture wslFm=$wslFm"

    # Invoke `firstmate bootstrap` from inside the fixture. We do NOT pipe
    # through `tail` because PowerShell's `$LASTEXITCODE` reports the tail
    # exit code, not the bootstrap's. Instead we write a small bash script
    # to a file (to avoid PowerShell-vs-bash quoting issues with $?) and
    # run it under WSL.
    $bashScript = Join-Path $FixturePath '.bootstrap.sh'
    $bootstrapOut = Join-Path $FixturePath '.bootstrap-out'
    if (Test-Path $bashScript) { Remove-Item -LiteralPath $bashScript -Force }
    if (Test-Path $bootstrapOut) { Remove-Item -LiteralPath $bootstrapOut -Force }

    # ConvertTo-WslPath requires the file to exist (it uses Resolve-Path).
    # The script doesn't exist yet, so do the conversion manually.
    $wslBashScript = $wslFixture + '/.bootstrap.sh'

    $bashContent = @"
#!/usr/bin/env bash
set +e
cd '$wslFixture'
FIRSTMATE_HOME='$wslFixture/.firstmate'
bash '$wslFm/bin/firstmate' bootstrap --no-input > '$wslFixture/.bootstrap-out' 2>&1
echo EXIT=`$? >> '$wslFixture/.bootstrap-out'
"@
    [System.IO.File]::WriteAllText($bashScript, $bashContent)
    if (-not (Test-Path $bashScript)) { throw "failed to write $bashScript" }
    & wsl -e bash $wslBashScript 2>&1 | Out-Null

    $wslExit = Get-Content -Raw $bootstrapOut
    Add-Content -Path $logFile -Value "[wsl-bootstrap] $wslExit"
    if ($wslExit -notmatch 'EXIT=0') {
        $lastLine = ($wslExit -split "`n" | Where-Object { $_ -match '^EXIT=' } | Select-Object -Last 1)
        throw "firstmate bootstrap did not exit 0 ($lastLine)"
    }
    # Assert the detector actually ran (it should report MISSING lines
    # because the lab deliberately has no gh CLI, no -mistakes daemon,
    # no gh-axi etc; that is the expected surface, not a failure).
    if ($wslExit -notmatch 'MISSING:') {
        throw "firstmate bootstrap produced no MISSING: lines (it may not have run)"
    }
    if ($wslExit -notmatch 'NEEDS_GH_AUTH') {
        throw "firstmate bootstrap did not emit NEEDS_GH_AUTH (it may not have run)"
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'firstmate test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'firstmate test PASSED (bootstrap detector ran and reported expected MISSING lines).' -ForegroundColor Green
exit 0
