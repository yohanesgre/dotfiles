---
name: herdr-workers
description: 'Act as an orchestrator that runs worker agents in other harnesses (omp, opencode, codex, claude, pi, ...) through Herdr, from a session that is NOT inside a Herdr pane, such as Claude Desktop. Use when the user tells this session to orchestrate, delegate to, or drive agents in another harness via Herdr ("jadi orchestrator", "jalankan omp/opencode lewat herdr"). Owns the outside-Herdr gate, a private orchestrator workspace, worker start/prompt/read, worktree per writer, review of every result and cleanup. Not for /orchestrate (native subagent lanes) and not for sessions already inside Herdr (use the herdr skill there).'
---

# Herdr workers (orchestrating from outside Herdr)

The bundled `herdr` skill stops when `HERDR_ENV` is not `1`, because a
session outside Herdr has no `HERDR_PANE_ID` and `--current` or an omitted
target falls back to the pane the user has focused. This skill is the safe
path for that case: everything this session touches lives in a workspace it
created, and every command names its target explicitly.

The installed binary is the authority for syntax: run a command group with
no subcommand (`herdr agent`, `herdr pane`, `herdr workspace`) or
`<command> --help`. Never run bare `herdr`; it opens the TUI.

## 1. Gate

```bash
herdr status
```

Go on only when `server.status` is `running` and the server is endpoint
compatible. Otherwise tell the user the Herdr server is not reachable and
stop; never start, stop, update or reload the server yourself.

If `HERDR_ENV=1` this session is inside a pane: follow the `herdr` skill
instead, with `--current`.

## 2. Hard rules (outside Herdr)

- Never use `--current`, and never omit a pane, tab or workspace target.
  Every command names a workspace ID, pane ID or live agent name that this
  session created or that the user named.
- Always `--no-focus`. Never `focus`, `attach` or `send-keys` into a pane the
  user is using.
- Read-only commands (`workspace list`, `pane list`, `agent list`,
  `agent read`, `pane read`) may look at any workspace. Mutating commands
  only touch what this session created, unless the user names the target.
- Parse IDs from JSON responses (`jq`); never guess them from examples or
  sidebar order.
- Never answer a worker's approval or question dialog (`blocked`) on your
  own: read it, show it to the user, and send the answer they give.
- Never put secrets, tokens or `.env*` contents in a prompt.

## 3. Orchestrator workspace

Create one workspace per orchestration run, in the repository root:

```bash
herdr workspace create --cwd "$REPO" --label "orch-<topic>" --no-focus
```

Keep `.result.workspace.workspace_id` (`$WS`) and `.result.root_pane.pane_id`
(the first worker pane). More workers go in the same workspace:

```bash
herdr pane split <existing-pane-id> --direction right --cwd "<dir>" --no-focus
herdr tab create --workspace "$WS" --cwd "<dir>" --no-focus   # when panes get narrow
```

Check each command's own `--help` for its exact flags before the first use
in a run. Keep a small record of the run in the conversation (or the plan,
if one exists): workspace ID, and per worker its name, harness, pane ID,
cwd/worktree and task.

## 4. Writers get their own worktree

A worker that edits files works in its own git worktree and branch, never
in the user's checkout and never in another writer's worktree:

```bash
git -C "$REPO" worktree add "$REPO/.worktrees/<name>" -b "<branch>"
```

Start that worker's pane with `--cwd` set to the worktree. Two writers never
own the same files. Read-only workers (review, research) may share the repo
root. Follow the project's own worktree and branch conventions where its
`AGENTS.md` sets them.

## 5. Start a worker

```bash
herdr agent start <name> --kind <harness> --pane <pane-id> --timeout 60000 [-- <harness-args...>]
```

- `<name>` is unique and matches `[a-z][a-z0-9_-]{0,31}`; use it as the
  target from then on.
- `<harness>` is what the user asked for (`omp`, `opencode`, `codex`,
  `claude`, `pi`, ...); `herdr agent` lists the supported kinds. Pass model
  or mode flags only after `--`, and only when the user chose them.
- The pane must be at a shell prompt; a fresh pane is. `agent_not_ready`
  means the worker is blocked at startup: `agent read` it and handle it as
  a blocked dialog (rule 2).

## 6. Brief, wait, read

The prompt is the worker's whole context. Give it: the goal, the files or
area, its worktree and branch, what it must not touch, what done looks like,
and the commands that prove it (tests, build). Ask for a short final report:
what changed, what was verified, what was not.

```bash
herdr agent prompt <name> "<brief>" --wait --timeout 1800000
herdr agent read <name> --source recent-unwrapped --lines 200
```

- `--wait` returns on the first settled `idle`, `done` or `blocked`. On
  `blocked`: rule 2. On `timeout` or `agent_prompt_stalled`: `agent get` and
  `agent read` before anything else; never resend the prompt blindly.
- Several workers run in parallel: prompt each without `--wait`, then
  `herdr agent wait <name> --timeout <ms>` for each.
- `idle`/`done` is not proof the work is right. If the reply scrolled out of
  reach, ask the worker to write its report to a file under `/tmp` and reply
  with only the path, then read that file.

## 7. Review every result yourself

The orchestrator owns quality. For every worker, before reporting or moving
on to the next wave:

- read its diff in its worktree (`git -C <worktree> diff`, `git log`),
- run the project's checks yourself, or confirm the worker's output for
  them in the pane,
- compare against the brief; send a follow-up prompt to the same worker for
  what is missing.

Never relay a worker's "done" as verified. Merging, committing on `main`,
pushing or opening a PR needs the user's go-ahead, as anywhere else.

## 8. Cleanup

At the end of the run, list what is left (workspace, panes, worktrees,
branches) and ask the user before closing anything. Close only what this
session created:

```bash
herdr workspace close "$WS"
git -C "$REPO" worktree remove "$REPO/.worktrees/<name>"   # only once merged or discarded
```

Never close a workspace, tab or pane the user or another agent made, and
never run `herdr server stop`.
