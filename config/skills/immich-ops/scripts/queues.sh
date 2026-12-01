#!/usr/bin/env bash
# Immich ops helper for the immich-ops skill. Reads the API key from
# ~/.config/immich/api.key and never prints it.
#   queues.sh health            containers, ping, GPU, game mode, disk
#   queues.sh status            queues with work (active/waiting/failed/paused)
#   queues.sh all               every queue
#   queues.sh pause  QUEUE...   pause queues
#   queues.sh resume QUEUE...   resume queues
set -uo pipefail

API="${IMMICH_URL:-http://127.0.0.1:2283}/api"
KEY_FILE="${IMMICH_KEY_FILE:-$HOME/.config/immich/api.key}"

key() {
  if [ ! -s "$KEY_FILE" ]; then
    echo "immich-ops: no API key at $KEY_FILE (set IMMICH_API_KEY in .env.toml and switch)" >&2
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
  local filter="$1"
  api GET /queues | jq -r --arg f "$filter" '
    .[] | select($f == "all" or .isPaused or .statistics.active > 0
                 or .statistics.waiting > 0 or .statistics.failed > 0)
    | [.name, "active=\(.statistics.active)", "waiting=\(.statistics.waiting)",
       "failed=\(.statistics.failed)", (if .isPaused then "PAUSED" else "" end)]
    | @tsv' | column -t -s $'\t'
}

set_paused() {
  local paused="$1"; shift
  [ "$#" -gt 0 ] || { echo "usage: queues.sh pause|resume QUEUE..." >&2; exit 2; }
  if [ "$paused" = false ] && [ -e "$HOME/.local/state/game-mode/on" ]; then
    echo "immich-ops: game mode is on; GPU queues would fail (ML container stopped)" >&2
  fi
  for q in "$@"; do
    api PUT "/queues/$q" "{\"isPaused\":$paused}" \
      | jq -r --arg q "$q" '"\($q): paused=\(.isPaused) waiting=\(.statistics.waiting)"' \
      || echo "immich-ops: could not update queue $q" >&2
  done
}

health() {
  docker ps -a --filter name=immich --format '{{.Names}}\t{{.Status}}' | column -t -s $'\t'
  printf 'local ping:  %s\n' "$(curl -s -o /dev/null -w '%{http_code}' "$API/server/ping")"
  printf 'public ping: %s\n' "$(curl -s -o /dev/null -w '%{http_code}' https://photos.yohanesgre.com/api/server/ping)"
  command -v nvidia-smi >/dev/null \
    && nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader \
       | awk -F', ' '{print "GPU:         " $1 " busy, " $2 " / " $3}'
  if command -v game-mode >/dev/null; then game-mode status | head -1; fi
  df -h / /mnt/nas 2>/dev/null | awk 'NR>1 {print "disk " $6 ": " $4 " free (" $5 " used)"}'
}

case "${1:-status}" in
  health) health ;;
  status) queues work ;;
  all) queues all ;;
  pause) shift; set_paused true "$@" ;;
  resume) shift; set_paused false "$@" ;;
  *) sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
