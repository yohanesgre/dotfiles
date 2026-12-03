#!/usr/bin/env bash
# home-manager switch helper: HOST arg -> home-manager switch --flake .#yohanes@$HOST -b backup
# Hosts: cachyos (CachyOS profile + shared base), omarchy (shared base only).
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: hm-switch.sh [--remote] [--dry] [HOST]
  HOST        cachyos | omarchy (auto-detected when omitted)
  --remote    build from github:yohanesgre/dotfiles instead of this checkout
  --dry       print the home-manager command instead of running it
EOF
}

REMOTE=false
DRY=false
ARGS=()
for arg in "$@"; do
    case "$arg" in
        --remote) REMOTE=true ;;
        --dry) DRY=true ;;
        --help|-h)
            usage
            exit 0
            ;;
        -*)
            echo "hm-switch: unknown flag $arg" >&2
            usage >&2
            exit 2
            ;;
        *) ARGS+=("$arg") ;;
    esac
done
set -- "${ARGS[@]}"
HOST="${1:-}"
if [ $# -gt 1 ]; then
    echo "hm-switch: at most one HOST argument" >&2
    usage >&2
    exit 2
fi

# The server machine is built from its own private repo (hs-switch). This repo
# has no server host: applying cachyos there would drop the server modules.
if [ "$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || uname -n)" = "homeserver" ]; then
    echo "hm-switch: refusing on hostname homeserver — use ~/projects/homeserver/bin/hs-switch" >&2
    exit 1
fi

# auto-detect if no arg: Omarchy first (by its install markers, since the
# hostname is irrelevant), then a CachyOS system by /etc/os-release.
if [ -z "$HOST" ]; then
    if [ -d /usr/share/omarchy ] || [ -d "$HOME/.local/share/omarchy" ]; then
        HOST="omarchy"
        echo "→ auto HOST=omarchy (Omarchy install detected)" >&2
    elif grep -q '^ID=cachyos$' /etc/os-release 2>/dev/null; then
        HOST="cachyos"
        echo "→ auto HOST=cachyos (/etc/os-release ID=cachyos)" >&2
    else
        echo "hm-switch: cannot detect the host; pass cachyos or omarchy" >&2
        exit 1
    fi
fi

case "$HOST" in
    cachyos|omarchy) ;;
    *)
        echo "Unknown host: $HOST (expected cachyos|omarchy)" >&2
        exit 1
        ;;
esac

# shellcheck disable=SC1091
# Source Nix profile: support both daemon (multi-user) and single-user (--no-daemon / --no-sudo)
for _nix_profile in \
    "/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh" \
    "$HOME/.nix-profile/etc/profile.d/nix.sh" \
    "/home/yohanes/.nix-profile/etc/profile.d/nix.sh"; do
    if [ -f "$_nix_profile" ]; then
        # shellcheck source=/dev/null
        source "$_nix_profile"
        break
    fi
done
# Ensure nix bins on PATH for single-user installs
export PATH="$HOME/.nix-profile/bin:/nix/var/nix/profiles/default/bin:$PATH"
unset _nix_profile

# Resolve flake ref: local repo vs remote github (no clone)
if [ "$REMOTE" = true ]; then
    FLAKE_REF="github:yohanesgre/dotfiles#yohanes@$HOST"
else
    SCRIPT_SRC="${BASH_SOURCE[0]}"
    if [ -L "$SCRIPT_SRC" ]; then
        SCRIPT_SRC="$(readlink -f "$SCRIPT_SRC" 2>/dev/null || realpath "$SCRIPT_SRC" 2>/dev/null || echo "$SCRIPT_SRC")"
    fi
    SCRIPT_DIR_HM="$(cd "$(dirname "$SCRIPT_SRC")" && pwd)"
    REPO_ROOT="$(cd "$SCRIPT_DIR_HM/.." && pwd)"
    if [ ! -f "$REPO_ROOT/flake.nix" ] && [ -f "$HOME/projects/dotfiles/flake.nix" ]; then
        REPO_ROOT="$HOME/projects/dotfiles"
    fi
    # if no local repo at all, fallback to remote
    if [ ! -f "$REPO_ROOT/flake.nix" ]; then
        echo "→ no local flake.nix, falling back to github:yohanesgre/dotfiles" >&2
        FLAKE_REF="github:yohanesgre/dotfiles#yohanes@$HOST"
    else
        FLAKE_REF="$REPO_ROOT#yohanes@$HOST"
    fi
fi

if command -v home-manager >/dev/null 2>&1; then
    HM_CMD=(home-manager)
else
    echo "→ home-manager not in PATH, using nix run fallback" >&2
    HM_CMD=(nix run github:nix-community/home-manager --)
fi

echo "→ ${HM_CMD[*]} switch --flake $FLAKE_REF -b backup"
if [ "$DRY" = true ]; then
    exit 0
fi
exec "${HM_CMD[@]}" switch --flake "$FLAKE_REF" -b backup
