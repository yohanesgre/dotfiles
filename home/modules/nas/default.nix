{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.nas;

  root = toString cfg.root;

  # Every hostname the gateway serves: Nextcloud first, then whatever other
  # modules register (e.g. Immich). One list drives Caddy, dnsmasq and the
  # tunnel ingress so the three cannot drift apart.
  proxies = [
    {
      hostname = cfg.domain;
      port = cfg.port;
      upstream = "app:80";
    }
  ]
  ++ cfg.extraProxies;

  # Host state, never in the Nix store: tunnel credentials (0600). The compose
  # env file is rendered from .env.toml on every start (0600 cache).
  credentials = "${config.home.homeDirectory}/.cloudflared/${cfg.tunnelId}.json";
  tunnelConfig = "${config.home.homeDirectory}/.cloudflared/nas.yml";
  # Rendered from .env.toml; do not edit (overwritten on the next start).
  envFile = "${config.home.homeDirectory}/.config/nextcloud/nas.env";

  # Docker from the distro (the daemon and the compose plugin are host packages,
  # like the pacman-managed daemon OpenBot uses). Nix only supplies config.
  docker = "/usr/bin/docker";

  # LAN TLS endpoint: Caddy gets a Let's Encrypt cert through the tunnel's
  # HTTP-01 carve-out (no Cloudflare DNS API token) and serves the same
  # Nextcloud on 443. Public traffic still goes Cloudflare -> app:8080; only
  # clients whose DNS points nas.<domain> here use this path.
  # LAN DNS. The DIR-X1560 has no custom host-entry or DHCP-reservation UI in
  # firmware 1.04. Its WAN primary DNS is already set to the homestation
  # (secondary 1.1.1.1) and its DNS Relay is off, so DHCP clients receive those
  # WAN DNS servers directly. This container is the primary they query: answer
  # the NAS name locally, forward the rest.
  lanIp = "192.168.0.131";
  # local-ttl must stay positive: the DIR-X1560 DNS relay emits malformed
  # packets for TTL-0 local answers.
  dnsmasqConfig = pkgs.writeText "nextcloud-nas-dnsmasq.conf" ''
    listen-address = ${lanIp}
    bind-interfaces
    no-resolv
    no-hosts
    server = 1.1.1.1
    server = 8.8.8.8
    ${lib.concatMapStrings (p: "address=/${p.hostname}/${lanIp}" + "\n") proxies}
    domain-needed
    bogus-priv
    cache-size = 10000
    local-ttl = 60
  '';

  caddyHttpPort = 8081;
  caddyFile = pkgs.writeText "nextcloud-nas-Caddyfile" ''
    {
      http_port 8080
      https_port 443
      email yohanesgre@gmail.com
      storage file_system /data
    }

    ${lib.concatMapStrings (p: ''
      ${p.hostname} {
        tls {
          issuer acme {
            dir https://acme-v02.api.letsencrypt.org/directory
            disable_tlsalpn_challenge
          }
        }
        reverse_proxy ${p.upstream}
      }

    '') proxies}
  '';

  composeFile = pkgs.writeText "nextcloud-nas-compose.yml" ''
    name: nextcloud-nas

    services:
      db:
        image: mariadb:11.4
        restart: unless-stopped
        command: --transaction-isolation=READ-COMMITTED --innodb-file-per-table=1
        environment:
          MARIADB_AUTO_UPGRADE: "1"
          MYSQL_ROOT_PASSWORD: ''${MYSQL_ROOT_PASSWORD}
          MYSQL_DATABASE: nextcloud
          MYSQL_USER: nextcloud
          MYSQL_PASSWORD: ''${MYSQL_PASSWORD}
        volumes:
          - ${root}/nextcloud/db:/var/lib/mysql
        healthcheck:
          test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
          interval: 10s
          timeout: 5s
          retries: 10
        networks: [nas]

      redis:
        image: redis:7-alpine
        restart: unless-stopped
        command: redis-server --requirepass ''${REDIS_PASSWORD}
        volumes:
          - ${root}/nextcloud/redis:/data
        networks: [nas]

      app:
        image: nextcloud:35-apache
        restart: unless-stopped
        depends_on:
          db:
            condition: service_healthy
          redis:
            condition: service_started
        ports:
          - "127.0.0.1:${toString cfg.port}:80"
        environment:
          MYSQL_HOST: db
          MYSQL_DATABASE: nextcloud
          MYSQL_USER: nextcloud
          MYSQL_PASSWORD: ''${MYSQL_PASSWORD}
          REDIS_HOST: redis
          REDIS_HOST_PASSWORD: ''${REDIS_PASSWORD}
          NEXTCLOUD_ADMIN_USER: ''${NEXTCLOUD_ADMIN_USER}
          NEXTCLOUD_ADMIN_PASSWORD: ''${NEXTCLOUD_ADMIN_PASSWORD}
          NEXTCLOUD_TRUSTED_DOMAINS: "${cfg.domain} 127.0.0.1 localhost"
          NEXTCLOUD_UPDATE: "1"
          TRUSTED_PROXIES: 172.16.0.0/12
          OVERWRITEPROTOCOL: https
          OVERWRITECLIURL: https://${cfg.domain}
          PHP_MEMORY_LIMIT: 512M
          PHP_UPLOAD_LIMIT: 16G
          # The image pins Apache LimitRequestBody to 1G by default; PHP is
          # already 16G. 0 makes Apache unlimited (the local Caddy path).
          APACHE_BODY_LIMIT: "0"
        volumes:
          - ${root}/nextcloud/html:/var/www/html
          - ${root}/nextcloud/data:/var/www/html/data
          - ${configHook}:/docker-entrypoint-hooks.d/before-starting/10-nas-config.sh:ro
        networks: [nas]

      caddy:
        image: caddy:2-alpine
        restart: unless-stopped
        depends_on: [app]
        ports:
          - "443:443"
          - "127.0.0.1:${toString caddyHttpPort}:8080"
        environment:
          XDG_DATA_HOME: /data
        volumes:
          - ${caddyFile}:/etc/caddy/Caddyfile:ro
          - ${root}/nextcloud/caddy:/data
        networks: [nas]

      dnsmasq:
        image: 4km3/dnsmasq:2.90-r3-alpine-3.22.2
        restart: unless-stopped
        network_mode: host
        volumes:
          - ${dnsmasqConfig}:/etc/dnsmasq.conf:ro

    networks:
      nas:
        name: nextcloud-nas
  '';

  # Runs on every container start (entrypoint before-starting hook): keeps the
  # settings the image exposes only through occ in sync without a manual step.
  configHook = pkgs.writeTextFile {
    name = "nextcloud-nas-config.sh";
    executable = true;
    text = ''
      #!/bin/sh
      set -eu
      occ() { php /var/www/html/occ "$@"; }

      # The image writes DB/Redis credentials into config.php only at install
      # time. Apply the current env values first (no DB needed) so rotations in
      # .env.toml work and the occ calls below can connect.
      php -r '
      $file = "/var/www/html/config/config.php";
      $CONFIG = [];
      include $file;
      $config = $CONFIG;
      $dbPassword = getenv("MYSQL_PASSWORD");
      if ($dbPassword !== false && $dbPassword !== "") {
          $config["dbpassword"] = $dbPassword;
      }
      $redisPassword = getenv("REDIS_HOST_PASSWORD");
      if ($redisPassword !== false && $redisPassword !== "") {
          if (!isset($config["redis"]) || !is_array($config["redis"])) {
              $config["redis"] = [];
          }
          $config["redis"]["password"] = $redisPassword;
      }
      $php = "<?php\n\$CONFIG = " . var_export($config, true) . ";\n";
      if (file_put_contents($file, $php) === false) {
          fwrite(STDERR, "nextcloud-nas: config.php credential sync failed\n");
          exit(1);
      }
      '

      # Cloudflare puts the real client IP in CF-Connecting-IP; without this
      # every request appears to come from the Docker gateway.
      occ config:system:set forwarded_for_headers 0 --value HTTP_CF_CONNECTING_IP
      occ config:system:set default_phone_region --value ID

      # Cron mode is driven by nextcloud-nas-cron.timer; previews run in the
      # 01:00 WIB maintenance window. Keep the image limits in sync.
      occ background:cron
      occ config:system:set maintenance_window_start --value=18 --type=integer
      occ config:system:set preview_max_filesize_image --value=100 --type=integer
      occ config:system:set preview_max_filesize --value=100 --type=integer
      occ config:system:set preview_max_x --value=2048 --type=integer
      occ config:system:set preview_max_y --value=2048 --type=integer
      occ config:system:set preview_max_memory --value=512 --type=integer
      occ config:system:set preview_max_scale_factor --value=2 --type=integer
    '';
  };

  # Renders the Nextcloud secrets from .env.toml into the names docker compose
  # consumes. The output is only a cache; .env.toml stays authoritative.
  renderEnv = pkgs.writeText "nextcloud-nas-render-env.py" ''
    import pathlib
    import sys
    import tomllib

    src, dst = sys.argv[1], sys.argv[2]
    mapping = {
        "NEXTCLOUD_MYSQL_ROOT_PASSWORD": "MYSQL_ROOT_PASSWORD",
        "NEXTCLOUD_MYSQL_PASSWORD": "MYSQL_PASSWORD",
        "NEXTCLOUD_REDIS_PASSWORD": "REDIS_PASSWORD",
        "NEXTCLOUD_ADMIN_PASSWORD": "NEXTCLOUD_ADMIN_PASSWORD",
    }

    try:
        with open(src, "rb") as handle:
            data = tomllib.load(handle)
    except Exception as exc:
        print(f"nextcloud-nas: cannot parse {src}: {exc}", file=sys.stderr)
        sys.exit(1)

    missing = [key for key in mapping if not str(data.get(key, "")).strip()]
    if missing:
        print("nextcloud-nas: missing in .env.toml: " + ", ".join(missing), file=sys.stderr)
        sys.exit(1)

    lines = [f"{dst}={data[src_key]}" for src_key, dst in mapping.items()]
    lines.append("NEXTCLOUD_ADMIN_USER=yohanes")
    pathlib.Path(dst).write_text("\n".join(lines) + "\n")
  '';

  preStart = pkgs.writeShellScript "nextcloud-nas-pre-start" ''
    set -eu
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:/usr/bin:/bin

    until ${docker} info >/dev/null 2>&1; do
      sleep 2
    done

    mkdir -p ${root}/nextcloud/{html,data,db,redis,caddy}
    mkdir -p "$(dirname ${lib.escapeShellArg envFile})"

    # .env.toml is the single source of truth. The rendered file is only the
    # compose input; without all four keys, keep the last rendered file.
    toml=""
    for base in ${config.home.homeDirectory}/projects/dotfiles ${config.home.homeDirectory}; do
      if [ -f "$base/.env.toml" ]; then
        toml="$base/.env.toml"
        break
      fi
    done

    tmpEnv=$(mktemp)
    trap 'rm -f "$tmpEnv"' EXIT

    if [ -n "$toml" ] && ${pkgs.python3}/bin/python3 ${renderEnv} "$toml" "$tmpEnv"; then
      # An initialized MariaDB/Redis cannot accept different passwords.
      if [ -f ${lib.escapeShellArg envFile} ] && [ -e ${root}/nextcloud/db/mysql ]; then
        for key in MYSQL_ROOT_PASSWORD MYSQL_PASSWORD REDIS_PASSWORD; do
          old=$(sed -n "s/^$key=//p" ${lib.escapeShellArg envFile} | head -n 1)
          new=$(sed -n "s/^$key=//p" "$tmpEnv" | head -n 1)
          if [ "$old" != "$new" ]; then
            echo "nextcloud-nas: $key in .env.toml differs from the initialized stack." >&2
            echo "nextcloud-nas: copy the current value from ${envFile} into .env.toml." >&2
            exit 1
          fi
        done
      fi
      install -m 600 "$tmpEnv" ${lib.escapeShellArg envFile}
    else
      if [ -f ${lib.escapeShellArg envFile} ]; then
        echo "nextcloud-nas: NEXTCLOUD_* missing from .env.toml; using existing ${envFile}" >&2
      else
        echo "nextcloud-nas: set NEXTCLOUD_* in .env.toml (see .env.toml.example) before first start" >&2
        exit 1
      fi
    fi
  '';
in
{
  options.services.nas = {
    enable = lib.mkEnableOption "family NAS: Nextcloud on a local disk, published through a Cloudflare Tunnel";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "nas.yohanesgre.com";
      description = "Public hostname served by the tunnel. Nextcloud auth is the only guard.";
    };

    tunnelId = lib.mkOption {
      type = lib.types.str;
      default = "5a5df55e-8c47-4d40-9263-c0a8a8e4338e";
      description = "Locally-managed Cloudflare Tunnel UUID.";
    };

    root = lib.mkOption {
      type = lib.types.path;
      default = "/mnt/nas";
      description = "Mounted NAS filesystem holding the Nextcloud data.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Loopback port the Nextcloud container publishes.";
    };

    extraProxies = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            hostname = lib.mkOption { type = lib.types.str; };
            port = lib.mkOption { type = lib.types.port; };
            upstream = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      default = [ ];
      description = "Additional hostnames served by Caddy, dnsmasq and the tunnel.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Routing lives here, not in the Cloudflare dashboard (config_src=local).
    # One hostname, no Cloudflare Access: Nextcloud's own auth is the guard.
    # Built from plain strings: YAML depends on exact indentation, which Nix
    # indented strings strip from nested interpolations.
    home.file.".cloudflared/nas.yml".text =
      "tunnel: ${cfg.tunnelId}\n"
      + "credentials-file: ${credentials}\n"
      + "ingress:\n"
      + lib.concatMapStrings (
        p:
        "  - hostname: ${p.hostname}\n"
        + "    path: ^/.well-known/acme-challenge/\n"
        + "    service: http://127.0.0.1:${toString caddyHttpPort}\n"
        + "  - hostname: ${p.hostname}\n"
        + "    service: http://127.0.0.1:${toString p.port}\n"
      ) proxies
      + "  - service: http_status:404\n";

    systemd.user.services.nextcloud-nas = {
      Unit = {
        Description = "Nextcloud — family NAS (Docker, public via Cloudflare Tunnel)";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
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

    # The image ships no cron daemon. Nextcloud cron mode is driven from here:
    # one due background job every 5 minutes, which is what completes previews
    # and post-upload work instead of waiting for AJAX page hits.
    systemd.user.services.nextcloud-nas-cron = {
      Unit = {
        Description = "Nextcloud background jobs (cron mode)";
        After = [ "nextcloud-nas.service" ];
        Wants = [ "nextcloud-nas.service" ];
      };

      Service = {
        Type = "oneshot";
        ExecStart = "${docker} exec -u www-data nextcloud-nas-app-1 php /var/www/html/cron.php";
        TimeoutStartSec = 300;
        Nice = 10;
      };
    };

    systemd.user.timers.nextcloud-nas-cron = {
      Unit.Description = "Run Nextcloud background jobs every 5 minutes";
      Timer = {
        OnCalendar = "*:0/5";
        Persistent = true;
        AccuracySec = "1min";
        Unit = "nextcloud-nas-cron.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    systemd.user.services.cloudflared-nas = {
      Unit = {
        Description = "Cloudflare Tunnel — ${cfg.domain}";
        After = [
          "network-online.target"
          "nextcloud-nas.service"
        ];
        Wants = [ "network-online.target" ];
        ConditionPathExists = credentials;
      };

      Service = {
        ExecStart = "${pkgs.cloudflared}/bin/cloudflared --no-autoupdate --config ${tunnelConfig} tunnel run";
        Restart = "always";
        RestartSec = 5;
        NoNewPrivileges = true;
        PrivateTmp = true;
      };

      Install.WantedBy = [ "default.target" ];
    };
  };
}
