# `immich status` and `immich queues ...` (moved here from the immich-ops
# skill's queues.sh). Reads the API key itself and never prints it. The
# immich-private MCP tool immich_status runs `status`; queue pause/resume is
# for the owner only.
#   status               containers, ping, GPU, game mode, disk, queues with
#                        work, the latest import, album proposals
#   queues [all]         queues with work, or every queue
#   queues pause Q...    pause queues
#   queues resume Q...   resume queues
set -uo pipefail

: "${IMMICH_GAME:?}" "${IMMICH_ALBUMS:?}"
API="http://127.0.0.1:2283/api"
KEY_FILE="$HOME/.config/immich/api.key"

key() {
  if [ ! -s "$KEY_FILE" ]; then
    echo "immich: no API key at ~/.config/immich/api.key (set IMMICH_API_KEY in .env.toml and switch)" >&2
    exit 1
  fi
  tr -d '[:space:]' < "$KEY_FILE"
}

api() {
  local method="$1" path="$2" body="${3:-}"
  curl -fsS -X "$method" "$API$path" \
    -H @<(printf 'x-api-key: %s\n' "$(key)") \
    -H 'content-type: application/json' \
    ${body:+-d "$body"}
}

queues() {
  api GET /queues | jq -r --arg f "$1" '
    [.[] | select($f == "all" or .isPaused or .statistics.active > 0
                  or .statistics.waiting > 0 or .statistics.failed > 0)]
    | if length == 0 then "no queue has work" else .[]
      | [.name, "active=\(.statistics.active)", "waiting=\(.statistics.waiting)",
         "failed=\(.statistics.failed)", (if .isPaused then "PAUSED" else "" end)]
      | @tsv end' | column -t -s $'\t'
}

set_paused() {
  local paused="$1"; shift
  [ "$#" -gt 0 ] || { echo "usage: immich queues pause|resume QUEUE..." >&2; exit 2; }
  if [ "$paused" = false ] && [ -e "$HOME/.local/state/game-mode/on" ]; then
    echo "immich: game mode is on; GPU queues would fail (ML container stopped)" >&2
  fi
  for q in "$@"; do
    api PUT "/queues/$q" "{\"isPaused\":$paused}" \
      | jq -r --arg q "$q" '"\($q): paused=\(.isPaused) waiting=\(.statistics.waiting)"' \
      || echo "immich: could not update queue $q" >&2
  done
}

status() {
  echo "== containers"
  docker ps -a --filter name=immich --format '{{.Names}}\t{{.Status}}' | column -t -s $'\t'
  printf 'local ping:  %s\n' "$(curl -s -o /dev/null -w '%{http_code}' "$API/server/ping")"
  printf 'public ping: %s\n' "$(curl -s -o /dev/null -w '%{http_code}' https://photos.yohanesgre.com/api/server/ping)"
  echo "== GPU and game mode"
  "$IMMICH_GAME" status
  echo "== disk"
  df -h / /mnt/nas 2>/dev/null | awk 'NR>1 {print $6 ": " $4 " free (" $5 " used)"}'
  echo "== queues with work"
  queues work
  echo "== latest import"
  if [ -s "$HOME/.local/state/immich-import/last.txt" ]; then
    cat "$HOME/.local/state/immich-import/last.txt"
  else
    echo "none recorded"
  fi
  echo "== album proposals"
  "$IMMICH_ALBUMS" status 2>/dev/null \
    | jq -r '"pending \(.pending // 0), approved \(.approved // 0), skipped \(.skipped // 0), left out \(.left_out // 0), marked to delete \(.delete // 0), review page \(if .review then "running" else "not running" end)"' \
    || echo "no proposals"
}

case "${1:-status}" in
  status) status ;;
  queues)
    shift
    case "${1:-work}" in
      work) queues work ;;
      all) queues all ;;
      pause) shift; set_paused true "$@" ;;
      resume) shift; set_paused false "$@" ;;
      *) echo "usage: immich queues [all] | pause QUEUE... | resume QUEUE..." >&2; exit 2 ;;
    esac
    ;;
  *) echo "usage: immich status | immich queues ..." >&2; exit 2 ;;
esac
