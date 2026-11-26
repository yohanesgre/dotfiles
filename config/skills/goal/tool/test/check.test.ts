import { describe, expect, test } from "bun:test"
import { checkText } from "../core/check"
import { GOOD } from "./fixtures"

const has = (probs: string[], s: string): boolean => probs.some((p) => p.includes(s))

describe("check", () => {
  test("good doc passes", () => expect(checkText(GOOD(), "demo")).toEqual([]))
  test("slug mismatch", () => expect(has(checkText(GOOD(), "other"), "does not match")).toBe(true))
  test("missing and misordered sections", () => {
    const t = GOOD().replace("## Requirements\n\n- must be short [src/a.ts:12]\n", "")
    expect(has(checkText(t), "section missing: Requirements")).toBe(true)
    const swapped = GOOD().replace("## Open decisions", "## Links2").replace("## Links\n", "## Open decisions\n").replace("## Links2", "## Links")
    expect(has(checkText(swapped), "out of order")).toBe(true)
  })
  test("bad frontmatter", () => {
    expect(has(checkText(GOOD().replace("state: DESIGN", "state: BOGUS")), "frontmatter state")).toBe(true)
    expect(has(checkText(GOOD().replace("revision: 1", "revision: 0")), "frontmatter revision")).toBe(true)
  })
  test("intake: missing field, empty and undefined output", () => {
    expect(has(checkText(GOOD().replace("Constraints:  none\n", "")), "field missing: Constraints")).toBe(true)
    expect(has(checkText(GOOD().replace("Output:       a doc with sections X and Y", "Output:")), "Output is empty")).toBe(true)
    const undef = (s: string) => GOOD(s).replace("a doc with sections X and Y", "undefined")
    expect(has(checkText(undef("DESIGN")), "undefined")).toBe(false)
    expect(has(checkText(undef("REVIEW")), "undefined")).toBe(true)
    expect(has(checkText(undef("IN_PROGRESS")), "undefined")).toBe(true)
  })
  test("needs a required criterion", () => {
    expect(has(checkText(GOOD().replace("| C1 | doc exists | cmd | true", "| C1 | doc exists | cmd | false")), "at least one required")).toBe(true)
  })
  test("criterion type and check", () => {
    expect(has(checkText(GOOD().replace("| cmd | true", "| shell | true")), "type must be")).toBe(true)
    expect(has(checkText(GOOD().replace("test -f a \\| cat", "")), "check is empty")).toBe(true)
    expect(has(checkText(GOOD().replace("| C2 | nice | human | false | Is it nice?", "| C2 | nice | plan | false | bad/name")), "plan check")).toBe(true)
    expect(has(checkText(GOOD().replace("| C2 |", "| C1 |")), "duplicate id")).toBe(true)
  })
  test("source tags", () => {
    expect(has(checkText(GOOD().replace("- A doc exists [user]", "- A doc exists")), "source tag")).toBe(true)
    expect(has(checkText(GOOD().replace("[assumption]", "[config:rules]")), "source tag")).toBe(false)
    expect(has(checkText(GOOD().replace("[src/a.ts:12]", "[src/a.ts]")), "source tag")).toBe(true)
  })
  test("tool-read values live only in the frontmatter", () => {
    const withRingle = GOOD().replace("Fail when:    the source docs are gone\n", "Fail when:    the source docs are gone\nRingle:       entry\n")
    expect(has(checkText(withRingle), "drop the Ringle line")).toBe(true)
    expect(has(checkText(GOOD().replace("the source docs are gone", "3 attempts")), "Fail when holds human")).toBe(true)
    expect(checkText(GOOD())).toEqual([])
  })
  test("old Work units / Noticed sections are ignored", () => {
    const old = GOOD().replace("## Links", "## Work units\n\n- w1: x (deps: none)\n\n## Noticed, not done\n\n_none_\n\n## Links")
    expect(checkText(old)).toEqual([])
  })
})
