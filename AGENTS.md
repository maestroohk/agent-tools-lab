# AGENTS.md — Agent Tools Laboratory

> The operating contract for this lab. Read before any session that
> touches the lab.

## 1. Purpose

This lab exists to **prove the kunchenguid toolset** through real
native use. Every tool here must be exercised against a disposable
Git workspace with a real command invocation. Source inspection,
`--help`, and `--version` alone are not sufficient.

## 2. Hard rules

1. **No tool mutation without a fork branch.** The clones under
   `tools/` (or `.local/tools/`) are upstream. If a Windows patch is
   needed, branch first, then change. Then export a patch under
   `patches/<tool>/` so the lab stays lightweight.
2. **No broad process termination.** PowerShell scripts must track
   the exact PID they started and kill that PID only. No
   `taskkill /F /IM node.exe`, no `Stop-Process -Name node`.
3. **No paid autonomous workflows.** No Claude Code
   `--dangerously-skip-permissions` autonomous loops. No OpenAI Codex
   paid cloud execution. Local backends only.
4. **No secrets in git.** No API keys, no OAuth tokens, no `.env`
   files committed. Logs scrub credentials before persistence.
5. **No WSL filesystem surprises.** Unix-heavy tools (firstmate) run
   inside WSL on `/home/<user>/workspaces/...`, not on `/mnt/c/...`.
6. **No AIEng.Platform source used as a fixture.** The parent
   repository is not test material; the lab has its own disposable
   repos.
7. **No push without explicit user authorisation.** Both this lab
   and the parent repo.
8. **One tool at a time.** Process tools one at a time, push
   immediately, write a checkpoint, only then move to the next.
9. **No fabricated success.** Honest status only:
   `Working`, `PartiallyWorking`, or `Failed`.

## 3. Tool contract

For each tool the lab maintains, in `docs/tool-chain.md`:

- the exact command tested;
- the installed version or commit;
- the Windows execution mode (native or WSL bridge);
- dependencies;
- side effects;
- known limitations;
- the PowerShell launch command;
- the test evidence;
- the result: **Working**, **PartiallyWorking**, or **Failed**.

## 4. Acceptance

The lab is complete when:

- All six repos are available (cloned under `tools/` or `.local/tools/`).
- Every tool has at least one real native test, not just `--help`.
- `test-all-safe` is green for the bounded tests.
- `docs/tool-chain.md` records the result per tool.
- No unrelated process was terminated during the test runs.

## 5. Layout discipline

- The **remote** is measured in megabytes. Never commit a tool clone.
- The **local clone root** is `tools/` (legacy) or `.local/tools/`
  (canonical). Both are ignored.
- The **disposable workspace root** is `workspaces/`. Ignored.
- The **per-run log root** is `logs/`. Ignored.
- The **per-run result root** is `results/`. Ignored.
- See `docs/local-layout.md` for the full rule set.
