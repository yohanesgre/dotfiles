import { afterEach, beforeEach, describe, expect, test } from "bun:test"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, utimesSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { spawnSync } from "node:child_process"
import { LockError, acquireLock, lockFile, withLock } from "../core/lock"
import { writeSafe } from "../core/paths"
import { parseCmdCheck } from "../core/timeout"

let dir: string
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "goal-lock-"))
})
afterEach(() => rmSync(dir, { recursive: true, force: true }))

describe("lock", () => {
  test("O_EXCL file holds pid and time; release removes it", () => {
    const l = acquireLock(dir)
    const body = JSON.parse(readFileSync(lockFile(dir), "utf8"))
    expect(body.pid).toBe(process.pid)
    expect(typeof body.ts).toBe("number")
    l.release()
    expect(existsSync(lockFile(dir))).toBe(false)
  })
  test("a held lock makes the second taker wait, then fail", () => {
    const l = acquireLock(dir)
    const t0 = Date.now()
    expect(() => acquireLock(dir, { waitMs: 250 })).toThrow(LockError)
    expect(Date.now() - t0).toBeGreaterThanOrEqual(240)
    l.release()
    acquireLock(dir, { waitMs: 250 }).release()
  })
  test("a lock whose pid is dead is broken", () => {
    const dead = spawnSync("true").pid
    writeFileSync(lockFile(dir), JSON.stringify({ pid: dead, ts: Date.now(), token: "x" }))
    withLock(dir, () => expect(JSON.parse(readFileSync(lockFile(dir), "utf8")).pid).toBe(process.pid), { waitMs: 250 })
  })
  test("a live lock older than the stale age is broken; a fresh one is not", () => {
    writeFileSync(lockFile(dir), JSON.stringify({ pid: process.pid, ts: Date.now(), token: "x" }))
    expect(() => acquireLock(dir, { waitMs: 100, staleMs: 60_000 })).toThrow(LockError)
    const old = new Date(Date.now() - 20 * 60_000)
    writeFileSync(lockFile(dir), JSON.stringify({ pid: process.pid, ts: old.getTime(), token: "x" }))
    utimesSync(lockFile(dir), old, old)
    acquireLock(dir, { waitMs: 250 }).release()
  })
  test("extend keeps a long job's lock past the stale age", () => {
    const l = acquireLock(dir)
    l.extend(60 * 60_000)
    const old = new Date(Date.now() - 20 * 60_000)
    utimesSync(lockFile(dir), old, old)
    // mtime is old but `until` is in the future
    expect(() => acquireLock(dir, { waitMs: 100, staleMs: 15 * 60_000 })).toThrow(LockError)
    l.release()
  })
  test("release never removes someone else's lock", () => {
    const l = acquireLock(dir)
    writeFileSync(lockFile(dir), JSON.stringify({ pid: process.pid, ts: Date.now(), token: "other" }))
    l.release()
    expect(existsSync(lockFile(dir))).toBe(true)
  })
  test("withLock releases when the body throws", () => {
    expect(() => withLock(dir, () => { throw new Error("boom") })).toThrow("boom")
    expect(existsSync(lockFile(dir))).toBe(false)
  })
  test("two processes never hold it together", async () => {
    const script = join(dir, "w.ts")
    const shared = join(dir, "shared.txt")
    writeFileSync(
      script,
      `import { withLock } from ${JSON.stringify(join(import.meta.dir, "../core/lock"))}
import { appendFileSync, readFileSync, writeFileSync } from "node:fs"
for (let i = 0; i < 15; i++) withLock(${JSON.stringify(dir)}, () => {
  const n = Number(readFileSync(${JSON.stringify(shared)}, "utf8"))
  writeFileSync(${JSON.stringify(shared)}, String(n + 1))
})`,
    )
    writeFileSync(shared, "0")
    const ps = [0, 1, 2].map(() => Bun.spawn(["bun", script], { stdout: "ignore", stderr: "inherit" }))
    await Promise.all(ps.map((p) => p.exited))
    expect(readFileSync(shared, "utf8")).toBe("45")
  })
})

describe("atomic writes", () => {
  test("whole-file write leaves no temp file; append appends", () => {
    const f = join(dir, "sub", "a.txt")
    writeSafe(f, "one")
    writeSafe(f, "two")
    expect(readFileSync(f, "utf8")).toBe("two")
    writeSafe(f, "\nthree", { append: true })
    expect(readFileSync(f, "utf8")).toBe("two\nthree")
    expect(readdirSync(join(dir, "sub"))).toEqual(["a.txt"])
  })
  test("git boundary is still enforced", () => {
    const g = join(dir, "g")
    mkdirSync(g)
    spawnSync("git", ["init", "-q", g])
    expect(() => writeSafe(join(g, "x.txt"), "x")).toThrow("git work tree")
    expect(() => acquireLock(join(g, "goal"))).toThrow("git work tree")
  })
})

describe("timeout suffix", () => {
  test("parses seconds and minutes and strips the suffix", () => {
    expect(parseCmdCheck("nix build [timeout 90s]")).toEqual({ cmd: "nix build", timeoutMs: 90_000, error: null })
    expect(parseCmdCheck("cargo build [timeout 30m]")).toMatchObject({ cmd: "cargo build", timeoutMs: 1_800_000 })
    expect(parseCmdCheck("echo hi")).toEqual({ cmd: "echo hi", timeoutMs: null, error: null })
  })
  test("rejects bad, zero and over-cap timeouts", () => {
    for (const c of ["x [timeout abc]", "x [timeout 5]", "x [timeout 5h]", "x [timeout 0s]", "x [timeout 61m]", "x [timeout 3601s]"]) {
      expect(parseCmdCheck(c).error).not.toBeNull()
    }
    expect(parseCmdCheck("x [timeout 60m]").error).toBeNull()
  })
})
