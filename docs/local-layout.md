# Local Layout

The lab separates **tracked** content (manifests, scripts, fixtures,
docs) from **ignored** content (tool clones, builds, workspaces,
logs). This file is the source of truth for what lives where.

## Tracked (committed)

| Path | Purpose |
|------|---------|
| `README.md` | what this repo is, how to use it |
| `AGENTS.md` | operating contract for AI/operator sessions |
| `.gitignore` | exhaustive ignore list |
| `.gitattributes` | line-ending policy |
| `config/tools.json` | canonical tool manifest (id, repo, commit, mode) |
| `docs/` | this file + tool-chain evidence + per-push checkpoints |
| `fixtures/` | disposable HTML / scripts that the tests reuse |
| `scripts/powershell/` | the user-facing PowerShell surface |
| `scripts/wsl/` | WSL shims (empty by design) |
| `patches/<tool>/` | upstream patches when a Windows fork is required |

## Ignored (never committed)

| Path | Purpose |
|------|---------|
| `.local/` | canonical runtime root for future clones/caches |
| `tools/` | per-tool upstream clones (legacy location) |
| `workspaces/` | disposable Git repos the bounded tests create |
| `logs/` | per-run PowerShell and tool logs |
| `results/` | per-run stdout/stderr captures |
| `**/.git/` | nested git directories from tool clones |
| `**/node_modules/` | Node dependencies |
| `**/dist/`, `**/build/`, `**/out/`, `**/bin/` | build outputs (except `fixtures/**/bin/`) |

## Why both `tools/` and `.local/tools/`?

`tools/` predates the `.local/` convention; it is the working clone
area the user already has. `.local/` is the canonical, future-facing
runtime root. Both are ignored. New code should default to
`.local/tools/<id>/`. The `config/tools.json` `clone_path` field
records the legacy location; PowerShell wrappers accept both.

## File-size rule for pushes

- No single file over 10 MB unless explicitly justified.
- Total staged content of a single push should remain in
  megabytes, not gigabytes.
- `git diff --staged --stat` is part of the pre-push ritual.

## What a fresh clone gives you

After `git clone https://github.com/maestroohk/agent-tools-lab.git`:

- You have the dispatcher, the test scripts, the manifest, and the
  fixtures.
- You do **not** have the tool binaries, the tool clones, or any
  workspace.
- Run `.\scripts\powershell\tools.ps1 bootstrap <tool>` to clone
  the upstream into `.local/tools/<tool>/` (or the existing
  `tools/<tool>/` if you already developed locally).
- Run `.\scripts\powershell\tools.ps1 test <tool>` to exercise the
  bounded functional test against a disposable fixture.
- Run `.\scripts\powershell\tools.ps1 clean` to wipe
  `.local/`, `tools/`, and `workspaces/` and start over.
