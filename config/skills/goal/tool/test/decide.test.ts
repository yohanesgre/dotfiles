import { describe, expect, test } from "bun:test"
import { FsmInputError, MAX_COUNT, decide } from "../core/decide"
import {
  ACTORS,
  FINAL_STATES,
  STATES,
  type Actor,
  type Criterion,
  type Decision,
  type Goal,
  type GoalEffect,
  type GoalEvent,
  type RingleMode,
  type State,
  type VerifyInput,
} from "../core/types"

// ---------------------------------------------------------------- the table
// Written out row by row from core/types.ts and SKILL.md, independent of
// spec/fsm.bend. `who` lists the actors allowed; `to` is the target state.

type Row = { from: State; event: GoalEvent["_tag"]; who: readonly Actor[]; to: State; bump?: true }
const ANY = ACTORS
const TABLE: readonly Row[] = [
  { from: "INTAKE", event: "ConfirmIntake", who: ["user"], to: "DESIGN" },
  { from: "INTAKE", event: "EditCriteria", who: ANY, to: "INTAKE" },
  { from: "INTAKE", event: "Drop", who: ["user"], to: "DROPPED" },
  { from: "DESIGN", event: "StructureOk", who: ["agent", "tool"], to: "REVIEW" },
  { from: "DESIGN", event: "Revise", who: ANY, to: "DESIGN" },
  { from: "DESIGN", event: "EditCriteria", who: ANY, to: "DESIGN" },
  { from: "DESIGN", event: "Drop", who: ["user"], to: "DROPPED" },
  { from: "REVIEW", event: "Approve", who: ["user"], to: "APPROVED" },
  { from: "REVIEW", event: "Revise", who: ANY, to: "DESIGN" },
  { from: "REVIEW", event: "EditCriteria", who: ANY, to: "REVIEW" },
  { from: "REVIEW", event: "Drop", who: ["user"], to: "DROPPED" },
  { from: "APPROVED", event: "Revise", who: ANY, to: "REVIEW", bump: true },
  { from: "APPROVED", event: "PlanOpened", who: ["tool"], to: "IN_PROGRESS" },
  { from: "APPROVED", event: "Drop", who: ["user"], to: "DROPPED" },
  { from: "IN_PROGRESS", event: "Revise", who: ANY, to: "REVIEW", bump: true },
  { from: "IN_PROGRESS", event: "PlanOpened", who: ["tool"], to: "IN_PROGRESS" },
  { from: "IN_PROGRESS", event: "Drop", who: ["user"], to: "DROPPED" },
]

const SIMPLE_EVENTS = ["ConfirmIntake", "StructureOk", "Approve", "Revise", "EditCriteria", "PlanOpened", "Drop"] as const
const RINGLES: readonly RingleMode[] = ["entry", "full"]

const ev = (tag: (typeof SIMPLE_EVENTS)[number]): GoalEvent => ({ _tag: tag }) as GoalEvent
const goal = (state: State, revision = 4, ringle: RingleMode = "entry"): Goal => ({ state, revision, ringle })
const allow = (g: Goal, effects: GoalEffect[]): Decision => ({ _tag: "Allow", goal: g, effects })
const deny = (reason: "Terminal" | "NoEdge" | "Forbidden" | "NoRequired"): Decision => ({ _tag: "Deny", reason })
const UPDATE: GoalEffect = { _tag: "UpdateEntry" }
const OFFER: GoalEffect = { _tag: "OfferPropose" }
const SNAPSHOT: GoalEffect = { _tag: "WriteSnapshot" }
const finding = (criterionId: string): GoalEffect => ({ _tag: "Finding", criterionId })

describe("transition table", () => {
  for (const ringle of RINGLES) {
    for (const from of STATES) {
      for (const tag of SIMPLE_EVENTS) {
        for (const actor of ACTORS) {
          test(`${from} --${tag}--> as ${actor}, ringle ${ringle}`, () => {
            const g = goal(from, 7, ringle)
            const got = decide(g, ev(tag), actor)
            if (FINAL_STATES.includes(from)) return expect(got).toEqual(deny("Terminal"))
            const row = TABLE.find((r) => r.from === from && r.event === tag)
            if (!row) return expect(got).toEqual(deny("NoEdge"))
            if (!row.who.includes(actor)) return expect(got).toEqual(deny("Forbidden"))
            const effects = row.to === "APPROVED" && ringle === "full" ? [UPDATE, SNAPSHOT] : [UPDATE]
            expect(got).toEqual(allow({ state: row.to, revision: row.bump ? 8 : 7, ringle }, effects))
          })
        }
      }
    }
  }

  test("the table has every row the contract names", () => {
    expect(TABLE).toHaveLength(17)
  })
})

describe("deny reasons and their order", () => {
  test("Terminal beats NoEdge and Forbidden", () => {
    for (const s of FINAL_STATES) {
      for (const tag of SIMPLE_EVENTS) expect(decide(goal(s), ev(tag), "agent")).toEqual(deny("Terminal"))
      expect(decide(goal(s), verify([req("a", "PASS", 4)]), "user")).toEqual(deny("Terminal"))
    }
  })
  test("NoEdge beats Forbidden: the wrong state is NoEdge whoever acts", () => {
    expect(decide(goal("INTAKE"), ev("Approve"), "agent")).toEqual(deny("NoEdge"))
    expect(decide(goal("INTAKE"), ev("PlanOpened"), "user")).toEqual(deny("NoEdge"))
    expect(decide(goal("REVIEW"), ev("ConfirmIntake"), "tool")).toEqual(deny("NoEdge"))
    expect(decide(goal("APPROVED"), verify([req("a", "PASS", 4)]), "user")).toEqual(deny("NoEdge"))
  })
  test("Forbidden: right state, wrong actor", () => {
    expect(decide(goal("REVIEW"), ev("Approve"), "agent")).toEqual(deny("Forbidden"))
    expect(decide(goal("DESIGN"), ev("StructureOk"), "user")).toEqual(deny("Forbidden"))
    expect(decide(goal("IN_PROGRESS"), verify([req("a", "PASS", 4)]), "agent")).toEqual(deny("Forbidden"))
    expect(decide(goal("IN_PROGRESS"), verify([req("a", "PASS", 4)]), "user")).toEqual(deny("Forbidden"))
  })
  test("Forbidden beats NoRequired", () => {
    expect(decide(goal("IN_PROGRESS"), verify([]), "user")).toEqual(deny("Forbidden"))
  })
  test("NoRequired: verify with no required criterion", () => {
    expect(decide(goal("IN_PROGRESS"), verify([]), "tool")).toEqual(deny("NoRequired"))
    expect(decide(goal("IN_PROGRESS"), verify([opt("o", "PASS", 4)]), "tool")).toEqual(deny("NoRequired"))
  })
})

// ---------------------------------------------------------------- verify
const IN_PROGRESS = goal("IN_PROGRESS", 4, "full")

function req(id: string, result: Criterion["result"], checkedRevision: number, attempts = 1, noProgress = 0): Criterion {
  return { id, required: true, result, checkedRevision, attempts, noProgress }
}
function opt(id: string, result: Criterion["result"], checkedRevision: number, attempts = 1, noProgress = 0): Criterion {
  return { id, required: false, result, checkedRevision, attempts, noProgress }
}
function verify(criteria: Criterion[], over: Partial<VerifyInput> = {}): GoalEvent {
  return {
    _tag: "Verify",
    input: {
      criteria,
      plansOpen: false,
      planUnrecoverable: false,
      budgetExhausted: false,
      limits: { maxAttempts: 3, noProgressLimit: 2 },
      ...over,
    },
  }
}
const run = (criteria: Criterion[], over: Partial<VerifyInput> = {}) => decide(IN_PROGRESS, verify(criteria, over), "tool")
const stays = (...fx: GoalEffect[]) => allow(IN_PROGRESS, [UPDATE, ...fx])
const succeeds = allow({ ...IN_PROGRESS, state: "SUCCEEDED" }, [UPDATE, OFFER])
const fails = allow({ ...IN_PROGRESS, state: "FAILED" }, [UPDATE, OFFER])

describe("verdict rules, in order", () => {
  test("1. no required criterion denies, ahead of every other fact", () => {
    expect(run([], { plansOpen: true, planUnrecoverable: true, budgetExhausted: true })).toEqual(deny("NoRequired"))
    expect(run([opt("o", "FAIL", 4, 99, 99)], { budgetExhausted: true })).toEqual(deny("NoRequired"))
  })

  test("2. an unrecoverable plan or an exhausted budget fails, even when every criterion passes", () => {
    expect(run([req("a", "PASS", 4)], { planUnrecoverable: true })).toEqual(fails)
    expect(run([req("a", "PASS", 4)], { budgetExhausted: true })).toEqual(fails)
  })
  test("2. ...and ahead of open plans", () => {
    expect(run([req("a", "FAIL", 4)], { planUnrecoverable: true, plansOpen: true })).toEqual(fails)
    expect(run([req("a", "UNKNOWN", 4)], { budgetExhausted: true, plansOpen: true })).toEqual(fails)
  })

  test("3. a required FAIL out of attempts fails", () => {
    expect(run([req("a", "FAIL", 4, 3, 0)])).toEqual(fails)
    expect(run([req("a", "FAIL", 4, 9, 0)])).toEqual(fails)
  })
  test("3. a required FAIL out of progress fails", () => {
    expect(run([req("a", "FAIL", 4, 1, 2)])).toEqual(fails)
    expect(run([req("a", "FAIL", 4, 1, 5)])).toEqual(fails)
  })
  test("3. one exhausted criterion among healthy ones is enough", () => {
    expect(run([req("a", "PASS", 4), req("b", "FAIL", 4, 1, 0), req("c", "FAIL", 4, 3, 0)])).toEqual(fails)
  })
  test("3. ...ahead of open plans", () => {
    expect(run([req("a", "FAIL", 4, 3, 0)], { plansOpen: true })).toEqual(fails)
  })
  test("3. limits are inclusive and use the given limits", () => {
    expect(run([req("a", "FAIL", 4, 2, 1)])).toEqual(stays(finding("a")))
    expect(run([req("a", "FAIL", 4, 2, 1)], { limits: { maxAttempts: 2, noProgressLimit: 2 } })).toEqual(fails)
    expect(run([req("a", "FAIL", 4, 2, 1)], { limits: { maxAttempts: 3, noProgressLimit: 1 } })).toEqual(fails)
    expect(run([req("a", "FAIL", 4, 1000, 1000)], { limits: { maxAttempts: 1001, noProgressLimit: 1001 } })).toEqual(
      stays(finding("a")),
    )
  })
  test("3. only a required FAIL counts: optional, PASS and UNKNOWN never exhaust", () => {
    expect(run([req("a", "PASS", 4), opt("o", "FAIL", 4, 99, 99)])).toEqual(succeeds)
    expect(run([req("a", "PASS", 4, 99, 99)])).toEqual(succeeds)
    expect(run([req("a", "UNKNOWN", 4, 99, 99)])).toEqual(stays())
  })

  test("4. open plans keep IN_PROGRESS, with no findings", () => {
    expect(run([req("a", "PASS", 4)], { plansOpen: true })).toEqual(stays())
    expect(run([req("a", "FAIL", 4, 1, 0)], { plansOpen: true })).toEqual(stays())
    expect(run([req("a", "UNKNOWN", 4)], { plansOpen: true })).toEqual(stays())
  })

  test("5. every required criterion PASS on this revision succeeds", () => {
    expect(run([req("a", "PASS", 4)])).toEqual(succeeds)
    expect(run([req("a", "PASS", 4), req("b", "PASS", 4), opt("o", "UNKNOWN", 1)])).toEqual(succeeds)
  })
  test("5. success carries the goal's revision and ringle unchanged", () => {
    const got = decide(goal("IN_PROGRESS", 9, "entry"), verify([req("a", "PASS", 9)]), "tool")
    expect(got).toEqual(allow(goal("SUCCEEDED", 9, "entry"), [UPDATE, OFFER]))
  })
  test("5. a PASS checked on another revision does not count", () => {
    expect(run([req("a", "PASS", 3)])).toEqual(stays())
    expect(run([req("a", "PASS", 5)])).toEqual(stays())
    expect(run([req("a", "PASS", 4), req("b", "PASS", 3)])).toEqual(stays())
  })
  test("5. UNKNOWN is never PASS", () => {
    expect(run([req("a", "UNKNOWN", 4)])).toEqual(stays())
    expect(run([req("a", "PASS", 4), req("b", "UNKNOWN", 4)])).toEqual(stays())
  })

  test("6. otherwise IN_PROGRESS, one Finding per required FAIL in list order", () => {
    expect(run([req("a", "FAIL", 4), req("b", "PASS", 4), req("c", "FAIL", 4), req("d", "UNKNOWN", 4)])).toEqual(
      stays(finding("a"), finding("c")),
    )
  })
  test("6. optional FAIL gets no finding; stale PASS and UNKNOWN get none either", () => {
    expect(run([req("a", "FAIL", 4), opt("o", "FAIL", 4)])).toEqual(stays(finding("a")))
    expect(run([req("a", "PASS", 3), req("b", "UNKNOWN", 4)])).toEqual(stays())
  })
  test("6. no OfferPropose while staying IN_PROGRESS", () => {
    const got = run([req("a", "FAIL", 4)])
    expect(got._tag === "Allow" && got.effects.some((e) => e._tag === "OfferPropose")).toBe(false)
  })
})

describe("law 5: optional criteria never change the verdict", () => {
  const results: Criterion["result"][] = ["PASS", "FAIL", "UNKNOWN"]
  const bases: Criterion[][] = [
    [req("a", "PASS", 4)],
    [req("a", "FAIL", 4, 1, 0)],
    [req("a", "FAIL", 4, 3, 0)],
    [req("a", "UNKNOWN", 4), req("b", "FAIL", 4)],
    [req("a", "PASS", 3)],
  ]
  for (const [i, base] of bases.entries()) {
    test(`base ${i}: any optional result, revision and counters leave the decision equal`, () => {
      const plain = run(base)
      for (const r of results)
        for (const chk of [0, 4, 99])
          for (const n of [0, 1, 99]) {
            expect(run([opt("o", r, chk, n, n), ...base])).toEqual(plain)
            expect(run([...base, opt("o", r, chk, n, n)])).toEqual(plain)
            expect(run([base[0]!, opt("o", r, chk, n, n), ...base.slice(1)])).toEqual(plain)
          }
    })
  }
})

describe("effects", () => {
  test("UpdateEntry is first on every Allow", () => {
    for (const ringle of RINGLES)
      for (const from of STATES)
        for (const actor of ACTORS) {
          const events: GoalEvent[] = [...SIMPLE_EVENTS.map(ev), verify([req("a", "FAIL", 4)]), verify([req("a", "PASS", 4)])]
          for (const e of events) {
            const d = decide(goal(from, 4, ringle), e, actor)
            if (d._tag === "Allow") expect(d.effects[0]).toEqual(UPDATE)
          }
        }
  })

  test("WriteSnapshot exactly on entering APPROVED with ringle full", () => {
    expect(decide(goal("REVIEW", 4, "full"), ev("Approve"), "user")).toEqual(
      allow(goal("APPROVED", 4, "full"), [UPDATE, SNAPSHOT]),
    )
    expect(decide(goal("REVIEW", 4, "entry"), ev("Approve"), "user")).toEqual(allow(goal("APPROVED", 4, "entry"), [UPDATE]))
    for (const from of STATES)
      for (const tag of SIMPLE_EVENTS)
        for (const actor of ACTORS) {
          const d = decide(goal(from, 4, "full"), ev(tag), actor)
          if (d._tag !== "Allow") continue
          const enters = d.goal.state === "APPROVED"
          expect(d.effects.some((e) => e._tag === "WriteSnapshot")).toBe(enters)
        }
  })

  test("Finding per required FAIL within budget; ids are carried verbatim", () => {
    const got = run([req("règle ✓ 1", "FAIL", 4), req("x", "FAIL", 4, 2, 1)])
    expect(got).toEqual(stays(finding("règle ✓ 1"), finding("x")))
  })

  test("OfferPropose on entering SUCCEEDED or FAILED, and nowhere else", () => {
    expect(run([req("a", "PASS", 4)])).toEqual(succeeds)
    expect(run([req("a", "PASS", 4)], { budgetExhausted: true })).toEqual(fails)
    for (const from of STATES)
      for (const tag of SIMPLE_EVENTS)
        for (const actor of ACTORS) {
          const d = decide(goal(from), ev(tag), actor)
          if (d._tag === "Allow") expect(d.effects.some((e) => e._tag === "OfferPropose")).toBe(false)
        }
  })

  test("DROPPED does not offer to propose", () => {
    expect(decide(goal("IN_PROGRESS"), ev("Drop"), "user")).toEqual(allow(goal("DROPPED"), [UPDATE]))
  })
})

describe("revision", () => {
  test("Revise from APPROVED and IN_PROGRESS gives REVIEW at revision + 1, for every actor", () => {
    for (const from of ["APPROVED", "IN_PROGRESS"] as const)
      for (const actor of ACTORS)
        expect(decide(goal(from, 1, "full"), ev("Revise"), actor)).toEqual(allow(goal("REVIEW", 2, "full"), [UPDATE]))
  })
  test("every other Allow keeps the revision", () => {
    for (const from of STATES)
      for (const tag of SIMPLE_EVENTS)
        for (const actor of ACTORS) {
          const d = decide(goal(from, 6), ev(tag), actor)
          if (d._tag !== "Allow") continue
          const bumps = tag === "Revise" && (from === "APPROVED" || from === "IN_PROGRESS")
          expect(d.goal.revision).toBe(bumps ? 7 : 6)
        }
  })
  test("EditCriteria is allowed only in INTAKE, DESIGN, REVIEW", () => {
    for (const from of STATES)
      for (const actor of ACTORS) {
        const d = decide(goal(from), ev("EditCriteria"), actor)
        expect(d._tag === "Allow").toBe(from === "INTAKE" || from === "DESIGN" || from === "REVIEW")
      }
  })
  test("approving, confirming and dropping are the user's alone", () => {
    for (const from of STATES)
      for (const tag of ["Approve", "ConfirmIntake", "Drop"] as const)
        for (const actor of ACTORS) {
          const d = decide(goal(from), ev(tag), actor)
          if (d._tag === "Allow") expect(actor).toBe("user")
        }
  })
  test("a verdict on a revision-1 goal and a large one", () => {
    expect(decide(goal("IN_PROGRESS", 1), verify([req("a", "PASS", 1)]), "tool")).toEqual(
      allow(goal("SUCCEEDED", 1), [UPDATE, OFFER]),
    )
    const big = MAX_COUNT
    expect(decide(goal("IN_PROGRESS", big), verify([req("a", "PASS", big)]), "tool")).toEqual(
      allow(goal("SUCCEEDED", big), [UPDATE, OFFER]),
    )
    expect(decide(goal("APPROVED", big), ev("Revise"), "user")).toEqual(allow(goal("REVIEW", big + 1), [UPDATE]))
  })
})

// A plain TypeScript reading of "Verdict rules", used only to cross-check the
// proven code on random criteria lists.
function reference(g: Goal, i: VerifyInput): Decision {
  const required = i.criteria.filter((c) => c.required)
  if (!required.length) return deny("NoRequired")
  const to = (state: State, effects: GoalEffect[]): Decision => allow({ ...g, state }, [UPDATE, ...effects])
  if (i.planUnrecoverable || i.budgetExhausted) return to("FAILED", [OFFER])
  const spent = required.some(
    (c) => c.result === "FAIL" && (c.attempts >= i.limits.maxAttempts || c.noProgress >= i.limits.noProgressLimit),
  )
  if (spent) return to("FAILED", [OFFER])
  if (i.plansOpen) return to("IN_PROGRESS", [])
  if (required.every((c) => c.result === "PASS" && c.checkedRevision === g.revision)) return to("SUCCEEDED", [OFFER])
  return to("IN_PROGRESS", required.filter((c) => c.result === "FAIL").map((c) => finding(c.id)))
}

describe("cross-check against a plain reading of the rules", () => {
  test("2000 random verify inputs agree", () => {
    let seed = 0x2545f491
    const rnd = (n: number) => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
      return seed % n
    }
    const results: Criterion["result"][] = ["PASS", "FAIL", "UNKNOWN"]
    for (let n = 0; n < 2000; n++) {
      const revision = 1 + rnd(3)
      const criteria: Criterion[] = Array.from({ length: rnd(5) }, (_, k) => ({
        id: `c${k}`,
        required: rnd(4) > 0,
        result: results[rnd(3)]!,
        checkedRevision: rnd(4),
        attempts: rnd(5),
        noProgress: rnd(4),
      }))
      const input: VerifyInput = {
        criteria,
        plansOpen: rnd(4) === 0,
        planUnrecoverable: rnd(8) === 0,
        budgetExhausted: rnd(8) === 0,
        limits: { maxAttempts: 1 + rnd(4), noProgressLimit: 1 + rnd(3) },
      }
      const g = goal("IN_PROGRESS", revision, rnd(2) ? "full" : "entry")
      expect(decide(g, { _tag: "Verify", input }, "tool")).toEqual(reference(g, input))
    }
  })
})

describe("bad input", () => {
  const good = goal("INTAKE", 1)
  const bad = (g: unknown, e: unknown, a: unknown) => () => decide(g as Goal, e as GoalEvent, a as Actor)

  test("rejects with FsmInputError, never a Bend failure", () => {
    expect(bad({ ...good, state: "WAT" }, ev("Drop"), "user")).toThrow(FsmInputError)
    expect(bad(good, { _tag: "Nope" }, "user")).toThrow(FsmInputError)
    expect(bad(good, ev("Drop"), "root")).toThrow(FsmInputError)
  })
  test("goal fields", () => {
    for (const g of [
      null,
      undefined,
      "INTAKE",
      {},
      { state: "INTAKE", revision: 1 },
      { ...good, state: "intake" },
      { ...good, state: 0 },
      { ...good, ringle: "FULL" },
      { ...good, ringle: undefined },
      { ...good, revision: 0 },
      { ...good, revision: -1 },
      { ...good, revision: 1.5 },
      { ...good, revision: NaN },
      { ...good, revision: Infinity },
      { ...good, revision: "1" },
      { ...good, revision: Number.MAX_SAFE_INTEGER + 2 },
      { ...good, revision: MAX_COUNT + 1 },
      { ...good, extra: 1 },
    ])
      expect(bad(g, ev("Drop"), "user")).toThrow(FsmInputError)
  })
  test("actor", () => {
    for (const a of [undefined, null, "", "User", "admin", 1, { actor: "user" }])
      expect(bad(good, ev("Drop"), a)).toThrow(FsmInputError)
  })
  test("event tags", () => {
    for (const e of [null, undefined, "Drop", {}, { _tag: 1 }, { _tag: "drop" }, { _tag: "Drop", extra: true }, { _tag: "Verify" }])
      expect(bad(good, e, "user")).toThrow(FsmInputError)
  })
  test("verify input", () => {
    const g = goal("IN_PROGRESS", 1)
    const input = (o: object) => ({ _tag: "Verify", input: { ...(verify([req("a", "PASS", 1)]) as any).input, ...o } })
    const c = (o: object) => input({ criteria: [{ ...req("a", "PASS", 1), ...o }] })
    for (const e of [
      { _tag: "Verify", input: null },
      input({ criteria: "none" }),
      input({ criteria: [null] }),
      input({ criteria: undefined }),
      input({ plansOpen: "no" }),
      input({ plansOpen: undefined }),
      input({ planUnrecoverable: 0 }),
      input({ budgetExhausted: null }),
      input({ limits: undefined }),
      input({ limits: { maxAttempts: 0, noProgressLimit: 2 } }),
      input({ limits: { maxAttempts: 3, noProgressLimit: 0 } }),
      input({ limits: { maxAttempts: -3, noProgressLimit: 2 } }),
      input({ limits: { maxAttempts: 1.5, noProgressLimit: 2 } }),
      input({ limits: { maxAttempts: 3 } }),
      input({ limits: { maxAttempts: MAX_COUNT + 1, noProgressLimit: 2 } }),
      input({ extra: 1 }),
      c({ id: 7 }),
      c({ id: undefined }),
      c({ required: "yes" }),
      c({ result: "pass" }),
      c({ result: "OK" }),
      c({ checkedRevision: -1 }),
      c({ checkedRevision: 0.5 }),
      c({ checkedRevision: NaN }),
      c({ checkedRevision: MAX_COUNT + 1 }),
      c({ attempts: -1 }),
      c({ attempts: Infinity }),
      c({ noProgress: -1 }),
      c({ noProgress: "1" }),
      c({ extra: 1 }),
    ])
      expect(bad(g, e, "tool")).toThrow(FsmInputError)
  })
  test("zero is fine for counters and checked revision, but not for revision or limits", () => {
    const d = decide(goal("IN_PROGRESS", 1), verify([req("a", "FAIL", 0, 0, 0)]), "tool")
    expect(d).toEqual(allow(goal("IN_PROGRESS", 1), [UPDATE, finding("a")]))
  })
  test("validation happens before Bend runs, whatever the state", () => {
    expect(bad(goal("SUCCEEDED"), { _tag: "Nope" }, "user")).toThrow(FsmInputError)
    expect(bad({ ...goal("DROPPED"), revision: 0 }, ev("Drop"), "user")).toThrow(FsmInputError)
  })
  test("the error lists what is wrong", () => {
    try {
      decide({ state: "X", revision: 0, ringle: "full" } as unknown as Goal, ev("Drop"), "user")
      throw new Error("did not throw")
    } catch (e) {
      expect(e).toBeInstanceOf(FsmInputError)
      expect((e as FsmInputError).issues.length).toBeGreaterThanOrEqual(2)
      expect((e as FsmInputError).message).toContain("goal.state")
    }
  })
  test("the input is not mutated", () => {
    const g = Object.freeze(goal("REVIEW", 3, "full"))
    const e = Object.freeze(ev("Approve"))
    expect(decide(g, e, "user")).toEqual(allow(goal("APPROVED", 3, "full"), [UPDATE, SNAPSHOT]))
    expect(g).toEqual(goal("REVIEW", 3, "full"))
  })
})
