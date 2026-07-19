# Checkpoint — 2026-07-19 — interactive-run-cli

## Tool

- id: `cli`
- status: **Working**
- kind: PowerShell dispatcher
- Windows mode: native (PowerShell 5.1)

## What this commit adds

- A new `run` verb on `tools.ps1` that launches a tool
  interactively for a human, prints a banner (tool, executable,
  version, mode, workspace, backend, model, exact command), and
  streams output live. Ctrl+C works because the launcher does
  not detach.
- Six `run-<tool>.ps1` scripts (one per tool) that resolve the
  real executable, validate the workspace, print the banner, and
  invoke the tool with the exit code preserved.
- A `help` verb and per-tool help topics (`tools.ps1 help
  <tool>`).
- A new `test-all-cloud` verb that lists cloud-backed tests and
  requires explicit confirmation.
- A narrower `test-all-safe` that runs only local tests
  (axi, treehouse, lavish, no-mistakes, firstmate); the
  cloud-backed gnhf is excluded.
- Tool aliases: `lavish-axi` → `lavish`, `no_mistakes` →
  `no-mistakes`. `test lavish-axi` and `test lavish` now both
  resolve to the same `test-lavish.ps1`.
- `docs/interactive-usage.md` with the run-mode reference.

## Why

The previous design used only `test <tool>`, which runs in the
background, captures stdout/stderr to files, and disposes the
fixture at the end. That shape is correct for regression
verification but is opaque to a human who wants to use the tool
interactively. The lab is now split into two command surfaces:

- `test` — automated, bounded, non-interactive.
- `run` — interactive, observable, for a human.

## Commands added

```powershell
# help
.\scripts\powershell\tools.ps1 help
.\scripts\powershell\tools.ps1 help run
.\scripts\powershell\tools.ps1 help <tool>

# interactive
.\scripts\powershell\tools.ps1 run axi
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action status
.\scripts\powershell\tools.ps1 run lavish
.\scripts\powershell\tools.ps1 run no-mistakes -Workspace . -Action status
.\scripts\powershell\tools.ps1 run gnhf -Workspace . -Objective "..." -DryRun
.\scripts\powershell\tools.ps1 run firstmate -Workspace . -Task bootstrap -DryRun

# automated
.\scripts\powershell\tools.ps1 test <tool>
.\scripts\powershell\tools.ps1 test-all-safe     # local only
.\scripts\powershell\tools.ps1 test-all-cloud    # cloud-backed; confirms first
```

## Tools manually verified (dry-run only)

- `run axi -DryRun` — banner printed; no invocation.
- `run treehouse -Workspace . -Action status` — real invocation,
  exit 0, output streamed live.
- `run treehouse -Workspace . -Action status -DryRun` — banner
  printed; no invocation.
- `run lavish -Path <fixture> -DryRun` — banner printed; no
  invocation.
- `run gnhf -Workspace <ws> -Objective "..." -DryRun` — banner
  printed; refuses to run against the lab repo; no cloud tokens
  consumed.
- `run no-mistakes -Workspace <ws> -Action status -DryRun` —
  banner printed; no daemon started.
- `run firstmate -Workspace <ws> -Task bootstrap -DryRun` —
  banner printed; exact WSL command line shown.

## Cloud runs intentionally skipped

- `test-all-cloud` is **not** invoked in this session.
- `run gnhf` is exercised with `-DryRun` only.
- `run firstmate` is exercised with `-DryRun` only.

## Known limitations

- `test no-mistakes` was already in a degraded state in the
  prior session (the test runs but emits an "update available"
  notice that the existing test code does not handle). The
  run-mode `run no-mistakes` does not have that problem because
  it captures `--version` to a temp file rather than relying on
  PowerShell's native-stderr handling. The `test` script is not
  modified in this commit; fixing it is a separate task.
- The `run` command does not currently support a `-NewTerminal`
  switch. Every run happens in the foreground. If a tool needs
  its own terminal pane, the user can run it directly from a
  second Windows Terminal tab.

## First commands for the next session

```powershell
# 1. Read the run-mode reference
code docs/interactive-usage.md

# 2. Try the AXI run interactively
.\scripts\powershell\tools.ps1 run axi

# 3. Inspect a real workspace via treehouse
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action status

# 4. Open the lavish demo in the editor
.\scripts\powershell\tools.ps1 run lavish

# 5. Verify the gnhf plan (no cloud tokens consumed)
.\scripts\powershell\tools.ps1 run gnhf -Workspace . -Objective "..." -DryRun
```
