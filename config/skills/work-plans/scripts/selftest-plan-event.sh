#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_STATE_HOME="$TMP/state"
mkdir -p "$HOME" "$TMP/repo"
git -C "$TMP/repo" init -q
cd "$TMP/repo"
ROOT="$(bash "$SCRIPT_DIR/plan-root.sh")"
mkdir -p "$ROOT/alpha" "$ROOT/beta"
printf '# Alpha\n' > "$ROOT/alpha/plan.md"
printf '# Beta\n' > "$ROOT/beta/plan.md"
EVENT="$SCRIPT_DIR/plan-event.sh"
bash "$EVENT" alpha PLAN 'Open alpha' alpha/plan.md
python3 - "$ROOT/TIMELINE.md" <<'PY'
import pathlib, sys
rows = pathlib.Path(sys.argv[1]).read_text().splitlines()
assert len(rows) == 1
assert rows[0].split(' | ')[1:] == ['alpha', 'PLAN', 'Open alpha', 'alpha/plan.md']
PY
printf 'ok - appends a complete event linked to the owning plan\n'
(
  for n in $(seq 1 30); do bash "$EVENT" alpha WORKING "alpha-$n" alpha/plan.md; done
) &
A=$!
(
  for n in $(seq 1 30); do bash "$EVENT" beta WORKING "beta-$n" beta/plan.md; done
) &
B=$!
wait "$A"
wait "$B"
python3 - "$ROOT/TIMELINE.md" <<'PY'
import pathlib, sys
rows = [line.split(' | ') for line in pathlib.Path(sys.argv[1]).read_text().splitlines()]
assert len(rows) == 61
assert all(len(row) == 5 for row in rows)
assert {row[3] for row in rows[1:]} == {f'{plan}-{i}' for plan in ('alpha', 'beta') for i in range(1, 31)}
assert all(row[4] == row[1] + '/plan.md' for row in rows)
PY
printf 'ok - concurrent plan coordinators append without lost or mixed events\n'
BEFORE="$(sha256sum "$ROOT/TIMELINE.md")"
for args in 'bad-name invalid message alpha/plan.md' 'alpha DONE message beta/plan.md' 'alpha DONE message alpha/missing.md' 'alpha DONE message alpha/../beta/plan.md'; do
  read -r -a words <<< "$args"
  if bash "$EVENT" "${words[@]}" 2>/dev/null; then echo 'FAIL: invalid event accepted' >&2; exit 1; fi
done
if bash "$EVENT" alpha WORKING $'multiline\nmessage' alpha/plan.md 2>/dev/null; then exit 1; fi
if bash "$EVENT" alpha WORKING 'bad | delimiter' alpha/plan.md 2>/dev/null; then exit 1; fi
[ "$(sha256sum "$ROOT/TIMELINE.md")" = "$BEFORE" ]
printf 'ok - rejects malformed events and cross-plan artifact references without append\n'
mkdir -p "$ROOT/archive/2026-10-22-alpha"
printf '# Report\n' > "$ROOT/archive/2026-10-22-alpha/report.md"
bash "$EVENT" alpha DONE 'Archived alpha' archive/2026-10-22-alpha/report.md
[ ! -e status ]
printf 'ok - supports archived artifact links without repo-local state\n'
LOCK="$(dirname "$ROOT")/.locks/$(basename "$ROOT").timeline.lock"
rm "$LOCK"
mkfifo "$LOCK"
if bash "$EVENT" alpha DONE 'Unsafe lock' alpha/plan.md 2>/dev/null; then exit 1; fi
rm "$LOCK"
mv "$ROOT/TIMELINE.md" "$TMP/saved-timeline"
mkfifo "$ROOT/TIMELINE.md"
if bash "$EVENT" alpha DONE 'Unsafe timeline' alpha/plan.md 2>/dev/null; then exit 1; fi
rm "$ROOT/TIMELINE.md"
mv "$TMP/saved-timeline" "$ROOT/TIMELINE.md"
printf 'ok - rejects non-regular timeline and lock paths without blocking\n'

# --- goal integration ---------------------------------------------------------
STUBS="$TMP/stubs"; mkdir -p "$STUBS"
mkstub() { # mkstub <name> <exit> <stdout> <stderr>
  cat > "$STUBS/$1" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$STUBS/$1.calls"
printf 'GOAL_PLAN_ROOT=%s\n' "\${GOAL_PLAN_ROOT:-}" >> "$STUBS/$1.calls"
[ -z "$3" ] || printf '%s\n' "$3"
[ -z "$4" ] || printf '%s\n' "$4" >&2
exit $2
STUB
  chmod +x "$STUBS/$1"
}
mkstub ok 0 'waiting on: other-plan' 'warn: something'
mkstub refuse 3 '' 'goal g1 is not APPROVED'
mkstub broken 1 '' 'boom'
BAD="$STUBS/would-fail"; printf '#!/usr/bin/env bash\necho called >> "%s/bad.called"; exit 1\n' "$STUBS" > "$BAD"; chmod +x "$BAD"
lines() { wc -l < "$ROOT/TIMELINE.md"; }

# standalone plan (no goal: line, or empty goal:) never calls the goal CLI
mkdir -p "$ROOT/solo" "$ROOT/solo2"
printf '# Solo\n' > "$ROOT/solo/plan.md"
printf '# Solo2\ngoal:   # names the goal\n' > "$ROOT/solo2/plan.md"
N0="$(lines)"
for p in solo solo2; do
  for st in PLAN DONE; do GOAL_BIN="$BAD" bash "$EVENT" "$p" "$st" "standalone $st" "$p/plan.md"; done
done
[ ! -e "$STUBS/bad.called" ] || { echo 'FAIL: standalone plan called goal' >&2; exit 1; }
[ "$(lines)" -eq $((N0 + 4)) ]
printf 'ok - standalone plans never invoke the goal CLI\n'

mkdir -p "$ROOT/gp"
printf '# GP\ngoal: g1 # the goal\n' > "$ROOT/gp/plan.md"

N0="$(lines)"
OUT="$(GOAL_BIN="$STUBS/ok" bash "$EVENT" gp PLAN 'open gp' gp/plan.md 2>&1)"
grep -q 'warn: something' <<<"$OUT"
grep -qx 'plan-open g1 gp' "$STUBS/ok.calls"
grep -qx "GOAL_PLAN_ROOT=$ROOT" "$STUBS/ok.calls"
[ "$(lines)" -eq $((N0 + 1)) ]
printf 'ok - goal plan open allowed (exit 0), stderr passed through, root exported\n'

for g in "$STUBS/refuse" "$STUBS/broken" "$STUBS/nonexistent"; do
  N0="$(lines)"; set +e
  GOAL_BIN="$g" bash "$EVENT" gp PLAN 'open gp' gp/plan.md >/dev/null 2>&1; RC=$?; set -e
  [ "$RC" -eq 2 ] || { echo "FAIL: open not blocked for $g ($RC)" >&2; exit 1; }
  [ "$(lines)" -eq "$N0" ] || { echo 'FAIL: timeline appended when blocked' >&2; exit 1; }
done
grep -q 'not APPROVED' <<<"$(GOAL_BIN="$STUBS/refuse" bash "$EVENT" gp PLAN x gp/plan.md 2>&1 || true)"
grep -q 'no `goal:` line' <<<"$(GOAL_BIN="$STUBS/refuse" bash "$EVENT" gp PLAN x gp/plan.md 2>&1 || true)"
grep -q 'needs the goal CLI' <<<"$(GOAL_BIN="$STUBS/nonexistent" bash "$EVENT" gp PLAN x gp/plan.md 2>&1 || true)"
printf 'ok - goal plan open blocked on exit 3, error, and missing binary; TIMELINE untouched\n'

# WORKING never calls goal
GOAL_BIN="$STUBS/refuse" bash "$EVENT" gp WORKING 'working' gp/plan.md
printf '# Report\nstate: DONE\n' > "$ROOT/gp/report.md"

# close allowed / blocked
rm -f "$STUBS/ok.calls"
N0="$(lines)"
OUT="$(GOAL_BIN="$STUBS/ok" bash "$EVENT" gp DONE 'close gp' gp/report.md 2>&1)"
grep -q 'waiting on: other-plan' <<<"$OUT"
grep -qx 'plan-close g1 gp' "$STUBS/ok.calls"
[ "$(lines)" -eq $((N0 + 1)) ]
for g in "$STUBS/refuse" "$STUBS/broken" "$STUBS/nonexistent"; do
  for st in DONE FAILED; do
    N0="$(lines)"; set +e
    GOAL_BIN="$g" bash "$EVENT" gp "$st" 'close gp' gp/report.md >/dev/null 2>&1; RC=$?; set -e
    [ "$RC" -eq 2 ] && [ "$(lines)" -eq "$N0" ] || { echo "FAIL: $st not blocked for $g" >&2; exit 1; }
  done
done
printf 'ok - goal plan close allowed/blocked; TIMELINE untouched when blocked\n'

# reopen: a blocked open keeps the report; an allowed one moves it to history/
[ -f "$ROOT/gp/report.md" ]
GOAL_BIN="$STUBS/refuse" bash "$EVENT" gp PLAN x gp/plan.md 2>/dev/null || true
[ -f "$ROOT/gp/report.md" ] || { echo 'FAIL: report moved although open was blocked' >&2; exit 1; }
GOAL_BIN="$STUBS/ok" bash "$EVENT" gp PLAN 'reopen 1' gp/plan.md >/dev/null 2>&1
[ ! -e "$ROOT/gp/report.md" ] && [ -f "$ROOT/gp/history/1-report.md" ] && [ ! -w "$ROOT/gp/history/1-report.md" ]
printf '# Report\nstate: FAILED\n' > "$ROOT/gp/report.md"
GOAL_BIN="$STUBS/ok" bash "$EVENT" gp WAIT 'reopen 2' gp/plan.md
[ -f "$ROOT/gp/history/2-report.md" ] && [ ! -w "$ROOT/gp/history/2-report.md" ] && grep -q FAILED "$ROOT/gp/history/2-report.md"
printf '# R\n' > "$ROOT/solo/report.md"
bash "$EVENT" solo WORKING 'reopen solo' solo/plan.md
[ -f "$ROOT/solo/history/1-report.md" ] && [ ! -e "$ROOT/solo/report.md" ]
printf 'ok - reopen moves report to history/<n>-report.md read-only (goal and standalone)\n'

# reserved plan names
mkdir -p "$ROOT/goals"; printf '# x\n' > "$ROOT/goals/plan.md"
N0="$(lines)"
for p in goals archive; do
  if bash "$EVENT" "$p" PLAN x "$p/plan.md" 2>/dev/null; then echo "FAIL: $p accepted" >&2; exit 1; fi
done
[ "$(lines)" -eq "$N0" ]
printf 'ok - plan names goals and archive are rejected\n'
printf 'all 11 checks passed\n'
