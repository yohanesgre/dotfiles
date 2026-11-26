import { describe, expect, test } from "bun:test"
import { mkdtempSync, readFileSync, existsSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { runCheck } from "../core/verify"
import type { CriterionRow } from "../core/goaldoc"

const alive = (pid: number): boolean => {
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

describe("cmd timeout kills the whole process group", () => {
  test("a background grandchild does not survive the timeout", () => {
    const dir = mkdtempSync(join(tmpdir(), "goal-kill-"))
    const pidFile = join(dir, "child.pid")
    const row = {
      id: "C1", criterion: "slow", type: "cmd", required: true,
      check: `sleep 30 & echo $! > ${pidFile}; wait [timeout 1s]`,
      cwd: dir, result: "UNKNOWN", revision: 0, attempts: 0, noProgress: 0, evidence: "-",
    } as unknown as CriterionRow
    const out = runCheck(row, { dir, repo: dir, planRoot: dir, revision: 1, now: new Date(), timeoutMs: 120_000, confirmations: [] })
    expect(out.result).toBe("FAIL")
    expect(out.output).toContain("timed out after 1s")
    expect(existsSync(pidFile)).toBe(true)
    const pid = Number(readFileSync(pidFile, "utf8").trim())
    Bun.sleepSync(200)
    expect(alive(pid)).toBe(false)
  })
})
