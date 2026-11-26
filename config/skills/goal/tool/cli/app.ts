import { spawn } from "node:child_process"
import { closeSync, existsSync, openSync, readFileSync, readdirSync } from "node:fs"
import { hostname } from "node:os"
import { dirname, join } from "node:path"
import { parseArgs } from "node:util"
import { checkDoc, frontmatterSchema } from "../core/check"
import { logEvent, readEvents } from "../core/events"
import {
  acceptanceHash,
  getFm,
  LINK_PLAN_RE,
  RESERVED_PLAN_NAMES,
  addPlanLink,
  linkedPlans,
  parse,
  readCriteria,
  serialize,
  setFm,
  setSection,
  writeCriteria,
  type GoalDoc,
} from "../core/goaldoc"
import { defaultBranch, isMerged } from "../core/git"
import { withLock, type Lock, type LockOpts } from "../core/lock"
import { assertNotInGit, assertSlug, goalDir, goalFile, goalsDir, planRoot, repoRoot, writeSafe } from "../core/paths"
import { createRingle, entryBody, snapshotBody, type RingleClient } from "../core/ringle"
import { ACTORS, RINGLE_MODES, type Actor, type Decision, type Goal, type GoalEffect, type GoalEvent, type State } from "../core/types"
import { DEFAULT_TIMEOUT_MS } from "../core/timeout"
import { planStatus, readConfirmations, recordConfirmation, verifyAll, type PlanStatus } from "../core/verify"

export type DecideFn = (goal: Goal, event: GoalEvent, actor: Actor) => Decision

export interface SpawnVerifyArgs {
  goal: string
  logFile: string
  cwd: string
  env: NodeJS.ProcessEnv
}

export interface Deps {
  decide: DecideFn
  ringle: RingleClient
  cwd: string
  env: NodeJS.ProcessEnv
  out: (s: string) => void
  err: (s: string) => void
  now: () => Date
  host: string
  /** start `goal verify <goal>` detached in the background (injected in tests) */
  spawnVerify: (a: SpawnVerifyArgs) => void
}

/** Real background verify: same CLI, detached, output appended to verify.log. */
export function spawnVerifyDetached(a: SpawnVerifyArgs): void {
  assertNotInGit(a.logFile)
  const main = join(dirname(new URL(import.meta.url).pathname), "main.ts")
  const compiled = main.startsWith("/$bunfs")
  const args = compiled ? ["verify", a.goal] : [main, "verify", a.goal]
  const fd = openSync(a.logFile, "a")
  try {
    const child = spawn(process.execPath, args, { detached: true, stdio: ["ignore", fd, fd], cwd: a.cwd, env: a.env })
    child.on("error", () => {})
    child.unref()
  } finally {
    closeSync(fd)
  }
}

export function defaultDeps(decide: DecideFn): Deps {
  return {
    decide,
    ringle: createRingle(),
    cwd: process.cwd(),
    env: process.env,
    out: (s) => process.stdout.write(s + "\n"),
    err: (s) => process.stderr.write(s + "\n"),
    now: () => new Date(),
    host: hostname(),
    spawnVerify: spawnVerifyDetached,
  }
}

class CliError extends Error {
  constructor(
    message: string,
    readonly code: number = 1,
  ) {
    super(message)
  }
}

/** Exit code for "the thing you named is not in a state this command accepts". */
const EXIT_REFUSED = 3

function lockOpts(d: Deps): LockOpts {
  const w = Number(d.env.GOAL_LOCK_WAIT_MS)
  return Number.isFinite(w) && d.env.GOAL_LOCK_WAIT_MS ? { waitMs: w } : {}
}

/** Run `fn` holding goals/<slug>/.lock. */
function locked<T>(d: Deps, slug: string, fn: (lock: Lock) => T): T {
  assertSlug(slug)
  return withLock(goalDir(planRoot(d.cwd, d.env), slug), fn, lockOpts(d))
}

function requireGoal(d: Deps, slug: string, code: number): void {
  assertSlug(slug)
  if (!existsSync(goalFile(goalDir(planRoot(d.cwd, d.env), slug)))) throw new CliError(`unknown goal: ${slug}`, code)
}

function checkPlanName(plan: string): void {
  if (!LINK_PLAN_RE.test(plan) || RESERVED_PLAN_NAMES.includes(plan)) {
    throw new CliError(`invalid plan name "${plan}": use a-z, 0-9 and "-"; "${RESERVED_PLAN_NAMES.join('" and "')}" are reserved`)
  }
}

const SIMPLE_EVENTS = ["ConfirmIntake", "StructureOk", "Approve", "Revise", "EditCriteria", "PlanOpened", "Drop"] as const
type SimpleEvent = (typeof SIMPLE_EVENTS)[number]

const USAGE = `usage: goal <command>
  new <slug> --title T --intent I --project P [--ringle full] [--no-ringle]
  list [--json]
  link <slug> <plan>                 add "- plan: <plan>" under Links (idempotent)
  plan-open <slug> <plan>            work-plans: a plan with goal: <slug> opened
  plan-close <slug> <plan>           work-plans: that plan is DONE or FAILED; the last one starts verify
  check <slug>
  event <slug> <${SIMPLE_EVENTS.join("|")}> --actor user|agent|tool
  verify <slug> [--plan-unrecoverable] [--budget-exhausted]
  confirm <slug> <criterion-id> pass|fail [--note text]
  status <slug> [--json]
exit codes: 0 ok, 1 refused or error, 3 plan-open/plan-close preconditions (unknown goal, wrong state, plan not linked, DONE but not merged)
cmd checks: PASS on exit 0; UNKNOWN (no attempt counted) on exit 75, 126, 127, a signal, or a missing cwd; FAIL on any other exit or timeout.
a cmd check may end with " [timeout <n>s|<n>m]" (default 2m, max 60m).
all commands accept --json`

interface Ctx {
  deps: Deps
  root: string
  slug: string
  dir: string
  file: string
  doc: GoalDoc
  lock?: Lock
}

function load(deps: Deps, slug: string): Ctx {
  assertSlug(slug)
  const root = planRoot(deps.cwd, deps.env)
  const dir = goalDir(root, slug)
  const file = goalFile(dir)
  if (!existsSync(file)) throw new CliError(`no such goal: ${slug} (${file})`)
  return { deps, root, slug, dir, file, doc: parse(readFileSync(file, "utf8")) }
}

const save = (c: Ctx): void => writeSafe(c.file, serialize(c.doc))

function goalOf(c: Ctx): Goal {
  const p = frontmatterSchema.safeParse(getFm(c.doc))
  if (!p.success) {
    throw new CliError(`invalid frontmatter: ${p.error.issues.map((i) => `${i.path.join(".")}: ${i.message}`).join("; ")}`)
  }
  return { state: p.data.state, revision: p.data.revision, ringle: p.data.ringle }
}

const fmState = (c: Ctx): State => getFm(c.doc).state as State

// ---- ringle effects -------------------------------------------------------

const PAST_APPROVAL: readonly State[] = ["APPROVED", "IN_PROGRESS", "SUCCEEDED", "FAILED"]

function ringleEffects(c: Ctx, effects: readonly GoalEffect[], notes: string[]): void {
  const fm = getFm(c.doc)
  const wantsEntry = effects.some((e) => e._tag === "UpdateEntry")
  let wantsSnapshot = effects.some((e) => e._tag === "WriteSnapshot")
  if (fm.ringle_enabled === false) {
    if (wantsEntry || wantsSnapshot) notes.push("ringle disabled for this goal: skipped")
    return
  }
  const wasStale = fm.ringle_stale === true
  // retry a snapshot that failed earlier for the revision now approved
  if (
    !wantsSnapshot &&
    wasStale &&
    fm.ringle === "full" &&
    PAST_APPROVAL.includes(fm.state as State) &&
    fm.ringle_snapshot_revision !== fm.revision
  ) {
    wantsSnapshot = true
  }
  if (!wantsEntry && !wantsSnapshot) return
  let failed = false
  const project = String(fm.project)
  if (wantsEntry) {
    const r = c.deps.ringle.draft({
      title: `Goal: ${fm.title}`,
      type: "decision",
      project,
      body: entryBody(c.doc, c.file, c.deps.now()),
      path: typeof fm.ringle_entry === "string" ? fm.ringle_entry : null,
    })
    if (r.ok) {
      if (r.path) setFm(c.doc, "ringle_entry", r.path)
      notes.push(`ringle entry updated${r.path ? `: ${r.path}` : ""}`)
    } else {
      failed = true
      notes.push(`ringle entry failed (kept local, ringle_stale): ${r.error}`)
    }
  }
  if (wantsSnapshot) {
    const r = c.deps.ringle.draft({
      title: `${fm.title} (snapshot, revision ${fm.revision})`,
      type: "project",
      project,
      body: snapshotBody(c.doc),
    })
    if (r.ok) {
      if (r.path) setFm(c.doc, "ringle_snapshot", r.path)
      setFm(c.doc, "ringle_snapshot_revision", fm.revision)
      notes.push(`ringle snapshot written${r.path ? `: ${r.path}` : ""}`)
    } else {
      failed = true
      notes.push(`ringle snapshot failed (kept local, ringle_stale): ${r.error}`)
    }
  }
  setFm(c.doc, "ringle_stale", failed)
  save(c)
}

interface Applied {
  ok: boolean
  decision: Decision
  from: State
  notes: string[]
}

/** Call decide; on Allow write state, log it, run effects. The state line is written nowhere else. */
function transition(c: Ctx, event: GoalEvent, actor: Actor, extra?: (c: Ctx) => void): Applied {
  const goal = goalOf(c)
  const decision = c.deps.decide(goal, event, actor)
  const notes: string[] = []
  if (decision._tag === "Deny") return { ok: false, decision, from: goal.state, notes }
  const now = c.deps.now()
  const g = decision.goal
  setFm(c.doc, "state", g.state)
  setFm(c.doc, "revision", g.revision)
  setFm(c.doc, "state_checked", `${now.toISOString()} r${g.revision}`)
  extra?.(c)
  save(c)
  logEvent(c.dir, { event: event._tag, actor, from: goal.state, to: g.state, revision: g.revision }, now)
  ringleEffects(c, decision.effects, notes)
  for (const e of decision.effects) {
    if (e._tag === "OfferPropose") notes.push("offer ringle_propose for the settled decisions, only with the user's agreement")
  }
  return { ok: true, decision, from: goal.state, notes }
}

// ---- commands -------------------------------------------------------------

type Out = { text: string; json: unknown; code: number; after?: () => Partial<Out> }

function cmdNew(d: Deps, slug: string, o: Opts): Out {
  assertSlug(slug)
  if (!o.title || !o.project || !o.intent?.trim()) throw new CliError("new needs --title, --intent and --project")
  if (/[\r\n]/.test(o.intent)) throw new CliError("--intent must be one line")
  if (/[\r\n]/.test(o.title)) throw new CliError("--title must be one line")
  if (o.ringle && !(RINGLE_MODES as readonly string[]).includes(o.ringle)) throw new CliError("--ringle must be entry or full")
  const root = planRoot(d.cwd, d.env)
  const dir = goalDir(root, slug)
  const file = goalFile(dir)
  if (existsSync(file)) throw new CliError(`goal already exists: ${slug} (${dir})`)
  const tplPath = join(dirname(new URL(import.meta.url).pathname), "..", "templates", "goal-template.md")
  const created = d.now().toISOString()
  const q = (s: string): string => JSON.stringify(s)
  const vars: Record<string, string> = {
    slug,
    title: q(o.title),
    title_plain: o.title,
    intent: q(o.intent.trim()),
    project: q(o.project),
    repo: q(repoRoot(d.cwd)),
    ringle: o.ringle ?? "entry",
    ringle_enabled: o["no-ringle"] ? "false" : "true",
    device: q(d.host),
    created: q(created),
  }
  // state_checked in the template wraps {{created}} in quotes already
  let text = readFileSync(tplPath, "utf8").replace(/state_checked: "\{\{created\}\} r1"/, `state_checked: ${q(`${created} r1`)}`)
  text = text.replace(/\{\{(\w+)\}\}/g, (_, k: string) => vars[k] ?? "")
  writeSafe(file, text)
  logEvent(dir, { event: "New", actor: "agent", from: "-", to: "INTAKE", revision: 1 }, d.now())
  return { text: `created ${file}\nstate INTAKE r1`, json: { slug, path: file, state: "INTAKE", revision: 1 }, code: 0 }
}

function summaries(d: Deps): { slug: string; title: string; state: string; revision: number; path: string }[] {
  const gd = goalsDir(planRoot(d.cwd, d.env))
  if (!existsSync(gd)) return []
  const out = []
  for (const slug of readdirSync(gd).sort()) {
    const f = join(gd, slug, "goal.md")
    if (!existsSync(f)) continue
    const fm = getFm(parse(readFileSync(f, "utf8")))
    out.push({ slug, title: String(fm.title ?? ""), state: String(fm.state ?? "?"), revision: Number(fm.revision ?? 0), path: f })
  }
  return out
}

function cmdList(d: Deps): Out {
  const rows = summaries(d)
  return {
    text: rows.length ? rows.map((r) => `${r.slug}\t${r.state}\tr${r.revision}\t${r.title}`).join("\n") : "no goals",
    json: rows,
    code: 0,
  }
}

function cmdCheck(c: Ctx): Out {
  const problems = checkDoc(c.doc, c.slug)
  return {
    text: problems.length ? problems.map((p) => `- ${p}`).join("\n") + `\n${problems.length} problem(s)` : "ok",
    json: { ok: problems.length === 0, problems },
    code: problems.length ? 1 : 0,
  }
}

function cmdEvent(c: Ctx, name: string, actor: Actor): Out {
  if (!(SIMPLE_EVENTS as readonly string[]).includes(name)) throw new CliError(`unknown event "${name}"; one of ${SIMPLE_EVENTS.join(", ")}`)
  if (name === "StructureOk") {
    const problems = checkDoc(c.doc, c.slug)
    if (problems.length) {
      return { text: `StructureOk refused, structure check fails:\n${problems.map((p) => `- ${p}`).join("\n")}`, json: { ok: false, problems }, code: 1 }
    }
  }
  const hook = (cc: Ctx): void => {
    if (name === "Approve") setFm(cc.doc, "acceptance_hash", acceptanceHash(readCriteria(cc.doc).rows))
    if (name === "Revise") setFm(cc.doc, "acceptance_hash", null)
  }
  const r = transition(c, { _tag: name as SimpleEvent }, actor, hook)
  if (!r.ok) {
    const reason = r.decision._tag === "Deny" ? r.decision.reason : ""
    return { text: `denied: ${reason} (${name} by ${actor} from ${r.from})`, json: { ok: false, reason }, code: 1 }
  }
  const g = (r.decision as Extract<Decision, { _tag: "Allow" }>).goal
  const effects = (r.decision as Extract<Decision, { _tag: "Allow" }>).effects.map((e) => e._tag)
  return {
    text: [`${name}: ${r.from} -> ${g.state} r${g.revision}`, ...r.notes.map((n) => `  ${n}`)].join("\n"),
    json: { ok: true, from: r.from, state: g.state, revision: g.revision, effects, notes: r.notes },
    code: 0,
  }
}

const planLabel = (p: PlanStatus): string => (p.missing ? `${p.name} (missing)` : p.name)
const planJsonOf = (p: PlanStatus) => ({ name: p.name, closed: p.closed, done: p.done, missing: p.missing, note: p.note })

function owner(rows: readonly { id: string; type: string; check: string }[], plans: string[], id: string): string | null {
  const row = rows.find((r) => r.id === id)
  if (row?.type === "plan") return row.check
  return plans.length === 1 ? plans[0]! : null
}

function cmdVerify(c: Ctx, o: Opts): Out {
  const goal = goalOf(c)
  if (goal.state !== "IN_PROGRESS") {
    // let the core give the authoritative denial; running checks here would be pointless
    const probe = c.deps.decide(
      goal,
      { _tag: "Verify", input: { criteria: [], plansOpen: false, planUnrecoverable: false, budgetExhausted: false, limits: { maxAttempts: 3, noProgressLimit: 2 } } },
      "tool",
    )
    if (probe._tag === "Deny") return { text: `denied: ${probe.reason} (Verify from ${goal.state})`, json: { ok: false, reason: probe.reason }, code: 1 }
    throw new CliError(`unexpected: decide allowed Verify from ${goal.state}`)
  }
  const problems = checkDoc(c.doc, c.slug)
  if (problems.length) {
    return { text: `verify refused, structure check fails:\n${problems.map((p) => `- ${p}`).join("\n")}`, json: { ok: false, problems }, code: 1 }
  }
  const fm = getFm(c.doc)
  const limits = fm.limits as { maxAttempts: number; noProgressLimit: number }
  const { rows } = readCriteria(c.doc)
  const plans = linkedPlans(c.doc)
  const run = verifyAll(
    rows,
    plans,
    limits,
    {
      dir: c.dir,
      repo: String(fm.repo),
      planRoot: c.root,
      revision: goal.revision,
      now: c.deps.now(),
      timeoutMs: Number(c.deps.env.GOAL_CMD_TIMEOUT_MS ?? DEFAULT_TIMEOUT_MS),
      confirmations: readConfirmations(c.dir),
    },
    { planUnrecoverable: o["plan-unrecoverable"] === true, budgetExhausted: o["budget-exhausted"] === true, extendLock: (ms) => c.lock?.extend(ms) },
  )
  writeCriteria(c.doc, run.rows)
  save(c)
  const findings: string[] = []
  const r = transition(c, { _tag: "Verify", input: run.input }, "tool", (cc) => {
    const g = cc.deps.decide(goal, { _tag: "Verify", input: run.input }, "tool")
    if (g._tag === "Allow" && (g.goal.state === "SUCCEEDED" || g.goal.state === "FAILED")) {
      setSection(cc.doc, "Outcome", [
        `- verdict: ${g.goal.state} (revision ${g.goal.revision}, ${cc.deps.now().toISOString().slice(0, 10)})`,
        ...run.rows.map((x) => `- ${x.id} (${x.required ? "required" : "optional"}, ${x.type}): ${x.result} r${x.revision}`),
        ...(plans.length ? [`- plans: ${plans.join(", ")}`] : []),
        ...(existsSync(join(cc.dir, "noticed.md")) ? ["- noticed, not done: noticed.md"] : []),
      ])
    }
  })
  const lines: string[] = []
  if (!run.ran) lines.push(`linked plan(s) still open (${run.plans.filter((p) => !p.closed).map(planLabel).join(", ")}): checks not run`)
  for (const p of run.plans) if (p.note) lines.push(`  ${p.note}`)
  const planJson = run.plans.map(planJsonOf)
  for (const x of run.rows) lines.push(`  ${x.id}\t${x.required ? "required" : "optional"}\t${x.result}\tr${x.revision}\tattempts ${x.attempts}\tno_progress ${x.noProgress}`)
  if (!r.ok) {
    const reason = r.decision._tag === "Deny" ? r.decision.reason : ""
    return { text: [...lines, `denied: ${reason}`].join("\n"), json: { ok: false, reason, criteria: run.rows, plans: planJson }, code: 1 }
  }
  const allow = r.decision as Extract<Decision, { _tag: "Allow" }>
  for (const e of allow.effects) {
    if (e._tag !== "Finding") continue
    const row = run.rows.find((x) => x.id === e.criterionId)
    const own = owner(run.rows, plans, e.criterionId)
    const body = [
      `## ${c.deps.now().toISOString()} r${goal.revision} ${e.criterionId}`,
      `criterion: ${row?.criterion ?? ""}`,
      `check (${row?.type}): ${row?.check ?? ""}`,
      `result: ${row?.result}  attempts: ${row?.attempts}`,
      `evidence: ${row?.evidence || "-"}`,
      `owner: ${own ?? "unknown"}`,
      "",
    ].join("\n")
    writeSafe(join(c.dir, "findings.md"), body + "\n", { append: true })
    findings.push(`finding ${e.criterionId} -> ${own ? `plan ${own}` : `no single owning plan (linked: ${plans.join(", ") || "none"})`}; appended to findings.md`)
  }
  const text = [`verify: ${r.from} -> ${allow.goal.state} r${allow.goal.revision}`, ...lines, ...findings.map((f) => `  ${f}`), ...r.notes.map((n) => `  ${n}`)].join("\n")
  return { text, json: { ok: true, from: r.from, state: allow.goal.state, revision: allow.goal.revision, criteria: run.rows, plans: planJson, findings, notes: r.notes }, code: 0 }
}

function cmdConfirm(c: Ctx, id: string, answer: string, o: Opts): Out {
  if (answer !== "pass" && answer !== "fail") throw new CliError("answer must be pass or fail")
  const { rows } = readCriteria(c.doc)
  const row = rows.find((r) => r.id === id)
  if (!row) throw new CliError(`no criterion ${id}`)
  if (row.type !== "human") throw new CliError(`criterion ${id} is type ${row.type}, not human`)
  const g = goalOf(c)
  if (g.state === "SUCCEEDED" || g.state === "FAILED" || g.state === "DROPPED") throw new CliError(`goal is ${g.state}`)
  const result: "pass" | "fail" = answer
  const rec = { date: c.deps.now().toISOString(), criterion: id, result, note: o.note ?? "", revision: g.revision, actor: "user" as const }
  recordConfirmation(c.dir, rec)
  return { text: `recorded ${id} ${answer} at r${g.revision}`, json: { ok: true, ...rec }, code: 0 }
}

function cmdLink(c: Ctx, plan: string): Out {
  checkPlanName(plan)
  const added = addPlanLink(c.doc, plan)
  if (added) save(c)
  return {
    text: added ? `linked plan ${plan} to goal ${c.slug}` : `plan ${plan} already linked to goal ${c.slug}`,
    json: { ok: true, goal: c.slug, plan, linked: added },
    code: 0,
  }
}

const ADR_PROPOSED = /^\s*(?:[-*]\s*)?status:\s*proposed\s*$/im

function proposedAdrs(dir: string): string[] {
  const ad = join(dir, "adr")
  if (!existsSync(ad)) return []
  return readdirSync(ad)
    .filter((f) => f.endsWith(".md"))
    .sort()
    .filter((f) => ADR_PROPOSED.test(readFileSync(join(ad, f), "utf8")))
}

function cmdPlanOpen(c: Ctx, plan: string): Out {
  checkPlanName(plan)
  const state = fmState(c)
  if (state !== "APPROVED" && state !== "IN_PROGRESS") throw new CliError(`goal ${c.slug} is ${state}; plans need an APPROVED goal`, EXIT_REFUSED)
  const linked = addPlanLink(c.doc, plan)
  if (linked) save(c)
  const adrs = proposedAdrs(c.dir)
  if (adrs.length) c.deps.err(`warning: goal ${c.slug} has proposed ADRs: ${adrs.join(", ")}`)
  let from: State = state
  let to: State = state
  let notes: string[] = []
  if (state === "APPROVED") {
    const r = transition(c, { _tag: "PlanOpened" }, "tool")
    if (!r.ok) {
      const reason = r.decision._tag === "Deny" ? r.decision.reason : ""
      return { text: `denied: ${reason} (PlanOpened by tool from ${r.from})`, json: { ok: false, reason }, code: 1 }
    }
    from = r.from
    to = (r.decision as Extract<Decision, { _tag: "Allow" }>).goal.state
    notes = r.notes
  }
  return {
    text: [`plan ${plan} opened on goal ${c.slug}: ${from === to ? `state ${to}` : `${from} -> ${to}`}${linked ? "" : " (already linked)"}`, ...notes.map((n) => `  ${n}`)].join("\n"),
    json: { ok: true, goal: c.slug, plan, linked, from, state: to, proposedAdrs: adrs, notes },
    code: 0,
  }
}

const REPORT_MERGED = /^merged:\s*([0-9a-f]{7,40})\s*$/im

function cmdPlanClose(c: Ctx, plan: string): Out {
  checkPlanName(plan)
  const fm = getFm(c.doc)
  const state = fmState(c)
  const plans = linkedPlans(c.doc)
  if (!plans.includes(plan)) throw new CliError(`plan ${plan} is not linked to goal ${c.slug}`, EXIT_REFUSED)
  const st = planStatus(c.root, plan)
  if (!st.closed) throw new CliError(st.note ?? `plan ${plan} has no closed report yet`, EXIT_REFUSED)
  if (st.done) {
    const branch = defaultBranch(String(fm.repo))
    const sha = REPORT_MERGED.exec(st.report ?? "")?.[1]
    if (!sha || !isMerged(String(fm.repo), sha, branch)) throw new CliError(`plan ${plan} is DONE but not merged into ${branch}`, EXIT_REFUSED)
  }
  if (state !== "IN_PROGRESS") {
    const why = ["INTAKE", "DESIGN", "REVIEW", "APPROVED"].includes(state) ? "plan worked against an old revision" : `goal is already final`
    c.deps.err(`warning: goal ${c.slug} is ${state}, not IN_PROGRESS: ${why}; verify not started`)
    return {
      text: `plan ${plan} closed; goal is ${state}, verify not started`,
      json: { ok: true, goal: c.slug, plan, state, verifyStarted: false, warning: why },
      code: 0,
    }
  }
  const waiting = plans.filter((p) => p !== plan).map((p) => planStatus(c.root, p)).filter((p) => !p.closed)
  if (waiting.length) {
    return {
      text: `waiting on: ${waiting.map(planLabel).join(", ")}`,
      json: { ok: true, goal: c.slug, plan, verifyStarted: false, waiting: waiting.map((p) => p.name) },
      code: 0,
    }
  }
  const logFile = join(c.dir, "verify.log")
  const d = c.deps
  const slug = c.slug
  return {
    text: "",
    json: {},
    code: 0,
    // runs after the lock is released: the verify child takes it itself
    after: () => {
      try {
        d.spawnVerify({ goal: slug, logFile, cwd: d.cwd, env: d.env })
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e)
        return { text: `verify not started: ${msg}`, json: { ok: false, goal: slug, plan, verifyStarted: false, error: msg }, code: 1 }
      }
      return { text: `verify started (log: ${logFile})`, json: { ok: true, goal: slug, plan, verifyStarted: true, log: logFile } }
    },
  }
}

function cmdStatus(c: Ctx): Out {
  const fm = getFm(c.doc)
  const { rows } = readCriteria(c.doc)
  const plans = linkedPlans(c.doc).map((p) => {
    const s = planStatus(c.root, p)
    return { name: p, closed: s.closed, done: s.done, missing: s.missing, note: s.note }
  })
  const events = readEvents(c.dir)
  const data = {
    slug: c.slug,
    title: fm.title,
    project: fm.project,
    state: fm.state,
    revision: fm.revision,
    state_checked: fm.state_checked,
    ringle: fm.ringle,
    ringle_enabled: fm.ringle_enabled,
    ringle_stale: fm.ringle_stale,
    ringle_entry: fm.ringle_entry,
    ringle_snapshot: fm.ringle_snapshot,
    criteria: rows.map((r) => ({ id: r.id, required: r.required, type: r.type, result: r.result, revision: r.revision, attempts: r.attempts, no_progress: r.noProgress })),
    plans,
    lastEvent: events[events.length - 1] ?? null,
  }
  const text = [
    `${data.slug}: ${data.title}`,
    `state ${data.state} r${data.revision} (checked ${data.state_checked})`,
    `project ${data.project}   ringle ${data.ringle}${data.ringle_enabled === false ? " (disabled)" : ""}${data.ringle_stale ? " STALE" : ""}`,
    ...data.criteria.map((r) => `  ${r.id}\t${r.required ? "required" : "optional"}\t${r.type}\t${r.result}\tr${r.revision}\tattempts ${r.attempts}\tno_progress ${r.no_progress}`),
    ...(plans.length ? [`plans: ${plans.map((p) => `${p.name}${p.missing ? " (missing)" : p.closed ? (p.done ? " (done)" : " (closed)") : " (open)"}`).join(", ")}`] : []),
    ...plans.filter((p) => p.note).map((p) => `  ${p.note}`),
    ...(data.lastEvent ? [`last: ${data.lastEvent}`] : []),
  ].join("\n")
  return { text, json: data, code: 0 }
}

// ---- entry ----------------------------------------------------------------

interface Opts {
  json?: boolean
  title?: string
  intent?: string
  help?: boolean
  project?: string
  ringle?: string
  "no-ringle"?: boolean
  actor?: string
  note?: string
  "plan-unrecoverable"?: boolean
  "budget-exhausted"?: boolean
}

export function run(argv: string[], deps: Deps): number {
  let json = false
  try {
    const { values, positionals } = parseArgs({
      args: argv,
      allowPositionals: true,
      strict: true,
      options: {
        json: { type: "boolean" },
        title: { type: "string" },
        intent: { type: "string" },
        help: { type: "boolean", short: "h" },
        project: { type: "string" },
        ringle: { type: "string" },
        "no-ringle": { type: "boolean" },
        actor: { type: "string" },
        note: { type: "string" },
        "plan-unrecoverable": { type: "boolean" },
        "budget-exhausted": { type: "boolean" },
      },
    })
    const o = values as Opts
    json = o.json === true
    if (o.help || positionals.length === 0) {
      deps.out(USAGE)
      return 0
    }
    const [cmd, slug, a, b] = positionals
    const need = (v: string | undefined, what: string): string => {
      if (!v) throw new CliError(`missing ${what}\n${USAGE}`)
      return v
    }
    let res: Out
    switch (cmd) {
      case "new":
        res = locked(deps, need(slug, "<slug>"), () => cmdNew(deps, slug!, o))
        break
      case "list":
        res = cmdList(deps)
        break
      case "check":
        res = cmdCheck(load(deps, need(slug, "<slug>")))
        break
      case "event": {
        const actor = (o.actor ?? "agent") as Actor
        if (!(ACTORS as readonly string[]).includes(actor)) throw new CliError(`--actor must be one of ${ACTORS.join("|")}`)
        const ev = need(a, "<event>")
        requireGoal(deps, need(slug, "<slug>"), 1)
        res = locked(deps, slug!, () => cmdEvent(load(deps, slug!), ev, actor))
        break
      }
      case "verify":
        requireGoal(deps, need(slug, "<slug>"), 1)
        res = locked(deps, slug!, (lock) => cmdVerify({ ...load(deps, slug!), lock }, o))
        break
      case "confirm":
        {
          const id = need(a, "<criterion-id>")
          const ans = need(b, "pass|fail")
          requireGoal(deps, need(slug, "<slug>"), 1)
          res = locked(deps, slug!, () => cmdConfirm(load(deps, slug!), id, ans, o))
        }
        break
      case "link": {
        const plan = need(a, "<plan>")
        checkPlanName(plan)
        requireGoal(deps, need(slug, "<slug>"), 1)
        res = locked(deps, slug!, () => cmdLink(load(deps, slug!), plan))
        break
      }
      case "plan-open":
      case "plan-close": {
        const plan = need(a, "<plan>")
        requireGoal(deps, need(slug, "<slug>"), EXIT_REFUSED)
        res = locked(deps, slug!, () => (cmd === "plan-open" ? cmdPlanOpen : cmdPlanClose)(load(deps, slug!), plan))
        break
      }
      case "status":
        res = cmdStatus(load(deps, need(slug, "<slug>")))
        break
      default:
        throw new CliError(USAGE)
    }
    if (res.after) res = { ...res, ...res.after() }
    deps.out(json ? JSON.stringify(res.json, null, 2) : res.text)
    return res.code
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e)
    deps.err(json ? JSON.stringify({ ok: false, error: msg }) : `error: ${msg}`)
    return e instanceof CliError ? e.code : 1
  }
}
