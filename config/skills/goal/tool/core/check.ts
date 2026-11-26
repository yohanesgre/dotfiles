import { z } from "zod"
import { CHECK_TYPES, RESULTS, RINGLE_MODES, STATES, type State } from "./types"
import { parseCmdCheck } from "./timeout"
import {
  PLAN_NAME_RE,
  RESERVED_PLAN_NAMES,
  SECTIONS,
  INTAKE_FIELDS,
  bullets,
  getFm,
  intake,
  parse,
  readCriteria,
  acceptanceHash,
  sections,
  type GoalDoc,
} from "./goaldoc"

const SLUG = /^[a-z0-9-]+$/

export const frontmatterSchema = z.looseObject({
  goal: z.string().regex(SLUG),
  title: z.string().min(1),
  intent: z.string().trim().min(1),
  project: z.string().min(1),
  repo: z.string().startsWith("/"),
  state: z.enum(STATES),
  revision: z.number().int().min(1),
  ringle: z.enum(RINGLE_MODES),
  ringle_enabled: z.boolean(),
  device: z.string().min(1),
  created: z.string().min(1),
  state_checked: z.string().regex(/^\S+ r\d+$/),
  ringle_stale: z.boolean(),
  ringle_entry: z.string().nullable(),
  ringle_snapshot: z.string().nullable(),
  acceptance_hash: z.string().nullable().optional(),
  limits: z.object({
    maxAttempts: z.number().int().min(1),
    noProgressLimit: z.number().int().min(1),
  }),
})
export type Frontmatter = z.infer<typeof frontmatterSchema>

const FROZEN: readonly State[] = ["APPROVED", "IN_PROGRESS", "SUCCEEDED", "FAILED"]
const REVIEW_OR_LATER: readonly State[] = ["REVIEW", "APPROVED", "IN_PROGRESS", "SUCCEEDED", "FAILED"]

function checkFor(type: string, check: string): string | null {
  if (!check) return "check is empty"
  if (type === "artifact") {
    const [path] = check.split(" :: ")
    if (!path?.trim()) return "artifact check needs a path"
  }
  if (type === "plan" && (!PLAN_NAME_RE.test(check) || RESERVED_PLAN_NAMES.includes(check))) return `plan check must be a plan name, got "${check}"`
  if (type === "cmd") {
    const p = parseCmdCheck(check)
    if (p.error) return p.error
    if (!p.cmd.trim()) return "check is empty"
  }
  return null
}

/** Structure rules. Returns every problem found; empty means the doc passes. */
export function checkDoc(doc: GoalDoc, slug?: string): string[] {
  const problems: string[] = []

  const fm = getFm(doc)
  const parsed = frontmatterSchema.safeParse(fm)
  if (!doc.hasFm) problems.push("frontmatter missing")
  else if (!parsed.success) {
    for (const i of parsed.error.issues) problems.push(`frontmatter ${i.path.join(".") || "(root)"}: ${i.message}`)
  } else if (slug && parsed.data.goal !== slug) {
    problems.push(`frontmatter goal "${parsed.data.goal}" does not match slug "${slug}"`)
  }
  const state = parsed.success ? parsed.data.state : undefined

  const names = sections(doc).map((s) => s.name)
  const want = [...SECTIONS] as string[]
  for (const w of want) if (!names.includes(w)) problems.push(`section missing: ${w}`)
  const known = names.filter((n) => want.includes(n))
  const expected = want.filter((w) => known.includes(w))
  if (known.join("\n") !== expected.join("\n")) problems.push(`sections out of order; expected: ${want.join(" > ")}`)
  for (const d of new Set(names.filter((n, i) => names.indexOf(n) !== i))) problems.push(`section duplicated: ${d}`)

  const { fields, found } = intake(doc)
  if (!found) problems.push("Intake: ```text block missing")
  else {
    for (const f of INTAKE_FIELDS) if (!(f in fields)) problems.push(`Intake: field missing: ${f}`)
    const out = fields.Output
    if (out !== undefined) {
      if (!out.trim()) problems.push("Intake: Output is empty")
      else if (state && REVIEW_OR_LATER.includes(state) && /^undefined\b/i.test(out.trim()))
        problems.push("Intake: Output is still undefined; pick an output before REVIEW")
    }
    // values the tool reads live only in the frontmatter, so they cannot drift
    if ("Ringle" in fields) problems.push("Intake: drop the Ringle line; the mode is frontmatter `ringle`")
    if (fields["Fail when"] && /\b(attempts?|no-progress)\b/i.test(fields["Fail when"]))
      problems.push("Intake: Fail when holds human failure conditions only; attempt limits are frontmatter `limits`")
  }

  for (const sec of ["Outcomes and acceptance", "Open decisions", "Requirements"]) {
    for (const b of bullets(doc, sec)) {
      if (!b.tag) problems.push(`${sec} line ${b.line}: bullet needs a source tag ([user], [path:line], [config:<name>], [assumption])`)
    }
  }

  const { rows, problems: tableProblems } = readCriteria(doc)
  problems.push(...tableProblems)
  if (!rows.some((r) => r.required)) problems.push("criteria: at least one required criterion is needed")
  const seen = new Set<string>()
  for (const r of rows) {
    const at = `criterion ${r.id || "(no id)"}`
    if (!/^[A-Za-z0-9_-]+$/.test(r.id)) problems.push(`${at}: id must match [A-Za-z0-9_-]+`)
    if (seen.has(r.id)) problems.push(`${at}: duplicate id`)
    seen.add(r.id)
    if (!r.criterion) problems.push(`${at}: criterion text is empty`)
    if (!(CHECK_TYPES as readonly string[]).includes(r.type)) problems.push(`${at}: type must be one of ${CHECK_TYPES.join("|")}, got "${r.type}"`)
    else {
      const p = checkFor(r.type, r.check)
      if (p) problems.push(`${at}: ${p}`)
    }
    if (!(RESULTS as readonly string[]).includes(r.result)) problems.push(`${at}: result must be one of ${RESULTS.join("|")}, got "${r.result}"`)
  }

  if (state && FROZEN.includes(state) && parsed.success) {
    if (parsed.data.acceptance_hash !== acceptanceHash(rows))
      problems.push("acceptance changed after approval: run event Revise first")
  }

  return problems
}

export function checkText(text: string, slug?: string): string[] {
  return checkDoc(parse(text), slug)
}
