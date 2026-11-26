// Typed wrapper around the proven goal state machine (spec/fsm.bend, laws in
// spec/LAWS.bend). The transition logic lives only in the compiled Bend module;
// this file validates inputs with zod, converts them to Bend's encoding, calls
// `decide`, and decodes the verdict back into the contract in core/types.ts.
//
// Bend maps an unknown constructor tag to the last branch of a match, so
// nothing reaches it without passing the schemas below.

import { z } from "zod"
import fsm, { type Tagged } from "../spec/fsm.mjs"
import {
  ACTORS,
  RESULTS,
  RINGLE_MODES,
  STATES,
  type Actor,
  type CheckResult,
  type Decision,
  type DenyReason,
  type Goal,
  type GoalEffect,
  type GoalEvent,
  type RingleMode,
  type State,
} from "./types"

// Nat compares are linear in the smaller operand in the compiled Bend code
// (about 4 ns per step), so counts are capped well below the 2^48-1 the runtime
// keeps immediate: a revision or counter of a million is already absurd.
export const MAX_COUNT = 1_000_000

export class FsmInputError extends Error {
  readonly issues: readonly string[]
  constructor(issues: readonly string[]) {
    super(`invalid input: ${issues.join("; ")}`)
    this.name = "FsmInputError"
    this.issues = issues
  }
}

const count = z.int().min(0).max(MAX_COUNT)
const positive = z.int().min(1).max(MAX_COUNT)

const GoalSchema = z.strictObject({
  state: z.enum(STATES),
  revision: positive,
  ringle: z.enum(RINGLE_MODES),
})

const CriterionSchema = z.strictObject({
  id: z.string(),
  required: z.boolean(),
  result: z.enum(RESULTS),
  checkedRevision: count,
  attempts: count,
  noProgress: count,
})

const VerifyInputSchema = z.strictObject({
  criteria: z.array(CriterionSchema),
  plansOpen: z.boolean(),
  planUnrecoverable: z.boolean(),
  budgetExhausted: z.boolean(),
  limits: z.strictObject({ maxAttempts: positive, noProgressLimit: positive }),
})

const EventSchema = z.discriminatedUnion("_tag", [
  z.strictObject({ _tag: z.literal("ConfirmIntake") }),
  z.strictObject({ _tag: z.literal("StructureOk") }),
  z.strictObject({ _tag: z.literal("Approve") }),
  z.strictObject({ _tag: z.literal("Revise") }),
  z.strictObject({ _tag: z.literal("EditCriteria") }),
  z.strictObject({ _tag: z.literal("PlanOpened") }),
  z.strictObject({ _tag: z.literal("Verify"), input: VerifyInputSchema }),
  z.strictObject({ _tag: z.literal("Drop") }),
])

const ActorSchema = z.enum(ACTORS)

const bendStates: Record<State, string> = {
  INTAKE: "Intake",
  DESIGN: "Design",
  REVIEW: "Review",
  APPROVED: "Approved",
  IN_PROGRESS: "InProgress",
  SUCCEEDED: "Succeeded",
  FAILED: "Failed",
  DROPPED: "Dropped",
}
const fromBendState = Object.fromEntries(Object.entries(bendStates).map(([k, v]) => [v, k as State])) as Record<string, State>

const bendActors: Record<Actor, string> = { user: "User", agent: "Agent", tool: "Tool" }
const bendRingle: Record<RingleMode, string> = { entry: "Entry", full: "Full" }
const fromBendRingle: Record<string, RingleMode> = { Entry: "entry", Full: "full" }
const bendResults: Record<CheckResult, string> = { PASS: "RPass", FAIL: "RFail", UNKNOWN: "RUnknown" }

function bendList(items: readonly Tagged[]): Tagged {
  let out: Tagged = { $: "Nil" }
  for (let i = items.length - 1; i >= 0; i--) out = { $: "Con", head: items[i], tail: out }
  return out
}

function bendGoal(g: z.infer<typeof GoalSchema>): Tagged {
  return { $: "Goal", state: { $: bendStates[g.state] }, revision: g.revision, ringle: { $: bendRingle[g.ringle] } }
}

function bendEvent(e: z.infer<typeof EventSchema>): Tagged {
  if (e._tag !== "Verify") return { $: e._tag }
  const i = e.input
  return {
    $: "Verify",
    criteria: bendList(
      i.criteria.map((c) => ({
        $: "Criterion",
        id: c.id,
        required: c.required,
        result: { $: bendResults[c.result] },
        checked: c.checkedRevision,
        attempts: c.attempts,
        noProgress: c.noProgress,
      })),
    ),
    plansOpen: i.plansOpen,
    planUnrecoverable: i.planUnrecoverable,
    budgetExhausted: i.budgetExhausted,
    maxAttempts: i.limits.maxAttempts,
    noProgressLimit: i.limits.noProgressLimit,
  }
}

// What the Bend module hands back. A mismatch is a bug in the build, not an
// input problem, so it throws a plain Error.
const BendGoalSchema = z.object({
  $: z.literal("Goal"),
  state: z.object({ $: z.enum(Object.values(bendStates) as [string, ...string[]]) }),
  revision: z.int().min(1),
  ringle: z.object({ $: z.enum(["Entry", "Full"]) }),
})
const BendEffectSchema = z.discriminatedUnion("$", [
  z.object({ $: z.literal("UpdateEntry") }),
  z.object({ $: z.literal("WriteSnapshot") }),
  z.object({ $: z.literal("Finding"), id: z.string() }),
  z.object({ $: z.literal("OfferPropose") }),
])
const BendDecisionSchema = z.discriminatedUnion("$", [
  z.object({ $: z.literal("Allow"), goal: BendGoalSchema, effects: z.unknown() }),
  z.object({ $: z.literal("Deny"), why: z.object({ $: z.enum(["Terminal", "NoEdge", "Forbidden", "NoRequired"]) }) }),
])

function unList(list: unknown): unknown[] {
  const out: unknown[] = []
  let cur = list as { $?: string; head?: unknown; tail?: unknown }
  while (cur && cur.$ === "Con") {
    out.push(cur.head)
    cur = cur.tail as typeof cur
  }
  if (!cur || cur.$ !== "Nil") throw new Error("fsm.mjs returned a malformed list")
  return out
}

function decodeDecision(raw: unknown): Decision {
  const r = BendDecisionSchema.parse(raw)
  if (r.$ === "Deny") return { _tag: "Deny", reason: r.why.$ as DenyReason }
  const effects: GoalEffect[] = unList(r.effects).map((x) => {
    const e = BendEffectSchema.parse(x)
    return e.$ === "Finding" ? { _tag: "Finding", criterionId: e.id } : { _tag: e.$ }
  })
  const goal: Goal = {
    state: fromBendState[r.goal.state.$]!,
    revision: r.goal.revision,
    ringle: fromBendRingle[r.goal.ringle.$]!,
  }
  return { _tag: "Allow", goal, effects }
}

function parse<S extends z.ZodType>(schema: S, value: unknown, label: string): z.infer<S> {
  const r = schema.safeParse(value)
  if (r.success) return r.data
  throw new FsmInputError(r.error.issues.map((i) => `${label}${i.path.length ? "." + i.path.join(".") : ""}: ${i.message}`))
}

export function decide(goal: Goal, event: GoalEvent, actor: Actor): Decision {
  const g = parse(GoalSchema, goal, "goal")
  const e = parse(EventSchema, event, "event")
  const a = parse(ActorSchema, actor, "actor")
  return decodeDecision(fsm.decide(bendGoal(g), bendEvent(e), { $: bendActors[a] }))
}
