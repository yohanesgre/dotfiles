import Base
import ./fsm.bend as M

# Laws of the goal state machine (core/types.ts, SKILL.md "States and who
# writes them" and "Verdict"). PROOF.bend proves each one.
#
# Predicates are written here, not in fsm.bend, so a law never trusts a helper
# of the code it checks. Where a law speaks of a decision, a predicate over
# `Decision` answers True for every Deny, so the law restricts only Allows;
# laws that need "this was allowed" as a premise carry it as a hypothesis
# `{.. == True{} : Bool}`.

# Decisions

def allowed(v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      True{}
    case M.Deny{why}:
      False{}

def to_succeeded(v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{s, r, rg}:
          match s:
            case M.Succeeded{}:
              True{}
            case _:
              False{}
    case M.Deny{why}:
      False{}

def to_failed(v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{s, r, rg}:
          match s:
            case M.Failed{}:
              True{}
            case _:
              False{}
    case M.Deny{why}:
      False{}

# The revision an Allow carries, or `d` for a Deny.
def out_rev(v: M.Decision, d: Nat) -> Nat:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{s, r, rg}:
          r
    case M.Deny{why}:
      d

def is_user(a: M.Actor) -> Bool:
  match a:
    case M.User{}:
      True{}
    case _:
      False{}

def not_user(a: M.Actor) -> Bool:
  match a:
    case M.User{}:
      False{}
    case _:
      True{}

def is_final(s: M.State) -> Bool:
  match s:
    case M.Succeeded{}:
      True{}
    case M.Failed{}:
      True{}
    case M.Dropped{}:
      True{}
    case _:
      False{}

# acceptance can change only before approval
def editable(s: M.State) -> Bool:
  match s:
    case M.Intake{}:
      True{}
    case M.Design{}:
      True{}
    case M.Review{}:
      True{}
    case _:
      False{}

def is_review(s: M.State) -> Bool:
  match s:
    case M.Review{}:
      True{}
    case _:
      False{}

def is_approved(s: M.State) -> Bool:
  match s:
    case M.Approved{}:
      True{}
    case _:
      False{}

def is_full(rg: M.Ringle) -> Bool:
  match rg:
    case M.Full{}:
      True{}
    case M.Entry{}:
      False{}

def is_terminal_verdict(s: M.State) -> Bool:
  match s:
    case M.Succeeded{}:
      True{}
    case M.Failed{}:
      True{}
    case _:
      False{}

def bool_iff(a: Bool, b: Bool) -> Bool:
  match a b:
    case True{} True{}:
      True{}
    case True{} False{}:
      False{}
    case False{} True{}:
      False{}
    case False{} False{}:
      True{}

def is_state_design(s: M.State) -> Bool:
  match s:
    case M.Design{}:
      True{}
    case _:
      False{}

def is_state_intake(s: M.State) -> Bool:
  match s:
    case M.Intake{}:
      True{}
    case _:
      False{}

def is_state_dropped(s: M.State) -> Bool:
  match s:
    case M.Dropped{}:
      True{}
    case _:
      False{}

def is_state_in_progress(s: M.State) -> Bool:
  match s:
    case M.InProgress{}:
      True{}
    case _:
      False{}

# Closure: the edges of the table in core/types.ts, by state and event.
# Verify may stay, succeed or fail.
def edge(s: M.State, e: M.GoalEvent, +to: M.State) -> Bool:
  match s:
    case M.Intake{}:
      match e:
        case M.ConfirmIntake{}:
          is_state_design(to)
        case M.EditCriteria{}:
          is_state_intake(to)
        case M.Drop{}:
          is_state_dropped(to)
        case _:
          False{}
    case M.Design{}:
      match e:
        case M.StructureOk{}:
          is_review(to)
        case M.Revise{}:
          is_state_design(to)
        case M.EditCriteria{}:
          is_state_design(to)
        case M.Drop{}:
          is_state_dropped(to)
        case _:
          False{}
    case M.Review{}:
      match e:
        case M.Approve{}:
          is_approved(to)
        case M.Revise{}:
          is_state_design(to)
        case M.EditCriteria{}:
          is_review(to)
        case M.Drop{}:
          is_state_dropped(to)
        case _:
          False{}
    case M.Approved{}:
      match e:
        case M.Revise{}:
          is_review(to)
        case M.PlanOpened{}:
          is_state_in_progress(to)
        case M.Drop{}:
          is_state_dropped(to)
        case _:
          False{}
    case M.InProgress{}:
      match e:
        case M.Revise{}:
          is_review(to)
        case M.PlanOpened{}:
          is_state_in_progress(to)
        case M.Verify{cs, po, pu, be, ma, nl}:
          Bool.or(is_state_in_progress(to), is_terminal_verdict(to))
        case M.Drop{}:
          is_state_dropped(to)
        case _:
          False{}
    case M.Succeeded{}:
      False{}
    case M.Failed{}:
      False{}
    case M.Dropped{}:
      False{}

def lands_on_edge(s: M.State, e: M.GoalEvent, v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{to, r, rg}:
          edge(s, e, to)
    case M.Deny{why}:
      True{}

# Revision: Revise from APPROVED or IN_PROGRESS bumps it; nothing else moves it.
def expected_rev(s: M.State, e: M.GoalEvent, rev: Nat) -> Nat:
  match s:
    case M.Approved{}:
      match e:
        case M.Revise{}:
          1n+rev
        case _:
          rev
    case M.InProgress{}:
      match e:
        case M.Revise{}:
          1n+rev
        case _:
          rev
    case _:
      rev

def is_bump(+s: M.State, e: M.GoalEvent) -> Bool:
  match e:
    case M.Revise{}:
      Bool.or(is_approved(s), is_state_in_progress(s))
    case _:
      False{}

# A bump always lands on REVIEW.
def bump_lands_review(s: M.State, e: M.GoalEvent, v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{to, r, rg}:
          Bool.or(Bool.not(is_bump(s, e)), is_review(to))
    case M.Deny{why}:
      True{}

# Effects

def starts_with_update(v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match fx:
        case []:
          False{}
        case x <> rest:
          match x:
            case M.UpdateEntry{}:
              True{}
            case _:
              False{}
    case M.Deny{why}:
      True{}

def has_snapshot(fx: +List<M.GoalEffect>) -> Bool:
  match fx:
    case []:
      False{}
    case x <> rest:
      match x:
        case M.WriteSnapshot{}:
          True{}
        case _:
          has_snapshot(rest)

def has_offer(fx: +List<M.GoalEffect>) -> Bool:
  match fx:
    case []:
      False{}
    case x <> rest:
      match x:
        case M.OfferPropose{}:
          True{}
        case _:
          has_offer(rest)

# WriteSnapshot appears exactly when the goal enters APPROVED with ringle full.
def snapshot_iff_enters_approved(rg: M.Ringle, v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{to, r, rg2}:
          bool_iff(has_snapshot(fx), Bool.and(is_approved(to), is_full(rg)))
    case M.Deny{why}:
      True{}

# OfferPropose appears exactly when the goal enters SUCCEEDED or FAILED.
def offer_iff_enters_verdict(v: M.Decision) -> Bool:
  match v:
    case M.Allow{g, fx}:
      match g:
        case M.Goal{to, r, rg}:
          bool_iff(has_offer(fx), is_terminal_verdict(to))
    case M.Deny{why}:
      True{}

# Criteria, as the verdict sees them.

def is_pass(r: M.Check) -> Bool:
  match r:
    case M.RPass{}:
      True{}
    case M.RFail{}:
      False{}
    case M.RUnknown{}:
      False{}

# at least one required criterion
def has_req(cs: +List<M.Criterion>) -> Bool:
  match cs:
    case []:
      False{}
    case c <> rest:
      match c:
        case M.Criterion{id, required, result, checked, attempts, noProgress}:
          match required:
            case True{}:
              True{}
            case False{}:
              has_req(rest)

# every required criterion is PASS, checked on this revision
def req_pass(+rev: Nat, cs: +List<M.Criterion>) -> Bool:
  match cs:
    case []:
      True{}
    case c <> rest:
      match c:
        case M.Criterion{id, required, result, checked, attempts, noProgress}:
          match required:
            case True{}:
              Bool.and(Bool.and(is_pass(result), Nat.is_eq(checked, rev)), req_pass(rev, rest))
            case False{}:
              req_pass(rev, rest)

# some required FAIL has used its attempts or its no-progress allowance
def req_exhausted(cs: +List<M.Criterion>, +ma: Nat, +nl: Nat) -> Bool:
  match cs:
    case []:
      False{}
    case c <> rest:
      match c:
        case M.Criterion{id, required, result, checked, attempts, noProgress}:
          match required:
            case True{}:
              match result:
                case M.RFail{}:
                  Bool.or(Bool.or(Nat.is_ge(attempts, ma), Nat.is_ge(noProgress, nl)), req_exhausted(rest, ma, nl))
                case _:
                  req_exhausted(rest, ma, nl)
            case False{}:
              req_exhausted(rest, ma, nl)

def append(xs: +List<M.Criterion>, ys: +List<M.Criterion>) -> +List<M.Criterion>:
  match xs:
    case []:
      ys
    case x <> rest:
      x <> append(rest, ys)

def editable_goal(g: M.Goal) -> Bool:
  match g:
    case M.Goal{s, r, rg}:
      editable(s)

# LAW 1 (closure): every Allow lands on an edge of the table.
law closure:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {lands_on_edge(s, e, M.decide(M.Goal{s, rev, rg}, e, a)) == True{} : Bool}

# LAW 2 (authority): approving, confirming intake and dropping are the user's.
law approve_is_user:
  for g: M.Goal
  for a: M.Actor
  for h: {allowed(M.decide(g, M.Approve{}, a)) == True{} : Bool}
  {a == M.User{} : M.Actor}

law confirm_is_user:
  for g: M.Goal
  for a: M.Actor
  for h: {allowed(M.decide(g, M.ConfirmIntake{}, a)) == True{} : Bool}
  {a == M.User{} : M.Actor}

law drop_is_user:
  for g: M.Goal
  for a: M.Actor
  for h: {allowed(M.decide(g, M.Drop{}, a)) == True{} : Bool}
  {a == M.User{} : M.Actor}

# LAW 2b (authority): plan open and verify are the tool's; the user never
# vouches that the structure is fine.
law plan_opened_is_tool:
  for g: M.Goal
  for a: M.Actor
  for h: {allowed(M.decide(g, M.PlanOpened{}, a)) == True{} : Bool}
  {a == M.Tool{} : M.Actor}

law verify_is_tool:
  for g: M.Goal
  for cs: +List<M.Criterion>
  for po: Bool
  for pu: Bool
  for be: Bool
  for ma: Nat
  for nl: Nat
  for a: M.Actor
  for h: {allowed(M.decide(g, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {a == M.Tool{} : M.Actor}

law structure_ok_not_user:
  for g: M.Goal
  for a: M.Actor
  for h: {allowed(M.decide(g, M.StructureOk{}, a)) == True{} : Bool}
  {not_user(a) == True{} : Bool}

# LAW 3 (terminality): a final state denies every event, as Terminal.
law final_is_terminal:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  for h: {is_final(s) == True{} : Bool}
  {M.decide(M.Goal{s, rev, rg}, e, a) == M.Deny{M.Terminal{}} : M.Decision}

# LAW 4 (success): Verify reaches SUCCEEDED only if there is a required
# criterion, every required criterion is PASS on this revision, no plan is
# open, none is unrecoverable and the budget is not exhausted.
law succeeds_has_required:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +cs: +List<M.Criterion>
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  for h: {to_succeeded(M.decide(M.Goal{s, rev, rg}, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {has_req(cs) == True{} : Bool}

law succeeds_all_pass:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +cs: +List<M.Criterion>
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  for h: {to_succeeded(M.decide(M.Goal{s, rev, rg}, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {req_pass(rev, cs) == True{} : Bool}

law succeeds_no_open_plan:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +cs: +List<M.Criterion>
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  for h: {to_succeeded(M.decide(M.Goal{s, rev, rg}, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {po == False{} : Bool}

law succeeds_no_unrecoverable:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +cs: +List<M.Criterion>
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  for h: {to_succeeded(M.decide(M.Goal{s, rev, rg}, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {pu == False{} : Bool}

law succeeds_in_budget:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +cs: +List<M.Criterion>
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  for h: {to_succeeded(M.decide(M.Goal{s, rev, rg}, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {be == False{} : Bool}

# LAW 5 (optional criteria): changing any one optional criterion, whatever the
# change, leaves the whole decision (state and effects) as it was. Chaining it
# changes any number of optional criteria.
law optional_is_inert:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +pre: +List<M.Criterion>
  for +post: +List<M.Criterion>
  for +id1: String
  for +r1: M.Check
  for +c1: Nat
  for +at1: Nat
  for +np1: Nat
  for +id2: String
  for +r2: M.Check
  for +c2: Nat
  for +at2: Nat
  for +np2: Nat
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  {M.decide(M.Goal{s, rev, rg}, M.Verify{append(pre, M.Criterion{id1, False{}, r1, c1, at1, np1} <> post), po, pu, be, ma, nl}, a)
    == M.decide(M.Goal{s, rev, rg}, M.Verify{append(pre, M.Criterion{id2, False{}, r2, c2, at2, np2} <> post), po, pu, be, ma, nl}, a) : M.Decision}

# LAW 6 (failure): Verify reaches FAILED only if a plan is unrecoverable, the
# budget is exhausted, or a required FAIL has spent its attempts or its
# no-progress allowance.
law fails_only_on_limit:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for +cs: +List<M.Criterion>
  for +po: Bool
  for +pu: Bool
  for +be: Bool
  for +ma: Nat
  for +nl: Nat
  for a: M.Actor
  for h: {to_failed(M.decide(M.Goal{s, rev, rg}, M.Verify{cs, po, pu, be, ma, nl}, a)) == True{} : Bool}
  {Bool.or(pu, Bool.or(be, req_exhausted(cs, ma, nl))) == True{} : Bool}

# LAW 7 (revision): it never decreases; Revise from APPROVED or IN_PROGRESS
# gives REVIEW with revision + 1; every other Allow keeps it.
law revision_never_decreases:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {Nat.is_ge(out_rev(M.decide(M.Goal{s, rev, rg}, e, a), rev), rev) == True{} : Bool}

law revision_moves_only_on_revise:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {out_rev(M.decide(M.Goal{s, rev, rg}, e, a), expected_rev(s, e, rev)) == expected_rev(s, e, rev) : Nat}

law bump_goes_to_review:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {bump_lands_review(s, e, M.decide(M.Goal{s, rev, rg}, e, a)) == True{} : Bool}

# Revise is open to every actor in APPROVED and IN_PROGRESS.
law revise_approved:
  for +rev: Nat
  for +rg: M.Ringle
  for a: M.Actor
  {M.decide(M.Goal{M.Approved{}, rev, rg}, M.Revise{}, a)
    == M.Allow{M.Goal{M.Review{}, 1n+rev, rg}, [M.UpdateEntry{}]} : M.Decision}

law revise_in_progress:
  for +rev: Nat
  for +rg: M.Ringle
  for a: M.Actor
  {M.decide(M.Goal{M.InProgress{}, rev, rg}, M.Revise{}, a)
    == M.Allow{M.Goal{M.Review{}, 1n+rev, rg}, [M.UpdateEntry{}]} : M.Decision}

# LAW 8 (acceptance): EditCriteria is allowed only in INTAKE, DESIGN, REVIEW.
law edit_only_before_approval:
  for g: M.Goal
  for a: M.Actor
  for h: {allowed(M.decide(g, M.EditCriteria{}, a)) == True{} : Bool}
  {editable_goal(g) == True{} : Bool}

# LAW 9 (snapshot): WriteSnapshot appears iff the transition enters APPROVED
# and ringle is full.
law snapshot_iff:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {snapshot_iff_enters_approved(rg, M.decide(M.Goal{s, rev, rg}, e, a)) == True{} : Bool}

# LAW 10 (entry): every Allow's effects start with UpdateEntry.
law update_entry_first:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {starts_with_update(M.decide(M.Goal{s, rev, rg}, e, a)) == True{} : Bool}

# LAW 11 (offer): OfferPropose appears iff the goal enters SUCCEEDED or FAILED.
law offer_iff:
  for s: M.State
  for +rev: Nat
  for +rg: M.Ringle
  for e: M.GoalEvent
  for a: M.Actor
  {offer_iff_enters_verdict(M.decide(M.Goal{s, rev, rg}, e, a)) == True{} : Bool}
