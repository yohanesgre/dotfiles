#!/usr/bin/env bash
set -euo pipefail

fail() { printf 'plan-event: %s\n' "$*" >&2; exit 2; }
[ "$#" -eq 4 ] || fail 'usage: plan-event.sh <plan> <state> <message> <root-relative artifact>'
PLAN="$1" STATE="$2" MESSAGE="$3" ARTIFACT="$4"
[[ -n "$PLAN" && "$PLAN" != *[!a-z0-9-]* ]] || fail 'invalid plan name'
case "$PLAN" in goals|archive) fail "plan name '$PLAN' is reserved" ;; esac
case "$STATE" in PLAN|WAIT|WORKING|DONE|FAILED) ;; *) fail 'invalid state' ;; esac
[[ -n "$MESSAGE" && "$MESSAGE" != *$'\n'* && "$MESSAGE" != *$'\r'* && "$MESSAGE" != *'|'* ]] || fail 'message must be one nonempty line without |'
[[ "$ARTIFACT" != /* && "$ARTIFACT" != *$'\n'* && "$ARTIFACT" != *$'\r'* && "$ARTIFACT" != *'|'* ]] || fail 'artifact must be a safe root-relative path'
command -v flock >/dev/null || fail 'flock is required for shared timeline writes'
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLAN_ROOT="$(bash "$SCRIPT_DIR/plan-root.sh")" || exit 2
[ -d "$PLAN_ROOT" ] || fail 'tracking root does not exist'
case "$ARTIFACT" in
  "$PLAN/"*.md) OWNER="$PLAN_ROOT/$PLAN" ;;
  archive/????-??-??-"$PLAN/"*.md) ARCHIVE_ENTRY="${ARTIFACT#archive/}"; OWNER="$PLAN_ROOT/archive/${ARCHIVE_ENTRY%%/*}" ;;
  *) fail 'artifact must belong to the named plan' ;;
esac
[ -d "$OWNER" ] && [ ! -L "$OWNER" ] || fail 'plan directory must exist and not be a symlink'
TARGET="$(realpath -e -- "$PLAN_ROOT/$ARTIFACT")" || fail 'artifact does not exist'
CANONICAL_OWNER="$(realpath -e -- "$OWNER")" || fail 'cannot resolve plan directory'
[[ "$TARGET" == "$CANONICAL_OWNER/"* && -f "$TARGET" ]] || fail 'artifact escapes its plan or is not a file'
[[ "$CANONICAL_OWNER" == "$PLAN_ROOT/"* ]] || fail 'plan directory escapes tracking root'
[ ! -L "$PLAN_ROOT/TIMELINE.md" ] || fail 'TIMELINE.md must not be a symlink'
[[ ! -e "$PLAN_ROOT/TIMELINE.md" || -f "$PLAN_ROOT/TIMELINE.md" ]] || fail 'TIMELINE.md must be a regular file'
LOCK_DIR="$(dirname "$PLAN_ROOT")/.locks"
LOCK="$LOCK_DIR/$(basename "$PLAN_ROOT").timeline.lock"
[ ! -L "$LOCK_DIR" ] && [ ! -L "$LOCK" ] || fail 'timeline lock path must not be a symlink'
[[ ! -e "$LOCK" || -f "$LOCK" ]] || fail 'timeline lock must be a regular file'

# Goal integration: active only when the live plan.md carries a `goal: <slug>` line.
GOAL=""
if [ "$OWNER" = "$PLAN_ROOT/$PLAN" ] && [ -f "$OWNER/plan.md" ] && [ ! -L "$OWNER/plan.md" ]; then
  GOAL="$(sed -n 's/^goal:[[:space:]]*//p' "$OWNER/plan.md" | head -1 | tr -d '\r' | sed 's/[[:space:]]*#.*$//; s/[[:space:]]*$//')"
  [[ -z "$GOAL" || "$GOAL" != *[!a-z0-9-]* ]] && : || fail "invalid goal slug in plan.md (want [a-z0-9-])"
fi

goal_call() { # goal_call <plan-open|plan-close>; blocks (exit 2) unless goal allows
  local out err rc=0 errf
  errf="$(mktemp)"
  out="$(GOAL_PLAN_ROOT="$PLAN_ROOT" "${GOAL_BIN:-goal}" "$1" "$GOAL" "$PLAN" 2>"$errf")" || rc=$?
  err="$(cat "$errf")"; rm -f "$errf"
  case "$rc" in
    0) [ -z "$err" ] || printf '%s\n' "$err" >&2
       [ -z "$out" ] || printf '%s\n' "$out" ;;
    3) printf 'plan-event: goal %s refused %s: %s\n' "$GOAL" "$1" "$err" >&2
       [ "$1" != plan-open ] || printf 'plan-event: blocked. A spike without the goal is a plan with no `goal:` line in plan.md.\n' >&2
       exit 2 ;;
    *) printf 'plan-event: a goal plan needs the goal CLI, but `%s %s` failed (exit %s): %s\n' "${GOAL_BIN:-goal}" "$1" "$rc" "$err" >&2
       exit 2 ;;
  esac
}
if [ -n "$GOAL" ]; then
  case "$STATE" in
    PLAN) goal_call plan-open ;;
    DONE|FAILED) goal_call plan-close ;;
  esac
fi

# Reopen: a new PLAN/WAIT/WORKING event retires an existing report into history/.
case "$STATE" in
  PLAN|WAIT|WORKING)
    if [ "$OWNER" = "$PLAN_ROOT/$PLAN" ] && [ -f "$OWNER/report.md" ] && [ ! -L "$OWNER/report.md" ]; then
      mkdir -p -- "$OWNER/history"
      N=1
      while [ -e "$OWNER/history/$N-report.md" ]; do N=$((N + 1)); done
      mv -- "$OWNER/report.md" "$OWNER/history/$N-report.md"
      chmod a-w "$OWNER/history/$N-report.md"
    fi ;;
esac

mkdir -p -- "$LOCK_DIR"
exec 9>"$LOCK"
flock -x 9
# Never rewrite a shared timeline snapshot: other plans may append concurrently.
printf '%s | %s | %s | %s | %s\n' "$(date -u +%F)" "$PLAN" "$STATE" "$MESSAGE" "$ARTIFACT" >> "$PLAN_ROOT/TIMELINE.md"
