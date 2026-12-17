{
  config,
  lib,
  pkgs,
  ...
}:
let
  extraServers = config.dotfiles.mcp.extraServers;

  # `dotfiles.mcp.extraServers` in pi's mcp.json schema (docs/mcp.md): stdio
  # uses command/args/env, HTTP uses url/headers, timeout is in SECONDS (the
  # option is milliseconds), and `direct` exposes tools to the model like the
  # other harnesses (pi defaults to codemode scripts). A bare command resolves
  # to the home profile, where immich-ask-mcp lives, so a pi started outside a
  # login shell still finds it.
  renderServer =
    _: s:
    {
      inherit (s) enabled;
      exposure = "direct";
    }
    // lib.optionalAttrs (s.type == "stdio") {
      command =
        if builtins.match ".*/.*" s.command != null then
          s.command
        else
          "${config.home.profileDirectory}/bin/${s.command}";
    }
    // lib.optionalAttrs (s.type == "stdio" && s.args != [ ]) { inherit (s) args; }
    // lib.optionalAttrs (s.type == "stdio" && s.env != { }) { inherit (s) env; }
    // lib.optionalAttrs (s.type == "http") { inherit (s) url; }
    // lib.optionalAttrs (s.type == "http" && s.headers != { }) { inherit (s) headers; }
    // lib.optionalAttrs (s.timeout != null) {
      timeout = lib.max 1 (builtins.div (s.timeout + 999) 1000);
    };

  # The repo file is the base; extras are merged in at build time. A host with
  # no extras keeps copying the repo file, byte for byte.
  staticMcp = builtins.fromJSON (builtins.readFile ../../../config/pi/mcp.json);
  mergedMcp = pkgs.writeText "pi-mcp.json" (
    builtins.toJSON (
      staticMcp // { mcpServers = staticMcp.mcpServers // lib.mapAttrs renderServer extraServers; }
    )
  );
  mcpSrc = if extraServers == { } then "${../../../config/pi/mcp.json}" else "${mergedMcp}";

  # pi keeps its user config in ~/.pi/agent (piConfig.configDir `.pi`), not
  # under $XDG_CONFIG_HOME. The binary is installed by the upstream module
  # (bun global @earendil-works/pi-coding-agent), like omp/opencode.
  #
  # Copied, not symlinked (cmp-guarded, dotfiles win): pi WRITES settings.json
  # and mcp.json at runtime (`/settings`, `/mcp`, `pi mcp add`), so a store
  # symlink would either fail the write or be replaced by a real file. Runtime
  # state in the same directory (auth.json, models-store.json, trust.json,
  # sessions/, npm/, git/) is NOT managed here — pi and the Herdr integration
  # own it.
  #
  # AGENTS.md: pi has no `@` import syntax (it concatenates context files), so
  # the file IS the shared rules (config/agents/RULES.md), same as codex.
  #
  # Extensions: our two guards are copied per file; the same directory also
  # holds herdr-agent-state.ts, which the herdr integration installs and
  # refreshes on its own schedule. Skills are not mirrored: pi loads
  # ~/.agents/skills directly, where the skills module already links the
  # canonical set. Legacy per-skill symlinks under ~/.pi/agent/skills that
  # point back into ~/.agents/skills are removed so pi does not warn about
  # duplicate names.
  extensions = [
    "immich-guard.ts"
    "ringle-vault-guard.ts"
  ];
in
{
  home.file.".pi/agent/AGENTS.md".source = ../../../config/agents/RULES.md;

  home.activation.piSyncConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    DST="$HOME/.pi/agent"
    mkdir -p "$DST/extensions"
    chmod 700 "$HOME/.pi" "$DST" 2>/dev/null || true

    if [ -f "${../../../config/pi/settings.json}" ]; then
      if [ ! -f "$DST/settings.json" ] || ! cmp -s "${../../../config/pi/settings.json}" "$DST/settings.json"; then
        $DRY_RUN_CMD cp -f "${../../../config/pi/settings.json}" "$DST/settings.json"
        echo "pi: synced settings.json"
      fi
      # the store copy is read-only; pi writes settings.json at runtime
      $DRY_RUN_CMD chmod 644 "$DST/settings.json"
    fi

    if [ -f "${mcpSrc}" ]; then
      if [ ! -f "$DST/mcp.json" ] || ! cmp -s "${mcpSrc}" "$DST/mcp.json"; then
        $DRY_RUN_CMD cp -f "${mcpSrc}" "$DST/mcp.json"
        echo "pi: synced mcp.json"
      fi
      $DRY_RUN_CMD chmod 644 "$DST/mcp.json"
    fi

    ${lib.concatMapStrings (name: ''
      if [ -f "${../../../config/pi/extensions}/${name}" ]; then
        if [ ! -f "$DST/extensions/${name}" ] || ! cmp -s "${../../../config/pi/extensions}/${name}" "$DST/extensions/${name}"; then
          $DRY_RUN_CMD cp -f "${../../../config/pi/extensions}/${name}" "$DST/extensions/${name}"
          echo "pi: synced extensions/${name}"
        fi
        $DRY_RUN_CMD chmod 644 "$DST/extensions/${name}"
      fi
    '') extensions}

    # codebase-memory-mcp was retired 2026-09-13; the empty extension file pi
    # auto-discovered from that era is dead weight (never a real extension).
    if [ -f "$DST/extensions/cbmem.ts" ] && [ ! -s "$DST/extensions/cbmem.ts" ]; then
      $DRY_RUN_CMD rm -f "$DST/extensions/cbmem.ts"
      echo "pi: removed empty extensions/cbmem.ts"
    fi

    # Legacy skill symlinks into the canonical ~/.agents/skills (pi loads that
    # root itself; keeping both produces duplicate-name warnings).
    SKILLS="$HOME/.pi/agent/skills"
    if [ -d "$SKILLS" ]; then
      for d in "$SKILLS"/*; do
        [ -L "$d" ] || continue
        case "$(readlink "$d")" in
          ../../../.agents/skills/*|"$HOME/.agents/skills"/*)
            $DRY_RUN_CMD rm -f "$d"
            echo "pi: removed duplicate skill link $(basename "$d")"
            ;;
        esac
      done
    fi

    # never block switch
    true
  '';
}
