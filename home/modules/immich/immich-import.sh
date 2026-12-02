# `immich import check|upload DIR`: the one way anything on this machine runs
# immich-go against the local Immich. It reads the API key itself, so the
# caller never sees it: the key goes into a 0600 config file under
# ~/.config/immich (a path immich-guard refuses to agents) for the length of
# the run, never onto the command line. Agents reach it only through the
# immich-private MCP tools check_folder and upload_folder.
#
#   check   dry run: hashes every file, asks the server, prints immich-go's
#           summary (what would upload, what the server already has, local
#           duplicates). Read-only.
#   upload  runs the dry run, shows its summary in a desktop dialog, and
#           uploads only after the user clicks Yes there. An agent cannot
#           answer that dialog; without a desktop session it refuses.
#
# Mode: a folder with JSON sidecars is a Google Takeout (from-google-photos,
# --include-unmatched --takeout-tag=false, skipping the Bin/Trash folders and
# screenshots/screen recordings); anything else is from-folder.
# Always --pause-immich-jobs=false: immich-go would otherwise pause five
# queues and resume them all, undoing deliberate pauses and game mode.
# Full logs: ~/.local/state/immich-import/<time>-<mode>.log (0600); the
# outcome of the latest run is in last.txt, which `immich status` shows.
set -euo pipefail

: "${IMMICH_GO:?}" "${IMMICH_PORT:?}"

usage="usage: immich import check|upload DIR"
die() { echo "immich import: $*" >&2; exit 1; }

[ $# -eq 2 ] || die "$usage"
mode=$1
case "$mode" in check | upload) ;; *) die "$usage" ;; esac
dir=$(realpath -e -- "$2" 2>/dev/null) || die "no such directory: $2"
[ -d "$dir" ] || die "not a directory: $dir"

key="$HOME/.config/immich/api.key"
[ -s "$key" ] || die "no Immich key at ~/.config/immich/api.key (set IMMICH_API_KEY in .env.toml and switch)"
if [ -e "$HOME/.local/state/game-mode/on" ]; then
  echo "immich import: game mode is on; uploads queue ML jobs that wait until 'immich game off'." >&2
fi

state="$HOME/.local/state/immich-import"
mkdir -p "$state"
chmod 700 "$state"

umask 077
cfg=$(mktemp "$HOME/.config/immich/import.XXXXXX.yaml")
trap 'rm -f "$cfg"' EXIT
printf 'upload:\n    api-key: "%s"\n' "$(tr -d '[:space:]' < "$key")" > "$cfg"

if find "$dir" -type f -iname '*.json' -print -quit | grep -q .; then
  # Google's Bin and screenshots/screen recordings stay out: media whose
  # sidecar is in another part has no "trashed" flag for immich-go to honour,
  # and --include-unmatched would bring back what the owner already deleted
  # from Immich (2026-12-02: 361 such files in one part). immich-takeout.py
  # applies the same rules when it frees space; keep the two in step.
  src=(from-google-photos --include-unmatched --takeout-tag=false
    --ban-file '/Bin/' --ban-file '/Trash/'
    --ban-file 'Screenshot*' --ban-file 'Screen Shot*' --ban-file 'Screen_Recording*')
else
  src=(from-folder)
fi

# last <outcome> [report]: the latest run, for `immich status`.
last() {
  { printf '%s %s: %s\n%s\n' "$(date '+%F %R')" "$mode" "$1" "$dir"
    [ -z "${2:-}" ] || printf '%s\n' "$2" | sed -n '/^Asset Tracking Report/,/^Event Report/p' | sed '$d'
  } > "$state/last.txt"
}

run() { # run <log-suffix> [extra flags...]
  local log="$state/$(date +%Y%m%dT%H%M%S)-$1.log"
  shift
  # cd away from the caller's directory: immich-go reads ./immich-go.yaml.
  (cd "$state" && "$IMMICH_GO" upload "${src[@]}" \
    --config "$cfg" \
    --server="http://127.0.0.1:$IMMICH_PORT" \
    --pause-immich-jobs=false \
    --no-ui \
    --log-file "$log" \
    "$@" "$dir")
  chmod 600 "$log" 2>/dev/null || true
  echo "immich import: full log in $log" >&2
}

if [ "$mode" = upload ] && { [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || ! command -v kdialog >/dev/null; }; then
  last "refused, no desktop session"
  die "upload needs a desktop session to confirm; run it from a terminal on the desktop"
fi

# --no-ui still prints a progress line per tick; keep only the final reports.
report() { tr '\r' '\n' | sed -n '/^Asset Tracking Report/,$p'; }

out=$(run check --dry-run 2>&1) || { last "dry run failed"; printf '%s\n' "$out" | tail -n 20; die "dry run failed"; }
summary=$(printf '%s\n' "$out" | report)
printf '%s\n' "$summary"
if [ "$mode" = check ]; then
  last "dry run done" "$summary"
  exit 0
fi

last "waiting for Yes in the dialog" "$summary"
kdialog --title "Immich import" --yesno \
  "Upload into Immich from:
$dir

Dry run summary:
$(printf '%s\n' "$summary" | head -n 40)" || { last "cancelled in the dialog"; die "upload cancelled in the dialog; nothing uploaded"; }

last "uploading"
out=$(run upload 2>&1) || { last "upload failed"; printf '%s\n' "$out" | tail -n 20; die "upload failed"; }
final=$(printf '%s\n' "$out" | report)
last "upload done" "$final"
printf '%s\n' "$final"
