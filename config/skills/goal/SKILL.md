---
name: goal
description: Goal intake, design-thinking, decomposition and acceptance. One plan hands off inline to orchestration; multiple plans keep the active session as command center and use one separate coordinator harness per executing plan through H2H. Use ONLY for an explicit /goal invocation, not ordinary work-plans or unrelated sessions.
metadata:
  requires:
    - design-thinking
    - work-plans
    - orchestration
---

# Goal

Own the overall goal, not every plan's implementation. Keep one plan of record
per independently deliverable outcome. `work-plans` owns tracking;
`orchestration` owns one plan's execution and native lane subagents.

These rules apply only to explicit `/goal`. Ordinary work-plans remains
standalone and does not opt into orchestration because it has several steps.

## Roles and routing

Choose the role before execution and preserve it:

- **Planning only:** intake, design and tracked plans; no worktrees, processes,
  branches, execution or activation merely because a plan was saved.
- **One plan:** this session may become its inline `/orchestrate` coordinator.
  No additional harness is needed. Load `orchestration` at that handoff.
- **Multiple concurrent plans:** this session remains the command center.
  Dispatch one separate coordinator harness per ready plan through H2H;
  each coordinator runs `/orchestrate` with its own native lane subagents.
  Two concurrent plans use three harness instances including the center.

UI, database and backend work within one feature are usually lanes/waves,
not three plans. Separate plans only when outcomes and acceptance can stand
on their own. A plan's internal dependencies belong to its coordinator;
only cross-plan dependencies belong to the center.

An already-running inline coordinator cannot silently become a multi-plan
center while retaining its old ownership. Complete or explicitly hand off
that ownership under verified shutdown, or use a separate center session.
A coordinator never invokes `/goal` to bootstrap another center.

## Design graph

```text
/goal -> intake + design-thinking -> bounded plans + dependencies
      -> frozen acceptance + execution approval
      -> one plan: inline /orchestrate
      -> multiple plans: command center
           -> reserve ready plans -> H2H start coordinator per plan
           -> native lane execution inside each coordinator
           -> verify outcome evidence -> release dependent readiness
           -> all required outcomes + goal acceptance -> aggregate report

plan findings -> owning coordinator -> same plan's planning step
cross-plan conflict -> center -> revise affected graph + approval
```

## Intake contract

A vague goal invites invented detail, on any model tier. Pin both ends
before design: `goal : Input → Output`. No design-thinking, plan or
execution starts until the intake block below is complete and confirmed.

### Sources (the only input)

1. **Project directory:** the session's working directory and its
   repository: code, `AGENTS.md`/`CLAUDE.md`, docs, design authority, git
   history.
2. **Harness config:** global rules, loaded skills and the memory the
   harness provides.
3. **The user:** what they said in this session, including grilling answers.

Nothing else is input unless the user names it (another repository, a URL,
a document). Files the project marks off-limits (secrets) are never a
source. Every claim in the goal output cites its origin: `user`,
`path:line`, `config:<name>` or `assumption`.

### Storage (local only, must)

The goal doc lives at `$PLAN_ROOT/goals/<goal>/goal.md`, with `$PLAN_ROOT`
from the work-plans `plan-root.sh` resolver (outside every repository and
worktree). `<goal>` is a `[a-z0-9-]` slug confirmed during intake.

```text
$PLAN_ROOT/goals/<goal>/
  goal.md                 # intake, design, criteria, links, outcome
  noticed.md              # found beyond the output, not done (append-only)
  adr/NNNN-<slug>.md      # open decisions, via the architecture skill
  prd.md                  # requirements, via write-spec
```

Nothing in this folder enters git: never copy, link or move a goal doc, ADR
or PRD into a repository, and never commit or push them to any remote. When
`architecture` or `write-spec` runs for a goal, its output goes here, not to
the repository's docs. Promote a document to a repository only when the user
explicitly asks for that document.

A goal lives on the machine that created it. There is no sync between
devices; moving a goal to another device is the user's job. Never add a
sync or a remote copy of the goal folder to work around this. The only things
that leave the machine are the small ringle goal entry and, when the user
opts in, the approved-revision snapshot (see Ringle below).

### Intake block

```text
Input:        sources used, by name or path
Output:       the artifact + how "done" is checked
Constraints:  must / must not
Out of scope: named exclusions
Assumptions:  each tagged; the user reviews them
Done when:    required acceptance criteria, each with a typed check
Fail when:    conditions only the user can name (a budget, a deadline,
              "X proves impossible"); never numbers the tool reads
```

The intake block holds what the user says; the frontmatter holds what the
`goal` CLI reads, so the two cannot drift. Attempt limits are frontmatter
`limits` (default 3 fix attempts per criterion, no-progress limit 2), and
the ringle mode is frontmatter `ringle`: `entry` (default) or `full`, full
only by the user's choice (`goal new --ringle full`), personal projects
only. `goal check` rejects a `Ringle:` line or attempt numbers in the
intake block.

The user's intent, in one line and in their words, is the goal's `intent:`
(set by `goal new --intent`); the ringle entry shows it.

Output must be checkable ("a doc with sections X/Y that answers Q", not
"improve X"). If the user cannot name one yet, set `Output: undefined`,
propose 2-3 candidate outputs with trade-offs and wait for a pick.
Defining the output is then the first step, never a skipped one.

### Grill when information is short

The output is compilable only when every intake field can be filled from
sources or confirmed answers. Until then, grill the user before designing:

- Search the sources first; ask only what they cannot answer. Never ask
  what the repository or config already says.
- One question at a time, each with a recommended answer and its reason.
- Walk the decision tree: settle a question's dependents before moving to
  a sibling branch.
- Never replace an unanswered question with a guess. An assumption is
  allowed only when it cannot change the output; record it in
  `Assumptions`.
- Stop grilling when the block is complete and the user confirms it.

### Duplicate check

Before the intake block is confirmed, look for an existing goal with the
same intent: `ringle_search` for goal entries scoped to the project
(personal projects only) and a scan of the local `$PLAN_ROOT/goals/`. On a
match, show it (state, device, local path) and ask: reuse it, extend it
(new revision through REVIEW), or start a separate goal on purpose. Never
create a second goal for the same intent silently.

Work stops at the output. Anything found beyond it is appended to
`$PLAN_ROOT/goals/<goal>/noticed.md`, not into the deliverable or
`goal.md`. Unknowns stay unknown.

## Design

1. Start from the confirmed intake block; `/goal` without a goal asks for it.
2. Load `design-thinking` and the relevant reference. Identify X (problem),
   draw A (flow), identify E (breaks) and R (dependencies). For an interface,
   include Surface<C,V,N>. Read the repository's design authority first.
   The goal doc's Design graph exists to surface open decisions (ADR seeds)
   and requirements (PRD seeds); it does not choose a solution or split the
   work. Breaking work into plans happens after approval, in work-plans.
3. Specify independently verifiable outcomes, scope In/Out, acceptance,
   files/contracts/resources, prerequisite evidence and failure handling.
   Resolve material missing scope or architecture choices with the user.
4. Classify internal lane work within each plan through `orchestration` at
   execution time. File count alone neither splits plans nor creates lanes.
5. Use read-only native consultations for research/design when needed. They
   are not separate plan coordinators and cannot bypass the execution gate.

## Plan and approval

Resolve tracking with the existing work-plans resolver. Author each plan
in `$PLAN_ROOT/<plan>/plan.md`, not a second copied task list. Record its
exact intended worktree/branch/base, dependency-ordered waves, checks,
acceptance and findings. Keep heartbeats exactly three lines with existing
states `PLAN|WAIT|WORKING|DONE|FAILED`. Append shared timeline events only
through `plan-event.sh`; never create repo-local `status/` directories.

Before execution, freeze and obtain approval for:

- the plan graph and required outcome/evidence contracts;
- each plan's scope and approved revision;
- exact worktrees/branches, coordinator harness and any explicit model choice;
- coordinator concurrency, native-worker limits and shared resources;
- named permitted lifecycle/git/tool actions per plan.

Launching a coordinator does not authorize commit, push, PR, merge, rebase,
deployment, production changes or destructive cleanup. A gate covers only
its explicitly enumerated actions. Changed scope/contracts/authorization
invalidate affected approvals; never weaken original acceptance to pass.

For one plan, hand the frozen plan to `orchestration`, which owns its
execution gate, lane lifecycle and close-out. Do not create a manager or
extra coordinator just to wrap that inline handoff.

## Multi-plan command center

Read `references/command-center.md` for the H2H request contract, progress
and recovery limits. Use the native `h2h_control` tool in OMP or OpenCode;
its shared runtime owns registry mutations and process control. If the tool
or a required capability is unavailable, WAIT with the missing prerequisite;
never replace it with shell-launched harnesses, terminal scraping or Herdr
message passing.

The center may plan unowned artifacts. After exact-plan ownership ACK, only
that plan's coordinator writes its runtime artifacts. The center writes its
own external registry and aggregate report, and sends findings/instructions
through H2H instead of editing a running child plan. Native lane workers
never write coordinator tracking or another plan.

For every ready plan:

1. Validate approved revision, predecessor evidence, conflicts/resources,
   concurrency and authorization. Worktree separation alone does not make
   shared contracts, lockfiles or migrations safe to run together.
   Prepare the exact approved coordinator worktree through the repository's
   git/setup workflow before H2H start. Preparation is not implementation and
   needs its own named branch/worktree approval; a missing worktree blocks
   launch instead of falling back to the control checkout.
2. Persist reservation and launch intent before starting a process. Require
   real runtime/session identity and exact plan/revision/attempt ACK before
   execution. A locally generated request ID is not a harness session ID.
3. Dispatch only that plan's `/orchestrate` brief. Choose the coordinator
   independently of the center: OMP→OMP, OMP→OpenCode, OpenCode→OMP and
   OpenCode→OpenCode use the same H2H control core over ACP.
4. Supervise via H2H status/wait and semantic progress. Each coordinator
   dispatches, joins and resumes its own native lanes; the center does not
   become their lane-level orchestrator.
5. Inspect the report and acceptance evidence for the current approved
   revision. Record verification explicitly before unblocking dependents.
   An ended ACP turn, process exit, parked lane or cached DONE is not proof.

Independent approved plans may continue when another plan blocks. Dependent
plans remain WAIT until their exact required evidence is verified.

## Progress and findings

Keep coordinator lifecycle, plan state and observation freshness separate.
ACP activity updates are not durable plan progress. Use coordinator-owned
artifacts and validated structured reports for waves, lanes, blockers and
results. Unknown values remain unknown; do not invent percentages.

The shared observer coalesces read-only artifact refreshes without repeated
model prompts. Use status/wait for meaningful changes: phase/wave changes,
blockers, pending permission, failed checks and verified completion. Do not
flood the user with token events or unchanged snapshots. A quiet long tool
is not automatically dead; show observation age and actual wait context.

A failed check/review/CI/smoke adds findings to the **existing owning plan**:
evidence, affected work, fix steps/dependencies and verification. Restart
from that plan's planning step, then execute and verify affected work.
Preserve completed steps, merged work, PRs, frozen acceptance and iteration/
no-progress counters. Do not create a new fix plan for each finding.

Escalate cross-plan conflicts, changed acceptance/authorization, invalidated
predecessors and ambiguous ownership to the center. Replan only affected
outcomes and obtain renewed approval where required.

## Recovery and stopping

- One live coordinator owns a canonical repository+plan across all centers.
  Repeated requests return recorded outcomes, not duplicate launches.
- A timeout, lost ACK, disconnected pipe or stale heartbeat means unknown
  outcome. Keep ownership/resources reserved and reconcile actual state.
- Load/resume of stored history is not live-process reattachment. Never use
  latest-session/--continue guesses or adopt a running session by loading it.
- Preserve explicit session IDs, attempts, exact worktrees and accumulated
  evidence. Reject identity drift rather than silently updating the owner.
- Cancel only the recorded turn; it can leave native children running.
  Stop requires actual owned-runtime shutdown/quiescence. Unknown shutdown
  stays RECONCILING; never release resources because a cancel returned.
- Do not kill processes by harness name, delete live worktrees or reset
  registry files to recover. Native permissions and configured services
  depend on effective runtime policy; ACP is not an OS sandbox.

## Verdict

A goal's verdict is computed from checks approved at intake, never judged
at the end. "Looks done" is not a result.

### Typed acceptance

Every acceptance criterion is `required` or `optional` and has one check
type. `goal check` rejects a criterion without one.

| Type | Check |
|------|-------|
| `cmd` | a command that exits 0 (see exit codes under Verifying) |
| `artifact` | a path exists with the expected shape or status |
| `plan` | a linked plan's `report.md` says `state: DONE` and the plan is merged |
| `human` | the user confirms, recorded with date and revision |

Anything subjective is `human`; the agent never marks it PASS for the user.

A `cmd` check may end with ` [timeout 90s]` or ` [timeout 30m]`. Default is 2
minutes, the cap is 60 minutes, and `goal check` rejects anything else. The
suffix is part of the check text, so it is frozen with the acceptance at
approval. At intake, suggest a timeout for likely-slow checks (`nix build`,
`cargo build`, end-to-end suites) instead of letting them fail at 2 minutes.

### States and who writes them

```text
INTAKE → DESIGN → REVIEW → APPROVED → IN_PROGRESS → SUCCEEDED | FAILED
                    ▲  │                  (any non-final state) → DROPPED
                    └──┘ revision + 1 when an approved goal changes
```

The `goal` CLI (`tool/`, run as `bun tool/cli/main.ts <command>`) is the only
writer of `state:`. Every transition goes through `decide`, a state machine
written in Bend (`tool/spec/fsm.bend`) whose laws are proven in
`tool/spec/PROOF.bend` and compiled to the JavaScript the CLI runs. It
rejects illegal transitions, stamps `state_checked:` (time + revision) and
appends each change to the goal's `events.log`. The agent never edits the
state line by hand. Commands: `new`, `list`, `check`, `event`, `verify`,
`confirm`, `link`, `plan-open`, `plan-close`, `status` (`--help` for usage).
Every command that writes holds a per-goal lock (`goals/<goal>/.lock`, waits
up to 30s, a dead or 15-minute-old lock is broken) and replaces whole files
atomically.

| Transition | Trigger |
|------------|---------|
| INTAKE → DESIGN | the user confirms the intake block |
| DESIGN → REVIEW | `goal check` passes the structure |
| REVIEW → APPROVED | the user only, recorded with their words |
| APPROVED → IN_PROGRESS | the first plan with `goal: <goal>` opens: work-plans runs `goal plan-open <goal> <plan>` (links the plan, idempotent, exit 3 unless the goal is APPROVED or IN_PROGRESS) |
| IN_PROGRESS → SUCCEEDED / FAILED | only `goal verify <goal>`, from the computed verdict |
| any → REVIEW | a wrong assumption changes the output |
| any non-final → DROPPED | the user cancels |

Goal's own work ends at APPROVED; it does not create or run plans. No poller
and no "remember to update" rule: the transitions after approval fire from
fixed points: plan open, plan close and `goal verify`. When a linked plan
reaches DONE or FAILED, work-plans runs `goal plan-close <goal> <plan>`; the
last linked plan to close starts `goal verify <goal>` in the background.

### Verifying

`goal plan-close <goal> <plan>` records that a linked plan ended. A DONE
plan must have a `merged: <sha>` line in its report, with that sha an
ancestor of the repo's default branch (`origin/HEAD`, else `main`); otherwise
it exits 3. While other linked plans are open it prints `waiting on: ...`.
When the last one closes it starts `goal verify <goal>` detached, logging to
`goals/<goal>/verify.log`. If the goal is no longer IN_PROGRESS (for example
sent back to REVIEW) it warns that the plan worked against an old revision
and starts nothing. `goal verify` can also be run by hand.

`goal verify <goal>` finds each linked plan's `report.md` in the plan root,
else in the newest `archive/YYYY-MM-DD-<plan>/`; `history/` is never read. A
plan's result is only its single line `state: DONE` or `state: FAILED`; any
other wording, no such line or several are "not closed". A linked plan with
no folder is reported as missing and counts as open, never as passing. While
any linked plan is open verify reports progress and keeps IN_PROGRESS. Once
all are closed it runs every criterion against the current revision. A
plan's DONE is required but not sufficient. Each result is PASS, FAIL or
UNKNOWN; UNKNOWN never counts as PASS. Evidence must postdate the last change
it covers. `human` checks are asked of the user during verify; unanswered
ones keep the goal IN_PROGRESS.

`cmd` checks run only when the goal repo is on its default branch with a
clean `git status`; otherwise every cmd check in that repo is UNKNOWN
("checkout not on <branch> or dirty"). Each evidence file starts with the
repo's `HEAD`. Exit codes: 0 is PASS. 75 (temporary failure, use it for
network checks), 126, 127, death by a signal and a missing cwd are UNKNOWN,
and do not count as an attempt or as no progress. Any other non-zero exit
and a timeout are FAIL and count.

### Outcomes

- **SUCCEEDED:** every required criterion is PASS on the current revision.
- **FAILED:** a `Fail when` limit is hit: a required criterion still fails
  after its fix attempts (UNKNOWN is not a failed attempt), no progress within
  the limit, a linked plan failed
  and cannot be replanned within scope, or the budget/deadline ran out.
- **Back to REVIEW:** an assumption proved false and it changes the output.
  That needs a new revision, not a verdict. Acceptance is never weakened to
  pass; changing it is a new revision the user approves.
- **DROPPED:** the user cancels.

No partial success. Optional criteria are reported but never change the
verdict. A FAIL inside the fix budget goes to the owning plan as a finding,
the goal stays IN_PROGRESS with the attempt counted (the finding is appended
to the goal's `findings.md` with its owning plan), and the next
`goal verify` re-checks it. A `human` criterion is answered with
`goal confirm <goal> <id> pass|fail`.

### Recording

`goal.md` keeps one row per criterion: type, required/optional, status,
evidence and the revision checked. Plans are linked with `goal link <goal>
<plan>` (`- plan: <plan>` under Links; names are `[a-z0-9-]+`, never `goals`
or `archive`); `plan-open` does it automatically. On close, write the Outcome section
(verdict, final criteria table, linked plans, a pointer to `noticed.md`
when it exists); the CLI
writes it and logs the transition in `events.log`. Archive the goal with its
plans. Local only: the Storage
rule applies to the outcome too.

### Ringle (goal entry + decisions on close)

Personal projects only; work or client goals send nothing to ringle and use
the local scan alone for duplicates.

**Goal entry.** One small ringle draft per goal, created when the user
confirms the intake block, so goals still in design count for duplicates. It
holds only:

```text
Goal: <title>   slug: <goal>   project: <repo>
Intent: one line, in the user's words
Outcome: one line
State: <state>   (updated <date>, revision <n>)
Device: <host>   Local doc: $PLAN_ROOT/goals/<goal>/goal.md
```

Never criteria, evidence, design, ADRs, PRD or code: the goal doc itself
stays local. The `goal` CLI updates the entry through `ringle draft` on
every state change. If ringle is unreachable, the local change still
applies, the goal is marked `ringle: stale`, and the next state change
retries. The entry lives in ringle's R2 sync and, once built, its git
mirror; that is the one accepted exception to local-only storage.

**Full snapshot (opt-in).** When the goal has `ringle: full` (for big goals,
never chosen by the agent), write one more ringle draft holding the approved
goal doc, labelled `snapshot, revision <n>`. Write it at REVIEW → APPROVED
and again whenever a new revision is approved; never between, because an
approved revision does not change. The local `goal.md` stays authoritative.
The snapshot carries no state (the entry has it) and never evidence, verify
results, run logs or code. It is a read-only copy for other devices and later
thinking, not a working copy: the goal is still worked on one device.

**Decisions on close.** After SUCCEEDED or FAILED, offer to send the settled
decisions (from the local ADRs and the
Outcome) as one `ringle_propose`, only if the user agrees. Follow the ringle
rules:
search first, list `drew_on`, check `previously_rejected`, at most one
proposal per session.

## Goal completion and guardrails

The center verifies every required child outcome and the goal-level
acceptance through the Verdict rules. Failed/cancelled/parked work is not
success. Record the aggregate
outcome alongside the external goal registry, referencing original child
reports rather than rewriting or duplicating them. Preserve integration
state: uncommitted or awaiting integration is not shipped.

Inside `/goal`, the center does not implement code, edit design/config files,
or run a second plan through its own mutation subagents. Each plan's
coordinator owns that work under `orchestration`; inline mode follows that
same single-plan skill. Preserve repository git guards and read-only review
boundaries. Do not activate changed configuration without approval.
