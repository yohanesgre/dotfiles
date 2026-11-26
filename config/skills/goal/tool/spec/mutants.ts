// Mutation check for the Bend spec: each mutant breaks fsm.bend in one place,
// and `bend PROOF.bend` must then fail at the law (or the lemma under it) that
// the mutant violates.
//
// Run: bun run mutants   (from the tool directory)
//
// Each mutant is a single string replacement on a fresh copy of spec/, so a
// mutant cannot drift from the real code: if its `find` text is gone or
// ambiguous, the run fails and the mutant must be rewritten. The script exits
// non-zero if any mutant survives, is stale, or is caught somewhere else than
// expected.

import { mkdtempSync, cpSync, readFileSync, writeFileSync, rmSync } from "node:fs"
import { tmpdir, homedir } from "node:os"
import { join } from "node:path"

type Mutant = {
  name: string
  why: string
  file: "fsm.bend" | "PROOF.bend"
  find: string
  replace: string
  // The defs `bend` may report as the first failure. It reports the first def
  // in file order that does not check, which may be a lemma under the law.
  caughtBy: string[]
}

const MUTANTS: Mutant[] = [
  {
    name: "agent-confirms-intake",
    why: "anyone may confirm the intake block",
    file: "fsm.bend",
    find: "only_user(a, go(rg, Design{}, rev, []))",
    replace: "go(rg, Design{}, rev, [])",
    caughtBy: ["Laws.confirm_is_user"],
  },
  {
    name: "agent-approves",
    why: "the agent passes the user-only gate on Approve",
    file: "fsm.bend",
    find: "only_user(a, go(rg, Approved{}, rev, []))",
    replace: "agent_or_tool(a, go(rg, Approved{}, rev, []))",
    caughtBy: ["Laws.approve_is_user"],
  },
  {
    name: "tool-drops-intake",
    why: "anyone may drop a goal in INTAKE",
    file: "fsm.bend",
    find: "go(rg, Intake{}, rev, [])\n            case Drop{}:\n              only_user(a, go(rg, Dropped{}, rev, []))",
    replace: "go(rg, Intake{}, rev, [])\n            case Drop{}:\n              go(rg, Dropped{}, rev, [])",
    caughtBy: ["Laws.drop_is_user"],
  },
  {
    name: "user-verifies",
    why: "the user may run Verify",
    file: "fsm.bend",
    find: "only_tool(a, verify(",
    replace: "only_user(a, verify(",
    caughtBy: ["Laws.verify_is_tool", "Laws.closure"],
  },
  {
    name: "user-opens-plan",
    why: "any actor may open a plan from APPROVED",
    file: "fsm.bend",
    find: "only_tool(a, go(rg, InProgress{}, rev, []))\n            case Drop{}:\n              only_user(a, go(rg, Dropped{}, rev, []))\n            case _:\n              Deny{NoEdge{}}\n        case InProgress{}:",
    replace: "go(rg, InProgress{}, rev, [])\n            case Drop{}:\n              only_user(a, go(rg, Dropped{}, rev, []))\n            case _:\n              Deny{NoEdge{}}\n        case InProgress{}:",
    caughtBy: ["Laws.plan_opened_is_tool"],
  },
  {
    name: "user-checks-structure",
    why: "the user may pass the structure check",
    file: "fsm.bend",
    find: "agent_or_tool(a, go(rg, Review{}, rev, []))",
    replace: "go(rg, Review{}, rev, [])",
    caughtBy: ["Laws.structure_ok_not_user"],
  },
  {
    name: "dropped-revives",
    why: "a dropped goal can leave DROPPED",
    file: "fsm.bend",
    find: "        case Dropped{}:\n          Deny{Terminal{}}",
    replace: "        case Dropped{}:\n          only_user(a, go(rg, Intake{}, rev, []))",
    caughtBy: ["Laws.final_is_terminal", "Laws.closure"],
  },
  {
    name: "failed-noedge",
    why: "a final state denies with NoEdge, not Terminal",
    file: "fsm.bend",
    find: "        case Failed{}:\n          Deny{Terminal{}}",
    replace: "        case Failed{}:\n          Deny{NoEdge{}}",
    caughtBy: ["Laws.final_is_terminal"],
  },
  {
    name: "intake-skips-design",
    why: "ConfirmIntake lands on REVIEW, not DESIGN",
    file: "fsm.bend",
    find: "only_user(a, go(rg, Design{}, rev, []))",
    replace: "only_user(a, go(rg, Review{}, rev, []))",
    caughtBy: ["Laws.closure"],
  },
  {
    name: "revise-in-intake",
    why: "Revise is allowed in INTAKE",
    file: "fsm.bend",
    find: "        case Intake{}:\n          match e:\n            case ConfirmIntake{}:",
    replace: "        case Intake{}:\n          match e:\n            case Revise{}:\n              go(rg, Design{}, rev, [])\n            case ConfirmIntake{}:",
    caughtBy: ["Laws.closure"],
  },
  {
    name: "edit-after-approval",
    why: "acceptance can be edited in APPROVED",
    file: "fsm.bend",
    find: "        case Approved{}:\n          match e:\n            case Revise{}:",
    replace: "        case Approved{}:\n          match e:\n            case EditCriteria{}:\n              go(rg, Approved{}, rev, [])\n            case Revise{}:",
    caughtBy: ["Laws.edit_only_before_approval", "Laws.closure"],
  },
  {
    name: "edit-in-progress",
    why: "acceptance can be edited in IN_PROGRESS",
    file: "fsm.bend",
    find: "        case InProgress{}:\n          match e:\n            case Revise{}:",
    replace: "        case InProgress{}:\n          match e:\n            case EditCriteria{}:\n              go(rg, InProgress{}, rev, [])\n            case Revise{}:",
    caughtBy: ["Laws.edit_only_before_approval", "Laws.closure"],
  },
  {
    name: "revise-keeps-revision",
    why: "Revise from APPROVED does not bump the revision",
    file: "fsm.bend",
    find: "        case Approved{}:\n          match e:\n            case Revise{}:\n              go(rg, Review{}, 1n+rev, [])",
    replace: "        case Approved{}:\n          match e:\n            case Revise{}:\n              go(rg, Review{}, rev, [])",
    caughtBy: ["Laws.revision_moves_only_on_revise", "Laws.revise_approved", "Laws.revision_never_decreases"],
  },
  {
    name: "revise-in-progress-keeps-revision",
    why: "Revise from IN_PROGRESS does not bump the revision",
    file: "fsm.bend",
    find: "        case InProgress{}:\n          match e:\n            case Revise{}:\n              go(rg, Review{}, 1n+rev, [])",
    replace: "        case InProgress{}:\n          match e:\n            case Revise{}:\n              go(rg, Review{}, rev, [])",
    caughtBy: ["Laws.revision_moves_only_on_revise", "Laws.revise_in_progress", "Laws.revision_never_decreases"],
  },
  {
    name: "design-revise-bumps",
    why: "Revise from DESIGN bumps the revision",
    file: "fsm.bend",
    find: "            case Revise{}:\n              go(rg, Design{}, rev, [])\n            case EditCriteria{}:\n              go(rg, Design{}, rev, [])",
    replace: "            case Revise{}:\n              go(rg, Design{}, 1n+rev, [])\n            case EditCriteria{}:\n              go(rg, Design{}, rev, [])",
    caughtBy: ["Laws.revision_moves_only_on_revise", "Laws.revision_never_decreases"],
  },
  {
    name: "revise-lands-design",
    why: "Revise from APPROVED lands on DESIGN",
    file: "fsm.bend",
    find: "        case Approved{}:\n          match e:\n            case Revise{}:\n              go(rg, Review{}, 1n+rev, [])",
    replace: "        case Approved{}:\n          match e:\n            case Revise{}:\n              go(rg, Design{}, 1n+rev, [])",
    caughtBy: ["Laws.bump_goes_to_review", "Laws.closure", "Laws.revise_approved"],
  },
  {
    name: "approve-skips-to-progress",
    why: "Approve lands on IN_PROGRESS",
    file: "fsm.bend",
    find: "only_user(a, go(rg, Approved{}, rev, []))",
    replace: "only_user(a, go(rg, InProgress{}, rev, []))",
    caughtBy: ["Laws.closure"],
  },
  {
    name: "no-snapshot",
    why: "entering APPROVED with ringle full writes no snapshot",
    file: "fsm.bend",
    find: "WriteSnapshot{} <> tail",
    replace: "tail",
    caughtBy: ["Laws.snapshot_iff"],
  },
  {
    name: "snapshot-in-entry-mode",
    why: "entering APPROVED with ringle entry also writes a snapshot",
    file: "fsm.bend",
    find: "    case Entry{}:\n      tail\n    case Full{}:",
    replace: "    case Entry{}:\n      WriteSnapshot{} <> tail\n    case Full{}:",
    caughtBy: ["Laws.snapshot_iff", "vl_snapshot"],
  },
  {
    name: "snapshot-on-drop",
    why: "entering DROPPED with ringle full writes a snapshot",
    file: "fsm.bend",
    find: "        case Dropped{}:\n          tail",
    replace: "        case Dropped{}:\n          WriteSnapshot{} <> tail",
    caughtBy: ["Laws.snapshot_iff"],
  },
  {
    name: "no-update-entry",
    why: "an allowed transition does not refresh the entry",
    file: "fsm.bend",
    find: "Allow{Goal{to, rev, rg}, UpdateEntry{} <> with_snapshot(rg, to, tail)}",
    replace: "Allow{Goal{to, rev, rg}, with_snapshot(rg, to, tail)}",
    caughtBy: ["Laws.update_entry_first", "vl_update"],
  },
  {
    name: "update-entry-after-snapshot",
    why: "WriteSnapshot comes before UpdateEntry",
    file: "fsm.bend",
    find: "Allow{Goal{to, rev, rg}, UpdateEntry{} <> with_snapshot(rg, to, tail)}",
    replace: "Allow{Goal{to, rev, rg}, with_snapshot(rg, to, UpdateEntry{} <> tail)}",
    caughtBy: ["Laws.update_entry_first", "vl_update"],
  },
  {
    name: "no-offer-on-failure",
    why: "FAILED does not offer to propose",
    file: "fsm.bend",
    find: "go(rg, Failed{}, rev, OfferPropose{} <> [])",
    replace: "go(rg, Failed{}, rev, [])",
    caughtBy: ["Laws.offer_iff", "vl_offer"],
  },
  {
    name: "no-offer-on-success",
    why: "SUCCEEDED does not offer to propose",
    file: "fsm.bend",
    find: "go(rg, Succeeded{}, rev, OfferPropose{} <> [])",
    replace: "go(rg, Succeeded{}, rev, [])",
    caughtBy: ["Laws.offer_iff", "vl_offer"],
  },
  {
    name: "offer-on-retry",
    why: "a goal that stays IN_PROGRESS offers to propose",
    file: "fsm.bend",
    find: "go(rg, InProgress{}, rev, fs)",
    replace: "go(rg, InProgress{}, rev, OfferPropose{} <> fs)",
    caughtBy: ["Laws.offer_iff", "vl_offer"],
  },
  {
    name: "offer-on-drop",
    why: "DROPPED offers to propose",
    file: "fsm.bend",
    find: "only_user(a, go(rg, Dropped{}, rev, []))\n            case _:\n              Deny{NoEdge{}}\n        case Design{}:",
    replace: "only_user(a, go(rg, Dropped{}, rev, OfferPropose{} <> []))\n            case _:\n              Deny{NoEdge{}}\n        case Design{}:",
    caughtBy: ["Laws.offer_iff"],
  },
  {
    name: "succeed-without-required",
    why: "a goal with no required criterion can succeed",
    file: "fsm.bend",
    find: "    case False{}:\n      NoReq{}",
    replace: "    case False{}:\n      ToSucceeded{}",
    caughtBy: ["Laws.succeeds_has_required", "fl_succ_has_req"],
  },
  {
    name: "succeed-with-open-plan",
    why: "a goal succeeds while a linked plan is open",
    file: "fsm.bend",
    find: "                case True{}:\n                  Waiting{}",
    replace: "                case True{}:\n                  ToSucceeded{}",
    caughtBy: ["Laws.succeeds_no_open_plan", "fl_succ_has_req"],
  },
  {
    name: "succeed-ignoring-unrecoverable",
    why: "an unrecoverable plan no longer stops the verdict",
    file: "fsm.bend",
    find: "Bool.or(pu, be), exhausted",
    replace: "be, exhausted",
    caughtBy: ["Laws.succeeds_no_unrecoverable", "Laws.closure"],
  },
  {
    name: "succeed-ignoring-budget",
    why: "an exhausted budget no longer stops the verdict",
    file: "fsm.bend",
    find: "Bool.or(pu, be), exhausted",
    replace: "pu, exhausted",
    caughtBy: ["Laws.succeeds_in_budget", "Laws.closure"],
  },
  {
    name: "stale-revision-passes",
    why: "a PASS checked on an older revision still counts",
    file: "fsm.bend",
    find: "Bool.and(result_is_pass(result), Nat.is_eq(checked, rev))",
    replace: "Bool.and(result_is_pass(result), True{})",
    caughtBy: ["all_pass_is_req_pass", "Laws.succeeds_all_pass"],
  },
  {
    name: "unknown-is-pass",
    why: "UNKNOWN counts as PASS",
    file: "fsm.bend",
    find: "    case RFail{}:\n      False{}\n    case RUnknown{}:\n      False{}\n\ndef result_is_fail",
    replace: "    case RFail{}:\n      False{}\n    case RUnknown{}:\n      True{}\n\ndef result_is_fail",
    caughtBy: ["pass_of", "all_pass_is_req_pass", "Laws.succeeds_all_pass"],
  },
  {
    name: "fail-is-pass",
    why: "FAIL counts as PASS",
    file: "fsm.bend",
    find: "    case RFail{}:\n      False{}\n    case RUnknown{}:\n      False{}\n\ndef result_is_fail",
    replace: "    case RFail{}:\n      True{}\n    case RUnknown{}:\n      False{}\n\ndef result_is_fail",
    caughtBy: ["pass_of", "all_pass_is_req_pass", "Laws.succeeds_all_pass"],
  },
  {
    name: "optional-must-pass",
    why: "an optional criterion must pass too",
    file: "fsm.bend",
    find: "Bool.or(Bool.not(required), Bool.and(result_is_pass(result)",
    replace: "Bool.or(False{}, Bool.and(result_is_pass(result)",
    caughtBy: ["all_pass_is_req_pass", "Laws.optional_is_inert", "opt_all_pass"],
  },
  {
    name: "optional-counts-as-required",
    why: "an optional criterion can be the required one",
    file: "fsm.bend",
    find: "          Bool.or(required, has_required(rest))",
    replace: "          Bool.or(True{}, has_required(rest))",
    caughtBy: ["has_required_is_has_req", "Laws.succeeds_has_required", "Laws.optional_is_inert", "opt_has_required"],
  },
  {
    name: "optional-fail-gets-finding",
    why: "an optional FAIL gets a Finding",
    file: "fsm.bend",
    find: "finding_if(Bool.and(required, result_is_fail(result)), id, findings(rest))",
    replace: "finding_if(result_is_fail(result), id, findings(rest))",
    caughtBy: ["opt_findings", "Laws.optional_is_inert", "findings_no_snapshot"],
  },
  {
    name: "optional-exhausts",
    why: "an optional FAIL past its attempts fails the goal",
    file: "fsm.bend",
    find: "Bool.or(Bool.and(required, Bool.and(result_is_fail(result)",
    replace: "Bool.or(Bool.and(True{}, Bool.and(result_is_fail(result)",
    caughtBy: ["exhausted_is_req_exhausted", "opt_exhausted", "Laws.optional_is_inert", "Laws.fails_only_on_limit"],
  },
  {
    name: "fail-while-plans-open",
    why: "an open plan fails the goal with no limit hit",
    file: "fsm.bend",
    find: "                case True{}:\n                  Waiting{}",
    replace: "                case True{}:\n                  ToFailed{}",
    caughtBy: ["Laws.fails_only_on_limit", "fl_fail_limit"],
  },
  {
    name: "fail-on-first-miss",
    why: "any failed check fails the goal at once",
    file: "fsm.bend",
    find: "                    case False{}:\n                      Retry{}",
    replace: "                    case False{}:\n                      ToFailed{}",
    caughtBy: ["Laws.fails_only_on_limit", "fl_fail_limit"],
  },
  {
    name: "attempts-off-by-one",
    why: "the attempts limit is checked against limit + 1",
    file: "fsm.bend",
    find: "Bool.or(Nat.is_ge(attempts, ma), Nat.is_ge(noProgress, nl))",
    replace: "Bool.or(Nat.is_ge(attempts, 1n+ma), Nat.is_ge(noProgress, nl))",
    caughtBy: ["exhausted_is_req_exhausted", "opt_exhausted", "Laws.fails_only_on_limit"],
  },
  {
    name: "no-progress-ignored",
    why: "no-progress never counts against a criterion",
    file: "fsm.bend",
    find: "Bool.or(Nat.is_ge(attempts, ma), Nat.is_ge(noProgress, nl))",
    replace: "Nat.is_ge(attempts, ma)",
    caughtBy: ["exhausted_is_req_exhausted", "opt_exhausted", "Laws.fails_only_on_limit"],
  },
  {
    name: "unknown-is-fail",
    why: "an UNKNOWN criterion counts as a failure for the limits",
    file: "fsm.bend",
    find: "def result_is_fail(r: Check) -> Bool:\n  match r:\n    case RPass{}:\n      False{}\n    case RFail{}:\n      True{}\n    case RUnknown{}:\n      False{}",
    replace: "def result_is_fail(r: Check) -> Bool:\n  match r:\n    case RPass{}:\n      False{}\n    case RFail{}:\n      True{}\n    case RUnknown{}:\n      True{}",
    caughtBy: ["exhausted_is_req_exhausted", "findings_no_snapshot", "opt_exhausted", "Laws.fails_only_on_limit"],
  },
  {
    name: "open-law",
    why: "a law is left without a proof",
    file: "PROOF.bend",
    find: "def Laws.revise_in_progress(rev, rg, a):\n  match rg:\n    case M.Entry{}:\n      {==}\n    case M.Full{}:\n      {==}\n",
    replace: "",
    caughtBy: ["TODO found", "TODOs found"],
  },
  {
    name: "no-law-import",
    why: "PROOF.bend proves things without importing LAWS.bend",
    file: "PROOF.bend",
    find: "import ./LAWS.bend as Laws\n",
    replace: "",
    caughtBy: ["no law named"],
  },
]

const SPEC = import.meta.dir
const FILES = ["fsm.bend", "LAWS.bend", "PROOF.bend"]
const PATH = `${homedir()}/.bend/bin:${process.env.PATH ?? ""}`

function bend(dir: string): string {
  const r = Bun.spawnSync(["bend", "PROOF.bend"], {
    cwd: dir,
    env: { ...process.env, PATH, BEND_NO_TELEMETRY: "1" },
  })
  return r.stdout.toString() + r.stderr.toString()
}

const base = bend(SPEC)
if (!base.includes("ALL PROOFS CHECK")) {
  console.error("spec/ itself does not check; fix that before running mutants:\n" + base)
  process.exit(1)
}

let failed = 0
for (const m of MUTANTS) {
  const dir = mkdtempSync(join(tmpdir(), `goal-mutant-${m.name}-`))
  try {
    for (const f of FILES) cpSync(join(SPEC, f), join(dir, f))
    const path = join(dir, m.file)
    const src = readFileSync(path, "utf8")
    const hits = src.split(m.find).length - 1
    if (hits !== 1) {
      console.log(`STALE  ${m.name}: its target text occurs ${hits} times in ${m.file}`)
      failed++
      continue
    }
    writeFileSync(path, src.replace(m.find, () => m.replace))
    const out = bend(dir)
    const where =
      out.match(/Location: (\S+)/)?.[1] ??
      out.split("\n").find((l) => l.startsWith("Error") || l.startsWith("- expected"))?.trim() ??
      "?"
    if (out.includes("ALL PROOFS CHECK")) {
      console.log(`ALIVE  ${m.name}: ${m.why}; every proof still checks`)
      failed++
    } else if (!m.caughtBy.some((c) => out.includes(c))) {
      console.log(`WRONG  ${m.name}: caught, but at ${where}, expected ${m.caughtBy.join(" | ")}`)
      failed++
    } else {
      console.log(`killed ${m.name}: ${m.why} -> ${where}`)
    }
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

console.log(failed ? `\n${failed} of ${MUTANTS.length} mutants not killed as expected` : `\nall ${MUTANTS.length} mutants killed`)
process.exit(failed ? 1 : 0)
