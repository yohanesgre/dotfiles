import { spawnSync } from "node:child_process"
import { appendFileSync, existsSync, mkdirSync, realpathSync, renameSync, unlinkSync, writeFileSync } from "node:fs"
import { randomBytes } from "node:crypto"
import { homedir } from "node:os"
import { basename, dirname, join, resolve } from "node:path"

export const SLUG_RE = /^[a-z0-9-]+$/

export function assertSlug(slug: string): void {
  if (!SLUG_RE.test(slug)) throw new Error(`invalid slug "${slug}": use only a-z, 0-9 and "-"`)
}

function git(dir: string, args: string[]): { ok: boolean; out: string } {
  const r = spawnSync("git", ["-C", dir, ...args], { encoding: "utf8" })
  return { ok: r.status === 0, out: (r.stdout ?? "").trim() }
}

/** Absolute repo root of `cwd`, or `cwd` itself when it is not in a git work tree. */
export function repoRoot(cwd: string): string {
  const r = git(cwd, ["rev-parse", "--show-toplevel"])
  return r.ok && r.out ? r.out : resolve(cwd)
}

function nearestExisting(p: string): string {
  let cur = resolve(p)
  while (!existsSync(cur)) {
    const up = dirname(cur)
    if (up === cur) break
    cur = up
  }
  return realpathSync(cur)
}

const gitChecked = new Map<string, boolean>()

/** Throws when `path` resolves inside a git work tree or git dir. Never write into a repository. */
export function assertNotInGit(path: string): void {
  const dir = nearestExisting(dirname(resolve(path)))
  let inside = gitChecked.get(dir)
  if (inside === undefined) {
    inside =
      git(dir, ["rev-parse", "--is-inside-work-tree"]).out === "true" ||
      git(dir, ["rev-parse", "--is-inside-git-dir"]).out === "true"
    gitChecked.set(dir, inside)
  }
  if (inside) throw new Error(`refusing to write inside a git work tree: ${path}`)
}

export function planRoot(cwd: string, env: NodeJS.ProcessEnv = process.env): string {
  const override = env.GOAL_PLAN_ROOT
  if (override) {
    const root = resolve(override)
    assertNotInGit(join(root, "x"))
    return root
  }
  const script =
    env.GOAL_PLAN_ROOT_SCRIPT ?? join(homedir(), ".agents/skills/work-plans/scripts/plan-root.sh")
  const r = spawnSync("bash", [script], { cwd, encoding: "utf8", env })
  if (r.status !== 0) throw new Error(`plan-root failed: ${(r.stderr ?? "").trim() || "no output"}`)
  const root = (r.stdout ?? "").trim()
  if (!root) throw new Error("plan-root printed nothing")
  assertNotInGit(join(root, "x"))
  return root
}

export const goalsDir = (root: string): string => join(root, "goals")

export function goalDir(root: string, slug: string): string {
  assertSlug(slug)
  return join(goalsDir(root), slug)
}

export const goalFile = (dir: string): string => join(dir, "goal.md")

/**
 * The only way this tool writes a file: checks the git boundary first. Whole-file
 * writes go through a temp file + rename in the same dir, so readers never see a
 * partial file; appends stay appends (callers hold the goal lock).
 */
export function writeSafe(path: string, content: string, opts: { append?: boolean } = {}): void {
  assertNotInGit(path)
  mkdirSync(dirname(path), { recursive: true })
  if (opts.append) {
    appendFileSync(path, content)
    return
  }
  const tmp = join(dirname(path), `.${basename(path)}.${process.pid}.${randomBytes(4).toString("hex")}.tmp`)
  try {
    writeFileSync(tmp, content)
    renameSync(tmp, path)
  } catch (e) {
    try {
      unlinkSync(tmp)
    } catch {
      // nothing to clean
    }
    throw e
  }
}
