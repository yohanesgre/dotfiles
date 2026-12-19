{
  config,
  lib,
  pkgs,
  ...
}:
let
  extraServers = config.dotfiles.mcp.extraServers;

  # `dotfiles.mcp.extraServers` in omp's schema. Only the fields a definition
  # set are written, so the result stays close to the hand-written entries.
  renderServer =
    _: s:
    {
      inherit (s) type;
    }
    // lib.optionalAttrs (s.command != "") { inherit (s) command; }
    // lib.optionalAttrs (s.args != [ ]) { inherit (s) args; }
    // lib.optionalAttrs (s.env != { }) { env = s.env; }
    // lib.optionalAttrs (s.url != "") { inherit (s) url; }
    // lib.optionalAttrs (s.headers != { }) { inherit (s) headers; }
    // lib.optionalAttrs (s.timeout != null) { inherit (s) timeout; }
    // {
      inherit (s) enabled;
    };

  # The repo file is the base; extras are merged in at build time. A host with
  # no extras keeps copying the repo file, byte for byte.
  staticMcp = builtins.fromJSON (builtins.readFile ../../../config/omp/mcp.json);
  mergedMcp = pkgs.writeText "omp-mcp.json" (
    builtins.toJSON (
      staticMcp // { mcpServers = staticMcp.mcpServers // lib.mapAttrs renderServer extraServers; }
    )
  );

  # omp (oh-my-pi) keeps its user config in ~/.omp/agent — NOT under $XDG_CONFIG_HOME
  # (see omp://config-usage.md). The binary itself is installed by the upstream
  # installer (home/modules/upstream), like bun/rtk/opencode.
  #
  # top-level config documents omp reads; agents/ holds the subagent definitions;
  # extensions/ holds our OMP extension modules and skills/ our OMP-only skills
  # (both dirs are shared — herdr-omp-agent-state.ts is owned by the herdr
  # integration and skills/herdr-core by the herdr module, so only our files
  # are copied, nothing is pruned)
  #
  # MCP set (mcp.json): codegraph
  # (codegraph serve --mcp, the successor of the removed codebase-memory-mcp —
  # omp's explorer/reviewer/swe skills already call codegraph_explore). playwright
  # is declared but omp silently drops browser MCPs while the native browser
  # prelude is enabled (omp://mcp-config.md). codegraph gets a 120s timeout
  # because its first call may sync the index and omp's default is 30s.
  # jev-mcp (@jkudish/jev-mcp, 12 judgment tools) is reached through the
  # `jev-mcp-keyfile` wrapper (home/modules/opencode) so opencode, codex and omp
  # share one key path (~/.config/typesafe/key) — same server name
  # as opencode's entry, so the tool surface is identical across clients.
  # engram (Gentleman-Programming/engram) is omp's memory layer, same as
  # opencode: the `engram` MCP entry (`mem_*` tools) talks to the shared
  # `engram-serve` systemd user service on 127.0.0.1:7437. omp's OWN memory
  # backends stay off (config.yml: memory.backend "off", memories.enabled false).
  #
  # models.yml: override-only provider config (omp://models.md). Removed
  # 2026-10-11 when its sole custom provider (gmi-cloud) was retired, then
  # restored the same day to cap `commandcode` free-tier models at the gateway's
  # 32768 max_tokens — omp's catalog rows advertise up to 66K, so requests
  # otherwise fail `400 INVALID_REQUEST_BODY: max_tokens ... must be between 0
  # and 32768`. Since 2026-12-12 that provider is disabled in config.yml
  # (`disabledProviders: [commandcode]`); the caps are kept so re-enabling it
  # needs no rediscovery.
  #
  # AGENTS.md (2026-11-24): omp's user-level context file (~/.omp/agent/AGENTS.md,
  # one per scope; it shadows ~/.claude/CLAUDE.md for omp). It holds one line,
  # an `@` import of the ringle vault's GLOBAL.md — omp expands `@~/...` itself
  # (discovery/at-imports.ts) and leaves the literal token in place when the file
  # cannot be read, so a missing vault file never breaks startup.
  # mcp.json carries the `ringle` http server; ${RINGLE_URL} / ${RINGLE_TOKEN_OMP}
  # are expanded by omp from its own environment (discovery/helpers.ts), and an
  # unset variable stays literal, which fails auth instead of the config.
  # mcp.json is left out when extras are merged: ompExtraMcp installs the
  # merged file instead (the loop would otherwise put the repo copy back on
  # every switch and the extras step would rewrite it again).
  files = [
    "config.yml"
  ]
  ++ lib.optional (extraServers == { }) "mcp.json"
  ++ [
    "models.yml"
    "AGENTS.md"
  ];
in
{
  # Copy, not symlink: omp WRITES these at runtime (settings.set() persists the
  # global config.yml — TUI model/theme/status-line changes; /mcp edits mcp.json),
  # so a /nix/store symlink would either fail the write or be replaced by a real
  # file. cmp-guarded copy keeps the repo authoritative and idempotent:
  # dotfiles win on every switch, so pull runtime edits back first
  # (cp ~/.omp/agent/config.yml ~/projects/dotfiles/config/omp/config.yml).
  # Runtime state in the same directory (agent.db, history.db, sessions/, blobs/,
  # cache/, skills/, extensions/) is NOT managed here — omp and the Herdr
  # integration own it.
  home.activation.ompSyncConfig =
    lib.hm.dag.entryAfter [ "writeBoundary" "orchestrationH2HDependencies" ]
      ''
        SRC="$HOME/projects/dotfiles/config/omp"
        DST="$HOME/.omp/agent"
        if [ -d "$SRC" ]; then
          mkdir -p "$DST"
          for f in ${lib.concatStringsSep " " files}; do
            if [ -f "$SRC/$f" ] && { [ ! -f "$DST/$f" ] || ! cmp -s "$SRC/$f" "$DST/$f"; }; then
              $DRY_RUN_CMD cp -f "$SRC/$f" "$DST/$f"
              echo "omp: synced $f"
            fi
          done
          if [ -d "$SRC/agents" ]; then
            mkdir -p "$DST/agents"
            for a in "$SRC/agents"/*.md; do
              [ -f "$a" ] || continue
              b="$(basename "$a")"
              if [ ! -f "$DST/agents/$b" ] || ! cmp -s "$a" "$DST/agents/$b"; then
                $DRY_RUN_CMD cp -f "$a" "$DST/agents/$b"
                echo "omp: synced agents/$b"
              fi
            done
          fi
          # Our extension modules only — the same dir also holds
          # herdr-omp-agent-state.ts, which the herdr integration installs and
          # refreshes on its own schedule.
          if [ -d "$SRC/extensions" ]; then
            mkdir -p "$DST/extensions"
            for e in "$SRC/extensions"/*.ts; do
              [ -f "$e" ] || continue
              b="$(basename "$e")"
              if [ ! -f "$DST/extensions/$b" ] || ! cmp -s "$e" "$DST/extensions/$b"; then
                $DRY_RUN_CMD cp -f "$e" "$DST/extensions/$b"
                echo "omp: synced extensions/$b"
              fi
            done
          fi
          # Our skills only — the same root also holds `herdr-core`, fetched and
          # refreshed by the herdr module. Per-skill copy, nothing pruned.
          if [ -d "$SRC/skills" ]; then
            for s in "$SRC/skills"/*/SKILL.md; do
              [ -f "$s" ] || continue
              d="$(basename "$(dirname "$s")")"
              mkdir -p "$DST/skills/$d"
              if [ ! -f "$DST/skills/$d/SKILL.md" ] || ! cmp -s "$s" "$DST/skills/$d/SKILL.md"; then
                $DRY_RUN_CMD cp -f "$s" "$DST/skills/$d/SKILL.md"
                echo "omp: synced skills/$d/SKILL.md"
              fi
            done
          fi
          # opencode-peer was removed 2026-12-04. This sync never prunes, so drop the
          # retired extension and skill from hosts that still have them. The systemd
          # peer server was removed too; stop it once with
          # `systemctl --user disable --now opencode-peer-serve`.
          $DRY_RUN_CMD rm -f "$DST/extensions/opencode-peer.ts"
          $DRY_RUN_CMD rm -rf "$DST/skills/opencode-peer"
        fi
      '';

  # Merged mcp.json from `dotfiles.mcp.extraServers` (see `files` above).
  # cmp-guarded so an unchanged set is not rewritten on every switch.
  home.activation.ompExtraMcp = lib.mkIf (extraServers != { }) (
    lib.hm.dag.entryAfter [ "writeBoundary" "ompSyncConfig" ] ''
      SRC="${mergedMcp}"
      DST="$HOME/.omp/agent/mcp.json"
      if [ -f "$SRC" ] && { [ ! -f "$DST" ] || ! cmp -s "$SRC" "$DST"; }; then
        $DRY_RUN_CMD cp -f "$SRC" "$DST"
        echo "omp: applied extra MCP servers"
      fi
    ''
  );

  # No jev *plugin* for omp: omp-jev (0.1.1, its only release, no repository)
  # and jev-agent-tools both build their UI on pi-tui's pre-19 Component/Box
  # API, which omp 19 replaced with the reactive UiNode tree, so neither
  # extension loads (omp rejects them by name at install). omp gets the same
  # judgments from jev-mcp, the 12 tools above over the shared key path, and
  # omp-maestro's router does load but classifies and re-routes every prompt
  # by default with no persisted off switch, so it is not installed either.
  # Revisit when an omp-19-compatible jev extension ships. A stray user-scope
  # install (0.1.1, 2026-11-26) was removed 2026-12-04; nothing here manages
  # ~/.omp/plugins, so nothing reinstalls it.
}
