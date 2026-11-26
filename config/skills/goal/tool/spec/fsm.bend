import Base

# goal state machine (SKILL.md "States and who writes them", "Verdict";
# contract in core/types.ts). This file is the code that runs: core/decide.ts
# imports it compiled to fsm.mjs. LAWS.bend states what it must obey.
#
# decide is a nested match: state, then event, then actor. One case per row of
# the transition table; anything else is denied with a reason, in the order
# Terminal, NoEdge, Forbidden, NoRequired.

type State is Data:
  Intake{}
  Design{}
  Review{}
  Approved{}
  InProgress{}
  Succeeded{}
  Failed{}
  Dropped{}

type Actor is Data:
  User{}
  Agent{}
  Tool{}

type Ringle is Data:
  Entry{}
  Full{}

type Check is Data:
  RPass{}
  RFail{}
  RUnknown{}

type Criterion is Data:
  Criterion{id: String, required: Bool, result: Check, checked: Nat, attempts: Nat, noProgress: Nat}

type Goal is Data:
  Goal{state: State, revision: Nat, ringle: Ringle}

type GoalEvent is Data:
  ConfirmIntake{}
  StructureOk{}
  Approve{}
  Revise{}
  EditCriteria{}
  PlanOpened{}
  Verify{criteria: +List<Criterion>, plansOpen: Bool, planUnrecoverable: Bool, budgetExhausted: Bool, maxAttempts: Nat, noProgressLimit: Nat}
  Drop{}

type GoalEffect is Data:
  UpdateEntry{}
  WriteSnapshot{}
  Finding{id: String}
  OfferPropose{}

type Reason is Data:
  Terminal{}
  NoEdge{}
  Forbidden{}
  NoRequired{}

type Decision is Data:
  Allow{goal: Goal, effects: +List<GoalEffect>}
  Deny{why: Reason}

# Verdict helpers

def result_is_pass(r: Check) -> Bool:
  match r:
    case RPass{}:
      True{}
    case RFail{}:
      False{}
    case RUnknown{}:
      False{}

def result_is_fail(r: Check) -> Bool:
  match r:
    case RPass{}:
      False{}
    case RFail{}:
      True{}
    case RUnknown{}:
      False{}

# At least one required criterion.
def has_required(cs: +List<Criterion>) -> Bool:
  match cs:
    case []:
      False{}
    case c <> rest:
      match c:
        case Criterion{id, required, result, checked, attempts, noProgress}:
          Bool.or(required, has_required(rest))

# Every required criterion is PASS on this revision.
def all_pass(+rev: Nat, cs: +List<Criterion>) -> Bool:
  match cs:
    case []:
      True{}
    case c <> rest:
      match c:
        case Criterion{id, required, result, checked, attempts, noProgress}:
          Bool.and(Bool.or(Bool.not(required), Bool.and(result_is_pass(result), Nat.is_eq(checked, rev))), all_pass(rev, rest))

# Some required criterion is FAIL and out of attempts or out of progress.
def exhausted(cs: +List<Criterion>, +ma: Nat, +nl: Nat) -> Bool:
  match cs:
    case []:
      False{}
    case c <> rest:
      match c:
        case Criterion{id, required, result, checked, attempts, noProgress}:
          Bool.or(Bool.and(required, Bool.and(result_is_fail(result), Bool.or(Nat.is_ge(attempts, ma), Nat.is_ge(noProgress, nl)))), exhausted(rest, ma, nl))

def finding_if(hit: Bool, id: String, rest: +List<GoalEffect>) -> +List<GoalEffect>:
  match hit:
    case True{}:
      Finding{id} <> rest
    case False{}:
      rest

# One Finding per required FAIL, in list order.
def findings(cs: +List<Criterion>) -> +List<GoalEffect>:
  match cs:
    case []:
      []
    case c <> rest:
      match c:
        case Criterion{id, required, result, checked, attempts, noProgress}:
          finding_if(Bool.and(required, result_is_fail(result)), id, findings(rest))

# Verdict rules 1-6 of core/types.ts, over the five facts they test.
type Outcome is Data:
  NoReq{}
  ToFailed{}
  Waiting{}
  ToSucceeded{}
  Retry{}

def outcome(hasReq: Bool, stop: Bool, spent: Bool, plansOpen: Bool, passed: Bool) -> Outcome:
  match hasReq:
    case False{}:
      NoReq{}
    case True{}:
      match stop:
        case True{}:
          ToFailed{}
        case False{}:
          match spent:
            case True{}:
              ToFailed{}
            case False{}:
              match plansOpen:
                case True{}:
                  Waiting{}
                case False{}:
                  match passed:
                    case True{}:
                      ToSucceeded{}
                    case False{}:
                      Retry{}

# Allowed transitions

# Effects of an allowed transition: UpdateEntry first, then WriteSnapshot when
# entering APPROVED with ringle full, then the event's own effects.
def with_snapshot(rg: Ringle, to: State, tail: +List<GoalEffect>) -> +List<GoalEffect>:
  match rg:
    case Entry{}:
      tail
    case Full{}:
      match to:
        case Intake{}:
          tail
        case Design{}:
          tail
        case Review{}:
          tail
        case Approved{}:
          WriteSnapshot{} <> tail
        case InProgress{}:
          tail
        case Succeeded{}:
          tail
        case Failed{}:
          tail
        case Dropped{}:
          tail

def go(+rg: Ringle, +to: State, rev: Nat, tail: +List<GoalEffect>) -> Decision:
  Allow{Goal{to, rev, rg}, UpdateEntry{} <> with_snapshot(rg, to, tail)}

def only_user(a: Actor, d: Decision) -> Decision:
  match a:
    case User{}:
      d
    case Agent{}:
      Deny{Forbidden{}}
    case Tool{}:
      Deny{Forbidden{}}

def only_tool(a: Actor, d: Decision) -> Decision:
  match a:
    case User{}:
      Deny{Forbidden{}}
    case Agent{}:
      Deny{Forbidden{}}
    case Tool{}:
      d

# StructureOk: the agent or the tool, never the user.
def agent_or_tool(a: Actor, d: Decision) -> Decision:
  match a:
    case User{}:
      Deny{Forbidden{}}
    case Agent{}:
      d
    case Tool{}:
      d

def from_outcome(rg: Ringle, rev: Nat, fs: +List<GoalEffect>, o: Outcome) -> Decision:
  match o:
    case NoReq{}:
      Deny{NoRequired{}}
    case ToFailed{}:
      go(rg, Failed{}, rev, OfferPropose{} <> [])
    case Waiting{}:
      go(rg, InProgress{}, rev, [])
    case ToSucceeded{}:
      go(rg, Succeeded{}, rev, OfferPropose{} <> [])
    case Retry{}:
      go(rg, InProgress{}, rev, fs)

def verify(rg: Ringle, +rev: Nat, +cs: +List<Criterion>, po: Bool, pu: Bool, be: Bool, ma: Nat, nl: Nat) -> Decision:
  from_outcome(rg, rev, findings(cs), outcome(has_required(cs), Bool.or(pu, be), exhausted(cs, ma, nl), po, all_pass(rev, cs)))

def decide(g: Goal, e: GoalEvent, a: Actor) -> Decision:
  match g:
    case Goal{s, rev, rg}:
      match s:
        case Intake{}:
          match e:
            case ConfirmIntake{}:
              only_user(a, go(rg, Design{}, rev, []))
            case EditCriteria{}:
              go(rg, Intake{}, rev, [])
            case Drop{}:
              only_user(a, go(rg, Dropped{}, rev, []))
            case _:
              Deny{NoEdge{}}
        case Design{}:
          match e:
            case StructureOk{}:
              agent_or_tool(a, go(rg, Review{}, rev, []))
            case Revise{}:
              go(rg, Design{}, rev, [])
            case EditCriteria{}:
              go(rg, Design{}, rev, [])
            case Drop{}:
              only_user(a, go(rg, Dropped{}, rev, []))
            case _:
              Deny{NoEdge{}}
        case Review{}:
          match e:
            case Approve{}:
              only_user(a, go(rg, Approved{}, rev, []))
            case Revise{}:
              go(rg, Design{}, rev, [])
            case EditCriteria{}:
              go(rg, Review{}, rev, [])
            case Drop{}:
              only_user(a, go(rg, Dropped{}, rev, []))
            case _:
              Deny{NoEdge{}}
        case Approved{}:
          match e:
            case Revise{}:
              go(rg, Review{}, 1n+rev, [])
            case PlanOpened{}:
              only_tool(a, go(rg, InProgress{}, rev, []))
            case Drop{}:
              only_user(a, go(rg, Dropped{}, rev, []))
            case _:
              Deny{NoEdge{}}
        case InProgress{}:
          match e:
            case Revise{}:
              go(rg, Review{}, 1n+rev, [])
            case PlanOpened{}:
              only_tool(a, go(rg, InProgress{}, rev, []))
            case Verify{cs, po, pu, be, ma, nl}:
              only_tool(a, verify(rg, rev, cs, po, pu, be, ma, nl))
            case Drop{}:
              only_user(a, go(rg, Dropped{}, rev, []))
            case _:
              Deny{NoEdge{}}
        case Succeeded{}:
          Deny{Terminal{}}
        case Failed{}:
          Deny{Terminal{}}
        case Dropped{}:
          Deny{Terminal{}}
