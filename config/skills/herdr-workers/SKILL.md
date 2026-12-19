---
name: herdr-workers
description: 'Act as an orchestrator that runs worker agents in other harnesses (omp, opencode, codex, claude, pi, ...) through herdr-core (`hc`), from a session that is NOT inside a herdr-core terminal, such as Claude Desktop or OpenBot. Use when the user tells this session to orchestrate, delegate to, or drive agents in another harness via herdr-core ("jadi orchestrator", "jalankan omp/opencode lewat herdr"). Owns the outside-hc gate, named worker terminals, start/brief/wait/read, worktree per writer, review of every result and cleanup. Not for /orchestrate (native subagent lanes) and not for sessions already inside herdr-core (use the herdr-core skill there).'
---

# Herdr workers (orchestrating with herdr-core from outside a terminal)

This skill is for herdr-core, whose CLI is `hc`. It is not the older `herdr`
TUI/multiplexer: never call `herdr` here, use `hc`.

It covers a session that is **not** inside a herdr-core terminal (no
`HC_TERMINAL_ID`, e.g. Claude Desktop, OpenBot, a plain chat harness): this
session has no pane or parent terminal, so everything it starts is a named
core terminal it owns. For a session already inside herdr-core
(`$HC_TERMINAL_ID` set), use the `herdr-core` skill instead.

Before the first `hc` call, read `hc --skill` (the authoritative manual for
the installed core) and use `hc <command> --help` for exact flags.

## 1. Gate

- If `$HC_TERMINAL_ID` is set: you are inside a herdr-core terminal; use the
  `herdr-core` skill, not this playbook.
- Check `command -v hc` and `hc --version`. If `hc` is missing, tell the user
  and stop; do not install or update it yourself.
- `hc ls --table` shows the core's live terminals (read-only look is fine;
  the owner's terminals are not targets).
- Never start, stop, restart or update herdr-core or herdr-app, and never run
  `hc server stop` / `hc server restart`. Do not change core/OMP config.
- If this harness runs with an isolated `HOME` (e.g. OpenBot), calling plain
  `hc` silently starts a second herdr-core with no error message. In OpenBot,
  use the shimmed `hc` (or `host` / `host-run`). In any other harness with an
  isolated HOME, call the absolute binary with the owner's environment:
  `env HOME=/home/yohanes XDG_RUNTIME_DIR=/run/user/1000 /home/yohanes/.local/bin/hc ...`

## 2. Hard rules (outside herdr-core)

- Every mutating command names a worker this session created, by its unique
  `--name` (or address). Never guess addresses.
- Only `hc ls`, `hc get`, `hc read` may look at other terminals. Never
  `send`, `keys`, `interrupt`, `kill`, `rm` or `label` a terminal you did not
  create unless the user explicitly named it as the target.
- Never answer a worker's permission/question dialog (`blocked`) yourself.
  Read its screen, show the question to the user, and send only the answer
  they give. Never use `hc send --force` or `hc keys` to bypass approval.
- Do not use `herdr-app` to orchestrate; it only changes the owner's window.
  Workers launched with plain `hc run` stay out of Spaces (they appear in
  `hc ls`, and in the Agents list when they report status). Only if the owner
  wants a worker visible in a herdr-app space, read `herdr-app --skill` and
  run `herdr-app ls` for the real IDs, then pass `--label herdr.space=<id>`
  (and optionally `--label herdr.tab=<id>`) at launch. Never invent IDs.
- Never put secrets, tokens, or `.env*` contents in prompts or result files.
- Respect the repo's `AGENTS.md` and worktree/branch conventions.

## 3. Start of a run

1. `hc templates` — if a ready-made role matches (reviewer, simplifier,
   implementer), use it instead of a plain launch.
2. Pick a unique worker name per terminal: 1-32 chars of `a-z 0-9 - _`
   (e.g. `review-auth`). Keep a small record in the conversation or plan:
   name, harness, cwd/worktree, branch, task, result file.
3. Worktree per writer: a worker that edits files gets its own git worktree
   and branch, never the owner's checkout and never another writer's tree:

   ```bash
   git -C "$REPO" worktree add "$REPO/.worktrees/<name>" -b "<branch>"
   ```

   Start that worker with `--cwd` set to the worktree. Read-only workers
   (review, research) may share the repo root. Follow the project's own
   worktree directory and branch naming where its `AGENTS.md` sets them.

## 4. Start a worker

Always use `--bg` for agents; without it the terminal's whole screen streams
into your output. Run agents interactively, never one-shot print modes
(`pi -p`, `claude -p`, `codex exec`); workers must stay watchable and
steerable.

```bash
hc run --bg --name <name> --cwd <dir> <harness> "<brief>"
```

- `<harness>` is the interactive CLI the user chose (`omp`, `opencode`,
  `codex --no-daemon`, `claude`, `pi`, ...). Codex must be given
  `--no-daemon`, or its commands execute outside `hc`.
- The first task goes in `run` (as above). A send to a booting agent can be
  dropped; if you launch without a task, wait until it is ready first
  (`hc wait <name>`), then `hc send <name> "<brief>"`.
- Do not let workers start agents of their own unless explicitly assigned;
  say so in the brief.
- The brief is the worker's whole context: goal, files/area, its worktree
  and branch, what it must not touch, what done looks like and the commands
  that prove it (tests, build). Ask for a short final report: what changed,
  what was verified, what was not. For long answers, have it write a file
  and reply with the path; you read the file yourself.

## 5. Wait, read, follow up

```bash
hc wait <name>                 # until it stops working or exits
hc read --lines 200 <name>     # screen plus history
hc get <name>                  # observed state/status, labels, parents
```

- Outside herdr-core, do **not** use `hc wait --children`: there is no
  parent terminal here. Wait on each named worker.
- `hc wait` returning `reason: timeout` is a check-in, not failure; call
  `hc wait <name>` again in a new tool call. Never sleep or poll in a loop.
- `hc wait` returning `reason: message`: the message arrives as your next
  input; end the tool call to receive it.
- Status `blocked`: read the screen, show the question to the user, send
  only their answer (`hc send --force` is not allowed). `error`: read the
  cause, then fix or stop the worker.
- `hc send <name> "<follow-up>"` steers a worker. `hc send --wait <name>`
  waits for the turn it starts. `hc interrupt <name>` stops its current turn
  (not the process).
- `working`/`blocked` history reads return only the screen and say the read
  is incomplete; retry after it settles when you need full history.

## 6. Review every result yourself

The orchestrator owns quality. Before reporting or starting the next wave,
for every worker:

- read its diff in its worktree (`git -C <worktree> diff`, `git log`),
- run the project's checks yourself, or confirm the worker's output for
  them,
- compare against the brief; send a follow-up to the same worker for what is
  missing.

Never relay a worker's `idle`/`done` as proof of success. Merging,
committing on the main branch, pushing, deploying or opening a PR needs the
user's go-ahead.

## 7. Cleanup

When the work is accepted, list what is left (worker terminals, worktrees,
branches) and clean up only what this session created:

```bash
hc kill <name>                      # end a live worker, also its child tree
hc rm <name>                        # remove its terminal record once finished
git -C "$REPO" worktree remove "$REPO/.worktrees/<name>"   # once merged or discarded
```

- `hc ls --table` also lists the owner's live work; never clean up terminals
  you did not start, and never run `hc server stop`/`restart`.
- Keep worktrees/branches for the owner's review unless the user says to
  discard them; never delete data or branches without permission.
- Report briefly: what each worker did, evidence you checked, what remains
  unverified.
