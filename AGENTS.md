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
- On-disk layout (so a move away from Immich keeps the albums): the storage
  template (Immich system config, in its database) is
  `{{#if album}}Albums/{{{album}}}{{else}}Timeline/{{y}}/{{MM}}{{/if}}/{{filename}}`,
  giving `library/<user>/Albums/<album>/` and `library/<user>/Timeline/<y>/<MM>/`.
  Keep the triple braces: `{{album}}` HTML-escapes the name (an apostrophe
  became `&#x27;` on disk). Immich strips `/` from album names, so groups use
  a `<Group> - ` prefix, not `<Group>/`. An asset in several albums lands in only
  one folder. The template applies on upload only; adding an asset to an
  album moves nothing, so `immich-storage-migration.timer` (03:30, after the
  02:00 DB backup) starts the `storageTemplateMigration` job each night.
- The `immich_server` container joins the external `nextcloud-nas` Docker
  network (Caddy proxies `immich_server:2283`); the host port is
  `127.0.0.1:2283` only. Immich therefore starts after `nextcloud-nas` and the
  network must exist — removing Nextcloud means keeping that network.
- Hardware transcoding uses NVENC on the RTX 3050 (`deploy.resources`
  reservation; the toolkit's CDI spec is regenerated on module load). The 3050
  encodes H.264/HEVC only; never select AV1. The UHD 630 is unused.
- Migration (2026-11-30): the Nextcloud `Photos` trees were imported with
  `immich-go` per top-level folder, one album each, into both accounts
  (duplicate contents deduped). The Nextcloud copy is retained for 30 days,
  then removed by a follow-up; Nextcloud keeps documents only.
- Imports: `nix shell nixpkgs#immich-go -c immich-go upload from-google-photos
  --server=http://127.0.0.1:2283 --api-key="$(cat ~/.config/immich/api.key)"
  --include-unmatched --takeout-tag=false --pause-immich-jobs=false <folder>`
  (`--dry-run` first; check duplicates with `POST /api/assets/bulk-upload-check`).
  Always pass `--pause-immich-jobs=false`: by default immich-go pauses five
  queues and then resumes them all, which undoes any deliberate pause and
  starts ML jobs while game mode has the ML container stopped.
- Accounts: the admin account and one second family account (see the Immich
  admin UI for their emails; never write them into this repo, it is public).
  Passwords were rotated after the first login and the bootstrap file removed;
  recreate a user only through the admin UI or `PUT /api/admin/users/{id}` with
  an admin API key. Album names, people and library contents are private too:
  keep them out of committed docs and skills.
- MCP: `immich-mcp-keyfile` (uvx `immich-library-mcp==0.1.0`, pinned) exposes
  22 read-only tools — search, view images/contact sheets, albums, people,
  places, duplicates, storage stats. It is wired ONLY into the local `immich`
  omp profile. Key: the shared Immich key (below). Set `IMMICH_PUBLIC_URL` in the wrapper's env if the
  browser-facing host changes.
- One Immich API key: `IMMICH_API_KEY` (or `[immich] API_KEY`) in
  `.env.toml`, rendered on switch to `~/.config/immich/api.key` (0600) by
  `home/modules/immich`. Every local tool reads that file: the photo MCP
  (`immich-mcp-keyfile`), `ask_photos`' name redaction, `game-mode` and the
  storage migration timer. The
  key in use is the admin key with `all` permissions (the user's choice,
  2026-12-01), so every one of those tools, and anything that can read the
  file, has full access including deletes. The tools only need 21: the read
  set (asset read/view/download/statistics, album, person, tag, timeline,
  map, memory, server.about, user.read, duplicate, stack, folder, queue.read)
  plus `queue.update` and `job.create`; `.env.toml.example` lists them for a
  scoped key. It is
  excluded from the shared session env (`home/modules/env`,
  `config/zsh/extra.zsh`), so only those tools hold it. It is the only key
  on the instance; the bootstrap `migration` and `mcp-readonly` keys were
  deleted on 2026-12-01.
- Privacy boundary for cloud agents: the default omp and opencode profiles get
  `immich-private` (`immich-ask-mcp`, `home/modules/local-llm/immich-ask-mcp.py`,
  desktop only) instead of the raw tools. Its one tool, `ask_photos`, runs
  `immich-chat -p` locally and redacts the reply (known people/user names,
  file names, paths, links, UUIDs, emails, coordinates) before returning it;
  no images cross. It refuses while game mode is on. Still exposed: whatever
  the redacted answer says (counts, dates, albums, places), the question
  itself (to the cloud agent, and to TypeSafe for Jev's labels — also from
  `immich-ask`), and anything a cloud agent with a shell can read as this user
  (`/mnt/nas/immich`, `api.key` — an all-permission key). omp -p reads piped
  stdin, so the server runs it with stdin `/dev/null`; without that it hangs
  on the JSON-RPC pipe.
  Pipeline per question, all in `immich-ask-mcp.py`:
  1. Classify. Jev (TypeSafe `jev-latest`, `TYPESAFE_API_KEY`) decides one
     part vs several and labels each part photos / videos / items / other
     (~0.3 s). Jev gets the question text only, never tool output or Immich
     data. Several parts, or a Jev probability under 0.7, runs the local
     splitter (qwen3.5 via Ollama structured output, thinking off, ~1–4 s);
     no key, offline, an API error or `IMMICH_ASK_JEV=0` falls back to it
     entirely.
  2. Answer each part in its own `immich-chat -p --mode json` run, so a
     second part cannot be dropped.
  3. Check each answer, at most one retry with the problem named: every
     number of two or more digits must occur in a tool result or the
     question; a photos/videos/items part must give a number that comes from
     a result of that kind (calls and results paired by `toolCallId`: a
     photos part from an `immich_count` with `media_type: "image"` or the
     overview's photo total; items from album sizes or an unfiltered count);
     and the answer must fit 6 lines / 400 chars. Numbers still ungrounded
     are flagged in the reply. The checks catch invented numbers and wrong
     count sources, not a real number pinned to the wrong album.
  The whole question shares a 280 s budget (`IMMICH_ASK_BUDGET`, each run
  ≤ 140 s) to stay inside the clients' 300 s tool timeout. `immich-ask
  "question"` runs the same pipeline from a terminal and prints the answer
  without the cloud policy or redaction. Measured 2026-12-01 on nine trap
  questions × 3 (photos vs items, two-part questions, city vs country,
  English): 26/27, ~22 s per question; before the source check 23/27.
- Local model: `immich-chat` runs `omp --profile immich --tools= --offline
  --no-rules --no-skills --no-extensions` from `~/.omp/profiles/immich/agent/work`
  — the local photo agent. The isolated profile has no cloud auth and its
  model roles are all local. The model is `qwen3.5-immich:2b`: `qwen3.5:2b-q4_K_M`
  (vision + tools) with `num_ctx 32768` baked in by a Modelfile, since Ollama's
  OpenAI route ignores `num_ctx`. Every switch re-runs `ollama create` (~1 s,
  shared blobs) when the base model is present and only warns otherwise
  (`ollama pull qwen3.5:2b-q4_K_M`, then switch). The large window is required:
  the 22-tool schema plus one album or search result can pass 16k tokens, and
  Ollama ≥ 0.40 rejects an over-long request with a 400 (0.23 silently
  truncated it, part of why the earlier `qwen3:1.7b` answers were poor).
  Hybrid attention keeps it cheap: **~2.66 GB VRAM** loaded at 32k (2.52 GB at
  16k; nvidia-smi delta, projector included), 100 % GPU. `immich-chat` replaces
  omp's coding prompt with `home/modules/local-llm/immich-system.md`: a
  numbers-only-from-tools rule, a tool cheat sheet with example calls, the
  photos/videos/items distinction (album sizes are items; photo counts need
  `immich_count` with `media_type`), one call and one line per question part,
  and a one-sentence-per-part answer format. Without it the model fed
  `immich_count` bad arguments, fell back to `immich_search` and invented
  counts. Measured 2026-12-01: plain count questions 14/14 (~16 s each) vs
  11/14 with omp's prompt; trap questions (photos vs items, two-part
  questions, city vs country, list dumps) 19/21 on the prompt alone. Qwen's
  default sampling stays (temperature 0.6 / presence_penalty 0 scored no
  better). Its own slips (a photo question answered with the item count, a
  dropped second part) are what the `ask_photos` pipeline above catches;
  `immich-chat` itself has no such checks, and the `ask_photos` description
  still tells cloud agents to ask one thing per call. Check counts that
  matter. The profile (`~/.omp/profiles/immich/agent`, generated by
  `home/modules/local-llm`) loads only the Immich MCP server and no built-in
  tools; the default profile's ~70 MCP tools confuse a 2B model, hence no
  `immich` subagent. Ollama is the CachyOS `ollama` + `ollama-cuda` packages
  (`/usr/bin/ollama`, packaged unit); the manual 0.23 install was retired.
  Service env is host state — `/etc/systemd/system/ollama.service.d/` (8192
  default context, 30 m keep-alive, parallel 1, models in `/var/lib/ollama`);
  omp sizes prompts from the model entry, not that value.
- CPU guard: `immich_server` is capped at 4.5 cores and
  `immich_machine_learning` at 1.5 (6-core host). Without quotas a 7.5k-asset
  backlog pinned every core and starved other services. 2.5 for the server
  kept the desktop smooth but thumbnails crawled (~35/min); 4.5 is the user's
  choice for throughput (~214/min measured 2026-12-01), so a large backlog can
  use the whole CPU (niced) until it drains; lower it if the desktop stutters. Within the quotas, job concurrency (Immich system config,
  stored in its database, not here) is tuned to keep the GPU fed: thumbnail
  4, faceDetection 4, smartSearch 4, OCR 3, video 2, backgroundTask 3, and
  `ffmpeg.accel = nvenc` with hardware decode. At concurrency 1–2 with CPU
  transcoding the GPU sat at ~1 % while the server hit its quota. Thumbnail
  generation (libvips) and facial-recognition clustering stay CPU-bound.
- ML on GPU: machine learning uses the `-cuda` image
  (`v3.4.2-cuda`, which sets `DEVICE=cuda` itself) with an nvidia device
  reservation, so face/OCR/CLIP inference runs on the RTX 3050 (6 GB) under
  ONNX Runtime's `nv_tensorrt_rtx` provider. Measured ~2 GB VRAM for ML and
  ~2.7 GB for `qwen3.5-immich:2b`, so with both resident the 6 GB card sits near
  ~5.7 GB; Ollama keep-alive is 5 m so it frees up between chats. The CUDA
  image is 7.5 GB — root SSD is tight (~14 GB free after pulling it).
- Gaming: `game-mode on|off|status` (from `home/modules/local-llm`) frees the
  GPU on demand. `on` unloads every Ollama model, stops
  `immich_machine_learning` (its idle CUDA context alone holds ~0.8 GB) and,
  with the shared Immich key (`queue.read` + `queue.update`), pauses
  the faceDetection, facialRecognition, smartSearch, duplicateDetection, ocr
  and videoConversion queues. It records only the queues it paused itself in
  `~/.local/state/game-mode/paused`, and `off` resumes just those, so a
  backlog paused on purpose stays paused. The gallery stays up, but smart
  search fails while it is on. Without a key, ML jobs queued meanwhile fail
  and need a "Missing" re-run. `immich-chat`
  refuses to start in game mode and unloads its model on exit. Restarting
  `immich.service` (e.g. a switch that changes it) brings the ML container
  back, so re-run `game-mode on`.
- Panel toggle: plasmoid `com.yohanes.gamemode`
  (`home/modules/local-llm/plasmoid`), placed in the top panel left of the
  system tray. Click toggles game mode; the gamepad turns green when it is on,
  the tooltip shows ML/Ollama/VRAM (polled every 15 s). It is copied, not
  linked, into `~/.local/share/plasma/plasmoids`: store files have mtime 1970,
  so plasmashell's QML disk cache would keep the first build. After changing
  the QML, run `rm -rf ~/.cache/plasmashell/qmlcache` and
  `systemctl --user restart plasma-plasmashell`. It uses
  `preferredRepresentation: fullRepresentation` on purpose: a compact-only
  applet with no full view starts expanded and never draws.
- Check: `systemctl --user status immich`;
  `curl -sS http://127.0.0.1:2283/api/server/ping`;
  `dig +short @192.168.0.131 photos.yohanesgre.com` (192.168.0.131);
  `curl -sS https://photos.yohanesgre.com/api/server/ping`;
  `docker exec immich_server nvidia-smi -L`;
  `docker ps --filter name=immich --format '{{.Names}} {{.Status}}'`.
