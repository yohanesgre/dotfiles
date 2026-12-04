# Jev judgment layer (advisory)

`jev-mcp` is the typed decision layer: `tools["jev-mcp"].*` called through
`execute` (Code Mode — MCP namespace, not shell). The mounted server is
`@jkudish/jev-mcp` with 12 tools: `jev_verify`, `jev_screen`, `jev_noul`,
`jev_find`, `jev_rerank`, `jev_classify`, `jev_decide`, `jev_compare`,
`jev_extract`, `jev_audit`, `jev_review`, `jev_gate`. When reachable, the
orchestrator uses it as a cheap, typed pre-filter at four points. It is
ADVISORY: it never replaces the human execution gate, the `reviewer`
subagent, CI, or the evidence rule — a jev verdict is never a completion
signal. Direct subagent calls are permission-gated by the nested `jev-mcp_*`
allow (`architect`/`researcher`/`reviewer`/`swe` since 2026-09-24); the
primary session is allowed.

- **Gate pre-check.** `jev_noul` on the frozen plan (acceptance list +
  wave graph + route + lane models) with one proposition each: internally
  consistent, scope correctly bounded, ready to execute. A low probability
  is surfaced in the gate presentation; the human still decides.
- **Background wave triage (dispatch + return).** Before dispatching a wave
  (background or issued together), one `jev_classify` over the proposed
  lanes/children against a catalog of `dispatchable` / `overlaps` /
  `underspecified`, with the Parallel Execution Checklist as the class
  definitions (disjoint files, independent outputs, self-contained prompts,
  batch-dispatched — every wave lane dispatched before any join, no
  per-lane start/wait loop). On native completion, `jev_verify` the
  coordinator-persisted result in `plan.md`'s lane-attempt section,
  `report.md`, or captured logs, with claims `completed` /
  `needs_action` checked against that text. Children return their result in
  the native completion; the coordinator persists it (read-only children
  never write reports). Advisory: unavailable/abstain → the manual checklist
  plus the existing reviewer path.
- **Review pre-filter (Phase 5).** `jev_verify` over each lane's bounded
  `git diff` — the server is text-only and reads no files, so paste the diff
  yourself, trimmed to the hunks that matter — with claims: `scope` (diff ⊆
  the lane's assigned files), `acceptance` (frozen criteria appear met),
  `secrets` (no credential added), `offscript` (no extra or missing nodes vs
  the delegated subgraph). A failing claim sends the lane back to fix BEFORE
  close-out; a passing one does not skip the reviewer.
- **Pre-merge.** `jev_gate` on the PR (bounded diff + gate tails +
  deviations + reviewer verdict): "safe to auto-merge — CI and review
  green?" Advisory; policy, CI, and the reviewer still decide.

Failure mode: jev unreachable, errors, or `abstain` → skip it and fall back
to the existing reviewer path (never a blocker). Never let jev output
substitute for pasted gate evidence.

The server has no filesystem access: no `path` items, no server-side file
reads, no allowed root, no `JEV_MAX_STATE_CHARS`. Bound every artifact
before sending it; when a diff or report cannot be bounded deliberately,
skip the advisory pass instead of truncating it, and never copy tracking
artifacts into the repository.
