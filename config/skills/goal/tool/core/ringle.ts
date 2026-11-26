// The only module that talks to ringle. Shells out to the `ringle` CLI
// (RINGLE_BIN overrides). Failures never throw: the caller keeps the local
// change and marks the goal ringle_stale.
import { spawnSync } from "node:child_process"
import { mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import {
  getFm,
  intake,
  readCriteria,
  writeCriteria,
  parse,
  serialize,
  type GoalDoc,
} from "./goaldoc"

export interface DraftArgs {
  title: string
  type: "decision" | "project" | "idea" | "person" | "log"
  project: string
  body: string
  path?: string | null
}

export interface RingleResult {
  ok: boolean
  path?: string
  error?: string
}

export interface RingleClient {
  draft(args: DraftArgs): RingleResult
}

function findPath(v: unknown): string | undefined {
  if (!v || typeof v !== "object") return undefined
  const o = v as Record<string, unknown>
  if (typeof o.path === "string" && o.path) return o.path
  for (const x of Object.values(o)) {
    const r = findPath(x)
    if (r) return r
  }
  return undefined
}

export function createRingle(env: NodeJS.ProcessEnv = process.env): RingleClient {
  return {
    draft(a) {
      const dir = mkdtempSync(join(tmpdir(), "goal-ringle-"))
      try {
        const file = join(dir, "body.md")
        writeFileSync(file, a.body)
        const args = ["draft", "--json", "--title", a.title, "--type", a.type, "--project", a.project, "--file", file]
        if (a.path) args.push("--path", a.path)
        const r = spawnSync(env.RINGLE_BIN || "ringle", args, { encoding: "utf8", timeout: 30000, env })
        if (r.error) return { ok: false, error: r.error.message }
        if (r.status !== 0) return { ok: false, error: (r.stderr || r.stdout || `exit ${r.status}`).trim() }
        let path: string | undefined
        try {
          path = findPath(JSON.parse(r.stdout))
        } catch {
          // not JSON; fall through
        }
        return path ? { ok: true, path } : { ok: true, ...(a.path ? { path: a.path } : {}) }
      } finally {
        rmSync(dir, { recursive: true, force: true })
      }
    },
  }
}

const oneLine = (s: string): string => s.split("\n")[0]!.trim().slice(0, 200)

/** Entry body: title, slug, project, intent, outcome, state, device, local doc. Nothing else. */
export function entryBody(doc: GoalDoc, docPath: string, now: Date): string {
  const fm = getFm(doc)
  const intent = String(fm.intent ?? "")
  const out = intake(doc).fields.Output ?? ""
  return [
    `Goal: ${fm.title}   slug: ${fm.goal}   project: ${fm.project}`,
    `Intent: ${oneLine(intent)}`,
    `Outcome: ${oneLine(out)}`,
    `State: ${fm.state}   (updated ${now.toISOString().slice(0, 10)}, revision ${fm.revision})`,
    `Device: ${fm.device}   Local doc: ${docPath}`,
    "",
  ].join("\n")
}

/** goal.md body without frontmatter, evidence or the verify result columns. */
export function snapshotBody(doc: GoalDoc): string {
  const copy = parse(serialize(doc))
  copy.hasFm = false
  copy.fm = []
  writeCriteria(copy, readCriteria(copy).rows, 6) // id..cwd only
  return serialize(copy)
}
