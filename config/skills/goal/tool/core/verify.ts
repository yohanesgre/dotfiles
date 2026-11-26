import { spawnSync } from "node:child_process"
import { createHash } from "node:crypto"
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs"
import { isAbsolute, join, relative, resolve } from "node:path"
import type { Criterion, VerifyInput, CheckResult, Limits } from "./types"
import { RESERVED_PLAN_NAMES, linkedPlans, type CriterionRow } from "./goaldoc"
import { repoGuard, headSha, type RepoGuard } from "./git"
import { fmtDuration, parseCmdCheck } from "./timeout"
import { writeSafe } from "./paths"

export interface Confirmation {
  date: string
  criterion: string
  result: "pass" | "fail"
  note: string
  revision: number
  actor: "user"
}

export const confirmationsFile = (dir: string): string => join(dir, "confirmations.log")
const stateFile = (dir: string): string => join(dir, "verify-state.json")

export function readConfirmations(dir: string): Confirmation[] {
  const f = confirmationsFile(dir)
  if (!existsSync(f)) return []
  return readFileSync(f, "utf8")
    .split("\n")
    .filter(Boolean)
    .flatMap((l) => {
      try {
        return [JSON.parse(l) as Confirmation]
      } catch {
        return []
      }
    })
}

export function recordConfirmation(dir: string, c: Confirmation): void {
  writeSafe(confirmationsFile(dir), JSON.stringify(c) + "\n", { append: true })
}

type Hashes = Record<string, string>

function readHashes(dir: string): Hashes {
  try {
    return JSON.parse(readFileSync(stateFile(dir), "utf8")) as Hashes
  } catch {
    return {}
  }
}

export interface PlanStatus {
  name: string
  closed: boolean
  /** neither `$root/<name>` nor an archived copy exists */
  missing: boolean
  report: string | null
  reportPath: string | null
  done: boolean
  failed: boolean
  /** why a found report does not count as closed */
  note: string | null
}

const RESULT_LINE = /^state:\s*(DONE|FAILED)\s*$/gm

/** `$root/<name>`, else the newest `$root/archive/YYYY-MM-DD-<name>`. `history/` is never read. */
function planDir(planRoot: string, name: string): string | null {
  if (RESERVED_PLAN_NAMES.includes(name)) return null
  const live = join(planRoot, name)
  if (existsSync(live)) return live
  const ad = join(planRoot, "archive")
  if (!existsSync(ad)) return null
  const rx = new RegExp(`^\\d{4}-\\d{2}-\\d{2}-${name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}$`)
  const hits = readdirSync(ad).filter((d) => rx.test(d)).sort().reverse()
  return hits.length ? join(ad, hits[0]!) : null
}

/** A plan's result is only the single line `state: DONE|FAILED` in its report.md. */
export function planStatus(planRoot: string, name: string): PlanStatus {
  const base = { name, report: null, reportPath: null, done: false, failed: false }
  const dir = planDir(planRoot, name)
  if (!dir) return { ...base, closed: false, missing: true, note: `plan ${name} missing` }
  const f = join(dir, "report.md")
  if (!existsSync(f)) return { ...base, closed: false, missing: false, note: null }
  const text = readFileSync(f, "utf8")
  const lines = [...text.matchAll(RESULT_LINE)].map((m) => m[1]!)
  const common = { ...base, report: text, reportPath: f }
  if (lines.length !== 1) {
    const note = lines.length === 0 ? `plan ${name}: report has no "state: DONE|FAILED" line` : `plan ${name}: report has ${lines.length} "state:" result lines; need exactly one`
    return { ...common, closed: false, missing: false, note }
  }
  return { ...common, closed: true, missing: false, done: lines[0] === "DONE", failed: lines[0] === "FAILED", note: null }
}

export interface CheckOutcome {
  result: CheckResult
  output: string
  /** written above the output in the evidence file; not part of the no-progress hash */
  header?: string
}

export interface VerifyCtx {
  dir: string
  repo: string
  planRoot: string
  revision: number
  now: Date
  /** default per-check timeout; a `[timeout ..]` suffix overrides it */
  timeoutMs: number
  confirmations: Confirmation[]
  /** set by verifyAll before the first check */
  guard?: RepoGuard
}

function insideRepo(cwd: string, repo: string): boolean {
  const rel = relative(repo, cwd)
  return rel === "" || (!rel.startsWith("..") && !isAbsolute(rel))
}

function resolveCwd(row: CriterionRow, repo: string): string {
  return row.cwd ? (isAbsolute(row.cwd) ? row.cwd : resolve(repo, row.cwd)) : repo
}

export function runCheck(row: CriterionRow, ctx: VerifyCtx): CheckOutcome {
  switch (row.type) {
    case "cmd": {
      const cwd = resolveCwd(row, ctx.repo)
      if (!existsSync(cwd)) return { result: "UNKNOWN", output: `cwd does not exist: ${cwd}\n` }
      const header = `repo-head: ${headSha(ctx.repo) ?? "-"}\n`
      const parsed = parseCmdCheck(row.check)
      if (parsed.error) return { result: "UNKNOWN", output: `${parsed.error}\n`, header }
      if (insideRepo(cwd, ctx.repo) && ctx.guard && !ctx.guard.ok) {
        return { result: "UNKNOWN", output: `checkout not on ${ctx.guard.branch} or dirty\n`, header }
      }
      const timeoutMs = parsed.timeoutMs ?? ctx.timeoutMs
      // coreutils `timeout` runs the check in its own process group and kills
      // the whole group, so a timed-out `nix build` leaves no children behind.
      // The spawnSync timeout is only a backstop if `timeout` itself hangs.
      const opts = { cwd, encoding: "utf8" as const, maxBuffer: 16 * 1024 * 1024 }
      const secs = `${(timeoutMs / 1000).toFixed(3)}s`
      const started = Date.now()
      let r = spawnSync("timeout", ["-k", "10s", secs, "bash", "-c", parsed.cmd], { ...opts, timeout: timeoutMs + 15_000 })
      if ((r.error as NodeJS.ErrnoException | undefined)?.code === "ENOENT") {
        r = spawnSync("bash", ["-c", parsed.cmd], { ...opts, timeout: timeoutMs })
      } else if (!r.error && (r.status === 124 || (r.status === 137 && Date.now() - started >= timeoutMs))) {
        // 124: TERM after the limit; 137: KILL 10s later because TERM was ignored
        const tail = `${r.stdout ?? ""}${r.stderr ?? ""}`
        return { result: "FAIL", output: `TIMEOUT: timed out after ${fmtDuration(timeoutMs)}\n${tail}`, header }
      }
      const tail = `${r.stdout ?? ""}${r.stderr ?? ""}`
      if (r.error) {
        if ((r.error as NodeJS.ErrnoException).code === "ETIMEDOUT") {
          return { result: "FAIL", output: `TIMEOUT: timed out after ${fmtDuration(timeoutMs)}\n${tail}`, header }
        }
        return { result: "UNKNOWN", output: `ERROR: ${r.error.message}\n${tail}`, header }
      }
      if (r.signal) return { result: "UNKNOWN", output: `killed by signal ${r.signal}\n${tail}`, header }
      const output = `exit ${r.status}\n${tail}`
      if (r.status === 0) return { result: "PASS", output, header }
      // 75 = temporary failure (network), 126/127 = cannot run the command
      if (r.status === 75 || r.status === 126 || r.status === 127) return { result: "UNKNOWN", output, header }
      return { result: "FAIL", output, header }
    }
    case "artifact": {
      const sep = row.check.indexOf(" :: ")
      const rawPath = (sep < 0 ? row.check : row.check.slice(0, sep)).trim()
      const re = sep < 0 ? null : row.check.slice(sep + 4)
      const p = isAbsolute(rawPath) ? rawPath : resolve(resolveCwd(row, ctx.repo), rawPath)
      if (!existsSync(p)) return { result: "FAIL", output: `missing: ${p}\n` }
      if (re === null) return { result: "PASS", output: `exists: ${p}\n` }
      if (statSync(p).isDirectory()) return { result: "FAIL", output: `directory, cannot match content: ${p}\n` }
      let rx: RegExp
      try {
        rx = new RegExp(re, "m")
      } catch (e) {
        return { result: "UNKNOWN", output: `invalid regex: ${(e as Error).message}\n` }
      }
      const ok = rx.test(readFileSync(p, "utf8"))
      return { result: ok ? "PASS" : "FAIL", output: `${p} ${ok ? "matches" : "does not match"} /${re}/\n` }
    }
    case "plan": {
      const s = planStatus(ctx.planRoot, row.check)
      if (s.missing) return { result: "UNKNOWN", output: `plan ${row.check} missing\n` }
      if (!s.closed) return { result: "UNKNOWN", output: `plan ${row.check}: ${s.note ?? "no report.md yet"}\n` }
      return { result: s.done ? "PASS" : "FAIL", output: `plan ${row.check}: ${s.done ? "report says state: DONE" : "report says state: FAILED"}\n${s.report}\n` }
    }
    case "human": {
      const mine = ctx.confirmations.filter((c) => c.criterion === row.id && c.revision === ctx.revision)
      const c = mine[mine.length - 1]
      if (!c) return { result: "UNKNOWN", output: `no confirmation recorded for revision ${ctx.revision}: ask the user "${row.check}"\n` }
      return {
        result: c.result === "pass" ? "PASS" : "FAIL",
        output: `${c.date} r${c.revision} ${c.result}${c.note ? ` - ${c.note}` : ""}\n`,
      }
    }
    default:
      return { result: "UNKNOWN", output: `unknown check type ${row.type}\n` }
  }
}

export interface VerifyRun {
  rows: CriterionRow[]
  input: VerifyInput
  ran: boolean
  plans: PlanStatus[]
  evidenceFiles: string[]
}

export function evidenceName(dir: string, id: string, rev: number): string {
  const ed = join(dir, "evidence")
  const prefix = `${id}-r${rev}-`
  const n = existsSync(ed) ? readdirSync(ed).filter((f) => f.startsWith(prefix) && f.endsWith(".txt")).length : 0
  return `evidence/${prefix}${n + 1}.txt`
}

/**
 * Run every criterion (unless a linked plan is still open, which must not burn
 * attempts), update attempts / no_progress via an evidence hash, and build the
 * VerifyInput for decide.
 */
export function verifyAll(
  rowsIn: readonly CriterionRow[],
  docLinks: string[],
  limits: Limits,
  ctx: VerifyCtx,
  flags: { planUnrecoverable: boolean; budgetExhausted: boolean; extendLock?: (ms: number) => void },
): VerifyRun {
  const plans = docLinks.map((p) => planStatus(ctx.planRoot, p))
  const plansOpen = plans.some((p) => !p.closed)
  const rows = rowsIn.map((r) => ({ ...r }))
  const evidenceFiles: string[] = []
  const hashes = readHashes(ctx.dir)
  if (!plansOpen) {
    const cmdInRepo = rows.some((r) => r.type === "cmd" && existsSync(resolveCwd(r, ctx.repo)) && insideRepo(resolveCwd(r, ctx.repo), ctx.repo))
    if (cmdInRepo) ctx.guard = repoGuard(ctx.repo)
    const budget = rows.reduce((n, r) => n + (r.type === "cmd" ? (parseCmdCheck(r.check).timeoutMs ?? ctx.timeoutMs) : 0), 0)
    flags.extendLock?.(budget)
    for (const r of rows) {
      const out = runCheck(r, ctx)
      const hash = createHash("sha256").update(out.output).digest("hex")
      const rel = evidenceName(ctx.dir, r.id, ctx.revision)
      writeSafe(join(ctx.dir, rel), (out.header ?? "") + out.output)
      evidenceFiles.push(rel)
      r.result = out.result
      r.revision = ctx.revision
      r.evidence = rel
      if (out.result === "FAIL") {
        r.attempts += 1
        r.noProgress = hashes[r.id] === hash ? r.noProgress + 1 : 0
        hashes[r.id] = hash
      } else if (out.result === "PASS") {
        r.noProgress = 0
        delete hashes[r.id]
      }
    }
    writeSafe(stateFile(ctx.dir), JSON.stringify(hashes, null, 2) + "\n")
  }
  const criteria: Criterion[] = rows.map((r) => ({
    id: r.id,
    required: r.required,
    result: r.result as CheckResult,
    checkedRevision: r.revision,
    attempts: r.attempts,
    noProgress: r.noProgress,
  }))
  return {
    rows,
    ran: !plansOpen,
    plans,
    evidenceFiles,
    input: {
      criteria,
      plansOpen,
      planUnrecoverable: flags.planUnrecoverable,
      budgetExhausted: flags.budgetExhausted,
      limits,
    },
  }
}

export { linkedPlans }
