#!/usr/bin/env bash
# Standalone fallback for home-manager activations (manual + upstream + opencode).
# Normally runs automatically on `home-manager switch`; run this if HM is unavailable.
# Installs when missing, updates on every run (non-blocking: `|| warn`).
set -euo pipefail

warn() { echo "install-manual: $*" >&2; }
info() { echo "install-manual: $*"; }
is_upstream() {
  local bin resolved
  bin="$(command -v "$1" 2>/dev/null || true)"
  [ -n "$bin" ] || return 1
  resolved="$(readlink -f "$bin" 2>/dev/null || echo "$bin")"
  [ -x "$resolved" ] || return 1
  case "$resolved" in /nix/store/*) return 1;; *) return 0;; esac
}

export BUN_INSTALL="$HOME/.bun"
mkdir -p "$HOME/.bun/bin" "$HOME/.local/bin"

# bun: oven-sh/bun — official installer (nixpkgs lags: 1.3.13 vs 1.4.2 on 2026-09-07)
if [ -L "$HOME/.bun/bin/bun" ]; then
  info "removing stale nix bun shim..."
  rm -f "$HOME/.bun/bin/bun" "$HOME/.bun/bin/bunx"
fi
if is_upstream bun; then
  info "updating bun..."
  bun upgrade 2>&1 || warn "bun upgrade failed"
else
  info "installing bun (oven-sh/bun)..."
  curl -fsSL https://bun.sh/install | bash 2>&1 || warn "bun install failed"
fi

# codegraph: colbymchenry/codegraph — bun global install (OpenCode MCP)
if [ -x "$HOME/.bun/bin/bun" ]; then
  if is_upstream codegraph; then
    info "updating codegraph..."
  else
    info "installing codegraph (colbymchenry)..."
  fi
  "$HOME/.bun/bin/bun" install -g --trust @colbymchenry/codegraph 2>&1 || warn "codegraph install/update failed"
else
  warn "bun missing — skipping codegraph"
fi

# rtk: rtk-ai/rtk — official installer, re-run = update (pin via RTK_VERSION=vX.Y.Z)
info "installing/updating rtk (rtk-ai)..."
curl -fsSL https://raw.githubusercontent.com/rtk-ai/rtk/master/install.sh | sh 2>&1 || warn "rtk install/update failed"

# herdr: herdrdev/herdr — official installer (replaces luvus). HERDR_INSTALL_DIR is
# pinned to ~/.local/bin so the installer never picks a writable /usr/local/bin.
if is_upstream herdr; then
  info "updating herdr..."
  herdr update 2>&1 || warn "herdr update failed"
else
  info "installing herdr (herdrdev)..."
  curl -fsSL https://herdr.dev/install.sh | HERDR_INSTALL_DIR="$HOME/.local/bin" sh 2>&1 || warn "herdr install failed"
fi

# herdr-core: herdrdev/herdr-core (bin: herdr-core, symlink hc) — runtime for
# herdr-app and remote Herdr machines; update preserves running terminals.
if is_upstream herdr-core; then
  info "updating herdr-core..."
  herdr-core update 2>&1 || warn "herdr-core update failed"
else
  info "installing herdr-core (herdrdev)..."
  curl -fsSL https://releases.herdr.dev/core/install.sh | HC_INSTALL_DIR="$HOME/.local/bin" sh 2>&1 || warn "herdr-core install failed"
fi

# herdr-app: herdrdev/herdr-app — desktop app; self-updating, install only when missing.
if is_upstream herdr-app; then
  info "herdr-app present (self-updating)"
else
  info "installing herdr-app (herdrdev)..."
  curl -fsSL https://releases.herdr.dev/app/install.sh | sh 2>&1 || warn "herdr-app install failed"
fi

# omp: oh-my-pi — bun global install (bin: omp; config via home/modules/omp)
if [ -x "$HOME/.bun/bin/bun" ]; then
  info "installing/updating omp (oh-my-pi)..."
  "$HOME/.bun/bin/bun" install -g --trust @oh-my-pi/pi-coding-agent@latest 2>&1 || warn "omp install/update failed"
else
  warn "bun missing — skipping omp"
fi

# pi: earendil-works/pi — bun global install (bin: pi; config via home/modules/pi)
if [ -x "$HOME/.bun/bin/bun" ]; then
  info "installing/updating pi (pi-coding-agent)..."
  "$HOME/.bun/bin/bun" install -g --trust @earendil-works/pi-coding-agent@latest 2>&1 || warn "pi install/update failed"
else
  warn "bun missing — skipping pi"
fi

# jev-mcp: TypeSafe Jev MCP server for OpenCode (bin: jev-mcp)
if [ -x "$HOME/.bun/bin/bun" ]; then
  info "installing/updating jev-mcp (TypeSafe)..."
  "$HOME/.bun/bin/bun" install -g --trust jev-mcp@latest 2>&1 || warn "jev-mcp install/update failed"
else
  warn "bun missing — skipping jev-mcp"
fi

# opencode via bun (see home/modules/opencode): always install -g --trust = install or update.
# NOTE: v2 ships on the SCOPED @opencode/cli `latest` tag (2.0.x). The `beta` tag still points at
# the old v1 prerelease line (0.0.0-beta-N), so pin `@latest`. `opencode` is the canonical bin
# (`opencode2` is a redundant alias). Keep target in sync with home/modules/opencode/default.nix.
BUN_BIN="$HOME/.bun/bin/bun"
if [ -x "$BUN_BIN" ]; then
  info "installing/updating @opencode/cli@latest via bun..."
  "$BUN_BIN" install -g --trust @opencode/cli@latest 2>&1 || warn "opencode install/update failed"
else
  warn "bun missing — skipping opencode"
fi

info "done"
