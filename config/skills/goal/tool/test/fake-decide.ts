// Small stand-in for the proven core, implementing the documented rules, so the
// CLI tests do not depend on core/decide.ts.
import type { Actor, Decision, Goal, GoalEffect, GoalEvent, State } from "../core/types"

const FINAL: State[] = ["SUCCEEDED", "FAILED", "DROPPED"]

export function fakeDecide(goal: Goal, event: GoalEvent, actor: Actor): Decision {
  if (FINAL.includes(goal.state)) return { _tag: "Deny", reason: "Terminal" }
  const allow = (to: State, revision = goal.revision, extra: GoalEffect[] = []): Decision => ({
    _tag: "Allow",
    goal: { ...goal, state: to, revision },
    effects: [{ _tag: "UpdateEntry" }, ...extra],
  })
  const forbid = (ok: boolean, d: () => Decision): Decision => (ok ? d() : { _tag: "Deny", reason: "Forbidden" })
  const s = goal.state
  switch (event._tag) {
    case "ConfirmIntake":
      return s !== "INTAKE" ? { _tag: "Deny", reason: "NoEdge" } : forbid(actor === "user", () => allow("DESIGN"))
    case "StructureOk":
      return s !== "DESIGN" ? { _tag: "Deny", reason: "NoEdge" } : forbid(actor !== "user", () => allow("REVIEW"))
    case "Approve":
      return s !== "REVIEW"
        ? { _tag: "Deny", reason: "NoEdge" }
        : forbid(actor === "user", () => allow("APPROVED", goal.revision, goal.ringle === "full" ? [{ _tag: "WriteSnapshot" }] : []))
    case "Revise":
      if (s === "DESIGN" || s === "REVIEW") return allow("DESIGN")
      if (s === "APPROVED" || s === "IN_PROGRESS") return allow("REVIEW", goal.revision + 1)
      return { _tag: "Deny", reason: "NoEdge" }
    case "EditCriteria":
      return s === "INTAKE" || s === "DESIGN" || s === "REVIEW" ? allow(s) : { _tag: "Deny", reason: "NoEdge" }
    case "PlanOpened":
      if (s !== "APPROVED" && s !== "IN_PROGRESS") return { _tag: "Deny", reason: "NoEdge" }
      return forbid(actor === "tool", () => allow("IN_PROGRESS"))
    case "Drop":
      return forbid(actor === "user", () => allow("DROPPED"))
    case "Verify": {
      if (s !== "IN_PROGRESS") return { _tag: "Deny", reason: "NoEdge" }
      if (actor !== "tool") return { _tag: "Deny", reason: "Forbidden" }
      const i = event.input
      const req = i.criteria.filter((c) => c.required)
      if (!req.length) return { _tag: "Deny", reason: "NoRequired" }
      if (i.planUnrecoverable || i.budgetExhausted) return allow("FAILED", goal.revision, [{ _tag: "OfferPropose" }])
      if (req.some((c) => c.result === "FAIL" && (c.attempts >= i.limits.maxAttempts || c.noProgress >= i.limits.noProgressLimit)))
        return allow("FAILED", goal.revision, [{ _tag: "OfferPropose" }])
      if (i.plansOpen) return allow("IN_PROGRESS")
      if (req.every((c) => c.result === "PASS" && c.checkedRevision === goal.revision))
        return allow("SUCCEEDED", goal.revision, [{ _tag: "OfferPropose" }])
      return allow(
        "IN_PROGRESS",
        goal.revision,
        req.filter((c) => c.result === "FAIL").map((c) => ({ _tag: "Finding", criterionId: c.id })),
      )
    }
  }
}
