# Checkpoint — 2026-07-19 — treehouse

## Tool

- id: `treehouse`
- status: **Working**
- kind: executable (Go)
- Windows mode: native (pre-installed Go binary)
- pinned commit: `f31e04e052a3fba1f50afedc65f2c781769aab4a`

## Bootstrap (reproducible)

```powershell
.\scripts\powershell\tools.ps1 bootstrap treehouse
```

What it does:

1. clones `https://github.com/kunchenguid/treehouse.git` into
   `.local/tools/treehouse/`
2. fetches `origin` and checks out the pinned commit
3. detects the pre-installed binary at
   `C:/Users/henry/.local/bin/treehouse.exe` (v2.0.0) and uses it
   as the canonical executable
4. does **not** rebuild from source while the pre-installed binary
   is present

## Functional test

```powershell
.\scripts\powershell\tools.ps1 test treehouse
```

What it does (against a disposable fixture under
`workspaces/treehouse-fixture/`):

1. recreates a fresh Git repo with one tracked file
2. runs `treehouse init`
3. runs `treehouse get --lease` and asserts the leased worktree
   path exists on disk
4. commits a tracked change inside the worktree
5. runs `treehouse return` then `treehouse destroy`
6. runs `treehouse status` and asserts `No worktrees in pool`

## Result

```
Treehouse test PASSED (init, get --lease, commit, return, destroy).
```

Exit code 0. Log: `logs/test-treehouse.log`.

## Clean-state verification

Cloned the published `origin/main` into a temp directory
(`/tmp/clean-test`), then ran `tools.ps1 status` and
`tools.ps1 test treehouse` from the clean clone. Both passed; the
clean clone was discarded afterward.

## Known limitations

- The pre-installed binary is host-specific. A fresh host without
  that binary will need a Go toolchain to build from source; the
  `install_steps` field in `config/tools.json` records
  `go build -o bin/treehouse .` for that case.
- The `bootstrap` verb currently runs `install_steps` only when no
  pre-installed binary is present; this is the right default on
  this host but should be reviewed before sharing externally.

## Next tool

`lavish-axi` (HTML review surface). Same shape: pre-installed /
clone-build, bounded test, no paid backend.
