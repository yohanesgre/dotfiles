import { createHash } from "node:crypto"

// goal.md model. The document is kept as raw lines so parse -> serialize is the
// identity; every setter edits only the lines it owns.

export const SECTIONS = [
  "Intake",
  "Outcomes and acceptance",
  "Open decisions",
  "Requirements",
  "Design graph",
  "Links",
  "Outcome",
] as const

export const INTAKE_FIELDS = [
  "Input",
  "Output",
  "Constraints",
  "Out of scope",
  "Assumptions",
  "Done when",
  "Fail when",
] as const

export const CRITERIA_COLUMNS = [
  "id",
  "criterion",
  "type",
  "required",
  "check",
  "cwd",
  "result",
  "revision",
  "attempts",
  "no_progress",
  "evidence",
] as const

export interface GoalDoc {
  hasFm: boolean
  fm: string[] // raw lines between the --- fences
  lines: string[] // body lines (body.split("\n"))
}

export function parse(text: string): GoalDoc {
  if (text.startsWith("---\n")) {
    const rest = text.slice(4)
    const lines = rest.split("\n")
    const close = lines.findIndex((l) => l === "---")
    if (close >= 0) {
      return { hasFm: true, fm: lines.slice(0, close), lines: lines.slice(close + 1) }
    }
  }
  return { hasFm: false, fm: [], lines: text.split("\n") }
}

export function serialize(doc: GoalDoc): string {
  const body = doc.lines.join("\n")
  if (!doc.hasFm) return body
  return `---\n${doc.fm.join("\n")}\n---` + (doc.lines.length ? `\n${body}` : "")
}

// ---- frontmatter ----------------------------------------------------------

function scalar(raw: string): unknown {
  const v = raw.trim()
  if (v === "") return null
  if (v === "true") return true
  if (v === "false") return false
  if (v === "null" || v === "~") return null
  if (/^-?\d+(\.\d+)?$/.test(v)) return Number(v)
  if (v.startsWith('"')) {
    try {
      return JSON.parse(v)
    } catch {
      return v
    }
  }
  if (v.startsWith("'") && v.endsWith("'") && v.length >= 2) return v.slice(1, -1).replace(/''/g, "'")
  return v
}

function fmtScalar(v: unknown): string {
  if (v === null || v === undefined) return "null"
  if (typeof v === "boolean" || typeof v === "number") return String(v)
  const s = String(v)
  if (/^[A-Za-z0-9_./@-]+$/.test(s) && !/^(true|false|null|~|-?\d+(\.\d+)?)$/.test(s)) return s
  return JSON.stringify(s)
}

const KEY_RE = /^([A-Za-z_][\w-]*):(?:\s+(.*)|\s*)$/

export function getFm(doc: GoalDoc): Record<string, unknown> {
  const out: Record<string, unknown> = {}
  let nested: Record<string, unknown> | null = null
  for (const line of doc.fm) {
    if (/^\s+\S/.test(line) && nested) {
      const m = /^\s+([A-Za-z_][\w-]*):\s*(.*)$/.exec(line)
      if (m) nested[m[1]!] = scalar(m[2] ?? "")
      continue
    }
    nested = null
    const m = KEY_RE.exec(line)
    if (!m) continue
    const val = (m[2] ?? "").trim()
    if (val === "") {
      nested = {}
      out[m[1]!] = nested
    } else out[m[1]!] = scalar(val)
  }
  // a key with no indented children is a plain null
  for (const [k, v] of Object.entries(out)) {
    if (v && typeof v === "object" && Object.keys(v).length === 0) out[k] = null
  }
  return out
}

function fmLinesFor(key: string, value: unknown): string[] {
  if (value && typeof value === "object") {
    return [
      `${key}:`,
      ...Object.entries(value as Record<string, unknown>).map(([k, v]) => `  ${k}: ${fmtScalar(v)}`),
    ]
  }
  return [`${key}: ${fmtScalar(value)}`]
}

export function setFm(doc: GoalDoc, key: string, value: unknown): void {
  const idx = doc.fm.findIndex((l) => l.startsWith(`${key}:`))
  const next = fmLinesFor(key, value)
  if (idx < 0) {
    doc.fm.push(...next)
    doc.hasFm = true
    return
  }
  let end = idx + 1
  while (end < doc.fm.length && /^\s+\S/.test(doc.fm[end]!)) end++
  doc.fm.splice(idx, end - idx, ...next)
}

// ---- sections -------------------------------------------------------------

export interface Section {
  name: string
  heading: number // line index of "## name"
  start: number // first content line
  end: number // exclusive
}

function fenceToggle(line: string): boolean {
  return /^\s*(```|~~~)/.test(line)
}

export function sections(doc: GoalDoc): Section[] {
  const out: Section[] = []
  let inFence = false
  doc.lines.forEach((line, i) => {
    if (fenceToggle(line)) inFence = !inFence
    else if (!inFence) {
      const m = /^## (.+?)\s*$/.exec(line)
      if (m) {
        const prev = out[out.length - 1]
        if (prev) prev.end = i
        out.push({ name: m[1]!, heading: i, start: i + 1, end: doc.lines.length })
      }
    }
  })
  return out
}

export function findSection(doc: GoalDoc, name: string): Section | undefined {
  return sections(doc).find((s) => s.name === name)
}

export function sectionLines(doc: GoalDoc, name: string): string[] {
  const s = findSection(doc, name)
  return s ? doc.lines.slice(s.start, s.end) : []
}

/** Replace a section's content (heading kept). Appends the section when absent. */
export function setSection(doc: GoalDoc, name: string, content: string[]): void {
  const s = findSection(doc, name)
  const block = ["", ...content, ""]
  if (!s) {
    doc.lines.push(`## ${name}`, ...block)
    return
  }
  doc.lines.splice(s.start, s.end - s.start, ...block)
}

// ---- tagged bullets -------------------------------------------------------

export interface Bullet {
  text: string
  tag: string | null
  line: number
}

const TAG_RE = /\[(user|assumption|config:[^\]\s]+|[^\]\s]+:\d+)\]\s*$/

export function bullets(doc: GoalDoc, name: string): Bullet[] {
  const s = findSection(doc, name)
  if (!s) return []
  const out: Bullet[] = []
  for (let i = s.start; i < s.end; i++) {
    const l = doc.lines[i]!
    const m = /^[-*] (.*)$/.exec(l)
    if (!m) continue
    const text = m[1]!.trim()
    const t = TAG_RE.exec(text)
    out.push({ text, tag: t ? t[1]! : null, line: i + 1 })
  }
  return out
}

// ---- intake ---------------------------------------------------------------

export function intake(doc: GoalDoc): { fields: Record<string, string>; found: boolean } {
  const lines = sectionLines(doc, "Intake")
  const open = lines.findIndex((l) => /^```text\s*$/.test(l))
  if (open < 0) return { fields: {}, found: false }
  const fields: Record<string, string> = {}
  let cur: string | null = null
  for (let i = open + 1; i < lines.length; i++) {
    const l = lines[i]!
    if (/^```\s*$/.test(l)) break
    const m = /^(Input|Output|Constraints|Out of scope|Assumptions|Done when|Fail when|Ringle):\s*(.*)$/.exec(l)
    if (m) {
      cur = m[1]!
      fields[cur] = m[2]!.trim()
    } else if (cur && l.trim()) fields[cur] = `${fields[cur]}\n${l.trim()}`.trim()
  }
  return { fields, found: true }
}

// ---- criteria table -------------------------------------------------------

export interface CriterionRow {
  id: string
  criterion: string
  type: string
  required: boolean
  check: string
  cwd: string // "" for none
  result: string
  revision: number
  attempts: number
  noProgress: number
  evidence: string // "" for none
}

function esc(s: string): string {
  return s.replace(/\\/g, "\\\\").replace(/\|/g, "\\|").replace(/\r?\n/g, " ")
}

export function splitRow(line: string): string[] {
  const cells: string[] = []
  let cur = ""
  const t = line.trim()
  for (let i = 0; i < t.length; i++) {
    const c = t[i]!
    if (c === "\\" && (t[i + 1] === "\\" || t[i + 1] === "|")) {
      cur += t[i + 1]
      i++
    } else if (c === "|") {
      cells.push(cur)
      cur = ""
    } else cur += c
  }
  cells.push(cur)
  if (t.startsWith("|")) cells.shift()
  if (t.endsWith("|") && !t.endsWith("\\|")) cells.pop()
  return cells.map((c) => c.trim())
}

function tableRange(doc: GoalDoc): [number, number] | null {
  const s = findSection(doc, "Outcomes and acceptance")
  if (!s) return null
  let a = -1
  let b = -1
  for (let i = s.start; i < s.end; i++) {
    const isRow = doc.lines[i]!.trim().startsWith("|")
    if (isRow && a < 0) a = i
    if (isRow) b = i + 1
    else if (a >= 0) break
  }
  return a < 0 ? null : [a, b]
}

const dash = (v: string): string => (v === "-" ? "" : v)

export function readCriteria(doc: GoalDoc): { rows: CriterionRow[]; problems: string[] } {
  const problems: string[] = []
  const rows: CriterionRow[] = []
  const range = tableRange(doc)
  if (!range) return { rows, problems: ["criteria table missing in Outcomes and acceptance"] }
  const header = splitRow(doc.lines[range[0]!]!)
  if (header.join("|") !== CRITERIA_COLUMNS.join("|")) {
    problems.push(`criteria table columns must be: ${CRITERIA_COLUMNS.join(" | ")}`)
    return { rows, problems }
  }
  for (let i = range[0]! + 2; i < range[1]!; i++) {
    const c = splitRow(doc.lines[i]!)
    const at = `criteria table line ${i + 1}`
    if (c.length !== CRITERIA_COLUMNS.length) {
      problems.push(`${at}: expected ${CRITERIA_COLUMNS.length} columns, found ${c.length}`)
      continue
    }
    const num = (v: string, name: string): number => {
      const n = Number(v)
      if (!/^\d+$/.test(v)) problems.push(`${at}: ${name} must be a non-negative integer, got "${v}"`)
      return Number.isFinite(n) ? n : 0
    }
    const req = c[3]!
    if (req !== "true" && req !== "false") problems.push(`${at}: required must be true or false, got "${req}"`)
    rows.push({
      id: c[0]!,
      criterion: c[1]!,
      type: c[2]!,
      required: req === "true",
      check: c[4]!,
      cwd: dash(c[5]!),
      result: c[6]!,
      revision: num(c[7]!, "revision"),
      attempts: num(c[8]!, "attempts"),
      noProgress: num(c[9]!, "no_progress"),
      evidence: dash(c[10]!),
    })
  }
  return { rows, problems }
}

export function acceptanceHash(rows: readonly CriterionRow[]): string {
  const def = rows.map((r) => [r.id, r.criterion, r.type, String(r.required), r.check, r.cwd]).map((c) => c.join("\u0000"))
  return createHash("sha256").update(def.join("\n")).digest("hex")
}

export function criteriaTable(rows: readonly CriterionRow[], ncols: number = CRITERIA_COLUMNS.length): string[] {
  const cols = CRITERIA_COLUMNS.slice(0, ncols)
  const out = [`| ${cols.join(" | ")} |`, `|${cols.map(() => "---").join("|")}|`]
  for (const r of rows) {
    out.push(
      "| " +
        [
          r.id,
          r.criterion,
          r.type,
          String(r.required),
          r.check,
          r.cwd || "-",
          r.result,
          r.revision,
          r.attempts,
          r.noProgress,
          r.evidence || "-",
        ]
          .slice(0, ncols)
          .map((v) => esc(String(v)))
          .join(" | ") +
        " |",
    )
  }
  return out
}

export function writeCriteria(doc: GoalDoc, rows: readonly CriterionRow[], ncols?: number): void {
  const range = tableRange(doc)
  const table = criteriaTable(rows, ncols)
  if (range) {
    doc.lines.splice(range[0]!, range[1]! - range[0]!, ...table)
    return
  }
  const s = findSection(doc, "Outcomes and acceptance")
  if (!s) throw new Error("Outcomes and acceptance section missing")
  doc.lines.splice(s.end, 0, ...table, "")
}

// ---- links ---------------------------------------------------------------

export const PLAN_NAME_RE = /^[A-Za-z0-9._-]+$/
/** Names `goal link` accepts. */
export const LINK_PLAN_RE = /^[a-z0-9-]+$/
/** Folders inside the plan root that are never plans. */
export const RESERVED_PLAN_NAMES: readonly string[] = ["goals", "archive"]

export function linkedPlans(doc: GoalDoc): string[] {
  const out: string[] = []
  for (const b of bullets(doc, "Links")) {
    const m = /^plan:\s*(\S+)/.exec(b.text)
    if (m && PLAN_NAME_RE.test(m[1]!) && !RESERVED_PLAN_NAMES.includes(m[1]!)) out.push(m[1]!)
  }
  return out
}

/** Add `- plan: <plan>` under Links; the `_none_` placeholder goes. Returns false when already linked. */
export function addPlanLink(doc: GoalDoc, plan: string): boolean {
  if (linkedPlans(doc).includes(plan)) return false
  const kept = sectionLines(doc, "Links").filter((l) => !/^_none_/.test(l.trim()))
  while (kept.length && !kept[0]!.trim()) kept.shift()
  while (kept.length && !kept[kept.length - 1]!.trim()) kept.pop()
  setSection(doc, "Links", [...kept, `- plan: ${plan}`])
  return true
}
