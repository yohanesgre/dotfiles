#!/usr/bin/env bash
# tsvpn — toggle Tailscale exit node (default: homeserver) tanpa memutus tailnet.
# Usage:
#   tsvpn on        pakai homeserver sebagai exit node + allow LAN access
#   tsvpn off       hapus exit node (koneksi tailnet tetap jalan)
#   tsvpn status    tampilkan exit node aktif (default tanpa argumen)
set -euo pipefail

EXIT_NODE="homeserver"

usage() {
    cat <<'EOF'
Usage: tsvpn [on|off|status]
  on       route internet lewat exit node homeserver (allow LAN access)
  off      clear exit node; tailnet + homeserver tetap bisa diakses
  status   show current exit node (default)
EOF
}

die() {
    echo "tsvpn: $*" >&2
    exit 1
}

require_tailscale() {
    command -v tailscale >/dev/null 2>&1 ||
        die "tailscale tidak ditemukan di PATH (install tailscale dulu)"
}

# Run `tailscale set`; retry via sudo when the daemon rejects the user
# (root/operator required). Never runs `tailscale down`/`up`.
ts_set() {
    local out
    if out="$(tailscale set "$@" 2>&1)"; then
        return 0
    fi
    if printf '%s\n' "$out" | grep -qiE 'root|operator|permission|access denied|not permitted|unauthoriz'; then
        command -v sudo >/dev/null 2>&1 ||
            die "tailscale set butuh root/operator dan sudo tidak tersedia: $out"
        echo "tsvpn: tailscale set butuh root/operator; mencoba lewat sudo..." >&2
        if ! sudo tailscale set "$@"; then
            die "tailscale set gagal lewat sudo (perbaiki dengan: sudo tailscale set --operator=\$USER)"
        fi
        return 0
    fi
    die "tailscale set gagal: $out"
}

cmd_on() {
    require_tailscale
    ts_set --exit-node="$EXIT_NODE" --exit-node-allow-lan-access=true
    echo "exit node: on ($EXIT_NODE, allow LAN access)"
}

cmd_off() {
    require_tailscale
    ts_set --exit-node=
    echo "exit node: off"
}

cmd_status() {
    require_tailscale
    command -v jq >/dev/null 2>&1 || die "jq tidak ditemukan di PATH"
    local raw node
    if ! raw="$(tailscale status --json 2>&1)"; then
        die "gagal membaca status tailscale: $raw"
    fi
    if ! node="$(printf '%s\n' "$raw" | jq -r '
        ([.Peer[]?, .Self] | map(select(.ExitNode == true)) | .[0].HostName // "") as $active
        | (.ExitNodeStatus // null) as $st
        | if $active != "" then $active
          elif $st == null then ""
          else
            ($st.ID // "") as $id
            | ([.Peer[]?, .Self] | map(select($id != "" and (.ID // "") == $id)) | .[0].HostName // "")
            | if . != "" then . else ($st.TailscaleIPs[0] // $id // "unknown") end
          end
    ' 2>/dev/null)"; then
        die "gagal parse output tailscale status --json"
    fi
    if [ -n "$node" ]; then
        echo "exit node: on ($node)"
    else
        echo "exit node: off"
    fi
}

case "${1:-status}" in
    on) cmd_on ;;
    off) cmd_off ;;
    status) cmd_status ;;
    -h|--help|help)
        usage
        ;;
    *)
        echo "tsvpn: argumen tidak dikenal: $1" >&2
        usage >&2
        exit 2
        ;;
esac
