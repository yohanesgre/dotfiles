import { describe, expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { join } from "node:path"
import { checkText } from "../core/check"
import { GOOD } from "./fixtures"
import { getFm, parse, readCriteria, serialize, setFm, writeCriteria, bullets } from "../core/goaldoc"

describe("goaldoc", () => {
  test("round trip is identity", () => {
    for (const t of [GOOD(), "no frontmatter\n## A\n", "---\nk: v\n---", "---\nk: v\n---\n", ""]) {
      expect(serialize(parse(t))).toBe(t)
    }
  })
  test("setFm edits in place and nested blocks", () => {
    const d = parse(GOOD())
    setFm(d, "state", "REVIEW")
    setFm(d, "ringle_entry", "ideas/x.md")
    setFm(d, "limits", { maxAttempts: 5, noProgressLimit: 1 })
    const fm = getFm(d)
    expect(fm.state).toBe("REVIEW")
    expect(fm.ringle_entry).toBe("ideas/x.md")
    expect(fm.limits).toEqual({ maxAttempts: 5, noProgressLimit: 1 })
    expect(fm.title).toBe("Demo goal")
    expect(fm.revision).toBe(1)
  })
  test("criteria round trip keeps pipes and backslashes", () => {
    const d = parse(GOOD())
    const { rows, problems } = readCriteria(d)
    expect(problems).toEqual([])
    expect(rows[0]!.check).toBe("test -f a | cat")
    rows[0]!.check = String.raw`grep 'a\|b' f | wc -l`
    writeCriteria(d, rows)
    const again = readCriteria(parse(serialize(d))).rows
    expect(again[0]!.check).toBe(String.raw`grep 'a\|b' f | wc -l`)
    expect(serialize(d)).toContain("- A doc exists [user]")
  })
  test("bullets", () => {
    const d = parse(GOOD())
    expect(bullets(d, "Requirements")[0]!.tag).toBe("src/a.ts:12")
  })
  test("template parses and has all sections", () => {
    const t = readFileSync(join(import.meta.dir, "../templates/goal-template.md"), "utf8")
    const problems = checkText(t.replace(/\{\{\w+\}\}/g, "x"))
    expect(problems.some((p) => p.startsWith("section"))).toBe(false)
    expect(problems.some((p) => p.includes("Intake: field missing"))).toBe(false)
  })
})

import { linkedPlans, addPlanLink } from "../core/goaldoc"
describe("links", () => {
  test("linkedPlans ignores goals and archive", () => {
    const d = parse(GOOD("DESIGN").replace("- plan: p1", "- plan: p1\n- plan: goals\n- plan: archive\n- plan: p2"))
    expect(linkedPlans(d)).toEqual(["p1", "p2"])
  })
  test("addPlanLink is idempotent", () => {
    const d = parse(GOOD("DESIGN"))
    expect(addPlanLink(d, "p1")).toBe(false)
    expect(addPlanLink(d, "p9")).toBe(true)
    expect(linkedPlans(d)).toEqual(["p1", "p9"])
  })
})
