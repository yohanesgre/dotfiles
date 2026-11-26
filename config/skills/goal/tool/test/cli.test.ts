import { afterEach, beforeEach, describe, expect, test } from "bun:test"
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { spawnSync } from "node:child_process"
import { run, spawnVerifyDetached, type Deps, type SpawnVerifyArgs } from "../cli/app"
import { acquireLock } from "../core/lock"
import { getFm, parse, readCriteria, serialize, setFm, writeCriteria, type CriterionRow } from "../core/goaldoc"
import { createRingle } from "../core/ringle"
import { fakeDecide } from "./fake-decide"

let tmp: string
let root: string
let repo: string
let calls: string
let ringleBin: string
let out: string[]
let err: string[]
let spawned: SpawnVerifyArgs[]

function fakeRingle(script: string): void {
  writeFileSync(ringleBin, `#!/usr/bin/env bash\n${script}\n`)
  chmodSync(ringleBin, 0o755)
}
const OK = `echo "$@" >> "${"$CALLS"}"; cat "$(echo "$@" | sed -E 's/.*--file ([^ ]+).*/\\1/')" >> "$CALLS.body"; echo '{"path":"ideas/goal-1.md"}'`

function deps(env: Record<string, string> = {}): Deps {
  const e = { ...process.env, GOAL_PLAN_ROOT: root, RINGLE_BIN: ringleBin, CALLS: calls, GOAL_CMD_TIMEOUT_MS: "3000", ...env }
  return {
    decide: fakeDecide,
    ringle: createRingle(e),
    cwd: repo,
    env: e,
    out: (s) => out.push(s),
    err: (s) => err.push(s),
    now: () => new Date("2026-03-04T05:06:07.000Z"),
    host: "testhost",
    spawnVerify: (a) => void spawned.push(a),
  }
}
const goal = (args: string[], env?: Record<string, string>): number => run(args, deps(env))
const gfile = (slug = "demo"): string => join(root, "goals", slug, "goal.md")
const readDoc = (slug = "demo") => parse(readFileSync(gfile(slug), "utf8"))
const fmOf = (slug = "demo") => getFm(readDoc(slug))
const callLog = (): string => (existsSync(calls) ? readFileSync(calls, "utf8") : "")

const row = (id: string, type: string, check: string, over: Partial<CriterionRow> = {}): CriterionRow => ({
  id, criterion: `crit ${id}`, type, required: true, check, cwd: "", result: "UNKNOWN", revision: 0, attempts: 0, noProgress: 0, evidence: "", ...over,
})

/** Fill in intake + criteria on a freshly created goal (this is the agent's hand editing). */
function author(rows: CriterionRow[], slug = "demo", edit?: (d: ReturnType<typeof readDoc>) => void): void {
  const d = readDoc(slug)
  d.lines = d.lines.map((l) => (l.startsWith("Output:") ? "Output:       a doc with sections X and Y" : l))
  const at = d.lines.findIndex((l) => l.startsWith("## Outcomes and acceptance"))
  d.lines.splice(at + 1, 0, "", "- the thing works [user]")
  writeCriteria(d, rows)
  edit?.(d)
  writeFileSync(gfile(slug), serialize(d))
}

const git = (...a: string[]): string => {
  const r = spawnSync("git", ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", ...a], { encoding: "utf8" })
  if (r.status !== 0) throw new Error(`git ${a.join(" ")}: ${r.stderr}`)
  return r.stdout.trim()
}
/** The goal repo is a real git repo on main so cmd checks pass the checkout guard. */
function initRepo(): void {
  mkdirSync(repo)
  spawnSync("git", ["init", "-q", "-b", "main", repo])
  writeFileSync(join(repo, ".gitignore"), "ignored.txt\n")
  git("add", "-A")
  git("commit", "-q", "-m", "init")
}
const commitAll = (): string => {
  git("add", "-A")
  git("commit", "-q", "-m", "more")
  return git("rev-parse", "HEAD")
}

function toApproved(slug = "demo"): void {
  expect(goal(["event", slug, "ConfirmIntake", "--actor", "user"])).toBe(0)
  expect(goal(["event", slug, "StructureOk", "--actor", "tool"])).toBe(0)
  expect(goal(["event", slug, "Approve", "--actor", "user"])).toBe(0)
}
function toInProgress(slug = "demo"): void {
  toApproved(slug)
  expect(goal(["event", slug, "PlanOpened", "--actor", "tool"])).toBe(0)
}

beforeEach(() => {
  tmp = mkdtempSync(join(tmpdir(), "goal-test-"))
  root = join(tmp, "plans")
  repo = join(tmp, "repo")
  initRepo()
  spawned = []
  calls = join(tmp, "calls.log")
  ringleBin = join(tmp, "ringle")
  fakeRingle(OK)
  out = []
  err = []
  if (!ringleBin || !root) throw new Error("test needs GOAL_PLAN_ROOT and RINGLE_BIN set to temp paths")
  expect(goal(["new", "demo", "--intent", "make the thing", "--title", "Demo goal", "--project", "dotfiles"])).toBe(0)
})
afterEach(() => rmSync(tmp, { recursive: true, force: true }))

describe("new / list / status", () => {
  test("creates INTAKE r1 and refuses duplicates and bad slugs", () => {
    const fm = fmOf()
    expect(fm).toMatchObject({ goal: "demo", state: "INTAKE", revision: 1, ringle: "entry", ringle_enabled: true, repo, device: "testhost", ringle_stale: false })
    expect(fm.limits).toEqual({ maxAttempts: 3, noProgressLimit: 2 })
    expect(goal(["new", "demo", "--intent", "make the thing", "--title", "x", "--project", "p"])).toBe(1)
    expect(goal(["new", "Bad_Slug", "--intent", "make the thing", "--title", "x", "--project", "p"])).toBe(1)
    expect(goal(["new", "other", "--title", "x", "--project", "p"])).toBe(1)
    expect(readFileSync(join(root, "goals", "demo", "events.log"), "utf8")).toMatch(/\| New \| agent \| - -> INTAKE \| r1/)
  })
  test("--ringle full and --no-ringle", () => {
    expect(goal(["new", "big", "--intent", "make the thing", "--title", "B", "--project", "p", "--ringle", "full", "--no-ringle"])).toBe(0)
    expect(fmOf("big")).toMatchObject({ ringle: "full", ringle_enabled: false })
  })
  test("list and status, json", () => {
    out = []
    expect(goal(["list", "--json"])).toBe(0)
    expect(JSON.parse(out[0]!)).toEqual([{ slug: "demo", title: "Demo goal", state: "INTAKE", revision: 1, path: gfile() }])
    out = []
    expect(goal(["status", "demo", "--json"])).toBe(0)
    expect(JSON.parse(out[0]!)).toMatchObject({ slug: "demo", state: "INTAKE" })
  })
  test("refuses a plan root inside a git work tree", () => {
    const g = join(tmp, "gitroot")
    mkdirSync(g)
    spawnSync("git", ["init", "-q", g])
    expect(goal(["new", "x", "--intent", "make the thing", "--title", "t", "--project", "p"], { GOAL_PLAN_ROOT: join(g, "plans") })).toBe(1)
    expect(err.join("\n")).toContain("git work tree")
    expect(existsSync(join(g, "plans"))).toBe(false)
  })
})

describe("state machine wiring", () => {
  test("check lists problems then passes", () => {
    expect(goal(["check", "demo"])).toBe(1)
    expect(out.join("\n")).toContain("at least one required")
    author([row("C1", "cmd", "true")])
    out = []
    expect(goal(["check", "demo"])).toBe(0)
  })
  test("StructureOk refuses on a failing check and does not write state", () => {
    goal(["event", "demo", "ConfirmIntake", "--actor", "user"])
    expect(goal(["event", "demo", "StructureOk", "--actor", "tool"])).toBe(1)
    expect(fmOf().state).toBe("DESIGN")
  })
  test("deny writes nothing; actor rules from decide", () => {
    author([row("C1", "cmd", "true")])
    const before = readFileSync(gfile(), "utf8")
    expect(goal(["event", "demo", "ConfirmIntake", "--actor", "agent"])).toBe(1)
    expect(goal(["event", "demo", "Approve", "--actor", "user"])).toBe(1)
    expect(readFileSync(gfile(), "utf8")).toBe(before)
    expect(goal(["event", "demo", "Bogus", "--actor", "user"])).toBe(1)
    expect(goal(["event", "demo", "Drop", "--actor", "robot"])).toBe(1)
  })
  test("full path: events logged, state_checked stamped, revise bumps revision", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    const fm = fmOf()
    expect(fm.state).toBe("APPROVED")
    expect(fm.state_checked).toBe("2026-03-04T05:06:07.000Z r1")
    const log = readFileSync(join(root, "goals", "demo", "events.log"), "utf8").trim().split("\n")
    expect(log.slice(1)).toEqual([
      "2026-03-04T05:06:07.000Z | ConfirmIntake | user | INTAKE -> DESIGN | r1",
      "2026-03-04T05:06:07.000Z | StructureOk | tool | DESIGN -> REVIEW | r1",
      "2026-03-04T05:06:07.000Z | Approve | user | REVIEW -> APPROVED | r1",
    ])
    expect(goal(["event", "demo", "Revise", "--actor", "user"])).toBe(0)
    expect(fmOf()).toMatchObject({ state: "REVIEW", revision: 2 })
    expect(goal(["event", "demo", "Drop", "--actor", "user"])).toBe(0)
    expect(goal(["event", "demo", "Revise", "--actor", "user"])).toBe(1)
  })
})

describe("ringle effects", () => {
  test("entry created on first transition, updated with its path, body is minimal", () => {
    author([row("C1", "cmd", "true")])
    goal(["event", "demo", "ConfirmIntake", "--actor", "user"])
    expect(fmOf().ringle_entry).toBe("ideas/goal-1.md")
    goal(["event", "demo", "StructureOk", "--actor", "tool"])
    const lines = callLog().trim().split("\n")
    expect(lines).toHaveLength(2)
    expect(lines[0]).toContain("--type decision")
    expect(lines[0]).toContain("--project dotfiles")
    expect(lines[0]).not.toContain("--path")
    expect(lines[1]).toContain("--path ideas/goal-1.md")
    const body = readFileSync(calls + ".body", "utf8")
    expect(body).toContain("Goal: Demo goal   slug: demo   project: dotfiles")
    expect(body).toContain("Intent: make the thing")
    expect(body).toContain("Outcome: a doc with sections X and Y")
    expect(body).toContain("State: DESIGN   (updated 2026-03-04, revision 1)")
    expect(body).toContain(`Device: testhost   Local doc: ${gfile()}`)
    expect(body).not.toContain("C1")
    expect(body).not.toContain("| id |")
  })
  test("ringle_enabled false skips every call", () => {
    goal(["new", "work", "--intent", "make the thing", "--title", "W", "--project", "client", "--no-ringle"])
    author([row("C1", "cmd", "true")], "work")
    toApproved("work")
    expect(callLog()).toBe("")
    expect(fmOf("work").ringle_entry).toBeNull()
  })
  test("failure keeps local change, marks stale, next success retries and clears", () => {
    author([row("C1", "cmd", "true")])
    fakeRingle(`echo boom >&2; exit 3`)
    expect(goal(["event", "demo", "ConfirmIntake", "--actor", "user"])).toBe(0)
    expect(fmOf()).toMatchObject({ state: "DESIGN", ringle_stale: true, ringle_entry: null })
    expect(out.join("\n")).toContain("boom")
    fakeRingle(OK)
    expect(goal(["event", "demo", "StructureOk", "--actor", "tool"])).toBe(0)
    expect(fmOf()).toMatchObject({ state: "REVIEW", ringle_stale: false, ringle_entry: "ideas/goal-1.md" })
  })
  test("missing ringle binary is a soft failure", () => {
    author([row("C1", "cmd", "true")])
    expect(goal(["event", "demo", "ConfirmIntake", "--actor", "user"], { RINGLE_BIN: join(tmp, "nope") })).toBe(0)
    expect(fmOf().ringle_stale).toBe(true)
  })
  test("snapshot only on approval with ringle full; body has no evidence columns", () => {
    goal(["new", "big", "--intent", "make the thing", "--title", "Big", "--project", "p", "--ringle", "full"])
    author([row("C1", "cmd", "echo hi", { result: "PASS", revision: 1, evidence: "evidence/C1-r1-1.txt" })], "big")
    goal(["event", "big", "ConfirmIntake", "--actor", "user"])
    goal(["event", "big", "StructureOk", "--actor", "tool"])
    expect(callLog()).not.toContain("snapshot")
    goal(["event", "big", "Approve", "--actor", "user"])
    const snap = callLog().trim().split("\n").filter((l) => l.includes("snapshot"))
    expect(snap).toHaveLength(1)
    expect(snap[0]).toContain("Big (snapshot, revision 1)")
    expect(fmOf("big").ringle_snapshot).toBe("ideas/goal-1.md")
    const body = readFileSync(calls + ".body", "utf8")
    const snapBody = body.slice(body.lastIndexOf("## Intake"))
    expect(snapBody).toContain("| id | criterion | type | required | check | cwd |")
    expect(snapBody).not.toContain("evidence")
    expect(snapBody).not.toContain("no_progress")
    expect(body).not.toContain("goal: big")
  })
})

describe("frozen acceptance and help", () => {
  test("Approve stores hash, edits are flagged, verify refuses, Revise clears", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    const h = fmOf().acceptance_hash
    expect(typeof h).toBe("string")
    expect(goal(["check", "demo"])).toBe(0)
    const d = readDoc()
    const rows = readCriteria(d).rows
    rows[0]!.check = "false"
    writeCriteria(d, rows)
    writeFileSync(gfile(), serialize(d))
    out = []
    expect(goal(["check", "demo"])).toBe(1)
    expect(out.join("\n")).toContain("acceptance changed after approval: run event Revise first")
    goal(["event", "demo", "PlanOpened", "--actor", "tool"])
    expect(goal(["verify", "demo"])).toBe(1)
    expect(goal(["event", "demo", "Revise", "--actor", "user"])).toBe(0)
    expect(fmOf().acceptance_hash).toBeNull()
  })
  test("result columns do not change the hash", () => {
    author([row("C1", "cmd", "true")])
    toInProgress()
    expect(goal(["verify", "demo"])).toBe(0)
    expect(fmOf().state).toBe("SUCCEEDED")
  })
  test("help exits 0", () => {
    for (const a of [[], ["--help"], ["-h"]]) {
      out = []
      expect(goal(a)).toBe(0)
      expect(out.join("\n")).toContain("usage: goal")
    }
  })
})

describe("verify", () => {
  test("denied outside IN_PROGRESS", () => {
    author([row("C1", "cmd", "true")])
    expect(goal(["verify", "demo"])).toBe(1)
    expect(out.join("\n")).toContain("denied")
  })
  test("all required pass -> SUCCEEDED, evidence file, outcome section, OfferPropose", () => {
    author([row("C1", "cmd", "echo hello"), row("C2", "artifact", "out.txt :: ^he", { cwd: "" })])
    writeFileSync(join(repo, "out.txt"), "hello\n")
    commitAll()
    toInProgress()
    out = []
    expect(goal(["verify", "demo"])).toBe(0)
    expect(fmOf().state).toBe("SUCCEEDED")
    expect(out.join("\n")).toContain("ringle_propose")
    const ev = readdirSync(join(root, "goals", "demo", "evidence"))
    expect(ev.sort()).toEqual(["C1-r1-1.txt", "C2-r1-1.txt"])
    expect(readFileSync(join(root, "goals", "demo", "evidence", "C1-r1-1.txt"), "utf8")).toContain("hello")
    const text = readFileSync(gfile(), "utf8")
    expect(text).toContain("- verdict: SUCCEEDED (revision 1, 2026-03-04)")
    const rows = readCriteria(parse(text)).rows
    expect(rows.map((r) => [r.result, r.revision, r.evidence])).toEqual([
      ["PASS", 1, "evidence/C1-r1-1.txt"],
      ["PASS", 1, "evidence/C2-r1-1.txt"],
    ])
  })
  test("FAIL within budget -> finding, attempts counted, then FAILED at the limit", () => {
    author([row("C1", "cmd", "echo $RANDOM; exit 1")])
    toInProgress()
    expect(goal(["verify", "demo"])).toBe(0)
    expect(fmOf().state).toBe("IN_PROGRESS")
    expect(out.join("\n")).toContain("finding C1")
    expect(readFileSync(join(root, "goals", "demo", "findings.md"), "utf8")).toContain("C1")
    expect(readCriteria(readDoc()).rows[0]).toMatchObject({ result: "FAIL", attempts: 1, noProgress: 0 })
    goal(["verify", "demo"])
    goal(["verify", "demo"])
    expect(fmOf().state).toBe("FAILED")
    expect(readCriteria(readDoc()).rows[0]!.attempts).toBe(3)
    expect(readdirSync(join(root, "goals", "demo", "evidence"))).toHaveLength(3)
  })
  test("identical failing evidence counts no_progress and fails at the limit", () => {
    author([row("C1", "cmd", "echo same; exit 1")])
    setLimits({ maxAttempts: 10, noProgressLimit: 2 })
    toInProgress()
    goal(["verify", "demo"])
    expect(readCriteria(readDoc()).rows[0]!.noProgress).toBe(0)
    goal(["verify", "demo"])
    expect(readCriteria(readDoc()).rows[0]!.noProgress).toBe(1)
    expect(fmOf().state).toBe("IN_PROGRESS")
    goal(["verify", "demo"])
    expect(fmOf().state).toBe("FAILED")
  })
  test("open linked plan keeps IN_PROGRESS and runs no checks", () => {
    author([row("C1", "cmd", "exit 1"), row("C2", "plan", "p1")], "demo", (d) => {
      const at = d.lines.findIndex((l) => l === "## Links")
      d.lines.splice(at + 1, 2, "", "- plan: p1")
    })
    toInProgress()
    expect(goal(["verify", "demo"])).toBe(0)
    expect(fmOf().state).toBe("IN_PROGRESS")
    expect(out.join("\n")).toContain("still open")
    expect(existsSync(join(root, "goals", "demo", "evidence"))).toBe(false)
    expect(readCriteria(readDoc()).rows[0]!.attempts).toBe(0)
  })
  test("closed plan with DONE report passes the plan criterion", () => {
    mkdirSync(join(root, "p1"), { recursive: true })
    writeFileSync(join(root, "p1", "report.md"), "# Report: p1\nstate: DONE\n")
    author([row("C1", "plan", "p1")], "demo", (d) => {
      const at = d.lines.findIndex((l) => l === "## Links")
      d.lines.splice(at + 1, 2, "", "- plan: p1")
    })
    toInProgress()
    expect(goal(["verify", "demo"])).toBe(0)
    expect(fmOf().state).toBe("SUCCEEDED")
  })
  test("human criterion: UNKNOWN until confirmed for this revision", () => {
    author([row("C1", "human", "Does it feel right?")])
    toInProgress()
    goal(["verify", "demo"])
    expect(fmOf().state).toBe("IN_PROGRESS")
    expect(readCriteria(readDoc()).rows[0]!.result).toBe("UNKNOWN")
    expect(goal(["confirm", "demo", "C1", "pass", "--note", "looks good"])).toBe(0)
    goal(["verify", "demo"])
    expect(fmOf().state).toBe("SUCCEEDED")
    expect(readFileSync(join(root, "goals", "demo", "confirmations.log"), "utf8")).toContain('"note":"looks good"')
  })
  test("confirm rejects non-human criteria and unknown ids", () => {
    author([row("C1", "cmd", "true")])
    expect(goal(["confirm", "demo", "C1", "pass"])).toBe(1)
    expect(goal(["confirm", "demo", "C9", "pass"])).toBe(1)
  })
  test("cmd timeout is FAIL; missing cwd is UNKNOWN", () => {
    author([row("C1", "cmd", "sleep 5"), row("C2", "cmd", "true", { cwd: "/definitely/not/here", required: false })])
    toInProgress()
    goal(["verify", "demo"], { GOAL_CMD_TIMEOUT_MS: "300" })
    const rows = readCriteria(readDoc()).rows
    expect(rows[0]!.result).toBe("FAIL")
    expect(rows[1]!.result).toBe("UNKNOWN")
  })
  test("nothing is written into the repo", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    expect(readdirSync(repo).filter((f) => f !== ".git" && f !== ".gitignore")).toEqual([])
  })
})

function setLimits(l: { maxAttempts: number; noProgressLimit: number }): void {
  const d = readDoc()
  setFm(d, "limits", l)
  writeFileSync(gfile(), serialize(d))
}

// ---- locking, links, plan-open / plan-close, plan lookup, check rules -------

const goalDirOf = (slug = "demo"): string => join(root, "goals", slug)
const errText = (): string => err.join("\n")

function writeReport(name: string, body: string, where = join(root, name)): void {
  mkdirSync(where, { recursive: true })
  writeFileSync(join(where, "report.md"), body)
}

describe("locking", () => {
  test("a held lock blocks writers, readers still work, lock is removed after a write", () => {
    author([row("C1", "cmd", "true")])
    const l = acquireLock(goalDirOf())
    expect(goal(["event", "demo", "ConfirmIntake", "--actor", "user"], { GOAL_LOCK_WAIT_MS: "150" })).toBe(1)
    expect(errText()).toContain("locked")
    expect(fmOf().state).toBe("INTAKE")
    for (const a of [["link", "demo", "p1"], ["verify", "demo"], ["confirm", "demo", "C1", "pass"], ["plan-open", "demo", "p1"], ["plan-close", "demo", "p1"]]) {
      err = []
      expect(goal(a, { GOAL_LOCK_WAIT_MS: "100" })).not.toBe(0)
    }
    expect(goal(["status", "demo"])).toBe(0)
    l.release()
    expect(goal(["event", "demo", "ConfirmIntake", "--actor", "user"])).toBe(0)
    expect(existsSync(join(goalDirOf(), ".lock"))).toBe(false)
  })
  test("new takes the lock and leaves none behind; failed commands release it", () => {
    expect(existsSync(join(goalDirOf(), ".lock"))).toBe(false)
    expect(goal(["event", "demo", "Bogus", "--actor", "user"])).toBe(1)
    expect(existsSync(join(goalDirOf(), ".lock"))).toBe(false)
  })
  test("a command on a missing goal does not create its folder", () => {
    expect(goal(["event", "ghost", "Drop", "--actor", "user"])).toBe(1)
    expect(goal(["verify", "ghost"])).toBe(1)
    expect(existsSync(goalDirOf("ghost"))).toBe(false)
  })
})

describe("link", () => {
  test("replaces the _none_ placeholder, is idempotent, keeps other bullets", () => {
    expect(goal(["link", "demo", "alpha"])).toBe(0)
    expect(goal(["link", "demo", "alpha"])).toBe(0)
    expect(goal(["link", "demo", "beta-2"])).toBe(0)
    const links = readFileSync(gfile(), "utf8").split("## Links")[1]!.split("## Outcome")[0]!
    expect(links).not.toContain("_none_")
    expect(links.match(/- plan: alpha/g)).toHaveLength(1)
    expect(links).toContain("- plan: beta-2")
    expect(goal(["check", "demo"])).toBe(1) // unrelated problems only
    expect(out.join("\n")).not.toContain("Links")
  })
  test("--json reports whether it linked", () => {
    out = []
    goal(["link", "demo", "alpha", "--json"])
    expect(JSON.parse(out[0]!)).toMatchObject({ ok: true, plan: "alpha", linked: true })
    out = []
    goal(["link", "demo", "alpha", "--json"])
    expect(JSON.parse(out[0]!)).toMatchObject({ linked: false })
  })
  test("rejects bad and reserved plan names", () => {
    for (const bad of ["Alpha", "a_b", "a b", "goals", "archive", "../x"]) {
      expect(goal(["link", "demo", bad])).toBe(1)
    }
    expect(readFileSync(gfile(), "utf8")).toContain("_none_")
  })
})

describe("plan-open", () => {
  test("unknown goal and wrong state exit 3", () => {
    expect(goal(["plan-open", "ghost", "p1"])).toBe(3)
    expect(errText()).toContain("unknown goal")
    err = []
    expect(goal(["plan-open", "demo", "p1"])).toBe(3)
    expect(errText()).toContain("goal demo is INTAKE; plans need an APPROVED goal")
    expect(readFileSync(gfile(), "utf8")).toContain("_none_")
  })
  test("APPROVED -> IN_PROGRESS, links, logs the event, updates ringle; repeat is a no-op", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    const calls0 = callLog().trim().split("\n").length
    expect(goal(["plan-open", "demo", "p1"])).toBe(0)
    expect(fmOf().state).toBe("IN_PROGRESS")
    expect(readFileSync(gfile(), "utf8")).toContain("- plan: p1")
    expect(readFileSync(join(goalDirOf(), "events.log"), "utf8")).toMatch(/\| PlanOpened \| tool \| APPROVED -> IN_PROGRESS \| r1\n$/)
    expect(callLog().trim().split("\n").length).toBe(calls0 + 1)
    const log = readFileSync(join(goalDirOf(), "events.log"), "utf8")
    expect(goal(["plan-open", "demo", "p2"])).toBe(0)
    expect(readFileSync(join(goalDirOf(), "events.log"), "utf8")).toBe(log)
    expect(readFileSync(gfile(), "utf8")).toContain("- plan: p2")
    expect(goal(["plan-open", "demo", "p2"])).toBe(0)
    expect(readFileSync(gfile(), "utf8").match(/- plan: p2/g)).toHaveLength(1)
  })
  test("proposed ADRs warn on stderr but do not fail", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    mkdirSync(join(goalDirOf(), "adr"))
    writeFileSync(join(goalDirOf(), "adr", "0001-a.md"), "---\nstatus: Proposed\n---\n# a\n")
    writeFileSync(join(goalDirOf(), "adr", "0002-b.md"), "# b\n\nstatus: accepted\n")
    writeFileSync(join(goalDirOf(), "adr", "0003-c.md"), "# c\nstatus: proposed\n")
    expect(goal(["plan-open", "demo", "p1"])).toBe(0)
    expect(errText()).toContain("0001-a.md, 0003-c.md")
    expect(errText()).not.toContain("0002-b.md")
  })
  test("--json", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    out = []
    expect(goal(["plan-open", "demo", "p1", "--json"])).toBe(0)
    expect(JSON.parse(out[0]!)).toMatchObject({ ok: true, goal: "demo", plan: "p1", linked: true, from: "APPROVED", state: "IN_PROGRESS" })
  })
  test("refuses in REVIEW", () => {
    author([row("C1", "cmd", "true")])
    toApproved()
    goal(["event", "demo", "Revise", "--actor", "user"])
    expect(goal(["plan-open", "demo", "p1"])).toBe(3)
    expect(errText()).toContain("is REVIEW")
  })
})

describe("plan-close", () => {
  const open = (...plans: string[]): void => {
    author([row("C1", "cmd", "true")])
    toApproved()
    for (const p of plans) expect(goal(["plan-open", "demo", p])).toBe(0)
  }
  test("unknown goal, unlinked plan and unclosed report exit 3", () => {
    expect(goal(["plan-close", "ghost", "p1"])).toBe(3)
    open("p1")
    err = []
    expect(goal(["plan-close", "demo", "zzz"])).toBe(3)
    expect(errText()).toContain("not linked")
    err = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(3) // plan folder missing
    expect(errText()).toContain("plan p1 missing")
    writeReport("p1", "# r\nno result here\n")
    err = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(3)
    expect(errText()).toContain("no \"state: DONE|FAILED\" line")
    expect(spawned).toEqual([])
  })
  test("DONE needs a merged sha that is an ancestor of the default branch", () => {
    open("p1")
    writeReport("p1", "state: DONE\n")
    expect(goal(["plan-close", "demo", "p1"])).toBe(3)
    expect(errText()).toContain("plan p1 is DONE but not merged into main")
    git("checkout", "-q", "-b", "feature")
    writeFileSync(join(repo, "f.txt"), "f")
    const featureSha = commitAll()
    git("checkout", "-q", "main")
    writeReport("p1", `state: DONE\nmerged: ${featureSha}\n`)
    err = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(3)
    expect(errText()).toContain("not merged into main")
    writeReport("p1", "state: DONE\nmerged: deadbeefdeadbeef\n")
    expect(goal(["plan-close", "demo", "p1"])).toBe(3)
    git("merge", "-q", "--ff-only", "feature")
    writeReport("p1", `state: DONE\nmerged: ${featureSha}\n`)
    out = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(0)
    expect(spawned).toHaveLength(1)
  })
  test("waits while other linked plans are open, then starts verify detached after releasing the lock", () => {
    open("p1", "p2", "p3")
    const sha = git("rev-parse", "HEAD")
    writeReport("p1", `state: DONE\nmerged: ${sha}\n`)
    writeReport("p2", "state: FAILED\n")
    mkdirSync(join(root, "p3"))
    out = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(0)
    expect(out.join("\n")).toBe("waiting on: p3")
    expect(spawned).toEqual([])
    writeReport("p3", `state: DONE\nmerged: ${sha}\n`)
    out = []
    expect(goal(["plan-close", "demo", "p3"])).toBe(0)
    expect(spawned).toHaveLength(1)
    expect(spawned[0]).toMatchObject({ goal: "demo", logFile: join(goalDirOf(), "verify.log"), cwd: repo })
    expect(spawned[0]!.env.GOAL_PLAN_ROOT).toBe(root)
    expect(out.join("\n")).toBe(`verify started (log: ${join(goalDirOf(), "verify.log")})`)
    expect(existsSync(join(goalDirOf(), ".lock"))).toBe(false)
  })
  test("a missing linked plan counts as still open", () => {
    open("p1", "p2")
    writeReport("p1", "state: FAILED\n")
    out = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(0)
    expect(out.join("\n")).toBe("waiting on: p2 (missing)")
  })
  test("goal sent back to REVIEW: warn, exit 0, no verify", () => {
    open("p1")
    goal(["event", "demo", "Revise", "--actor", "user"])
    writeReport("p1", "state: FAILED\n")
    err = []
    expect(goal(["plan-close", "demo", "p1"])).toBe(0)
    expect(errText()).toContain("plan worked against an old revision")
    expect(spawned).toEqual([])
  })
  test("--json", () => {
    open("p1")
    writeReport("p1", "state: FAILED\n")
    out = []
    expect(goal(["plan-close", "demo", "p1", "--json"])).toBe(0)
    expect(JSON.parse(out[0]!)).toMatchObject({ ok: true, verifyStarted: true })
  })
  test("real detached verify runs the verdict in the background", async () => {
    open("p1")
    writeReport("p1", "state: FAILED\n")
    const base = deps()
    const real: Deps = { ...base, decide: base.decide, spawnVerify: spawnVerifyDetached }
    // the child uses the real proven decide; FAILED plan + passing cmd check -> plan criterion absent, cmd passes
    expect(run(["plan-close", "demo", "p1"], real)).toBe(0)
    const logF = join(goalDirOf(), "verify.log")
    for (let i = 0; i < 100 && fmOf().state === "IN_PROGRESS"; i++) await Bun.sleep(100)
    expect(fmOf().state).toBe("SUCCEEDED")
    expect(existsSync(logF)).toBe(true)
  })
})

describe("plan lookup and strict report", () => {
  const withPlan = (plan: string, id = "C2"): void => {
    author([row("C1", "cmd", "true"), row(id, "plan", plan)])
    toInProgress()
    goal(["link", "demo", plan])
  }
  test("archive: the newest YYYY-MM-DD-<name> report is used; near names and history are not", () => {
    mkdirSync(join(root, "history"), { recursive: true })
    writeReport("p1", "state: FAILED\n", join(root, "archive", "2026-01-01-p1"))
    writeReport("p1", "state: DONE\n", join(root, "archive", "2026-02-01-p1"))
    writeReport("p1", "state: FAILED\n", join(root, "archive", "2026-03-01-xp1"))
    writeReport("p1", "state: FAILED\n", join(root, "history", "p1"))
    withPlan("p1")
    expect(goal(["verify", "demo"])).toBe(0)
    expect(fmOf().state).toBe("SUCCEEDED")
  })
  test("a live folder wins over the archive", () => {
    writeReport("p1", "state: FAILED\n", join(root, "archive", "2026-02-01-p1"))
    writeReport("p1", "state: DONE\n")
    withPlan("p1")
    goal(["verify", "demo"])
    expect(readCriteria(readDoc()).rows[1]!.result).toBe("PASS")
  })
  test("a plan with no folder is missing: not closed, shown in verify and status, never passing", () => {
    withPlan("ghostplan")
    out = []
    expect(goal(["verify", "demo"])).toBe(0)
    expect(out.join("\n")).toContain("ghostplan (missing)")
    expect(fmOf().state).toBe("IN_PROGRESS")
    expect(existsSync(join(goalDirOf(), "evidence"))).toBe(false)
    out = []
    goal(["status", "demo"])
    expect(out.join("\n")).toContain("ghostplan (missing)")
    out = []
    goal(["status", "demo", "--json"])
    expect(JSON.parse(out[0]!).plans[0]).toMatchObject({ name: "ghostplan", missing: true, closed: false })
  })
  test("only an exact single `state: DONE|FAILED` line counts", () => {
    const cases: [string, string, string][] = [
      ["loose DONE word", "# r\nresult: DONE\nall DONE\n", "no"],
      ["result failed text", "state: DONE\nresult: failed (flaky)\n", "yes"],
      ["two result lines", "state: DONE\nstate: FAILED\n", "no"],
      ["indented", "  state: DONE\n", "no"],
      ["trailing junk", "state: DONE now\n", "no"],
      ["clean", "# r\nstate: DONE   \nresult: free text\n", "yes"],
    ]
    for (const [name, body, want] of cases) {
      rmSync(join(root, "p1"), { recursive: true, force: true })
      writeReport("p1", body)
      const st = require("../core/verify").planStatus(root, "p1")
      expect([name, st.closed && st.done ? "yes" : "no"]).toEqual([name, want])
    }
  })
  test("FAILED report closes the plan but fails the plan criterion", () => {
    writeReport("p1", "state: FAILED\n")
    withPlan("p1")
    goal(["verify", "demo"])
    expect(readCriteria(readDoc()).rows[1]).toMatchObject({ result: "FAIL", attempts: 1 })
  })
  test("an unclosed report note is surfaced", () => {
    writeReport("p1", "state: DONE\nstate: DONE\n")
    withPlan("p1")
    out = []
    goal(["verify", "demo"])
    expect(out.join("\n")).toContain('2 "state:" result lines')
  })
})

describe("cmd check rules", () => {
  const rowsAfter = () => readCriteria(readDoc()).rows
  test("exit codes: 75/126/127/signal are UNKNOWN with no attempt; others FAIL", () => {
    author([
      row("C1", "cmd", "exit 75", { required: false }),
      row("C2", "cmd", "exit 126", { required: false }),
      row("C3", "cmd", "nosuchcommandxyz", { required: false }),
      row("C4", "cmd", "kill -9 $$", { required: false }),
      row("C5", "cmd", "exit 2", { required: false }),
      row("C6", "cmd", "true", { required: false }),
      row("C7", "cmd", "exit 3"),
    ])
    toInProgress()
    goal(["verify", "demo"])
    goal(["verify", "demo"])
    const r = rowsAfter()
    expect(r.map((x) => x.result)).toEqual(["UNKNOWN", "UNKNOWN", "UNKNOWN", "UNKNOWN", "FAIL", "PASS", "FAIL"])
    expect(r.map((x) => [x.attempts, x.noProgress])).toEqual([[0, 0], [0, 0], [0, 0], [0, 0], [2, 1], [0, 0], [2, 1]])
  })
  test("UNKNOWN never reaches the attempt or no-progress limit", () => {
    author([row("C1", "cmd", "exit 75")])
    setLimits({ maxAttempts: 1, noProgressLimit: 1 })
    toInProgress()
    for (let i = 0; i < 4; i++) goal(["verify", "demo"])
    expect(fmOf().state).toBe("IN_PROGRESS")
    expect(rowsAfter()[0]).toMatchObject({ result: "UNKNOWN", attempts: 0, noProgress: 0 })
  })
  test("timeout suffix: stripped before running, FAIL with reason, default only from the env override", () => {
    author([row("C1", "cmd", "sleep 5 [timeout 1s]", { required: false }), row("C2", "cmd", "echo ran [timeout 5s]")])
    toInProgress()
    goal(["verify", "demo"], { GOAL_CMD_TIMEOUT_MS: "60000" })
    const r = rowsAfter()
    expect(r[0]!.result).toBe("FAIL")
    expect(readFileSync(join(goalDirOf(), r[0]!.evidence), "utf8")).toContain("timed out after 1s")
    expect(r[1]!.result).toBe("PASS")
    const ev = readFileSync(join(goalDirOf(), r[1]!.evidence), "utf8")
    expect(ev).toContain("ran")
    expect(ev).not.toContain("timeout 5s")
  })
  test("env default timeout reports its own length", () => {
    author([row("C1", "cmd", "sleep 5")])
    toInProgress()
    goal(["verify", "demo"], { GOAL_CMD_TIMEOUT_MS: "300" })
    expect(readFileSync(join(goalDirOf(), rowsAfter()[0]!.evidence), "utf8")).toContain("timed out after 300ms")
  })
  test("goal check rejects bad timeouts; suffix is covered by the acceptance hash", () => {
    for (const bad of ["x [timeout 61m]", "x [timeout soon]", "x [timeout 0m]"]) {
      author([row("C1", "cmd", bad)])
      out = []
      expect(goal(["check", "demo"])).toBe(1)
      expect(out.join("\n")).toMatch(/timeout/)
    }
    author([row("C1", "cmd", "true [timeout 60m]")])
    expect(goal(["check", "demo"])).toBe(0)
    toApproved()
    const d = readDoc()
    const rows = readCriteria(d).rows
    rows[0]!.check = "true [timeout 59m]"
    writeCriteria(d, rows)
    writeFileSync(gfile(), serialize(d))
    out = []
    expect(goal(["check", "demo"])).toBe(1)
    expect(out.join("\n")).toContain("acceptance changed after approval")
  })
  test("checkout guard: dirty tree or other branch makes in-repo cmd checks UNKNOWN; outside cwd still runs", () => {
    const outside = join(tmp, "outside")
    mkdirSync(outside)
    author([row("C1", "cmd", "true"), row("C2", "cmd", "true", { cwd: "src", required: false }), row("C3", "cmd", "true", { cwd: outside, required: false })])
    mkdirSync(join(repo, "src"))
    writeFileSync(join(repo, "src", ".keep"), "")
    commitAll()
    toInProgress()
    writeFileSync(join(repo, "dirty.txt"), "x")
    goal(["verify", "demo"])
    let r = rowsAfter()
    expect(r.map((x) => x.result)).toEqual(["UNKNOWN", "UNKNOWN", "PASS"])
    expect(readFileSync(join(goalDirOf(), r[0]!.evidence), "utf8")).toContain("checkout not on main or dirty")
    rmSync(join(repo, "dirty.txt"))
    git("checkout", "-q", "-b", "side")
    goal(["verify", "demo"])
    expect(rowsAfter()[0]!.result).toBe("UNKNOWN")
    git("checkout", "-q", "main")
    goal(["verify", "demo"])
    expect(fmOf().state).toBe("SUCCEEDED")
  })
  test("git-ignored files do not make the checkout dirty; evidence header holds HEAD", () => {
    author([row("C1", "cmd", "echo hi")])
    toInProgress()
    writeFileSync(join(repo, "ignored.txt"), "x")
    goal(["verify", "demo"])
    const ev = readFileSync(join(goalDirOf(), rowsAfter()[0]!.evidence), "utf8")
    expect(ev.startsWith(`repo-head: ${git("rev-parse", "HEAD")}\n`)).toBe(true)
    expect(ev).toContain("exit 0\nhi")
  })
  test("a repo that is not a git checkout makes in-repo cmd checks UNKNOWN", () => {
    rmSync(join(repo, ".git"), { recursive: true })
    author([row("C1", "cmd", "true")])
    toInProgress()
    goal(["verify", "demo"])
    expect(rowsAfter()[0]!.result).toBe("UNKNOWN")
  })
})
