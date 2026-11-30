# AGENTS.md — dotfiles repo

Repo-level notes for coding agents. OpenCode-specific rules (tool calling,
output compression, delegation, codegraph/jg routing) live in
`config/opencode/AGENTS.md`. Global rules for every harness (Claude Code,
omp, opencode, codex) live in `config/agents/RULES.md`; edit that file, not a
per-harness copy.

## Hosts and modules

- `home/common.nix` is the platform-neutral base every host imports.
  CachyOS-only modules (pacman, zsh, ghostty, fastfetch, neovim) live in
  `home/profiles/cachyos.nix`, imported by `desktop` and `laptop`.
  `yohanes@omarchy` imports the base only. A module that assumes pacman, zsh
  or a CachyOS path belongs in the profile, not in `common.nix`.
- Activation snippets are concatenated into one `set -eu -o pipefail`
  script. Never `exit` inside a snippet (it ends the whole switch); use
  `if/else` and `warn ... (continuing)`. Network installers must never block
  a switch: end with `|| warn` and a final `true`.
- Before committing, build every host:
  `nix build --no-link .#homeConfigurations."yohanes@<host>".activationPackage`
  for `desktop`, `laptop` and `omarchy`.

## Secrets and `.env.toml`

- `.env.toml` (repo root, gitignored) holds every real secret. Agents MUST NOT
  read, grep, print, diff, or commit its contents.
- When a change needs an env var, update `.env.toml.example` with a placeholder
  and document the variable there. The user fills `.env.toml`.
- Never copy a real value into the repo, a Nix store path, logs, AGENTS.md,
  chat, or a service unit. Reference the variable or file path instead.
- `.env.toml` is loaded into the systemd user environment by
  `home/modules/env` and sourced by `config/zsh/extra.zsh`. The activation
  exports it only inside a subshell, so later activation steps (bun/npx
  installers) never see the secrets; keep it that way.

## OpenBot Docker server

Self-hosted OpenBot server as a Nix-managed Docker container in
`home/modules/openbot`.

- Unit: `openbot.service` (systemd user, linger already on). The image is
  `ghcr.io/nightly-labs/openbot:0.52.1`; bump `version` and the seccomp hash
  together in the module.
- The host Docker daemon comes from the distro (pacman on CachyOS, Omarchy's
  own `docker` package); the unit uses `pkgs.docker-client` only. No port is published: the container connects out
  to the account server and providers. Use the desktop/phone app or
  `openbot.run/app`.
- Data is the named volume `openbot-data` mounted at `/data`; it contains the
  session, provider sign-ins, keyring, agents, and conversations. Back it up
  by stopping the unit and copying the volume.
- Login and phone pairing are interactive inside the container:
  `docker exec -it openbot openbot login`, then
  `docker exec -it openbot openbot mobile-connect`. Status:
  `docker exec openbot openbot status`.
- The container is removed on stop (`--rm`), the volume persists. Removal:
  drop the import + module, `home-manager switch`, then
  `docker volume rm openbot-data`.
- Host omp is a CLI wrapper at `/usr/local/bin/omp`, not an ACP provider.
  The unit mounts `~/.bun` read-only, `~/.omp` read-write, and `~/projects`
  at `/data/projects`. OpenBot agents keep their OpenCode/DeepSeek provider
  and run `omp -p ...` under `/data/projects`. Do not mount `~/.pi`: that makes
  the managed Pi runtime exit (1).
- `~/projects` is mounted read-write, so `dotfiles/.env.toml` is masked with a
  read-only `/dev/null` bind at both container paths. Keep the mask when
  changing mounts; other repos' secret files under `~/projects` are NOT masked.
- Container omp has no ringle: the vault is not mounted (the GLOBAL.md import
  stays unresolved) and `RINGLE_*` is not passed in. `config/agents/RULES.md`
  does resolve, via the `~/projects` mount.
- `~/.omp` is bind-mounted, so `/data/.omp` inside the container IS the host
  directory — same files, same inode. There is no separate container omp
  config: `~/.omp/agent/config.yml` is the single file both instances read,
  which is why the omp model-role drift is one file, not two.
- Timezone is `Asia/Jakarta` (`timezone` in the module). The image ships no
  `/usr/share/zoneinfo`, so the unit binds `pkgs.tzdata` there read-only and
  sets `-e TZ=Asia/Jakarta`. Without the mount, `TZ` only relabels UTC.
- Server name is `Homestation`, set with `docker exec openbot openbot name
  Homestation`. It lives in the `openbot-data` volume
  (`/data/.config/OpenBot/openbot-team-server-v2.json`), so it survives the
  `--rm` container but not `docker volume rm openbot-data`.
- Skills reach container omp through two mounts:
  `~/.agents` → `/data/.agents` (read-only) and `~/projects` at the absolute
  path `${config.home.homeDirectory}/projects`. The second one is required:
  every link in `~/.agents/skills` names an absolute host path
  (`$HOME/projects/dotfiles/config/skills/<name>`), so mounting `~/.agents`
  alone leaves them dangling and omp silently drops those skills. With both
  mounts the container sees the same skill set as the host from the dotfiles
  checkout. Repo stays the source; nothing is copied into the volume.

## Family NAS (desktop only)

`home/modules/nas` runs Nextcloud on the 1 TB HDD and publishes it at
`https://nas.yohanesgre.com` through a locally-managed Cloudflare Tunnel. There
is no Cloudflare Access in front: Nextcloud auth is the only guard, for the web
UI and for the Android/iOS/desktop clients alike. The login page is therefore
internet-facing; keep the instance patched and enable 2FA for family accounts.

- Disk: `sda1` (ST1000DM003, 931 G) is btrfs, label `nas`, subvolume `@data`
  mounted at `/mnt/nas` with `compress=zstd:1`. The fstab entry is host state —
  home-manager cannot write `/etc/fstab`. It is deliberately single-device
  btrfs so RAID 1 can be added online later:
  `btrfs device add /dev/sdX1 /mnt/nas`, then
  `btrfs balance start -dconvert=raid1 -mconvert=raid1 /mnt/nas` (back up first).
- Stack: Docker Compose (`nextcloud:35-apache`, `mariadb:11.4`,
  `redis:7-alpine`, `caddy:2-alpine`, `dnsmasq`). The app is published on
  `127.0.0.1:8080`, Caddy on `:443`, dnsmasq on `192.168.0.131:53`. Data lives
  under `/mnt/nas/nextcloud/{html,data,db,redis,caddy}`; user files are in
  `data/<user>`.
  The containers own those trees as `www-data` (33) and `mysql` (999), so direct
  host access needs root; use Nextcloud or `docker exec` instead.
  Secrets are top-level `NEXTCLOUD_*` keys in `.env.toml` (see
  `.env.toml.example`); the pre-start renders them to
  `~/.config/nextcloud/nas.env` (0600) for compose and refuses to change the
  MySQL/Redis passwords of an initialized stack. Rotate the live
  MariaDB/Redis passwords first; the before-starting hook then syncs the env
  values into `config.php`. `.env.toml` is the source of
  truth; do not edit the rendered file. The hook does not rotate the admin
  password: `password_policy` rejects common values and the account was set
  manually from `.env.toml` (keep it there; changing it needs the same manual
  reset). Read it there, then create family accounts in Nextcloud.
- `nextcloud-nas.service` (systemd user, oneshot + RemainAfterExit) runs
  `docker compose up -d`; stopping the unit runs `docker compose down`. The
  compose file is generated in the Nix store and holds no secrets.
  `NEXTCLOUD_UPDATE=1` lets the entrypoint upgrade the instance after an image
  bump. The image is pinned to major 35: pull `nextcloud:35-apache` and
  `systemctl --user restart nextcloud-nas` for 35.x security updates. Major
  upgrades are deliberate.
- Tunnel `homestation-nas` is locally managed (`config_src=local`). Ingress is
  generated at `~/.cloudflared/nas.yml`, one block per proxy in
  `services.nas.extraProxies`: `/.well-known/acme-challenge/` goes to Caddy on
  `127.0.0.1:8081`, everything else to that proxy's loopback port;
  credentials live in `~/.cloudflared/5a5df55e-8c47-4d40-9263-c0a8a8e4338e.json`
  (0600, host state, never in the repo). Do not add Cloudflare Access: it cannot
  authenticate the clients' DAV/API requests, and it forces a `sync.*` duplicate
  plus `audTag` maintenance.
- LAN DNS/TLS: the DIR-X1560 (firmware 1.04) has no custom-host-entry or
  DHCP-reservation UI. Its WAN DNS primary is 192.168.0.131 (secondary
  1.1.1.1) and DNS Relay is off, so DHCP hands those WAN DNS servers to clients;
  the compose `dnsmasq` binds 192.168.0.131:53 and answers
  `nas.yohanesgre.com` with 192.168.0.131 (TTL 60), forwarding everything else
  to 1.1.1.1/8.8.8.8. Caddy serves the same URL on `:443` with a Let's Encrypt
  cert obtained by HTTP-01 through the tunnel carve-out, so no Cloudflare DNS
  token is needed. The host holds a DHCP lease at .131; keep it on or the
  router's primary DNS breaks. Public clients still go through Cloudflare. Caddy's
  cert data is in `/mnt/nas/nextcloud/caddy`. The host's own resolver uses
  1.1.1.1/8.8.8.8, so the host keeps the public path unless `/etc/hosts` is
  changed; that is not required.
- Mobile and web: `https://nas.yohanesgre.com`, account created by the admin.
  Enable 2FA (Settings → Security) before adding family accounts.
- Check: `systemctl --user status nextcloud-nas cloudflared-nas`;
  `curl -sS https://nas.yohanesgre.com/status.php`;
  `curl -sS --resolve nas.yohanesgre.com:443:127.0.0.1 https://nas.yohanesgre.com/status.php`;
  `dig +short @192.168.0.131 nas.yohanesgre.com` (192.168.0.131);
  `dig +short @192.168.0.131 google.com` (public, proving forwarding);
  `echo | openssl s_client -connect 127.0.0.1:443 -servername nas.yohanesgre.com | openssl x509 -noout -issuer`
  (Let's Encrypt, not staging); `docker compose -p nextcloud-nas ps`;
  `cf tunnels get <tunnel-id>` (set `CLOUDFLARE_ACCOUNT_ID` to the account that
  owns `yohanesgre.com`).

### Immich gallery (photos/videos, desktop only)

- `photos.yohanesgre.com` is served by Immich 3.4.2 through the same tunnel and
  Caddy: `services.immich` registers `{ hostname, port = 2283, upstream =
  "immich_server:2283" }` in `services.nas.extraProxies`, which generates the
  Caddy site, the dnsmasq `A` record, and both tunnel ingress rules (ACME path →
  Caddy:8081, rest → 127.0.0.1:2283). No Cloudflare Access: Immich auth is the
  guard, same as Nextcloud.
- `immich.service` (systemd user, oneshot + RemainAfterExit) runs the compose
  file from the Nix store. Originals live in `/mnt/nas/immich`; Postgres,
  thumbnails, encoded video and the ML cache live in
  `~/.local/share/immich/{postgres,thumbs,encoded-video,model-cache}` so the
  HDD only serves originals. The compose env is rendered to
  `~/.config/immich/immich.env` (0600) from `.env.toml`; the only secret is
  `IMMICH_DB_PASSWORD` (alphanumeric), either top-level or as `DB_PASSWORD`
  inside `[immich]` (the documented SECTION_KEY form). The prestart records a
  successful render in `~/.local/share/immich/.env-rendered`: after that a
  missing key is a hard start failure and a different value is refused. If the
  rendered file is ever lost, reset the Postgres role from the value in
  `.env.toml` — not the other way around.
- The `immich_server` container joins the external `nextcloud-nas` Docker
  network (Caddy proxies `immich_server:2283`); the host port is
  `127.0.0.1:2283` only. Immich therefore starts after `nextcloud-nas` and the
  network must exist — removing Nextcloud means keeping that network.
- Hardware transcoding uses NVENC on the RTX 3050 (`deploy.resources`
  reservation; the toolkit's CDI spec is regenerated on module load). The 3050
  encodes H.264/HEVC only; never select AV1. The UHD 630 is unused.
- Migration (2026-11-30): the Nextcloud `Photos` trees were imported with
  `immich-go` per top-level folder, one album each — yohanes 1,689 files →
  1,686 assets in 10 albums (3 duplicate contents deduped), yola 44 files → 44
  assets in 2 albums. The Nextcloud copy is retained for 30 days, then removed
  by a follow-up; Nextcloud keeps documents only.
- Accounts: admin `yohanesgre@gmail.com`; `yola@homestation.lan`. Initial
  passwords are in `~/.config/immich/bootstrap-credentials.txt` (0600) — change
  them in the UI and delete the file.
- Check: `systemctl --user status immich`;
  `curl -sS http://127.0.0.1:2283/api/server/ping`;
  `dig +short @192.168.0.131 photos.yohanesgre.com` (192.168.0.131);
  `curl -sS https://photos.yohanesgre.com/api/server/ping`;
  `docker exec immich_server nvidia-smi -L`;
  `docker ps --filter name=immich --format '{{.Names}} {{.Status}}'`.
