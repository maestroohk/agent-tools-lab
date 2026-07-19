# Interactive Usage

Reference for `tools.ps1 run <tool>` — the human-operated mode of
the Agent Tools Laboratory.

## Run vs Test

| Verb | Audience | Output | Side effects | Cloud? |
|------|----------|--------|--------------|--------|
| `run` | a human | live, streamed | none by default | only with explicit confirmation |
| `test` | a script | captured to `logs/` | disposable fixtures | bounded or none |
| `test-all-safe` | a script | captured | disposable fixtures | no |
| `test-all-cloud` | a script | captured | disposable fixtures | yes (confirms first) |

## Two launch modes

### Foreground (default)

The tool runs in the current PowerShell session. stdin, stdout,
and stderr are inherited. Output is visible as it happens. Ctrl+C
terminates the tool. The exit code is preserved.

### Dedicated terminal (`-NewTerminal`)

Reserved for tools that need their own terminal pane, TUI, or
attached tmux / zellij session. The dispatcher prints the exact
`wt.exe` command line that will be used, so a human can confirm
before it runs. Help dialogs are avoided by passing an explicit
window title.

## Examples per tool

### axi

```powershell
.\scripts\powershell\tools.ps1 run axi
.\scripts\powershell\tools.ps1 run axi -Arguments hello
.\scripts\powershell\tools.ps1 run axi -Arguments 'hello','--name=AI'
.\scripts\powershell\tools.ps1 run axi -Arguments fail
```

The lab does not ship a separate `axi` binary; the practical
interactive surface is the bundled demo CLI, which imports the
real `axisdk` from the cloned AXI repo. The demo follows AXI's
design principles (TOON, minimal default schema, structured
errors).

### treehouse

```powershell
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action status
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action get -Lease
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action shell -Name <path-from-get>
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action return -Name <path>
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action destroy -Name <path>
```

`run treehouse` is interactive on purpose: you stay in control of
which subcommand runs against which repo. It does not perform the
full `init → get → return → destroy` cycle that `test treehouse`
performs.

### lavish

```powershell
.\scripts\powershell\tools.ps1 run lavish
.\scripts\powershell\tools.ps1 run lavish -Path fixtures/lavish-demo/sample.html
.\scripts\powershell\tools.ps1 run lavish -Path my-report.html
```

`run lavish` opens the HTML file in the Lavish review editor. The
express server runs in the foreground; Ctrl+C stops it. The full
`open → serve → end → stop` cycle remains in `test lavish`.

### no-mistakes

```powershell
.\scripts\powershell\tools.ps1 run no-mistakes -Workspace . -Action status
.\scripts\powershell\tools.ps1 run no-mistakes -Workspace . -Action doctor
.\scripts\powershell\tools.ps1 run no-mistakes -Workspace . -Action runs
.\scripts\powershell\tools.ps1 run no-mistakes -Workspace . -Action start   # confirms first
```

`start` confirms before launching a long-lived daemon. The other
actions are read-only or run-to-completion. The lab never pushes
to a real remote on a human's behalf.

### gnhf

```powershell
.\scripts\powershell\tools.ps1 run gnhf -Workspace . -Objective "Refactor src/lib.go" -DryRun
.\scripts\powershell\tools.ps1 run gnhf -Workspace . -Objective "Refactor src/lib.go"
```

Always run `-DryRun` first. gnhf consumes cloud tokens; the run
banner shows the model and token cap so you can confirm the
budget before any agent backend is invoked. The default model is
`qwen3.5:cloud` (the host's configured Ollama-backed Claude
runtime). The default `MaxTokens` is 50000, not 500000.

gnhf does not accept a `--model` flag of its own. Model selection
happens upstream in the pre-launched Ollama-backed Claude
session. The run banner surfaces the intended model for honesty.

The lab refuses to run gnhf against its own repo (`agent-tools-
lab`). Pass `-Workspace` pointing at a disposable repo or another
project.

### firstmate

```powershell
.\scripts\powershell\tools.ps1 run firstmate -Workspace . -Task bootstrap -DryRun
.\scripts\powershell\tools.ps1 run firstmate -Workspace . -Task start -Runtime local
```

Firstmate is bash-only. On Windows the lab invokes it through
WSL. The shim may itself open tmux, zellij, or multi-pane
sessions; the lab does not replace that native UI.

When `-Runtime` or `-Model` indicates a cloud backend, the lab
asks for explicit confirmation before running.

## Workspaces

| Tool | Workspace default | Behaviour on `-Workspace .` |
|------|-------------------|------------------------------|
| `run axi` | lab root | uses fixtures/axi-demo |
| `run treehouse` | (required) | operates on the supplied Git repo |
| `run lavish` | `fixtures/lavish-demo/sample.html` if present | opens the supplied HTML file |
| `run no-mistakes` | (required for start/validate/stop/logs) | operates on the supplied Git repo |
| `run gnhf` | `workspaces/gnhf-run` | disposably initialized if missing |
| `run firstmate` | (required) | firstmate home is `<workspace>/.firstmate` |

Workspaces are **never** auto-deleted by `run`. They are left
intact for inspection. Only `test` (or `clean`) deletes them.

## Logs

Every run writes to `logs/run-<tool>.log` (under the lab root).
The same path is printed in the banner.

## Stopping a session

- **Foreground run**: Ctrl+C. The launcher propagates the signal
  to the tool. The exit code is preserved.
- **Lavish express server**: Ctrl+C, then optionally
  `tools.ps1 run no-mistakes -Action stop` or `tools.ps1 run
  lavish -DryRun` to print the stop command.
- **Firstmate tmux / zellij**: detach from inside the firstmate
  session (`Ctrl+B d` for tmux, `Ctrl+O d` for zellij). The
  parent WSL bash process exits when the session ends.

## Cloud confirmation

The following tools can invoke a cloud backend and confirm first:

- `run gnhf` — every non-`-DryRun` invocation goes through the
  configured agent backend; the banner prints the model and the
  token cap so the user can abort before any token is consumed.
- `run firstmate` — when `-Runtime` or `-Model` indicates a
  cloud backend, the lab asks for `y/N` before launching.

## Inspecting the result

After a `run gnhf` session:

```powershell
git -C workspaces/gnhf-run log --oneline --all --decorate
git -C workspaces/gnhf-run reflog
git -C workspaces/gnhf-run diff main..HEAD
```

After a `run treehouse get` session:

```powershell
.\scripts\powershell\tools.ps1 run treehouse -Workspace . -Action status
```

After a `run lavish` session: the express server is gone after
Ctrl+C; the HTML file and any annotations it collected are still
on disk in the directory you passed via `-Path`.
