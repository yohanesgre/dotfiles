{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Fast-moving tools pinned to upstream installers, not nixpkgs.
  # Activation installs when missing and updates on every switch
  # (non-blocking: `|| warn`, offline switch still succeeds).
  # Evidence 2026-09-07 (nixpkgs rev 34ab990, `nix eval` on pinned flake):
  # - bun: nix 1.3.13 vs upstream 1.4.2 (2026-09-05) — full minor behind.
  #   Live ~/.bun/bin/bun already 1.4.2 via `bun upgrade` (clobbered nix shim).
  # - rtk: nix 0.45.0 vs upstream v0.48.0 (2026-09-04) — 3 releases behind.
  # - codegraph: colbymchenry/codegraph — bun global install (OpenCode MCP); reinstalled
  #   on every switch.
  # - herdr: herdrdev/herdr — official installer, replaces luvus (2026-11-05);
  #   `herdr update` self-updates the direct install in ~/.local/bin.
  # - herdr-core (hc) + herdr-app: herdrdev/herdr-core + herdrdev/herdr-app —
  #   the runtime and desktop app for the Herdr app. herdr-core updates with
  #   `herdr-core update` (running terminals stay alive) and is what a remote
  #   Herdr app/phone connects to over SSH; the app installer also installs
  #   herdr-core when missing and adds the Linux launcher. herdr-app is
  #   installed only when missing: it updates itself inside the app.
  # - omp: oh-my-pi — bun global install (config declarative via home/modules/omp).
  # - pi: earendil-works/pi — bun global install (config declarative via home/modules/pi).
  # - jev-mcp: TypeSafe Jev MCP server, @jkudish/jev-mcp (opencode/codex/omp; bin in ~/.bun/bin).
  # - engram: Gentleman-Programming/engram — persistent memory for AI coding
  #   agents (Go single binary; checksum-verified tarball -> ~/.local/bin).
  # - terminal-browser: zenbu-labs/terminal-browser — Chromium drawn into a
  #   kitty-graphics terminal (bundled Electron under ~/.local/share); official
  #   installer, installed only when missing and updated by hand
  #   (`terminal-browser upgrade`).
  # - android: Google's Android CLI (open beta 2026-12) — official installer to
  #   ~/.local/bin; `android update` self-updates. Not the SDK cmdline-tools.
  # Stable CLI (git/curl/jq/rg/fd/fzf/bat/eza/zoxide/nodejs/go/neovim/fastfetch)
  # comes from pacman/CachyOS since 2026-09-07 — see home/modules/pacman
  # (no nixpkgs packages in the profile).
  home.activation.upstreamInstall = lib.hm.dag.entryAfter [ "installPackages" ] ''
    set -u
    # installers need full unix plumbing (awk/tar/sha256sum/unzip) — HM activation PATH is minimal
    export PATH="${pkgs.curl}/bin:${pkgs.git}/bin:${pkgs.gawk}/bin:${pkgs.gnutar}/bin:${pkgs.gzip}/bin:${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin:${pkgs.gnused}/bin:${pkgs.unzip}/bin:$HOME/.bun/bin:$HOME/.local/bin:$HOME/go/bin:$PATH"
    export BUN_INSTALL="$HOME/.bun"
    mkdir -p "$HOME/.bun/bin" "$HOME/.local/bin"

    warn() { echo "upstreamInstall: $*" >&2; }
    info() { echo "upstreamInstall: $*"; }
    # leftovers of deleted bunShim (packages.nix): symlinks into /nix/store
    # that would shadow upstream binaries or dangle after profile rebuild.
    for link in "$HOME/.local/bin/node" "$HOME/.local/bin/npm" "$HOME/.local/bin/npx" "$HOME/.local/bin/bunx" "$HOME/.bun/bin/bunx"; do
      if [ -L "$link" ] && case "$(readlink -f "$link" 2>/dev/null || echo "")" in /nix/store/*) true;; *) false;; esac; then
        info "removing stale nix symlink $link"
        rm -f "$link"
      fi
    done

    # true if cmd exists, is executable, and resolves outside /nix/store
    # (i.e. upstream-managed, not nix)
    is_upstream() {
      local bin resolved
      bin="$(command -v "$1" 2>/dev/null || true)"
      [ -n "$bin" ] || return 1
      resolved="$(readlink -f "$bin" 2>/dev/null || echo "$bin")"
      [ -x "$resolved" ] || return 1
      case "$resolved" in /nix/store/*) return 1;; *) return 0;; esac
    }

    # bun: oven-sh/bun — official installer (https://bun.sh/install).
    # Nix shim removed: `bun upgrade` replaces the symlink with a real binary,
    # so the shim never survives. Upstream owns ~/.bun natively.
    if [ -L "$HOME/.bun/bin/bun" ]; then
      info "removing stale nix bun shim (replaced by upstream install)..."
      rm -f "$HOME/.bun/bin/bun" "$HOME/.bun/bin/bunx"
    fi
    if is_upstream bun; then
      info "updating bun..."
      bun upgrade 2>&1 || warn "bun upgrade failed (continuing)"
    else
      info "installing bun (oven-sh/bun)..."
      curl -fsSL https://bun.sh/install | bash 2>&1 || warn "bun install failed (continuing)"
    fi

    # codegraph: colbymchenry/codegraph — bun global install (OpenCode MCP).
    if [ -x "$HOME/.bun/bin/bun" ]; then
      if is_upstream codegraph; then
        info "updating codegraph..."
      else
        info "installing codegraph (colbymchenry)..."
      fi
      "$HOME/.bun/bin/bun" install -g --trust @colbymchenry/codegraph 2>&1 || warn "codegraph install/update failed (continuing)"
    else
      warn "bun missing — skipping codegraph"
    fi

    # rtk: rtk-ai/rtk — official installer (checksum-verified, -> ~/.local/bin).
    # Re-running install.sh fetches latest (pin via RTK_VERSION=vX.Y.Z).
    if is_upstream rtk; then
      info "updating rtk..."
    else
      info "installing rtk (rtk-ai)..."
    fi
    curl -fsSL https://raw.githubusercontent.com/rtk-ai/rtk/master/install.sh | sh 2>&1 || warn "rtk install/update failed (continuing)"

    # engram: Gentleman-Programming/engram — persistent memory MCP server for
    # AI coding agents (MIT, Go single binary). Pinned to v3.5.2 (2026-10-21):
    # linux amd64/arm64 assets are published upstream, so the pinned tarball is
    # checksum-verified against the release checksums.txt before extraction and
    # installed to ~/.local/bin (mode 755). Re-running installs the pin.
    # The OpenCode adapter (config/opencode/plugins/engram.ts) is vendored from
    # the same tag — bump both together.
    if is_upstream engram; then
      info "updating engram..."
    else
      info "installing engram (Gentleman-Programming)..."
    fi
    engram_tmp="$(mktemp -d)"
    engram_url="https://github.com/Gentleman-Programming/engram/releases/download/v3.5.2"
    engram_asset="engram_3.5.2_linux_amd64.tar.gz"
    if curl -fsSL -o "$engram_tmp/$engram_asset" "$engram_url/$engram_asset" \
       && curl -fsSL -o "$engram_tmp/checksums.txt" "$engram_url/checksums.txt"; then
      engram_expected="$(grep -F "  $engram_asset" "$engram_tmp/checksums.txt" | awk '{print $1}')"
      engram_actual="$(sha256sum "$engram_tmp/$engram_asset" | awk '{print $1}')"
      if [ -n "$engram_expected" ] && [ "$engram_expected" = "$engram_actual" ] \
         && tar -xzf "$engram_tmp/$engram_asset" -C "$engram_tmp" engram \
         && install -m 755 "$engram_tmp/engram" "$HOME/.local/bin/engram"; then
        info "engram v3.5.2 installed"
      else
        warn "engram checksum mismatch, extraction, or install failed (continuing)"
      fi
    else
      warn "engram download failed (continuing)"
    fi
    rm -rf "$engram_tmp"

    # herdr: herdrdev/herdr — official installer (https://herdr.dev/install.sh).
    # Replaces luvus as the agent multiplexer (2026-11-05). HERDR_INSTALL_DIR is
    # pinned so the installer never prefers a writable /usr/local/bin (outside the
    # user profile and outside is_upstream's ~/.local/bin convention).
    # `herdr update` self-updates this direct install (Nix installs must not).
    if is_upstream herdr; then
      info "updating herdr..."
      herdr update 2>&1 || warn "herdr update failed (continuing)"
    else
      info "installing herdr (herdrdev)..."
      curl -fsSL https://herdr.dev/install.sh | HERDR_INSTALL_DIR="$HOME/.local/bin" sh 2>&1 || warn "herdr install failed (continuing)"
    fi

    # herdr-core: herdrdev/herdr-core (bin: herdr-core, symlink hc) — runtime
    # for herdr-app and remote Herdr machines. Installed here explicitly so
    # remote/headless use works even before herdr-app runs; updates keep
    # running terminals (holders) alive.
    if is_upstream herdr-core; then
      info "updating herdr-core..."
      herdr-core update 2>&1 || warn "herdr-core update failed (continuing)"
    else
      info "installing herdr-core (herdrdev)..."
      curl -fsSL https://releases.herdr.dev/core/install.sh | HC_INSTALL_DIR="$HOME/.local/bin" sh 2>&1 || warn "herdr-core install failed (continuing)"
    fi

    # herdr-app: herdrdev/herdr-app — native desktop app for coding agents
    # (Linux launcher + ~/.local/share/herdr-app). The app updates itself, so
    # install only when missing rather than re-downloading on every switch.
    if is_upstream herdr-app; then
      info "herdr-app present (self-updating)"
    else
      info "installing herdr-app (herdrdev)..."
      curl -fsSL https://releases.herdr.dev/app/install.sh | sh 2>&1 || warn "herdr-app install failed (continuing)"
    fi

    # terminal-browser: zenbu-labs/terminal-browser — a real Chromium (bundled
    # Electron, ~330 MB under ~/.local/share/terminal-browser) drawn into any
    # kitty-graphics terminal, with an agent-browser compatible CLI
    # (`terminal-browser action`). Official installer pins the release tarball
    # by SHA256 and writes the ~/.local/bin wrapper; its `setup` step installs
    # the agent skill and enables kitty graphics in herdr's config. Installed
    # only when missing, never auto-updated: the install is heavy and its
    # daemon serves live browser panes, so update by hand with
    # `terminal-browser upgrade`.
    if is_upstream terminal-browser; then
      info "terminal-browser present (not auto-updated)"
    else
      info "installing terminal-browser (zenbu-labs)..."
      curl -fsSL https://terminal-browser.sh/install | bash 2>&1 || warn "terminal-browser install failed (continuing)"
    fi

    # android: Google's Android CLI (developer.android.com/tools/agents/android-cli,
    # open beta 2026-12). A separate product from the SDK cmdline-tools
    # (sdkmanager/avdmanager) — it manages the same SDK through `android sdk
    # install|list|update` and adds `android init` skills for agents. Flutter
    # does not use it; Elevarm's setup screen checks for it, and it replaces
    # `sdkmanager` for package management without Android Studio.
    # The official installer writes the binary to $HOME/.local/bin (hardcoded,
    # no override), so is_upstream sees it. `android update` self-updates, like
    # herdr; re-running install.sh fetches latest.
    if is_upstream android; then
      info "updating android (Android CLI)..."
      android update 2>&1 || warn "android update failed (continuing)"
    else
      info "installing Android CLI (google/android-cli)..."
      curl -fsSL https://dl.google.com/android/cli/latest/linux_x86_64/install.sh | bash 2>&1 || warn "Android CLI install failed (continuing)"
    fi

    # omp: oh-my-pi — bun global install (bin: omp). Config is declarative
    # (home/modules/omp copies ~/.omp/agent from config/omp); the binary comes
    # from upstream like opencode, since nixpkgs has no oh-my-pi package.
    if [ -x "$HOME/.bun/bin/bun" ]; then
      if is_upstream omp; then
        info "updating omp..."
      else
        info "installing omp (oh-my-pi)..."
      fi
      "$HOME/.bun/bin/bun" install -g --trust @oh-my-pi/pi-coding-agent@latest 2>&1 || warn "omp install/update failed (continuing)"
    else
      warn "bun missing — skipping omp"
    fi

    # pi: earendil-works/pi — bun global install (bin: pi). Config is
    # declarative (home/modules/pi syncs ~/.pi/agent from config/pi); the
    # binary comes from upstream like omp/opencode, since nixpkgs has no pi
    # package. Re-running installs latest upstream (pin: @X.Y.Z).
    if [ -x "$HOME/.bun/bin/bun" ]; then
      if is_upstream pi; then
        info "updating pi..."
      else
        info "installing pi (pi-coding-agent)..."
      fi
      "$HOME/.bun/bin/bun" install -g --trust @earendil-works/pi-coding-agent@latest 2>&1 || warn "pi install/update failed (continuing)"
    else
      warn "bun missing — skipping pi"
    fi

    # dsh: DeepSeek Harness — bun global install (bin: dsh). npm `latest` is
    # 0.2.2-rc.5; the published engine range (>=24.9.0) is met by the pacman
    # node. Config is declarative (home/modules/dsh links the global
    # cordis.patch.yml + AGENTS.md into ~/.dsh); profiles and credentials stay
    # generated state. dsh web opens the UI on 127.0.0.1:3080.
    if [ -x "$HOME/.bun/bin/bun" ]; then
      if is_upstream dsh; then
        info "updating dsh..."
      else
        info "installing dsh (DeepSeek Harness)..."
      fi
      "$HOME/.bun/bin/bun" install -g --trust @deepseek-ai/dsh@latest 2>&1 || warn "dsh install/update failed (continuing)"
    else
      warn "bun missing — skipping dsh"
    fi

    # jev-mcp: TypeSafe Jev judgment tools as an MCP server, shared by opencode,
    # codex and omp (config/opencode/opencode.jsonc, home/modules/codex,
    # config/omp/mcp.json; bin: ~/.bun/bin/jev-mcp). Scoped package on purpose:
    # the unscoped `jev-mcp` name is a DIFFERENT project (rashedInt32/jev-mcp,
    # 6 question-pack tools); @jkudish/jev-mcp is the 12-tool judgment server.
    # The swap removes the stale unscoped global. This build reads NO key file —
    # TYPESAFE_API_KEY must be in the child env, supplied by the `jev-mcp-keyfile`
    # wrapper (home/modules/opencode) from ~/.config/typesafe/key.
    if [ -x "$HOME/.bun/bin/bun" ]; then
      if is_upstream jev-mcp; then
        info "updating jev-mcp (@jkudish)..."
      else
        info "installing jev-mcp (@jkudish/jev-mcp)..."
      fi
      "$HOME/.bun/bin/bun" remove -g jev-mcp >/dev/null 2>&1 || true
      "$HOME/.bun/bin/bun" install -g --trust @jkudish/jev-mcp@latest 2>&1 || warn "jev-mcp install/update failed (continuing)"
    else
      warn "bun missing — skipping jev-mcp"
    fi

    # cf: cloudflare/cf — Cloudflare's agent-oriented unified CLI (open beta
    # 2026-09-28; 3k+ API ops, JSON by default, `cf cli search`, `cf tools`
    # MCP dump). Not in nixpkgs (checked 2026-09-29: only the old
    # `cloudflare-cli` 5.x exists) — upstream install per policy. Bun global
    # like the other fast-moving tools; re-running installs latest upstream
    # (pin: cf@X.Y.Z). Needs system node >=22 (bin shim is `#!/usr/bin/env node`).
    if [ -x "$HOME/.bun/bin/bun" ]; then
      if is_upstream cf; then
        info "updating cf..."
      else
        info "installing cf (cloudflare/cf)..."
      fi
      "$HOME/.bun/bin/bun" install -g --trust cf@latest 2>&1 || warn "cf install/update failed (continuing)"
    else
      warn "bun missing — skipping cf"
    fi

    # bend: HigherOrderCO Bend v2 — dependently typed language whose proofs gate
    # the goal tool's state machine (config/skills/goal/tool/spec) and ringle's.
    # Official installer (checksum-verified tarball -> ~/.bend, no sudo).
    # Installed only when missing, never auto-updated: a new Bend can change
    # what the proofs accept, so update by hand and re-run `bun run proof`.
    if [ -x "$HOME/.bend/bin/bend" ]; then
      info "bend present (not auto-updated)"
    else
      info "installing bend (bend-lang.com)..."
      curl -fsSL https://bend-lang.com/install.sh | sh 2>&1 || warn "bend install failed (continuing)"
    fi

    # never block switch
    true
  '';
}
