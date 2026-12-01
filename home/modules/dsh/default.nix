{ config, lib, ... }:
let
  home = config.home.homeDirectory;
  stateDir = "${home}/.local/state/dsh-web";
  chromeProfile = "${home}/.local/share/dsh-webapp/chrome";
in
{
  # DeepSeek Harness (dsh) — MIT agent harness from DeepSeek (developer preview,
  # 0.2.2-rc.5 at install time). Built on Cordis: every capability is a plugin,
  # and a profile is a patch stack. The binary comes from the upstream
  # installer (home/modules/upstream, bun global @deepseek-ai/dsh), like omp.
  #
  # Home: $DSH_HOME or ~/.dsh (packages/dsh-home-paths). `dsh web` (default
  # profile `web`) serves the UI on 127.0.0.1:3080. Profiles, sessions,
  # credentials and their own cordis.patch.yml are generated state; only the
  # global user layer is declared here:
  #   ~/.dsh/cordis.patch.yml  applies to every profile (MCP rows)
  #   ~/.dsh/AGENTS.md         user-global instructions
  #
  # Instructions: dsh loads $DSH_HOME/AGENTS.md, then
  # $DSH_AGENTS_HOME/AGENTS.md (default ~/.agents/AGENTS.md), then the project
  # chain (AGENTS.md/CLAUDE.md from the repo root down to the cwd). There is no
  # @-import syntax, so the shared rules ARE the file and the ringle vault's
  # GLOBAL.md goes into the shared agents root instead. One file per chain;
  # `maxBytes` 65,536 per chain is the dsh-base default.
  home.file.".dsh/AGENTS.md".source = ../../../config/agents/RULES.md;
  home.file.".dsh/cordis.patch.yml".source = ../../../config/dsh/cordis.patch.yml;

  # ringle GLOBAL.md for the shared agents root (dsh's second user-global
  # candidate). The vault mirror is pulled every 5 minutes (home/modules/ringle);
  # when it is absent — fresh machine before the first pull, or a host without
  # the vault — the link is skipped/removed. A real file at
  # ~/.agents/AGENTS.md is never clobbered. No `exit`: activation snippets
  # share one script.
  home.activation.dshRingleInstructions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    OBSIDIAN="$HOME/Obsidian"
    GLOBAL="$OBSIDIAN/ringle/_agents/GLOBAL.md"
    TARGET="$HOME/.agents/AGENTS.md"
    if [ -f "$GLOBAL" ]; then
      if [ -L "$TARGET" ] || [ ! -e "$TARGET" ]; then
        if mkdir -p "$HOME/.agents" && ln -sfn "$GLOBAL" "$TARGET"; then
          :
        else
          echo "dsh: could not link $TARGET -> $GLOBAL (continuing)" >&2
        fi
      else
        echo "dsh: $TARGET is not a symlink; leaving the ringle GLOBAL.md link alone" >&2
      fi
    elif [ -L "$TARGET" ]; then
      rm -f "$TARGET"
    fi
  '';

  # DSH Desktop ships macOS (arm64) and Windows (x64) builds only; on Linux the
  # supported surface is the Web UI. This is the local substitute: a systemd
  # user service owns `dsh web` and the launcher opens the authenticated URL in
  # a Chrome app window (dedicated profile, so the cookie and window are the
  # app's own). Starting the service on demand keeps it off until first click.
  #
  # The managed host binds 7439, not dsh's default 3080: a hand-started
  # `dsh web` owns 3080 and cannot share its in-memory token URL, and the
  # 3000-3999 range is the user's dev-server range. A fixed high port keeps the
  # app independent of whatever runs there. The launcher reads the real URL from
  # the service log; only this unit and its fallback name the port.
  #
  # The log is the URL handoff: `dsh web` prints
  # `dsh web: http://127.0.0.1:7439/?token=…` and the token exchange sets a
  # 30-day cookie signed by the persistent secret in ~/.dsh. StandardOutput=
  # truncate means each service start begins a fresh log, so the launcher can
  # never pick a token from a previous run. UMask + the 0700 state dir keep the
  # token URL out of other users' reach.
  home.file.".local/bin/dsh-webapp" = {
    executable = true;
    text = ''
      #!/bin/sh
      # DeepSeek Harness webapp: ensure dsh-web.service is running, then open
      # its authenticated UI in a Google Chrome app window.
      set -u

      LOG="${stateDir}/server.log"

      mkdir -p "${stateDir}" "${chromeProfile}" 2>/dev/null || true
      chmod 700 "${stateDir}" 2>/dev/null || true

      if ! systemctl --user is-active --quiet dsh-web.service; then
        systemctl --user start dsh-web.service \
          || echo "dsh-webapp: could not start dsh-web.service" >&2
      fi

      url=""
      i=0
      while [ "$i" -lt 120 ]; do
        if [ -s "$LOG" ]; then
          url=$(sed -n 's|^dsh web: \(http://127\.0\.0\.1:[0-9]*/?token=[^[:space:]]*\)$|\1|p' "$LOG" | tail -n 1)
          [ -n "$url" ] && break
        fi
        sleep 0.25
        i=$((i + 1))
      done

      if [ -z "$url" ]; then
        echo "dsh-webapp: no authenticated URL in $LOG; opening http://127.0.0.1:7439/" >&2
        url="http://127.0.0.1:7439/"
      fi

      exec google-chrome-stable \
        --app="$url" \
        --class=dsh-webapp \
        --user-data-dir="${chromeProfile}" \
        --no-first-run \
        --no-default-browser-check \
        "$@"
    '';
  };

  # Official dsh favicon (MIT, from @deepseek-ai/dsh-web-frontend/dist).
  xdg.dataFile."icons/hicolor/scalable/apps/dsh.svg".source = ../../../config/dsh/icon.svg;
  xdg.dataFile."applications/dsh-webapp.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=DeepSeek Harness
    GenericName=AI Agent
    Comment=DeepSeek Harness web UI in a Chrome app window
    Exec=${home}/.local/bin/dsh-webapp
    Icon=dsh
    Terminal=false
    StartupNotify=true
    StartupWMClass=dsh-webapp
    Categories=Development;
    Keywords=AI;Agent;DeepSeek;Harness;LLM;Coding;
  '';

  systemd.user.services.dsh-web = {
    Unit = {
      Description = "DeepSeek Harness web UI (dsh web)";
      After = [ "network.target" ];
    };
    Service = {
      Type = "simple";
      ExecStart = "${home}/.bun/bin/dsh web --no-open --port 7439";
      WorkingDirectory = home;
      Environment = [
        "PATH=${home}/.bun/bin:${home}/.local/bin:${home}/.nix-profile/bin:/usr/local/bin:/usr/bin:/bin"
      ];
      # No Restart: the launcher is the supervisor (one start per click). A
      # restart loop here would spawn a host every 2s if the port were taken.
      Restart = "no";
      UMask = "0077";
      StandardOutput = "truncate:${stateDir}/server.log";
      StandardError = "inherit";
    };
  };

  # systemd does not create the log's parent directory; the launcher would, but
  # the service may be started directly (`systemctl --user start dsh-web`).
  home.activation.dshWebStateDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "${stateDir}"
    chmod 700 "${stateDir}"
  '';
}
