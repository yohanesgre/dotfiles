{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.immich;

  root = toString cfg.root;
  stateDir = "${config.home.homeDirectory}/.local/share/immich";
  # Rendered from .env.toml; do not edit (overwritten on the next start).
  envFile = "${config.home.homeDirectory}/.config/immich/immich.env";

  docker = "/usr/bin/docker";
  version = "v3.4.2";

  # Agent privacy guard: omp (config/omp/extensions/immich-guard.ts), opencode
  # (config/opencode/plugins/immich-guard.ts) and Claude Code (PreToolUse hook
  # below) pipe every shell command and file path through it and refuse what
  # it blocks: the key, .env.toml, the API, the containers, the library.
  immichGuard = pkgs.writeShellScriptBin "immich-guard" ''
    exec ${pkgs.python3}/bin/python3 -I ${./immich-guard.py} "$@"
  '';

  # `immich import check|upload DIR` (the `immich` command lives in
  # home/modules/local-llm): immich-go with the key read here, never by the
  # caller; uploads need a Yes in a desktop dialog. Not on PATH by itself.
  immichImport = pkgs.writeShellScriptBin "immich-import" ''
    export IMMICH_GO=${pkgs.immich-go}/bin/immich-go
    export IMMICH_PORT=${toString cfg.port}
    exec ${pkgs.bash}/bin/bash ${./immich-import.sh} "$@"
  '';
  guardBin = "${config.home.profileDirectory}/bin/immich-guard";

  composeFile = pkgs.writeText "immich-compose.yml" ''
    name: immich

    services:
      immich-server:
        container_name: immich_server
        image: ghcr.io/immich-app/immich-server:''${IMMICH_VERSION}
        restart: unless-stopped
        # 6-core host. Without a quota, a 7.5k-asset backlog (thumbnails, face
        # recognition, OCR, video transcode) pins every core and starves every
        # other service. 4.5 trades desktop headroom for throughput (the
        # user's choice): thumbnails ~214/min vs ~35/min at 2.5. Jobs run
        # niced; lower this if the desktop stutters during a backlog.
        cpus: "4.5"
        depends_on: [redis, database]
        env_file: [${envFile}]
        ports:
          - "127.0.0.1:${toString cfg.port}:2283"
        deploy:
          resources:
            reservations:
              devices:
                - driver: nvidia
                  count: 1
                  capabilities: [gpu, compute, video]
        volumes:
          - ''${UPLOAD_LOCATION}:/data
          - ${stateDir}/thumbs:/data/thumbs
          - ${stateDir}/encoded-video:/data/encoded-video
        networks: [default, nas]
        healthcheck:
          disable: false

      immich-machine-learning:
        container_name: immich_machine_learning
        # The -cuda variant ships CUDA onnxruntime and sets DEVICE=cuda itself;
        # the device reservation makes the GPU visible to the container.
        image: ghcr.io/immich-app/immich-machine-learning:''${IMMICH_VERSION}-cuda
        restart: unless-stopped
        cpus: "1.5"
        deploy:
          resources:
            reservations:
              devices:
                - driver: nvidia
                  count: 1
                  capabilities: [gpu, compute]
        env_file: [${envFile}]
        volumes:
          - ${stateDir}/model-cache:/cache
        networks: [default]
        healthcheck:
          disable: false

      redis:
        container_name: immich_redis
        image: docker.io/valkey/valkey:9@sha256:418652cfb58ef879d4978c33553735d7147016032d5aefaa14c828e611eb9dfd
        restart: unless-stopped
        # BullMQ keeps the job queue here. Without AOF a restart silently drops
        # every queued thumbnail/metadata/ML job, leaving assets unprocessed.
        command: ["valkey-server", "--appendonly", "yes", "--save", ""]
        volumes:
          - valkey-data:/data
        healthcheck:
          test: ["CMD-SHELL", "redis-cli ping | grep -q PONG"]
        networks: [default]

      database:
        container_name: immich_postgres
        image: ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0@sha256:bcf63357191b76a916ae5eb93464d65c07511da41e3bf7a8416db519b40b1c23
        restart: unless-stopped
        environment:
          POSTGRES_PASSWORD: ''${DB_PASSWORD}
          POSTGRES_USER: ''${DB_USERNAME}
          POSTGRES_DB: ''${DB_DATABASE_NAME}
          POSTGRES_INITDB_ARGS: "--data-checksums"
        volumes:
          - ''${DB_DATA_LOCATION}:/var/lib/postgresql/data
        shm_size: 128mb
        networks: [default]

    networks:
      nas:
        external: true
        name: nextcloud-nas

    volumes:
      valkey-data:
  '';

  # Renders Immich's compose env from .env.toml. Only the database password is
  # a secret; everything else is fixed host state.
  renderEnv = pkgs.writeText "immich-render-env.py" ''
    import pathlib
    import sys
    import tomllib

    src, dst = sys.argv[1], sys.argv[2]
    with open(src, "rb") as handle:
        data = tomllib.load(handle)

    password = str(data.get("IMMICH_DB_PASSWORD", "")).strip()
    if not password:
        # Support the documented SECTION_KEY flattening, e.g. [immich]
        # DB_PASSWORD, without ever printing a value.
        for name, value in data.items():
            if not isinstance(value, dict):
                continue
            if name == "immich":
                password = str(value.get("DB_PASSWORD", "")).strip()
            if not password:
                password = str(value.get("IMMICH_DB_PASSWORD", "")).strip()
            if password:
                break

    if not password:
        sections = ",".join(k for k, v in data.items() if isinstance(v, dict)) or "none"
        print(f"immich: missing IMMICH_DB_PASSWORD (sections: {sections})", file=sys.stderr)
        sys.exit(2)

    lines = [
        f"DB_PASSWORD={password}",
        "DB_USERNAME=postgres",
        "DB_DATABASE_NAME=immich",
        "IMMICH_VERSION=${version}",
        "UPLOAD_LOCATION=${root}/immich",
        "DB_DATA_LOCATION=${stateDir}/postgres",
        "TZ=Asia/Jakarta",
    ]
    pathlib.Path(dst).write_text("\n".join(lines) + "\n")
  '';

  preStart = pkgs.writeShellScript "immich-pre-start" ''
    set -eu
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:/usr/bin:/bin

    until ${docker} info >/dev/null 2>&1; do
      sleep 2
    done

    # The server joins this external network so Caddy can proxy it without
    # publishing anything on the LAN.
    tries=0
    until ${docker} network inspect nextcloud-nas >/dev/null 2>&1; do
      tries=$((tries + 1))
      if [ "$tries" -gt 30 ]; then
        echo "immich: network nextcloud-nas does not exist; start nextcloud-nas first" >&2
        exit 1
      fi
      sleep 2
    done

    mkdir -p ${stateDir}/thumbs ${stateDir}/encoded-video ${stateDir}/postgres \
             ${stateDir}/model-cache ${root}/immich/library
    mkdir -p "$(dirname ${lib.escapeShellArg envFile})"

    toml=""
    for base in ${config.home.homeDirectory}/projects/dotfiles ${config.home.homeDirectory}; do
      if [ -f "$base/.env.toml" ]; then
        toml="$base/.env.toml"
        break
      fi
    done

    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT

    # rc 0 = rendered, 2 = key absent, anything else = TOML/other failure.
    rc=0
    if [ -n "$toml" ]; then
      ${pkgs.python3}/bin/python3 ${renderEnv} "$toml" "$tmp" || rc=$?
    else
      rc=2
    fi

    # The Postgres data dir is 0700 uid 999 (container user), so the host user
    # cannot stat PG_VERSION. Track "a password was rendered" with own file.
    marker=${stateDir}/.env-rendered

    if [ "$rc" -eq 0 ]; then
      # An initialized database cannot accept a different password.
      if [ -f ${lib.escapeShellArg envFile} ]; then
        old=$(sed -n 's/^DB_PASSWORD=//p' ${lib.escapeShellArg envFile} | head -n 1)
        new=$(sed -n 's/^DB_PASSWORD=//p' "$tmp" | head -n 1)
        if [ "$old" != "$new" ]; then
          echo "immich: DB_PASSWORD in .env.toml differs from the one already used." >&2
          echo "immich: copy the current value from ${envFile} into .env.toml." >&2
          exit 1
        fi
      fi
      install -m 600 "$tmp" ${lib.escapeShellArg envFile}
      touch "$marker"
    elif [ "$rc" -eq 2 ] && [ -f ${lib.escapeShellArg envFile} ] \
      && [ ! -e "$marker" ]; then
      # One-time bootstrap: the password was minted before .env.toml was filled.
      echo "immich: IMMICH_DB_PASSWORD not set yet; bootstrapping from ${envFile}" >&2
    else
      if [ "$rc" -eq 2 ]; then
        echo "immich: IMMICH_DB_PASSWORD not found (top level or [immich] DB_PASSWORD)." >&2
        echo "immich: re-add it to .env.toml, then restart immich." >&2
      else
        echo "immich: rendering ${envFile} failed (rc=$rc); check .env.toml syntax." >&2
      fi
      exit 1
    fi
  '';
in
{
  options.services.immich = {
    enable = lib.mkEnableOption "Immich photo/video library (Docker)";

    port = lib.mkOption {
      type = lib.types.port;
      default = 2283;
      description = "Loopback port the Immich server publishes.";
    };

    root = lib.mkOption {
      type = lib.types.path;
      default = "/mnt/nas";
      description = "NAS filesystem holding the Immich originals.";
    };

    importCommand = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      internal = true;
      default = "${immichImport}/bin/immich-import";
      description = "Store path of the import script, for `immich import` and the MCP tools.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      immichGuard
      # Immich MCP wrapper: immich-library-mcp reads its key only from the env.
      # Exports the key from ~/.config/immich/api.key (0600, rendered from
      # .env.toml by this module) into the child, so the local `immich` omp
      # profile never needs it in its own process env. Only exists where Immich
      # runs, since the wrapper is useless elsewhere.
      (pkgs.writeShellScriptBin "immich-mcp-keyfile" ''
        if [ -s "$HOME/.config/immich/api.key" ]; then
          IMMICH_API_KEY="$(tr -d '[:space:]' < "$HOME/.config/immich/api.key")"
          export IMMICH_API_KEY
        fi
        export IMMICH_URL="''${IMMICH_URL:-http://127.0.0.1:2283}"
        export IMMICH_PUBLIC_URL="''${IMMICH_PUBLIC_URL:-https://photos.yohanesgre.com}"
        export TZ="''${TZ:-Asia/Jakarta}"
        exec ${pkgs.uv}/bin/uvx --from immich-library-mcp==0.1.0 immich-library-mcp "$@"
      '')
    ];

    # Claude Code: a PreToolUse hook on Bash and the file-reading tools runs
    # immich-guard (exit 2 refuses the call). ~/.claude/settings.json is
    # user-owned, so jq only adds the hook when missing and never removes
    # anything; an unparseable file is left untouched.
    home.activation.claudeImmichGuard = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      SETTINGS="$HOME/.claude/settings.json"
      mkdir -p "$HOME/.claude"
      [ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
      if ${pkgs.jq}/bin/jq -e . "$SETTINGS" >/dev/null 2>&1; then
        tmp="$(mktemp "$SETTINGS.XXXXXX")"
        if ${pkgs.jq}/bin/jq --arg cmd "${guardBin} claude-hook" '
              if ([.hooks.PreToolUse[]?.hooks[]?.command] | index($cmd)) then .
              else .hooks.PreToolUse = ((.hooks.PreToolUse // []) + [{
                matcher: "Bash|Read|Grep|Glob|LS|NotebookRead",
                hooks: [{ type: "command", command: $cmd, timeout: 10 }]
              }]) end' "$SETTINGS" > "$tmp" \
           && ! cmp -s "$tmp" "$SETTINGS"; then
          chmod --reference="$SETTINGS" "$tmp"
          $DRY_RUN_CMD mv -f "$tmp" "$SETTINGS"
          echo "immich: added the immich-guard hook to ~/.claude/settings.json"
        fi
        rm -f "$tmp"
      else
        warn "immich: $SETTINGS is not valid JSON; immich-guard hook not added (continuing)"
      fi
      true
    '';
    # Gateway entry: Caddy proxies it on the shared Docker network, the tunnel
    # publishes it on the loopback port, and dnsmasq answers it on the LAN.
    services.nas.extraProxies = [
      {
        hostname = "photos.yohanesgre.com";
        port = cfg.port;
        upstream = "immich_server:2283";
      }
    ];

    systemd.user.services.immich = {
      Unit = {
        Description = "Immich — photo/video library (Docker)";
        After = [
          "network-online.target"
          "nextcloud-nas.service"
        ];
        Wants = [
          "network-online.target"
          "nextcloud-nas.service"
        ];
        # Never start against an empty directory if the HDD failed to mount.
        ConditionPathIsMountPoint = root;
      };

      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStartPre = "${preStart}";
        ExecStart = "${docker} compose -f ${composeFile} --env-file ${envFile} up -d --remove-orphans";
        ExecStop = "${docker} compose -f ${composeFile} --env-file ${envFile} down";
        TimeoutStartSec = 900;
        TimeoutStopSec = 180;
        Restart = "on-failure";
        RestartSec = 30;
      };

      Install.WantedBy = [ "default.target" ];
    };

    # The storage template files assets under Albums/<album>/, but Immich only
    # applies it on upload. Adding an existing asset to an album moves nothing,
    # so a nightly migration run moves those files into their album folder.
    # Needs job.create on the shared API key.
    systemd.user.services.immich-storage-migration = {
      Unit = {
        Description = "Immich — move files to match the storage template";
        After = [ "immich.service" ];
        Requisite = [ "immich.service" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = toString (
          pkgs.writeShellScript "immich-storage-migration" ''
            set -eu
            key="$HOME/.config/immich/api.key"
            if [ ! -s "$key" ]; then
              echo "immich: no API key at $key; skipping storage migration" >&2
              exit 0
            fi
            ${pkgs.curl}/bin/curl -sSf -o /dev/null -X PUT \
              -H "x-api-key: $(cat "$key")" -H 'content-type: application/json' \
              -d '{"command":"start","force":false}' \
              http://127.0.0.1:${toString cfg.port}/api/jobs/storageTemplateMigration
          ''
        );
      };
    };

    systemd.user.timers.immich-storage-migration = {
      Unit.Description = "Nightly Immich storage template migration";
      Timer = {
        # After the 02:00 database backup.
        OnCalendar = "*-*-* 03:30:00";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # The one Immich API key every local tool uses (photo MCP, ask_photos name
    # lookup, game-mode queue pause): IMMICH_API_KEY, or `[immich] API_KEY`, in
    # .env.toml, rendered to ~/.config/immich/api.key (0600). It is kept out
    # of the shared session env (home/modules/env, config/zsh/extra.zsh) so
    # only the tools that read this file hold it. Never echoed to the log.
    home.activation.writeImmichApiKey = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      _toml=""
      for _base in "$HOME/projects/dotfiles" "$HOME"; do
        if [ -f "$_base/.env.toml" ]; then _toml="$_base/.env.toml"; break; fi
      done
      if [ -n "$_toml" ]; then
        _key=$(${pkgs.python3}/bin/python3 - "$_toml" 2>/dev/null <<'PY'
      import sys, tomllib
      try:
          data = tomllib.load(open(sys.argv[1], "rb"))
      except Exception:
          sys.exit(0)
      section = data.get("immich") if isinstance(data.get("immich"), dict) else {}
      print(str(data.get("IMMICH_API_KEY") or section.get("API_KEY") or "").strip())
      PY
      )
        if [ -n "$_key" ]; then
          _tmp=$(mktemp)
          printf '%s\n' "$_key" > "$_tmp"
          if ! cmp -s "$_tmp" "$HOME/.config/immich/api.key" 2>/dev/null; then
            $DRY_RUN_CMD mkdir -p "$HOME/.config/immich"
            $DRY_RUN_CMD install -m 600 "$_tmp" "$HOME/.config/immich/api.key"
            echo "immich: wrote ~/.config/immich/api.key (0600)"
          fi
          rm -f "$_tmp"
        else
          warn "IMMICH_API_KEY is empty in $_toml; ~/.config/immich/api.key untouched (continuing)"
        fi
      fi
      unset _toml _key _tmp _base
    '';
  };
}
