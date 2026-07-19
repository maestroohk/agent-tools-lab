<#
.SYNOPSIS
    Run a real gnhf workflow against a disposable Go fixture.

.DESCRIPTION
    Creates a fresh Go project under workspaces/gnhf-real, runs a real
    gnhf invocation with the claude backend (not --mock), waits for the
    iteration to finish, and asserts a commit was made on the gnhf branch.

.PARAMETER FixturePath
    Optional override for the fixture path.

.PARAMETER Prompt
    Optional override for the prompt text. Default is a small change that
    fits within the test token budget.

.PARAMETER MaxTokens
    Token cap for the gnhf run. Default 500000.

.EXAMPLE
    .\scripts\powershell\test-gnhf.ps1
#>

[CmdletBinding()]
param(
    [string]$FixturePath,
    [string]$Prompt,
    [int]$MaxTokens = 500000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AgentToolsLab.psm1') -Force

$root = Get-LabRoot
if (-not $FixturePath) { $FixturePath = Join-Path $root 'workspaces/gnhf-real' }
if (-not $Prompt) { $Prompt = 'Add the line "// Package lib provides basic arithmetic." as a comment at the top of src/lib.go' }

# Find gnhf via the wrapper to keep resolution logic in one place.
$gnhfScript = Join-Path $here 'gnhf.ps1'
$versionProc = Start-Process -FilePath 'powershell' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $gnhfScript, '--version') `
    -NoNewWindow -PassThru -Wait `
    -RedirectStandardOutput (Get-LabResultPath 'gnhf-version.out.txt') `
    -RedirectStandardError (Get-LabResultPath 'gnhf-version.err.txt')
$gnhfVersion = ''
$verFile = Get-LabResultPath 'gnhf-version.out.txt'
if (Test-Path $verFile) {
    $raw = Get-Content -Raw $verFile
    if ($null -ne $raw) { $gnhfVersion = $raw.Trim() }
}
Add-Content -Path (Get-LabLogPath 'test-gnhf.log') -Value "[$(Get-Date -Format o)] gnhf version: $gnhfVersion"

$logFile = Get-LabLogPath 'test-gnhf.log'
Add-Content -Path $logFile -Value "[$(Get-Date -Format o)] starting test-gnhf (fixture=$FixturePath maxTokens=$MaxTokens)"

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
        # Suppress CRLF warnings: PowerShell 5.1 writes \r\n on
        # Windows; we want git to accept the file as-is without
        # emitting a "LF will be replaced by CRLF" warning that
        # $ErrorActionPreference='Stop' would otherwise turn into a
        # terminating error.
        git config core.autocrlf false | Out-Null
        git config core.safecrlf false | Out-Null

        New-Item -ItemType Directory -Path 'src' -Force | Out-Null
        Set-Content -LiteralPath 'src/lib.go' -Value "package lib`n`nfunc Add(a, b int) int { return a + b }`n"
        Set-Content -LiteralPath 'README.md' -Value "# gnhf-real`nDisposable repo for a real gnhf run.`n"
        Set-Content -LiteralPath '.gitignore' -Value ".gnhf/`n"
        git add . 2>&1 | Out-Null
        git commit -m 'initial' 2>&1 | Out-Null
        Add-Content -Path $logFile -Value "[reset-fixture] ok"
    } finally { Pop-Location }
}

# 2. Run gnhf
Step 'gnhf-run' {
    Push-Location $FixturePath
    try {
        $stdoutFile = Get-LabResultPath 'gnhf-run.out.txt'
        $stderrFile = Get-LabResultPath 'gnhf-run.err.txt'
        # Pass the args as a flat array to Start-Process. The earlier
        # `& powershell -File $gnhfScript --agent claude ... $Prompt`
        # form broke because PowerShell 5.1's argument parser splits
        # a $Prompt with spaces into multiple argv entries before
        # handing them to the child powershell, and gnhf then sees
        # 6 positional arguments and errors with "Expected 1
        # argument but got 6."
        #
        # The further hazard: even with Start-Process -ArgumentList
        # the inner gnhf.ps1 receives the prompt as 12 separate
        # words because Start-Process's argument-quoting on
        # Windows PowerShell 5.1 does not re-quote array elements
        # that already contain spaces. The robust fix is to write
        # the prompt to a temp file and pass the file's path; the
        # gnhf wrapper reads it back.
        $promptFile = Join-Path ([System.IO.Path]::GetTempPath()) ("gnhf-prompt-" + [Guid]::NewGuid() + ".txt")
        Set-Content -LiteralPath $promptFile -Value $Prompt -NoNewline
        try {
            $gnhfArgs = @('--agent', 'claude', '--max-iterations', '1', '--max-tokens', "$MaxTokens", "--prompt-file", $promptFile)
            $procArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $gnhfScript) + $gnhfArgs
            Add-Content -Path $logFile -Value "[gnhf-run] procArgs=$($procArgs -join ' || ')"
            $proc = Start-Process -FilePath 'powershell' `
                -ArgumentList $procArgs `
                -WorkingDirectory $FixturePath `
                -NoNewWindow -PassThru -Wait `
                -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
        } finally {
            if (Test-Path $promptFile) { Remove-Item -LiteralPath $promptFile -Force }
        }
        $stdout = ''
        if (Test-Path $stdoutFile) {
            $raw = Get-Content -Raw $stdoutFile
            if ($null -ne $raw) { $stdout = $raw }
        }
        $stderr = ''
        if (Test-Path $stderrFile) {
            $raw = Get-Content -Raw $stderrFile
            if ($null -ne $raw) { $stderr = $raw }
        }
        Add-Content -Path $logFile -Value "[gnhf-run] exit=$($proc.ExitCode) stderr=$stderr"
        if ($stdout -notmatch 'gnhf stopped|gnhf ended') {
            throw "gnhf did not emit a normal end/stop line. stdout=$stdout stderr=$stderr"
        }
        if ($stdout -notmatch '1 good') {
            throw "expected '1 good' iteration; gnhf did not commit the change. stdout=$stdout"
        }
    } finally { Pop-Location }
}

# 3. Verify the commit
Step 'commit-recorded' {
    Push-Location $FixturePath
    try {
        # `git log --oneline` with multiple commits returns one line per
        # commit. PowerShell's call operator captures multi-line native
        # output as a `System.Object[]` (one element per line), and on a
        # single-line repo as a `System.String`. The previous version
        # assumed `$log` was always a string, so `$log -notmatch 'initial'`
        # was actually the *array filter* operator when the run
        # succeeded and two commits existed — `$log -notmatch 'initial'`
        # then returned the non-matching commit as a 1-element array,
        # which is truthy, and the test wrongly threw
        # "no commits at all on this fixture". Coerce to a single
        # newline-joined string first so the regex/split checks behave.
        $log = (git log --oneline 2>&1) -join "`n"
        Add-Content -Path $logFile -Value "[commit-recorded] log=$log"
        if ($log -notmatch 'initial') {
            throw "no commits at all on this fixture"
        }
        $logLines = ($log -split "`n").Count
        if ($logLines -lt 2) {
            throw "expected at least 2 commits (initial + gnhf), got $logLines"
        }
    } finally { Pop-Location }
}

# 4. Clean up the gnhf branch so re-runs do not collide
Step 'cleanup-branch' {
    Push-Location $FixturePath
    try {
        $currentBranch = git branch --show-current 2>&1
        if ($currentBranch -ne 'main') {
            git checkout -q main 2>&1 | Out-Null
            git branch -qD $currentBranch 2>&1 | Out-Null
        }
        if (Test-Path '.gnhf') { Remove-Item -LiteralPath '.gnhf' -Recurse -Force }
        Add-Content -Path $logFile -Value "[cleanup-branch] ok"
    } finally { Pop-Location }
}

if ($failures.Count -gt 0) {
    Write-Host 'gnhf test FAILED:' -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

Write-Host 'gnhf test PASSED (real claude backend, 1 iteration, 1 commit).' -ForegroundColor Green
exit 0
