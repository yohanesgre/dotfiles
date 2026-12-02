{
  config,
  lib,
  pkgs,
  ...
}:
let
  profile = "${config.home.homeDirectory}/.omp/profiles/immich/agent";
  # qwen3.5:2b with a 32k window baked in (Ollama's OpenAI route ignores
  # num_ctx, and the server default is 8k). The 22-tool schema alone is
  # several thousand tokens and one album or search result can add thousands
  # more: Ollama >= 0.40 rejects an over-long request with a 400 instead of
  # truncating it as 0.23 did. Hybrid attention makes the window cheap:
  # +2.52 GB VRAM at 16k, +2.66 GB at 32k (nvidia-smi delta, projector in).
  baseModel = "qwen3.5:2b-q4_K_M";
  model = "qwen3.5-immich:2b";
  modelfile = pkgs.writeText "qwen3.5-immich.Modelfile" ''
    FROM ${baseModel}
    PARAMETER num_ctx 32768
  '';
  stateDir = "${config.home.homeDirectory}/.local/state/game-mode";
  # pacman's /usr/bin/ollama when installed, else the old manual install.
  ollama = ''"$(command -v /usr/bin/ollama || command -v ollama || echo /usr/local/bin/ollama)"'';

  # This profile is the local Immich agent: one MCP server (photos only), the
  # local model, and no built-in tools (`immich-chat` passes --tools=). A 3B
  # model cannot pick the right tool out of the full default roster
  # (~70 MCP tools); with only the 22 Immich tools it calls immich_albums etc.
  # reliably.
  mcp = pkgs.writeText "immich-profile-mcp.json" ''
    {
      "$schema": "https://raw.githubusercontent.com/can1357/oh-my-pi/main/packages/coding-agent/src/config/mcp-schema.json",
      "mcpServers": {
        "immich": {
          "type": "stdio",
          "command": "immich-mcp-keyfile",
          "args": ["--stdio"],
          "timeout": 180000,
          "enabled": true
        }
      }
    }
  '';

  settings = pkgs.writeText "immich-profile-config.yml" ''
    modelRoles:
      default: ollama/${model}
      smol: ollama/${model}
      tiny: ollama/${model}
  '';

  # Ollama serves /v1/chat/completions; the Responses route 404s.
  models = pkgs.writeText "immich-profile-models.yml" ''
    providers:
      ollama:
        api: openai-completions
        baseUrl: http://127.0.0.1:11434/v1
        auth: none
        models:
          - id: ${model}
            name: Qwen3.5 2B (local)
            contextWindow: 32768
            maxTokens: 2048
            supportsTools: true
  '';

  # `immich chat` → local model, only the photo tools, no shell/edit. The
  # model is unloaded on exit so the VRAM is free again right away.
  immichChat = pkgs.writeShellScriptBin "immich-chat" ''
    if [ -e "${stateDir}/on" ]; then
      echo "immich chat: game mode is on; run 'immich game off' first." >&2
      exit 1
    fi
    OMP_BIN="$(command -v omp || echo /usr/local/bin/omp)"
    # Private by construction: isolated profile (no cloud auth), no built-in
    # tools, auxiliary services pinned to the local provider, and no rules,
    # skills or extensions pulled in from the working directory.
    # The photo prompt replaces omp's coding prompt (~4k tokens of rules that
    # do not apply here). Its tool cheat sheet and call examples are what stop
    # a 2B model from guessing: without them it fed immich_count bad args,
    # fell back to immich_search and made numbers up (11/14 vs 14/14 on the
    # 2026-12-01 count questions). Qwen's default sampling stays: temperature
    # 0.6 / presence_penalty 0 scored worse (12/14) and still invented one.
    mkdir -p "${profile}/work"
    rc=0
    "$OMP_BIN" --profile immich --tools= --offline --no-rules --no-skills \
      --no-extensions --cwd "${profile}/work" \
      --system-prompt ${./immich-system.md} "$@" || rc=$?
    ${ollama} stop ${model} >/dev/null 2>&1 || true
    exit "$rc"
  '';

  # `immich-ask-mcp`: the immich-private MCP server, cloud agents' only way
  # into Immich (omp, opencode, Claude Code). ask_photos is answered by the
  # local photo agent and redacted (names, files, links, IDs, coordinates);
  # the operations tools run the scripts below. See immich-ask-mcp.py.
  # `immich ask` runs the same pipeline with --ask, kept local.
  immichAskMcp = pkgs.writeShellScriptBin "immich-ask-mcp" ''
    export IMMICH_ASK_CMD=${pkgs.writeShellScript "immich-ask" ''
      exec ${immichChat}/bin/immich-chat -p --no-session "$@" </dev/null
    ''}
    export GAME_MODE_STATE="${stateDir}/on"
    export IMMICH_KEY_FILE="${config.home.homeDirectory}/.config/immich/api.key"
    export IMMICH_ASK_MODEL="${model}"
    export IMMICH_STATUS_CMD="${immichOps}/bin/immich-ops"
    export IMMICH_IMPORT_CMD="${config.services.immich.importCommand}"
    export IMMICH_ALBUMS_CMD="${immichAlbums}/bin/immich-albums"
    export IMMICH_GAME_CMD="${gameMode}/bin/game-mode"
    export IMMICH_TAKEOUT_CMD="${immichTakeout}/bin/immich-takeout"
    export PATH="${lib.makeBinPath [ pkgs.systemd ]}:$PATH"
    exec ${pkgs.python3}/bin/python3 -I ${./immich-ask-mcp.py} "$@"
  '';

  # `immich albums propose|review|apply`: files assets that are in no album
  # into albums that already exist; it never creates one (the user decides
  # which albums exist, and album names become folders via the storage
  # template). Rules group the assets and suggest an album by day overlap;
  # the local model only reads the user's per-group notes into actions the
  # page shows for confirmation. The page binds 127.0.0.1 with a per-run
  # token; nothing changes in Immich until `apply` and its y/N.
  immichAlbums = pkgs.writeShellScriptBin "immich-albums" ''
    export GAME_MODE_STATE="${stateDir}/on"
    export IMMICH_KEY_FILE="${config.home.homeDirectory}/.config/immich/api.key"
    export IMMICH_ASK_MODEL="${model}"
    export IMMICH_ALBUMS_PAGE=${./immich-albums.html}
    exec ${pkgs.python3}/bin/python3 -I ${./immich-albums.py} "$@"
  '';

  # `immich screenshots --album NAME`: the owner's one-shot staging of
  # unalbumed screenshots in an album that already exists, for cleanup by
  # hand. Metadata only (filename / PNG without camera EXIF), dry run unless
  # --apply, nothing without --album. It is
  # not exposed to cloud agents: immich-guard refuses it with the other
  # immich-* commands.
  immichScreenshots = pkgs.writeShellScriptBin "immich-screenshots" ''
    export IMMICH_KEY_FILE="${config.home.homeDirectory}/.config/immich/api.key"
    exec ${pkgs.python3}/bin/python3 -I ${./immich-screenshots.py} "$@"
  '';

  # `immich takeout check|apply DIR`: a Google Takeout extracted part by part
  # into one folder. Sets sidecar locations immich-go skipped (it applies a
  # sidecar only on a fresh upload, never to an asset the server already
  # has) and deletes media the server has (same SHA-1), keeping every JSON
  # and recording path -> asset id so a sidecar from a later part still
  # finds its asset. Agents: check_takeout, apply_takeout (dialog-gated).
  immichTakeout = pkgs.writeShellScriptBin "immich-takeout" ''
    export IMMICH_KEY_FILE="${config.home.homeDirectory}/.config/immich/api.key"
    exec ${pkgs.python3}/bin/python3 -I ${./immich-takeout.py} "$@"
  '';

  # `immich albums panel ACTION`: what the panel widget runs. The review page runs as
  # a transient user unit (immich-albums-review) so it outlives the click;
  # apply opens in a terminal because its y/N questions are the owner's to
  # answer. propose/apply refuse while a review page is running.
  immichAlbumsPanel = pkgs.writeShellScriptBin "immich-albums-panel" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.jq
      ]
    }:/usr/bin:/bin
    ia=${immichAlbums}/bin/immich-albums
    unit=immich-albums-review
    url() { "$ia" status | jq -r '.review.url // empty'; }
    case "''${1:-status}" in
      status) exec "$ia" status ;;
      propose) "$ia" propose 2>&1 | tail -n 2 ;;
      review)
        if [ -z "$(url)" ]; then
          systemctl --user reset-failed "$unit" 2>/dev/null
          systemd-run --user --quiet --collect --unit="$unit" "$ia" review --no-open             || { echo "could not start the review page"; exit 1; }
          for _ in $(seq 1 120); do [ -n "$(url)" ] && break; sleep 0.5; done
        fi
        u="$(url)"
        if [ -n "$u" ]; then xdg-open "$u" >/dev/null 2>&1 & echo "review page open"
        else echo "the review page did not start; see: journalctl --user -u $unit"; exit 1; fi
        ;;
      stop)
        if systemctl --user --quiet is-active "$unit"; then
          systemctl --user stop "$unit"
        else
          # Started by hand in a terminal: end it like Ctrl-C.
          pid="$("$ia" status | jq -r '.review.pid // empty')"
          [ -n "$pid" ] && kill -INT "$pid"
        fi
        for _ in $(seq 1 20); do [ -z "$(url)" ] && break; sleep 0.25; done
        echo "review page stopped"
        ;;
      apply)
        cmd="$ia apply; echo; read -r -p 'Press Enter to close. ' _"
        if command -v ghostty >/dev/null; then
          ghostty -e ${pkgs.bash}/bin/bash -c "$cmd" >/dev/null 2>&1 &
        else
          konsole -e ${pkgs.bash}/bin/bash -c "$cmd" >/dev/null 2>&1 &
        fi
        echo "apply opened in a terminal"
        ;;
      *) echo "usage: immich albums panel status|propose|review|stop|apply" >&2; exit 2 ;;
    esac
  '';

  # `immich game on|off|status` frees the RTX 3050 for games: unloads every
  # Ollama model, pauses the GPU-backed Immich queues, and stops the ML
  # container (an idle CUDA context alone holds ~0.8 GB). The gallery stays
  # up; only smart search and new ML/transcode work wait until `off`.
  gameMode = pkgs.writeShellScriptBin "game-mode" ''
    set -uo pipefail
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.curl
        pkgs.gawk
        pkgs.jq
      ]
    }:/usr/bin:/bin
    state="${stateDir}"
    key="${config.home.homeDirectory}/.config/immich/api.key"
    api="http://127.0.0.1:2283/api"
    queues="faceDetection facialRecognition smartSearch duplicateDetection ocr videoConversion"

    # Uses the shared Immich key (~/.config/immich/api.key, rendered from
    # IMMICH_API_KEY in .env.toml; needs queue.read + queue.update). Only queues
    # that game mode itself paused are resumed, so a backlog the user paused
    # on purpose stays paused. Without a key, ML jobs queued meanwhile fail
    # and need a "Missing" re-run from the admin UI.
    api_key() {
      if [ -s "$key" ]; then tr -d '[:space:]' < "$key"; fi
    }
    immich() {
      local method="$1" path="$2" body="''${3:-}"
      curl -fsS -X "$method" "$api$path" \
        -H @<(printf 'x-api-key: %s\n' "$(api_key)") \
        -H 'content-type: application/json' \
        ''${body:+-d "$body"}
    }
    pause_queues() {
      if [ -z "$(api_key)" ]; then
        echo "immich game: no Immich key ($key; set IMMICH_API_KEY in .env.toml); queues not paused" >&2
        return 0
      fi
      : > "$state/paused"
      for q in $queues; do
        paused=$(immich GET "/queues/$q" | jq -r .isPaused) || {
          echo "immich game: could not read queue $q" >&2; continue; }
        [ "$paused" = "true" ] && continue
        immich PUT "/queues/$q" '{"isPaused":true}' >/dev/null \
          && echo "$q" >> "$state/paused" \
          || echo "immich game: could not pause queue $q" >&2
      done
    }
    resume_queues() {
      [ -s "$state/paused" ] || return 0
      if [ -z "$(api_key)" ]; then
        echo "immich game: no Immich key; queues in $state/paused stay paused" >&2
        return 0
      fi
      while read -r q; do
        immich PUT "/queues/$q" '{"isPaused":false}' >/dev/null \
          || echo "immich game: could not resume queue $q" >&2
      done < "$state/paused"
      rm -f "$state/paused"
    }

    vram() {
      nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader \
        | awk '{print "VRAM: " $1 " / " $3 " MiB"}'
    }

    case "''${1:-status}" in
      on)
        if [ -e "$state/on" ]; then
          echo "game mode is already on"; vram; exit 0
        fi
        mkdir -p "$state"
        touch "$state/on"
        pause_queues
        ${ollama} ps 2>/dev/null | awk 'NR>1 {print $1}' | while read -r m; do
          ${ollama} stop "$m" >/dev/null 2>&1 || true
        done
        docker stop immich_machine_learning >/dev/null 2>&1 || true
        sleep 2
        echo "game mode on"; vram
        ;;
      off)
        docker start immich_machine_learning >/dev/null 2>&1 \
          || echo "immich game: immich_machine_learning did not start" >&2
        resume_queues
        rm -f "$state/on"
        echo "game mode off"; vram
        ;;
      status)
        if [ -e "$state/on" ]; then echo "game mode: on"; else echo "game mode: off"; fi
        echo "immich ML: $(docker inspect -f '{{.State.Status}}' immich_machine_learning 2>/dev/null || echo missing)"
        echo "ollama: $(${ollama} ps 2>/dev/null | awk 'NR>1 {printf "%s ", $1}')"
        vram
        ;;
      *)
        echo "usage: immich game on|off|status" >&2
        exit 2
        ;;
    esac
  '';

  # `immich status` / `immich queues ...`: see immich-ops.sh.
  immichOps = pkgs.writeShellScriptBin "immich-ops" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.curl
        pkgs.gawk
        pkgs.jq
        pkgs.util-linux
      ]
    }:/usr/bin:/bin
    export IMMICH_GAME=${gameMode}/bin/game-mode
    export IMMICH_ALBUMS=${immichAlbums}/bin/immich-albums
    exec ${pkgs.bash}/bin/bash ${./immich-ops.sh} "$@"
  '';

  # `immich`: the owner's one command for everything Immich on this machine.
  # The scripts above are not on PATH by themselves. Cloud agents never run
  # it (immich-guard refuses it); they use the immich-private MCP tools.
  immichCli = pkgs.writeShellScriptBin "immich" ''
    usage() {
      cat <<'USAGE'
    usage: immich COMMAND

      ask QUESTION...              one checked answer from the local photo agent
      chat [omp args]              talk to the local photo agent (qwen3.5, offline)
      import check|upload DIR      crosscheck a folder, or upload it (asks in a dialog)
      albums propose|review|apply  file photos in no album into existing albums
      albums status                proposal counts as JSON
      screenshots --album NAME     stage unalbumed screenshots in an album (--apply)
      takeout check|apply DIR      set Takeout locations, delete uploaded media, keep JSON
      game on|off|status           free the GPU for games, and back
      status                       containers, GPU, disk, queues, latest import
      queues [all]                 queues with work, or all queues
      queues pause|resume QUEUE... pause or resume queues
    USAGE
    }
    cmd="''${1:-}"
    [ $# -gt 0 ] && shift
    case "$cmd" in
      ask)
        [ $# -gt 0 ] || { echo "usage: immich ask QUESTION" >&2; exit 2; }
        exec ${immichAskMcp}/bin/immich-ask-mcp --ask "$@" ;;
      chat) exec ${immichChat}/bin/immich-chat "$@" ;;
      import) exec ${config.services.immich.importCommand} "$@" ;;
      albums)
        if [ "''${1:-}" = panel ]; then shift; exec ${immichAlbumsPanel}/bin/immich-albums-panel "$@"; fi
        exec ${immichAlbums}/bin/immich-albums "$@" ;;
      screenshots) exec ${immichScreenshots}/bin/immich-screenshots "$@" ;;
      takeout) exec ${immichTakeout}/bin/immich-takeout "$@" ;;
      game) exec ${gameMode}/bin/game-mode "$@" ;;
      status | queues) exec ${immichOps}/bin/immich-ops "$cmd" "$@" ;;
      "" | -h | --help | help) usage ;;
      *) echo "immich: unknown command '$cmd'" >&2; usage >&2; exit 2 ;;
    esac
  '';

  # Panel toggle for game mode. kpackage needs a real directory tree. The QML
  # calls `immich game` through the profile path (plasmashell has no
  # ~/.nix-profile/bin on PATH, and a store path would go stale until
  # plasmashell restarts).
  plasmoid = pkgs.runCommand "plasmoid-gamemode" { } ''
    cp -r ${./plasmoid} $out
    chmod -R u+w $out
    substituteInPlace $out/contents/ui/main.qml \
      --replace-fail "@gameMode@" "${config.home.profileDirectory}/bin/immich game"
  '';

  # Panel popup for immich-albums: counts, Propose, Review/Stop, Apply. It
  # calls the helper through the profile path, not its store path: plasmashell
  # keeps a widget's QML in memory until restarted, so a store path would keep
  # running the old helper (and an old review page) after every switch.
  albumsPlasmoid = pkgs.runCommand "plasmoid-immich-albums" { } ''
    cp -r ${./plasmoid-albums} $out
    chmod -R u+w $out
    substituteInPlace $out/contents/ui/main.qml \
      --replace-fail "@panel@" "${config.home.profileDirectory}/bin/immich albums panel"
  '';
in
{
  # Everything systemd/compositor-launched sees the same 8k window the Ollama
  # service runs (host: /etc/systemd/system/ollama.service.d/context.conf).
  home.file.".config/environment.d/91-ollama.conf".text = "OLLAMA_CONTEXT_LENGTH=8192\n";

  # `immich` for the owner; `immich-ask-mcp` stays on PATH because the omp and
  # opencode configs start the MCP server by name.
  home.packages = [
    immichCli
    immichAskMcp
  ];

  # Claude Code gets the same immich-private MCP server as omp and opencode,
  # registered once at user scope (~/.claude.json is app state, never
  # templated; `mcp get` guards against re-adding or overwriting an edit).
  home.activation.claudeImmichPrivate = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    CLAUDE_BIN="$HOME/.local/bin/claude"
    if [ ! -x "$CLAUDE_BIN" ]; then
      warn "claude binary missing; immich-private MCP not registered (continuing)"
    elif ! "$CLAUDE_BIN" mcp get immich-private >/dev/null 2>&1; then
      $DRY_RUN_CMD "$CLAUDE_BIN" mcp add-json --scope user immich-private \
        '{"type":"stdio","command":"${config.home.profileDirectory}/bin/immich-ask-mcp"}' >/dev/null 2>&1 \
        && echo "immich: registered the immich-private MCP for Claude Code" \
        || warn "could not register the immich-private MCP for Claude Code (continuing)"
    fi
    true
  '';

  # Copied, not linked: Nix store files all have mtime 1970, so plasmashell's
  # on-disk QML cache (keyed on path + mtime) would keep serving the first
  # build forever. A fresh copy gets a current mtime; plasmashell still needs
  # a restart to drop its in-memory copy.
  home.activation.gamemodePlasmoid = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.concatMapStrings
      (pkg: ''
        dst="${config.home.homeDirectory}/.local/share/plasma/plasmoids/${pkg.id}"
        if [ "$(cat "$dst/.nix-source" 2>/dev/null)" != "${pkg.src}" ]; then
          $DRY_RUN_CMD rm -rf "$dst"
          $DRY_RUN_CMD mkdir -p "$(dirname "$dst")"
          $DRY_RUN_CMD cp -r --no-preserve=mode,ownership,timestamps ${pkg.src} "$dst"
          [ -n "''${DRY_RUN_CMD:-}" ] || echo "${pkg.src}" > "$dst/.nix-source"
        fi
      '')
      [
        {
          id = "com.yohanes.gamemode";
          src = plasmoid;
        }
        {
          id = "com.yohanes.immichalbums";
          src = albumsPlasmoid;
        }
      ]
  );

  home.activation.immichProfile = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # (Re)derive the 32k model from the base on every switch, so a Modelfile
    # change lands; it takes ~1 s and shares the base's blobs. Never pull here
    # (1.9 GB would block the switch), only point at the command.
    OLLAMA_BIN=${ollama}
    if "$OLLAMA_BIN" show ${baseModel} >/dev/null 2>&1; then
      $DRY_RUN_CMD "$OLLAMA_BIN" create ${model} -f ${modelfile} >/dev/null 2>&1 \
        || warn "ollama create ${model} failed (continuing)"
    else
      warn "Ollama has no ${baseModel}; run 'ollama pull ${baseModel}' and switch again (continuing)"
    fi
    P="${profile}"
    $DRY_RUN_CMD mkdir -p "$P"
    $DRY_RUN_CMD cp -f ${mcp} "$P/mcp.json"
    $DRY_RUN_CMD cp -f ${settings} "$P/config.yml"
    $DRY_RUN_CMD cp -f ${models} "$P/models.yml"
  '';
}
