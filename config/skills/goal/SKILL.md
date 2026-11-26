---
name: goal
description: Turn a vague intent into a reviewable goal doc (intake contract, design graph, typed acceptance), stored locally under $PLAN_ROOT/goals/, and compute its verdict with the goal CLI. Goal work ends at the user's approval; plans (work-plans) and execution (orchestration) come after and are separate. Use ONLY for an explicit /goal invocation.
metadata:
  requires:
    - design-thinking
    - work-plans
---

# Goal

Turn the user's intent into a target agents can work on: a goal doc that
pins input and output, seeds the ADRs and PRD, and fixes how success or
failure is computed. Goal does not plan or execute. Its own work ends when
the user approves the goal; `goal verify` computes the verdict at the end.

These rules apply only to explicit `/goal`. Ordinary work-plans remains
standalone.

## After approval

```text
/goal -> intake + grilling -> design graph -> REVIEW -> APPROVED (goal work ends)
  decide:   open decisions -> ADRs, requirements -> PRD (goal folder; stays APPROVED)
            a decision that changes the output or acceptance -> Revise -> REVIEW
  plans:    work-plans, each plan.md carries goal: <goal> (plan-event.sh hooks)
            first plan opens -> IN_PROGRESS
  execute:  default work-plans flow, or /orchestrate (one plan inline; several
            plans through the orchestration command center)
  verdict:  last linked plan closes (merged) -> goal verify in the background
            -> SUCCEEDED | FAILED
```

- Who runs the plans is the user's call after approval; goal never starts
  execution and never requires orchestration.
- Orchestration (inline or command center) never sets the goal verdict. Only
  the `goal` CLI does, from the frozen criteria.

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
4. Use read-only native consultations for research/design when needed.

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
| `plan` | a linked plan closed with `state: DONE` (closing a goal plan already required its merge); a fallback for criteria with no direct `cmd` or `artifact` check |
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

## Guardrails

- Goal never implements code, opens plans, launches coordinators or edits
  design/config files on its own. It writes only the goal folder, through
  the `goal` CLI for anything the CLI reads.
- Failed, cancelled or parked plan work is not success; only the computed
  verdict is. Uncommitted or unmerged work is not shipped.
- Do not activate changed configuration without approval.
