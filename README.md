# Agent Tools Laboratory

A Windows-first laboratory for **proving the kunchenguid toolset** through
real native use. The lab is a small, reproducible orchestration repo: it
declares the tools it manages, ships the PowerShell scripts that bootstrap
and test them, and records evidence per tool. Tool sources themselves are
cloned on demand into the ignored `.local/` directory; they are not part
of the lab.

## What this is

- A **separate Git repository** living at
  `https://github.com/maestroohk/agent-tools-lab`.
- A **deterministic** place to bootstrap, build, and exercise the
  upstream tools: `axi`, `gnhf`, `no-mistakes`, `treehouse`,
  `lavish-axi`, `firstmate`.
- A **PowerShell-first** command surface
  (`scripts/powershell/tools.ps1`) that the user can run from any CWD.
- A **lightweight** repository. Only manifests, scripts, fixtures, and
  documentation are tracked. Clones, builds, workspaces, logs, and
  results live in the ignored `.local/`, `tools/`, `workspaces/`,
  `logs/`, `results/` directories.

## What this is not

- Not part of `AiEng.Platform` source. The platform must not consume
  abstractions from here directly.
- Not a long-lived infrastructure. Every workspace and clone is
  disposable; every tool test is bounded.
- Not a paid-cloud execution path. Workflows run on the host's local
  backends (Claude Code, Ollama, etc.) or in WSL.

## Layout

```
agent-tools-lab/
├── README.md                       this file
├── AGENTS.md                       lab operating contract
├── .gitignore                      ignores tool clones, builds, logs
├── .gitattributes                  text/binary + line-ending policy
├── config/
│   └── tools.json                  canonical tool manifest
├── docs/
│   ├── local-layout.md             what lives where, what is ignored
│   ├── tool-chain.md               per-tool evidence table
│   └── checkpoints/                per-push progress records
├── fixtures/                       disposable HTML / scripts for tests
│   ├── axi-demo/bin/axi-demo.mjs
│   └── lavish-demo/sample.html
├── scripts/
│   ├── powershell/                 PowerShell launchers (user surface)
│   │   ├── AgentToolsLab.psm1      shared module
│   │   ├── tools.ps1               entry point (status/bootstrap/test/...)
│   │   ├── <tool>.ps1              per-tool convenience wrappers
│   │   └── test-<tool>.ps1         bounded functional tests
│   └── wsl/                        (empty by design; per-tool shims live
│                                   alongside the tool)
├── tools/                          IGNORED - upstream clones live here
├── workspaces/                     IGNORED - disposable Git repos for tests
├── logs/                           IGNORED - per-run PowerShell logs
├── results/                        IGNORED - per-run stdout/stderr captures
└── .local/                         IGNORED - canonical runtime root for
                                    future tool clones and caches
```

See `docs/local-layout.md` for the exact ignore and runtime rules.

## Quick start

```powershell
# from inside agent-tools-lab
cd agent-tools-lab
.\scripts\powershell\tools.ps1 status
.\scripts\powershell\tools.ps1 test <tool>          # e.g. test treehouse
.\scripts\powershell\tools.ps1 test-all-safe        # run every verified tool
```

## Status (latest)

| Tool | Status | Mode |
|------|--------|------|
| `axi` | Verified | native (node) |
| `gnhf` | Installed | native (npm-global) |
| `no-mistakes` | Verified | native (Go binary) |
| `treehouse` | Verified | native (Go binary) |
| `lavish-axi` | Verified | native (node) |
| `firstmate` | Verified | WSL bridge |

The per-tool evidence is in `docs/tool-chain.md`. Each push produces a
checkpoint under `docs/checkpoints/`.
