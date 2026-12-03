{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Both install from Anthropic's own upstream artifacts, never nixpkgs or
  # AUR (policy 2026-09-07: Nix = config only; upstream installers own
  # fast-moving AI CLIs).
  #
  # Claude Code: https://claude.ai/install.sh — native binary, checksum
  # verified, managed launcher ~/.local/bin/claude, self-updates.
  #
  # Claude Desktop: Anthropic ships Linux only as an apt repo / .deb (beta,
  # Ubuntu/Debian only; the docs say Arch users should "run the CLI"). There
  # is no tarball or Arch package, so the official .deb is unpacked verbatim
  # under ~/.local/opt/claude-desktop/<version> — the apt payload keeps the
  # Debian layout (usr/bin/claude-desktop -> ../lib/claude-desktop/...), which
  # is exactly what Electron needs to find its resources. SHA256 comes from
  # the repo's Packages index.
  desktopBin = "${config.home.homeDirectory}/.local/bin/claude-desktop";
  packagesBase = "https://downloads.claude.ai/claude-desktop/apt/stable";

  # `dotfiles.mcp.extraServers` for Claude Code. User-scope servers live in
  # ~/.claude.json (app state, never templated), so they go in through
  # `claude mcp add-json --scope user`, guarded by `mcp get` so a switch never
  # re-adds one or overwrites an edited entry. A bare command resolves to the
  # home profile, where home.packages land: Claude Code spawns MCP servers from
  # a shell whose PATH is not guaranteed to hold ~/.nix-profile/bin.
  extraServers = lib.filterAttrs (_: s: s.enabled) config.dotfiles.mcp.extraServers;

  claudeServerJson =
    s:
    if s.type == "stdio" then
      {
        type = "stdio";
        command =
          if builtins.match ".*/.*" s.command != null then
            s.command
          else
            "${config.home.profileDirectory}/bin/${s.command}";
      }
      // lib.optionalAttrs (s.args != [ ]) { inherit (s) args; }
      // lib.optionalAttrs (s.env != { }) { inherit (s) env; }
    else
      {
        type = "http";
        inherit (s) url;
      }
      // lib.optionalAttrs (s.headers != { }) { inherit (s) headers; };

  claudeExtraRegistrations = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: s: ''
      if ! "$CLAUDE_BIN" mcp get ${lib.escapeShellArg name} >/dev/null 2>&1; then
        $DRY_RUN_CMD "$CLAUDE_BIN" mcp add-json --scope user ${lib.escapeShellArg name} \
          ${lib.escapeShellArg (builtins.toJSON (claudeServerJson s))} >/dev/null 2>&1 \
          && echo "claude: registered ${name} MCP (user scope)" \
          || echo "claude: could not register ${name} MCP (continuing)" >&2
      fi
    '') extraServers
  );
in
{
  home.activation.claudeInstall = lib.hm.dag.entryAfter [ "installPackages" ] ''
    set -u
    export PATH="${pkgs.curl}/bin:${pkgs.coreutils}/bin:${pkgs.gawk}/bin:${pkgs.gnugrep}/bin:${pkgs.gnused}/bin:${pkgs.binutils}/bin:${pkgs.gnutar}/bin:${pkgs.xz}/bin:$HOME/.local/bin:$PATH"

    warn() { echo "claudeInstall: $*" >&2; }
    info() { echo "claudeInstall: $*"; }

    # true if cmd resolves outside /nix/store (upstream-managed, not nix)
    is_upstream() {
      local bin resolved
      bin="$(command -v "$1" 2>/dev/null || true)"
      [ -n "$bin" ] || return 1
      resolved="$(readlink -f "$bin" 2>/dev/null || echo "$bin")"
      [ -x "$resolved" ] || return 1
      case "$resolved" in /nix/store/*) return 1;; *) return 0;; esac
    }

    # ── Claude Code (official native installer, self-updating) ──────────────
    if is_upstream claude; then
      info "updating claude (Claude Code)..."
      timeout 300 claude update 2>&1 || warn "claude update failed (continuing)"
    else
      info "installing Claude Code (claude.ai/install.sh)..."
      curl -fsSL --connect-timeout 15 --retry 2 https://claude.ai/install.sh \
        | bash 2>&1 || warn "Claude Code install failed (continuing)"
    fi

    # ── Claude Desktop (official .deb, unpacked; Linux support is beta) ─────
    desktop_root="$HOME/.local/opt/claude-desktop"
    mkdir -p "$desktop_root" "$HOME/.local/bin"

    arch="$(uname -m)"
    case "$arch" in
      x86_64|amd64) arch="amd64" ;;
      aarch64|arm64) arch="arm64" ;;
      *) warn "unsupported arch $arch — skipping Claude Desktop"; arch="" ;;
    esac

    if [ -n "$arch" ]; then
      index="$(curl -fsSL --connect-timeout 15 \
        "${packagesBase}/dists/stable/main/binary-$arch/Packages" 2>/dev/null || true)"
      # Newest stanza for this arch: "<version> <filename> <sha256>"
      latest=""
      if [ -n "$index" ]; then
        latest="$(printf '%s\n' "$index" | awk -v arch="$arch" '
          BEGIN { RS = ""; FS = "\n" }
          {
            v = ""; f = ""; s = ""; a = "";
            for (i = 1; i <= NF; i++) {
              if ($i ~ /^Version: /) v = substr($i, 10);
              else if ($i ~ /^Filename: /) f = substr($i, 11);
              else if ($i ~ /^SHA256: /) s = substr($i, 9);
              else if ($i ~ /^Architecture: /) a = substr($i, 15);
            }
            if (a == arch && f != "" && s != "") print v, f, s;
          }' | sort -V | tail -n 1)"
      fi

      if [ -z "$latest" ]; then
        warn "could not resolve the Claude Desktop package index (offline?) — skipping"
      else
        set -- $latest
        ver="$1"; file="$2"; sum="$3"
        installed="$(cat "$desktop_root/version" 2>/dev/null || true)"
        if [ "$installed" = "$ver" ] \
           && [ -x "$desktop_root/current/usr/lib/claude-desktop/claude-desktop" ]; then
          info "claude-desktop $ver up to date"
        else
          info "installing claude-desktop $ver (official .deb)..."
          tmp="$(mktemp -d)"
          if curl -fsSL --connect-timeout 15 --retry 3 -o "$tmp/pkg.deb" \
               "${packagesBase}/$file"; then
            got="$(sha256sum "$tmp/pkg.deb" | awk '{print $1}')"
            if [ "$got" != "$sum" ]; then
              warn "claude-desktop checksum mismatch (want $sum, got $got) — keeping $installed"
            else
              mkdir -p "$tmp/payload"
              # a .deb is an ar archive: debian-binary + control.tar.* + data.tar.*
              if (cd "$tmp" && ar -x pkg.deb) \
                 && tar -xf "$tmp"/data.tar.* -C "$tmp/payload"; then
                dest="$desktop_root/$ver"
                rm -rf "$dest"
                mkdir -p "$dest"
                cp -a "$tmp/payload/usr" "$dest/"
                # The Debian build's SUID sandbox helper is root-owned; a
                # user-unpacked copy cannot work and only makes Chromium
                # complain. Removing it selects the unprivileged userns
                # sandbox (kernel.unprivileged_userns_clone=1 on CachyOS).
                rm -f "$dest/usr/lib/claude-desktop/chrome-sandbox"
                ln -sfn "$ver" "$desktop_root/.current"
                mv -Tf "$desktop_root/.current" "$desktop_root/current"
                printf '%s\n' "$ver" > "$desktop_root/version"
                if [ -d "$tmp/payload/usr/share/icons/hicolor" ]; then
                  mkdir -p "$HOME/.local/share/icons"
                  cp -a "$tmp/payload/usr/share/icons/hicolor/." \
                    "$HOME/.local/share/icons/hicolor/"
                fi
                # one unpacked version at a time (~650 MB each); `current`
                # is a symlink to the kept version and must survive pruning
                for d in "$desktop_root"/*; do
                  [ -L "$d" ] && continue
                  [ -d "$d" ] || continue
                  [ "$(basename "$d")" = "$ver" ] || rm -rf "$d"
                done
                info "claude-desktop $ver installed"
              else
                warn "claude-desktop unpack failed — keeping $installed"
              fi
            fi
          else
            warn "claude-desktop download failed — keeping $installed"
          fi
          rm -rf "$tmp"
        fi
      fi
    fi

    # claude:// links (sign-in callbacks, "open in app"): xdg-mime only writes
    # ~/.config/mimeapps.list, which needs the entry's ID and not its file, so
    # this can run before linkGeneration links the entry. The type index that
    # OpenURI reads is handled by claudeMimeCache below.
    if [ -x "$desktop_root/current/usr/lib/claude-desktop/claude-desktop" ] \
       && [ -x "${pkgs.xdg-utils}/bin/xdg-mime" ]; then
      ${pkgs.xdg-utils}/bin/xdg-mime default com.anthropic.Claude.desktop \
        x-scheme-handler/claude 2>/dev/null || true
    fi

    # never block switch
    true
  '';

  # The launcher lives in the packaged tree; the wrapper keeps PATH and
  # desktop-file Exec pointing at one stable path across version swaps.
  home.file.".local/bin/claude-desktop" = {
    executable = true;
    text = ''
      #!/bin/sh
      # Claude Desktop — official Anthropic .deb payload, unpacked by
      # home/modules/claude. Version swaps are handled by `current`.
      exec "$HOME/.local/opt/claude-desktop/current/usr/bin/claude-desktop" "$@"
    '';
  };

  xdg.dataFile."applications/com.anthropic.Claude.desktop".text = ''
    [Desktop Entry]
    Name=Claude
    Comment=Desktop application for Claude.ai
    GenericName=AI Assistant
    Keywords=AI;Chat;Assistant;Claude;Code;LLM;
    Exec=${desktopBin} %U
    Icon=claude-desktop
    Type=Application
    StartupNotify=true
    StartupWMClass=com.anthropic.Claude
    SingleMainWindow=true
    Categories=Utility;Development;
    MimeType=x-scheme-handler/claude;
    Actions=NewChat;NewCode;

    [Desktop Action NewChat]
    Name=New Chat
    Exec=${desktopBin} "claude://claude.ai/new?surface=chat&source=desktop_action"

    [Desktop Action NewCode]
    Name=New Claude Code Session
    Exec=${desktopBin} "claude://code/new?source=desktop_action"
  '';

  # claude:// links are registered by claudeInstall after the payload lands.
  # mimeapps.list alone is not enough: Chrome hands external schemes to
  # xdg-desktop-portal's OpenURI, whose GTK backend resolves them through
  # GIO's type index (~/.local/share/applications/mimeinfo.cache), and an
  # entry missing from that index makes the handoff fail in a "No apps
  # installed that can open claude://…" chooser even though xdg-mime reports
  # the right default. The index only learns about the desktop entry above
  # once the file is linked, so it is rebuilt after linkGeneration.
  home.activation.claudeMimeCache = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    set -u
    APPS="$HOME/.local/share/applications"
    if [ -d "$APPS" ]; then
      ${pkgs.desktop-file-utils}/bin/update-desktop-database "$APPS" || true
      grep -q '^x-scheme-handler/claude=' "$APPS/mimeinfo.cache" 2>/dev/null \
        && echo "claudeMimeCache: claude:// registered" \
        || echo "claudeMimeCache: claude:// still missing from $APPS/mimeinfo.cache" >&2
    fi

    # never block switch
    true
  '';

  # ringle (2026-11-24): personal memory service MCP + vault instructions.
  # ~/.claude.json is app state Claude Code rewrites itself, so it is never
  # templated; user-scope servers go in through `claude mcp add-json --scope
  # user`, guarded by `mcp get` so a switch never re-adds (re-adding fails) nor
  # overwrites an edited entry. The stored JSON keeps the literal ${VAR}
  # text: Claude Code expands ${VAR} in url/headers when it loads the config
  # (an unset variable stays literal and `claude mcp list` warns), so no token
  # lands in ~/.claude.json. Token: RINGLE_TOKEN_CLAUDE_CODE from .env.toml.
  # GLOBAL.md: ~/.claude/CLAUDE.md gets one `@` import line, created or appended
  # once and never rewritten (the user may keep their own notes there). A missing
  # vault file is not documented either way; the import is expected to be skipped.
  home.activation.claudeRingle = lib.hm.dag.entryAfter [ "writeBoundary" "claudeInstall" ] ''
    set -u
    CLAUDE_BIN="$HOME/.local/bin/claude"
    if [ ! -x "$CLAUDE_BIN" ]; then
      echo "claudeRingle: claude binary missing; skipping ringle MCP" >&2
    elif "$CLAUDE_BIN" mcp get ringle >/dev/null 2>&1; then
      :
    else
      "$CLAUDE_BIN" mcp add-json --scope user ringle \
        '{"type":"http","url":"''${RINGLE_URL}/mcp","headers":{"Authorization":"Bearer ''${RINGLE_TOKEN_CLAUDE_CODE}"}}' \
        >/dev/null 2>&1 \
        && echo "claudeRingle: registered ringle MCP (user scope)" \
        || echo "claudeRingle: could not register ringle MCP" >&2
    fi

    # Second import: config/agents/RULES.md, the cross-harness rules shared
    # with omp, opencode and codex (versioned here, unlike CLAUDE.md itself).
    MEMORY="$HOME/.claude/CLAUDE.md"
    mkdir -p "$HOME/.claude"
    for IMPORT in '@~/Obsidian/ringle/_agents/GLOBAL.md' '@~/projects/dotfiles/config/agents/RULES.md'; do
      if ! grep -qsxF "$IMPORT" "$MEMORY"; then
        printf '%s\n' "$IMPORT" >> "$MEMORY"
        echo "claudeRingle: added $IMPORT to ~/.claude/CLAUDE.md"
      fi
    done

    # never block switch
    true
  '';

  # ringle vault write guard (2026-11-25; ringle DESIGN.md §18). With Remotely
  # Save syncing ~/Obsidian/ringle to R2, any local file change counts as the
  # human's own edit, so an agent writing there could forge an approval
  # (`review: approve` in inbox/ai/*.md) or edit final notes. Agents must go
  # through the ringle MCP tools. `Edit(...)` deny rules cover every built-in
  # file-edit tool (Edit, Write, NotebookEdit, MultiEdit); reads stay allowed.
  # `//` is an absolute path, `~/` the home directory (code.claude.com
  # permissions docs); both spellings are listed in case a path is matched
  # unexpanded. DEFENCE IN DEPTH, NOT A GUARANTEE: Bash (`echo > file`, `sed -i`,
  # `cp`) and MCP servers are not covered by Edit rules.
  # ~/.claude/settings.json is user-owned (hooks etc.), so it is not templated:
  # jq only ADDS missing deny entries, preserves everything else, never removes,
  # and leaves an unparseable file untouched.
  #
  # Same pass sets `attribution.commit` / `attribution.pr` to "" (2026-11-25):
  # Claude Code appends its own Co-Authored-By trailer and PR footer unless
  # these are empty, regardless of what CLAUDE.md says. Policy lives in
  # config/agents/RULES.md; this is the harness-level enforcement.
  home.activation.claudeRingleVaultGuard = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    set -u
    SETTINGS="$HOME/.claude/settings.json"
    mkdir -p "$HOME/.claude"
    [ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
    if ${pkgs.jq}/bin/jq -e . "$SETTINGS" >/dev/null 2>&1; then
      tmp="$(mktemp "$SETTINGS.XXXXXX")"
      if ${pkgs.jq}/bin/jq '
            .permissions.deny = (
              (.permissions.deny // []) as $d
              | $d + ([
                  "Edit(/${config.home.homeDirectory}/Obsidian/ringle/**)",
                  "Edit(~/Obsidian/ringle/**)"
                ] | map(select(. as $r | $d | index($r) | not)))
            )
            | .attribution.commit = ""
            | .attribution.pr = ""' "$SETTINGS" > "$tmp" \
         && ! cmp -s "$tmp" "$SETTINGS"; then
        chmod --reference="$SETTINGS" "$tmp"
        mv -f "$tmp" "$SETTINGS"
        echo "claudeRingleVaultGuard: updated vault deny rules / attribution"
      else
        rm -f "$tmp"
      fi
    else
      echo "claudeRingleVaultGuard: $SETTINGS is not valid JSON; skipping" >&2
    fi

    # never block switch
    true
  '';

  # User-scope MCP servers a host adds through `dotfiles.mcp.extraServers`
  # (the private homeserver repo sets its server this way, instead of keeping
  # it in the public configs). The JSON above matches what
  # `claude mcp add-json` stores: a bare command is the profile bin path.
  home.activation.claudeExtraMcpServers = lib.mkIf (extraServers != { }) (
    lib.hm.dag.entryAfter [ "writeBoundary" "claudeInstall" ] ''
      CLAUDE_BIN="$HOME/.local/bin/claude"
      if [ ! -x "$CLAUDE_BIN" ]; then
        echo "claude: binary missing; extra MCP servers not registered (continuing)" >&2
      else
        ${claudeExtraRegistrations}
      fi

      # never block switch
      true
    ''
  );
}
