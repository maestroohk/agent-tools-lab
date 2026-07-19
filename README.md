# Agent Tools Laboratory

A Windows-first laboratory for proving the **kunchenguid toolset** through
actual native use, with PowerShell launchers, WSL bridges, and disposable
Git workspaces.

## What this is

- A **separate Git repository** living inside
  `../agent-tools-lab/`. The parent `ai-engineering-platform` repository
  ignores it (see its `.gitignore`).
- A **deterministic** place to clone, build, and exercise the upstream
  tools: `axi`, `gnhf`, `no-mistakes`, `treehouse`, `lavish-axi`,
  `firstmate`.
- A **PowerShell-first** command surface (`scripts/powershell/tools.ps1`)
  that the user can run manually.

## What this is not

- Not part of `AiEng.Platform` source. The platform must not consume
  abstractions from here directly.
- Not a long-lived infrastructure. Every workspace, fixture, and clone
  is disposable; every tool test is bounded.
- Not a paid-cloud execution path. Workflows run on the host's local
  backends (Claude Code, Ollama, etc.) or in WSL.

## Layout

```
agent-tools-lab/
├── README.md           this file
├── AGENTS.md           lab operating contract
├── .gitignore          ignores tool build outputs, node_modules, etc.
├── config/             tool-specific configuration
├── docs/               tool-chain documentation
├── fixtures/           disposable HTML and other content
├── logs/               PowerShell and tool logs
├── results/            captured outputs from test runs
├── scripts/
│   ├── powershell/     PowerShell launchers (the user-facing surface)
│   └── wsl/            WSL bridges for Unix-only tools
├── tools/              shallow clones of the upstream repos
└── workspaces/         disposable Git repositories for real tests
```

## Quick start

```powershell
# from inside agent-tools-lab
cd agent-tools-lab
.\scripts\powershell\tools.ps1 status
.\scripts\powershell\tools.ps1 test-all
```

## Status (latest)

| Tool | Status | Mode |
|------|--------|------|
| `axi` | TBD | paradigm / SDK |
| `gnhf` | TBD | native (npm-global) |
| `no-mistakes` | TBD | native (pre-installed binary) |
| `treehouse` | TBD | native (pre-installed binary) |
| `lavish-axi` | TBD | native (Node) |
| `firstmate` | TBD | WSL bridge |

See `docs/tool-chain.md` for the per-tool record.
