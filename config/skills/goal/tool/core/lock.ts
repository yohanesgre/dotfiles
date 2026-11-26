import { closeSync, openSync, readFileSync, renameSync, statSync, unlinkSync, utimesSync, writeSync, mkdirSync } from "node:fs"
import { randomBytes } from "node:crypto"
import { dirname, join } from "node:path"
import { assertNotInGit } from "./paths"

// Per-goal lock: goals/<goal>/.lock, created with O_EXCL, holding pid + time.
// Every command that writes holds it; readers never take it (whole-file writes
// are atomic renames, appends are single appendFileSync calls).

export const LOCK_WAIT_MS = 30_000
export const LOCK_STALE_MS = 15 * 60_000

export const lockFile = (dir: string): string => join(dir, ".lock")

interface LockBody {
  pid: number
  ts: number
  token: string
  until?: number
}

export interface Lock {
  /** Keep the lock past the stale age for a known long job (e.g. cmd checks). */
  extend(ms: number): void
  release(): void
}

export interface LockOpts {
  waitMs?: number
  staleMs?: number
}

export class LockError extends Error {}

function sleep(ms: number): void {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms)
}

function pidAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) return false
  try {
    process.kill(pid, 0)
    return true
  } catch (e) {
    return (e as NodeJS.ErrnoException).code === "EPERM"
  }
}

function readBody(f: string): LockBody | null {
  try {
    const b = JSON.parse(readFileSync(f, "utf8")) as LockBody
    return typeof b.pid === "number" && typeof b.ts === "number" ? b : null
  } catch {
    return null
  }
}

/** Why the lock may be broken, or null when it is validly held. */
function staleReason(f: string, staleMs: number): string | null {
  let st
  try {
    st = statSync(f)
  } catch {
    return null // gone already
  }
  const body = readBody(f)
  const now = Date.now()
  const base = Math.max(st.mtimeMs, body?.ts ?? 0)
  const expires = Math.max(base + staleMs, body?.until ?? 0)
  if (body && !pidAlive(body.pid)) return `holder pid ${body.pid} is dead`
  if (now > expires) return `lock older than ${Math.round(staleMs / 60000)} minutes`
  return null
}

export function acquireLock(dir: string, opts: LockOpts = {}): Lock {
  const f = lockFile(dir)
  assertNotInGit(f)
  mkdirSync(dirname(f), { recursive: true })
  const waitMs = opts.waitMs ?? LOCK_WAIT_MS
  const staleMs = opts.staleMs ?? LOCK_STALE_MS
  const token = randomBytes(8).toString("hex")
  const deadline = Date.now() + waitMs
  for (;;) {
    try {
      const fd = openSync(f, "wx")
      try {
        const body: LockBody = { pid: process.pid, ts: Date.now(), token }
        writeSync(fd, JSON.stringify(body))
      } finally {
        closeSync(fd)
      }
      break
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e
    }
    if (staleReason(f, staleMs)) {
      // rename is atomic: of several breakers only one moves the file
      const aside = `${f}.stale-${process.pid}-${randomBytes(3).toString("hex")}`
      try {
        renameSync(f, aside)
        unlinkSync(aside)
      } catch {
        // someone else broke it first; retry
      }
      continue
    }
    if (Date.now() >= deadline) {
      const b = readBody(f)
      throw new LockError(`goal is locked by pid ${b?.pid ?? "?"} (${f}); waited ${Math.round(waitMs / 1000)}s`)
    }
    sleep(25 + Math.floor(Math.random() * 50))
  }
  return {
    extend(ms) {
      const body = readBody(f)
      if (!body || body.token !== token) return
      body.until = Date.now() + ms
      try {
        // in place, so the lock is never absent
        const fd = openSync(f, "r+")
        try {
          writeSync(fd, JSON.stringify(body).padEnd(256, " "), 0)
        } finally {
          closeSync(fd)
        }
        const t = new Date()
        utimesSync(f, t, t)
      } catch {
        // best effort
      }
    },
    release() {
      const body = readBody(f)
      if (body && body.token !== token) return // not ours any more
      try {
        unlinkSync(f)
      } catch {
        // already gone
      }
    },
  }
}

export function withLock<T>(dir: string, fn: (lock: Lock) => T, opts?: LockOpts): T {
  const lock = acquireLock(dir, opts)
  try {
    return fn(lock)
  } finally {
    lock.release()
  }
}
