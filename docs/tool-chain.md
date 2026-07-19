# Tool Chain

The per-tool evidence table. One row per tool, with the exact
command tested, the installed version/commit, the Windows mode, the
test result, and the checkpoint that records the push that captured
it.

| Tool | Status | Commit (pinned) | Mode | Test command | Test result | Checkpoint |
|------|--------|-----------------|------|--------------|-------------|------------|
| `axi` | Verified | `fbfe6d23f703ab2542d93bd6122846189950767b` | native (node) | `.\scripts\powershell\tools.ps1 test axi` | 3 demo cases + SDK output tests | see `docs/checkpoints/` |
| `gnhf` | Installed | `06de06d34c194419e77eae5078eb312971dfbba0` | native (npm-global) | `.\scripts\powershell\tools.ps1 test gnhf` | real claude backend, 1 iteration, 1 commit | see `docs/checkpoints/` |
| `no-mistakes` | Verified | `2d10688c1753de85358ce6a74b72d90e696c4f05` | native (Go binary) | `.\scripts\powershell\tools.ps1 test no-mistakes` | init, push, pipeline completed, upstream received | see `docs/checkpoints/` |
| `treehouse` | Verified | `f31e04e052a3fba1f50afedc65f2c781769aab4a` | native (Go binary) | `.\scripts\powershell\tools.ps1 test treehouse` | init, get --lease, commit, return, destroy | see `docs/checkpoints/` |
| `lavish-axi` | Verified | `55045850f61e7b23c8dbf8cc30d92bd6e31649d2` | native (node) | `.\scripts\powershell\tools.ps1 test lavish` | open, serve, end, stop | see `docs/checkpoints/` |
| `firstmate` | Verified | `b2bf95fa9e1eac5ff23eb0ea7f6c5241bfdf82eb` | WSL bridge | `.\scripts\powershell\tools.ps1 test firstmate` | bootstrap detector, expected MISSING lines | see `docs/checkpoints/` |

## Per-tool evidence format

Each `docs/checkpoints/<yyyy-mm-dd>-<tool>.md` file contains:

- tool id and status (`Working` / `PartiallyWorking` / `Failed`)
- pushed commit SHA
- exact bootstrap command
- exact functional test command
- exact exit code / output line that proves success
- installed version or commit
- Windows / WSL mode
- log path (always under `logs/`)
- known limitations
- next tool selected

## Status legend

- **Working** — bounded functional test passed end to end.
- **PartiallyWorking** — installation and health pass; a real
  workflow needs a paid credential or unsupported host capability.
- **Failed** — could not get past bootstrap or health.
