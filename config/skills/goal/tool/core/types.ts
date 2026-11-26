// Shared contract between the proven core (spec/fsm.bend, wrapped by
// core/decide.ts) and the CLI. Rules: config/skills/goal/SKILL.md (States and
// who writes them, Verdict). Change this file only together with fsm.bend.

export const STATES = [
  "INTAKE",
  "DESIGN",
  "REVIEW",
  "APPROVED",
  "IN_PROGRESS",
  "SUCCEEDED",
  "FAILED",
  "DROPPED",
] as const
export type State = (typeof STATES)[number]
export const FINAL_STATES: readonly State[] = ["SUCCEEDED", "FAILED", "DROPPED"]

// "tool" is the goal CLI itself, acting on a fixed trigger (plan opened,
// verify). Only "user" may approve, confirm intake or drop.
export const ACTORS = ["user", "agent", "tool"] as const
export type Actor = (typeof ACTORS)[number]

export const RINGLE_MODES = ["entry", "full"] as const
export type RingleMode = (typeof RINGLE_MODES)[number]

export const RESULTS = ["PASS", "FAIL", "UNKNOWN"] as const
export type CheckResult = (typeof RESULTS)[number]

export const CHECK_TYPES = ["cmd", "artifact", "plan", "human"] as const
export type CheckType = (typeof CHECK_TYPES)[number]

// One acceptance criterion as the verdict sees it. `attempts` counts failed
// verifies of this criterion, including the current one; `noProgress` counts
// consecutive failed verifies whose evidence did not change. The CLI updates
// both before calling decide.
export interface Criterion {
  readonly id: string
  readonly required: boolean
  readonly result: CheckResult
  readonly checkedRevision: number
  readonly attempts: number
  readonly noProgress: number
}

export interface Limits {
  readonly maxAttempts: number // default 3
  readonly noProgressLimit: number // default 2
}

export interface VerifyInput {
  readonly criteria: readonly Criterion[]
  readonly plansOpen: boolean // any linked plan without report.md
  readonly planUnrecoverable: boolean // a linked plan FAILED and cannot be replanned in scope
  readonly budgetExhausted: boolean // budget or deadline from `Fail when` ran out
  readonly limits: Limits
}

export type GoalEvent =
  | { readonly _tag: "ConfirmIntake" } // INTAKE -> DESIGN, user
  | { readonly _tag: "StructureOk" } // DESIGN -> REVIEW, agent|tool (after goal check passes)
  | { readonly _tag: "Approve" } // REVIEW -> APPROVED, user only
  | { readonly _tag: "Revise" } // APPROVED|IN_PROGRESS -> REVIEW, revision + 1; DESIGN|REVIEW -> DESIGN, same revision
  | { readonly _tag: "EditCriteria" } // allowed only in INTAKE|DESIGN|REVIEW; state and revision unchanged
  | { readonly _tag: "PlanOpened" } // APPROVED -> IN_PROGRESS; IN_PROGRESS -> IN_PROGRESS (idempotent); tool
  | { readonly _tag: "Verify"; readonly input: VerifyInput } // IN_PROGRESS -> verdict; tool
  | { readonly _tag: "Drop" } // any non-final -> DROPPED, user

export interface Goal {
  readonly state: State
  readonly revision: number // starts at 1
  readonly ringle: RingleMode
}

// Side effects the CLI must perform after an allowed transition. The core
// decides them; the CLI only executes them.
export type GoalEffect =
  | { readonly _tag: "UpdateEntry" } // every allowed transition: refresh the ringle goal entry
  | { readonly _tag: "WriteSnapshot" } // exactly when entering APPROVED with ringle = full
  | { readonly _tag: "Finding"; readonly criterionId: string } // FAIL within budget: send to the owning plan
  | { readonly _tag: "OfferPropose" } // entering SUCCEEDED or FAILED

export type DenyReason =
  | "Terminal" // state is final
  | "NoEdge" // event not valid from this state
  | "Forbidden" // actor not allowed for this event
  | "NoRequired" // verify with zero required criteria

export type Decision =
  | { readonly _tag: "Allow"; readonly goal: Goal; readonly effects: readonly GoalEffect[] }
  | { readonly _tag: "Deny"; readonly reason: DenyReason }

// The proven entry point, implemented in core/decide.ts over spec/fsm.mjs:
//   decide(goal: Goal, event: GoalEvent, actor: Actor): Decision
// It throws FsmInputError on input that fails validation.
//
// Every Allow carries UpdateEntry first. Deny for a final state is Terminal,
// checked before anything else; then NoEdge; then Forbidden.
//
// Verdict rules for Verify, in order (SKILL.md "Outcomes"):
// 1. no required criterion                          -> Deny NoRequired
// 2. planUnrecoverable or budgetExhausted           -> FAILED
// 3. any required FAIL with attempts >= maxAttempts
//    or noProgress >= noProgressLimit               -> FAILED
// 4. plansOpen                                      -> IN_PROGRESS (no findings)
// 5. every required PASS with checkedRevision == goal.revision -> SUCCEEDED
// 6. otherwise                                      -> IN_PROGRESS, one Finding per required FAIL
// Optional criteria never change the verdict. UNKNOWN is never PASS.
