# Global agent rules

Shared by every harness: Claude Code (`@` import in `~/.claude/CLAUDE.md`),
omp (`@` import in `~/.omp/agent/AGENTS.md`), opencode (`instructions` in
`opencode.jsonc`), codex (`~/.codex/AGENTS.md` links here), dsh
(`~/.dsh/AGENTS.md` links here) and pi (`~/.pi/agent/AGENTS.md` links here;
pi has no `@` import syntax). Edit this file, not the per-harness copies.

## Commits

- Never add a `Co-Authored-By:` trailer or any AI attribution line to commit
  messages or PR descriptions.

## Repository docs are final snapshots

Every doc committed to a repository, and above all pushed to its remote,
describes the settled current state. Working material never goes there:

- Brainstorms, proposals and designs in progress: ringle drafts
  (`ringle_draft`) for personal projects. For work or client repositories,
  or when ringle is unavailable, keep them local under the work-plans state
  root (`plan-root.sh`), never in ringle.
- Settled decisions worth keeping: `ringle_propose`, only when the user
  agrees (personal projects only).
- Goal docs, plans, local ADRs/PRDs and run records: the work-plans state
  root, outside every repository; never committed or pushed.
- A repository doc changes only when the state it describes has settled.
  Move a working document into a repository only when the user asks for that
  document.
