{
  config,
  lib,
  pkgs,
  ...
}:
{
  # herdr (https://herdr.dev) is the agent multiplexer again (2026-11-05),
  # replacing luvus (which replaced herdr on 2026-09-23). The binary comes from
  # the upstream installer (home/modules/upstream); this module owns the wiring
  # that has to run after the binary exists:
  #   - integrations: per-agent session identity/resume and lifecycle state.
  #     `herdr integration install omp` writes ~/.omp/agent/extensions/
  #     herdr-omp-agent-state.ts; `... install opencode` writes the server plugin
  #     (~/.config/opencode/plugins/herdr-agent-state.js), the shared TUI plugin
  #     (herdr-tui-session.js), the V2 TUI entrypoint (herdr-opencode/tui.js) and
  #     registers `./herdr-opencode` in ~/.config/opencode/cli.json (V1 goes in
  #     tui.jsonc). `herdr integration install pi` writes
  #     ~/.pi/agent/extensions/herdr-agent-state.ts (the rest of ~/.pi/agent is
  #     home/modules/pi). Herdr owns those files; the dotfiles cli.json copy
  #     carries the same registration so the copy activation cannot drop it.
  #   - skill: the old herdr TUI skill (`herdr --skill`) is retired; herdr-core
  #     owns the live skill and this module removes stale `herdr` copies from
  #     the harness roots so agents are not offered both.
  #   - cleanup: luvus served this role until 2026-11-05. Remove its binary,
  #     OpenCode TUI plugin, skill copies and OMP extension, plus its state dir
  #     and systemd units. The luvus server is daemonised by a oneshot unit with
  #     KillMode=process, so removing the unit does not reap it — stop it first.
  home.activation.herdrWiring =
    lib.hm.dag.entryAfter [ "writeBoundary" "systemd" "upstreamInstall" ]
      ''
        export PATH="$HOME/.local/bin:$HOME/.bun/bin:$PATH"
        warn() { echo "herdr: $*" >&2; }

        # herdr-core (the herdr-app runtime, also what remote Herdr app/phone
        # clients reach over SSH) keeps its terminals alive after logout only
        # with systemd linger. Enable when possible; polkit/sudo may refuse,
        # which must never block a switch (remote setup suggests the command).
        if command -v loginctl >/dev/null 2>&1 \
          && [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null || true)" != "yes" ]; then
          if ! loginctl enable-linger "$(id -un)" >/dev/null 2>&1; then
            warn "could not enable linger — run: sudo loginctl enable-linger $(id -un)"
          fi
        fi

        # luvus cleanup (one-time; every guard keeps later switches no-ops).
        systemctl --user stop luvus-web luvus-tunnel luvus-server >/dev/null 2>&1 || true
        if [ -x "$HOME/.local/bin/luvus" ]; then
          "$HOME/.local/bin/luvus" server stop >/dev/null 2>&1 || true
        fi
        if [ -e "$HOME/.local/bin/luvus" ]; then
          $DRY_RUN_CMD rm -f "$HOME/.local/bin/luvus"
          echo "herdr: removed luvus binary"
        fi
        for d in \
          "$HOME/.luvus" \
          "$HOME/.config/luvus" \
          "$HOME/.config/opencode/luvus-v2" \
          "$HOME/.config/opencode/skills/luvus" \
          "$HOME/.omp/agent/skills/luvus" \
          "$HOME/.agents/skills/luvus" \
          "$HOME/.claude/skills/luvus" \
          "$HOME/.letta/skills/luvus"
        do
          if [ -e "$d" ] || [ -L "$d" ]; then
            $DRY_RUN_CMD rm -rf "$d"
            echo "herdr: removed $d"
          fi
        done
        if [ -e "$HOME/.omp/agent/extensions/luvus.ts" ]; then
          $DRY_RUN_CMD rm -f "$HOME/.omp/agent/extensions/luvus.ts"
          echo "herdr: removed luvus omp extension"
        fi

        if [ -x "$HOME/.local/bin/herdr" ]; then
          for host in omp opencode pi; do
            if "$HOME/.local/bin/herdr" integration install "$host" >/dev/null 2>&1; then
              echo "herdr: $host integration installed"
            else
              warn "$host integration install failed (continuing)"
            fi
          done
        else
          warn "herdr binary missing — skipping integrations"
        fi

        # The old herdr TUI skill is retired in favour of herdr-core; remove any
        # copies so agents are not offered both herdr and herdr-core skills.
        for dir in \
          "$HOME/.agents/skills/herdr" \
          "$HOME/.config/opencode/skills/herdr" \
          "$HOME/.omp/agent/skills/herdr" \
          "$HOME/.claude/skills/herdr" \
          "$HOME/.codex/skills/herdr" \
          "$HOME/.hermes/skills/herdr"
        do
          if [ -e "$dir" ] || [ -L "$dir" ]; then
            $DRY_RUN_CMD rm -rf "$dir"
            echo "herdr: removed $dir"
          fi
        done

        # herdr-core's official Agent Skill (skills/herdr-core/SKILL.md in the
        # herdr-core repo) has no `--skill` printer; fetch the copy for the
        # installed core version (pinned tag v<version>, non-fatal) and sync it
        # into the harness roots. ~/.agents/skills covers pi, opencode and dsh;
        # the skills module mirrors it to ~/.claude/skills on the next switch.
        if [ -x "$HOME/.local/bin/herdr-core" ]; then
          CORE_SKILL="$HOME/.agents/skills/herdr-core/SKILL.md"
          CORE_VER="$(hc --version 2>/dev/null | sed -n 's/^[^0-9]*//p' || true)"
          CORE_TMP="$HOME/.herdr-core-skill.$$"
          if [ -n "$CORE_VER" ] && command -v curl >/dev/null 2>&1 \
            && curl -fsSL --max-time 15 \
                 "https://raw.githubusercontent.com/herdrdev/herdr-core/v$CORE_VER/skills/herdr-core/SKILL.md" \
                 -o "$CORE_TMP" 2>/dev/null; then
            mkdir -p "$(dirname "$CORE_SKILL")"
            if ! cmp -s "$CORE_TMP" "$CORE_SKILL" 2>/dev/null; then
              $DRY_RUN_CMD cp -f "$CORE_TMP" "$CORE_SKILL"
              echo "herdr: synced $CORE_SKILL"
            fi
          else
            [ -f "$CORE_SKILL" ] || warn "herdr-core skill missing and could not be fetched (continuing)"
          fi
          rm -f "$CORE_TMP"
          if [ -f "$CORE_SKILL" ]; then
            for dir in \
              "$HOME/.config/opencode/skills/herdr-core" \
              "$HOME/.omp/agent/skills/herdr-core" \
              "$HOME/.codex/skills/herdr-core"
            do
              mkdir -p "$dir"
              if ! cmp -s "$CORE_SKILL" "$dir/SKILL.md" 2>/dev/null; then
                $DRY_RUN_CMD cp -f "$CORE_SKILL" "$dir/SKILL.md"
                echo "herdr: synced $dir/SKILL.md"
              fi
            done
            if [ -d "$HOME/.hermes/skills" ] \
              && { [ -L "$HOME/.hermes/skills/herdr-core" ] || [ ! -e "$HOME/.hermes/skills/herdr-core" ]; }; then
              ln -sfn ../../.agents/skills/herdr-core "$HOME/.hermes/skills/herdr-core"
            fi
          fi
        else
          warn "herdr-core binary missing — skipping herdr-core skill"
        fi
      '';
}
