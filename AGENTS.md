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
- Two entry points (2026-12-01, replacing seven separate scripts). The owner
  runs one command, `immich` (`home/modules/local-llm`): `ask`, `chat`,
  `import check|upload`, `albums propose|review|apply|status`,
  `screenshots --album NAME [--apply]`, `takeout check|apply DIR`,
  `game on|off|status`, `status`, `queues [all] | pause|resume QUEUE...`;
  `immich` with no argument prints the list. The scripts behind it are not
  on PATH by themselves. Cloud agents (omp, opencode, Claude Code) get only
  the `immich-private` MCP server and its eight tools: `ask_photos`,
  `immich_status`, `check_folder`, `upload_folder`, `check_takeout`,
  `apply_takeout`, `propose_albums`, `game_mode`; `immich-guard` refuses
  every shell route (details under "Privacy boundary" below).
- Imports and crosschecks: `immich import check <folder>` (read-only dry run:
  what would upload, what the server already has, local duplicates) and
  `immich import upload <folder>` (`home/modules/immich/immich-import.sh`;
  agents: `check_folder`, `upload_folder`). It runs the pinned `immich-go` with the key read by the script itself
  (passed through a temporary 0600 config under `~/.config/immich`, never on
  the command line), picks `from-google-photos --include-unmatched
  --takeout-tag=false` when the folder has JSON sidecars and `from-folder`
  otherwise. A Takeout import bans Google's `Bin`/`Trash` folders and
  `Screenshot*`/`Screen Shot*`/`Screen_Recording*` (`--ban-file`): media
  whose sidecar sits in another part carries no "trashed" flag, and
  `--include-unmatched` would re-upload what the owner already deleted from
  Immich (one part had 361 such files). It always passes `--pause-immich-jobs=false`: by default
  immich-go pauses five queues and then resumes them all, which undoes any
  deliberate pause and starts ML jobs while game mode has the ML container
  stopped. `upload` shows the dry-run summary in a KDE dialog and uploads
  only on Yes there, so an agent cannot approve its own upload;
  `upload_folder` starts it as a transient user unit and returns at once.
  Logs: `~/.local/state/immich-import/` (0600); `last.txt` there holds the
  latest run's outcome and summary, which `immich status` shows.
- Takeout in parts: Google splits a Takeout into zips and a photo's JSON
  sidecar often lands in another part. immich-go applies a sidecar only when
  it uploads the photo; for an asset the server already has it only fixes
  albums, so a photo uploaded before its sidecar arrived never gets the
  sidecar's location. With little free disk, extract each part into the
  same folder, `immich import upload DIR`, then `immich takeout apply DIR`
  (`home/modules/local-llm/immich-takeout.py`; agents: `check_takeout`,
  and `apply_takeout`, which waits for Yes in a KDE dialog; `check` is the
  read-only dry run). It pairs media with sidecars (truncated names, `(n)`
  copies, `-edited`, live photo videos), sets the sidecar location on server
  assets that have no GPS (never overrides GPS) and deletes media files the
  server has (same SHA-1), plus files the import bans (Bin,
  screenshots; same rules, kept in step by hand). JSON is never deleted. Before
  deleting it records folder/name → asset id in
  `~/.local/state/immich-takeout/deleted.json` (0600), so a sidecar from a
  later part still finds its asset. Media whose asset is in the Immich trash
  is deleted too, its SHA-1, folder and name kept in `trashed.json` (0600,
  same folder) as a lasting list of what the owner threw away; nothing reads
  it yet (the phone and Google Photos are wiped after the move, so the
  files are not expected back). A sidecar with no media here and none
  recorded is matched by JSON title against server file names, only when
  exactly one asset of that name was taken within 14 h. `apply` refuses
  unless the latest `immich import` (its `last.txt`) was a finished upload
  of this folder with nothing pending (errors: `--force`): immich-go adds
  server duplicates to their Takeout albums, and deleting first loses that
  (2026-12-02, an upload that stopped after 117 of 2,789). Location only:
  dates and descriptions from late sidecars are not applied. Offline checks:
  `python3 home/modules/local-llm/immich-takeout.test.py`.
- Accounts: the admin account and one second family account (see the Immich
  admin UI for their emails; never write them into this repo, it is public).
  Passwords were rotated after the first login and the bootstrap file removed;
  recreate a user only through the admin UI (the user does that, not an
  agent). Album names, people and library contents are private too:
  keep them out of committed docs and skills.
- MCP: `immich-mcp-keyfile` (uvx `immich-library-mcp==0.1.0`, pinned) exposes
  22 read-only tools — search, view images/contact sheets, albums, people,
  places, duplicates, storage stats. It is wired ONLY into the local `immich`
  omp profile. Key: the shared Immich key (below). Set `IMMICH_PUBLIC_URL` in the wrapper's env if the
  browser-facing host changes.
- One Immich API key: `IMMICH_API_KEY` (or `[immich] API_KEY`) in
  `.env.toml`, rendered on switch to `~/.config/immich/api.key` (0600) by
  `home/modules/immich`. Every local tool reads that file: the photo MCP
  (`immich-mcp-keyfile`), `ask_photos`' name redaction, `immich import`,
  `immich game`, `immich status`/`queues` and the storage migration timer.
  The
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
- Privacy boundary for cloud agents: omp, opencode and Claude Code get the
  `immich-private` MCP server (`immich-ask-mcp`,
  `home/modules/local-llm/immich-ask-mcp.py`, desktop only; Claude Code's is
  registered at user scope by `home/modules/local-llm` on switch) and no
  other way into Immich. Its tools: `ask_photos` (below); `immich_status`
  (`immich status`); `check_folder` and `upload_folder` (`immich import`,
  absolute folder paths only, never the library, `~/.config` or
  `~/.local/state`); `check_takeout` and `apply_takeout` (`immich takeout`,
  same path rules, apply only through its dialog); `propose_albums` (`immich albums propose`, returns
  counts); `game_mode` (`status`, or `on`/`off` when the user asks). They
  return summaries: counts, states, the folder path the agent gave, no
  asset names. If none fits, the agent says what it needs and stops.
  Enforced by `immich-guard` (`home/modules/immich/immich-guard.py`): the
  omp extension `config/omp/extensions/immich-guard.ts`, the opencode plugin
  `config/opencode/plugins/immich-guard.ts` and a Claude Code `PreToolUse`
  hook (added to `~/.claude/settings.json` on switch) send every shell
  command (`check`) and file path (`path`) through it. Commands are checked
  by what they run: each pipeline segment is unwrapped (`env`, `sudo`,
  `timeout`, `nix shell -c`, `bash -c`, `$(...)`) to its program, and it
  refuses `immich` and every `immich-*` program and old script name,
  `immich-go`, `psql`/`pg_dump`/`redis-cli`, `docker`/`podman`/`systemctl`/
  `journalctl`/`systemd-run` with an Immich argument, `curl`/`wget` (and
  scripts in python, node and the like) aimed at `:2283` or
  `photos.yohanesgre.com`. Any command or path naming the key and env
  files, `.env.toml`, `/mnt/nas/immich`, `~/.local/share/immich` or the
  tools' state folders is refused too. A command that only mentions these
  names (a `grep` over this file) passes. It catches drift, not an
  adversary: an obfuscated command passes, since every agent runs as this
  user. Hosts without Immich have no `immich-guard` and the extension and
  plugin allow everything there. Added 2026-12-01 after a cloud model, told
  to use `ask_photos`, crosschecked a folder through the API, uploaded files
  and edited an asset date with `curl`, and queried Postgres; narrowed the
  same day to the MCP tools only.
  `ask_photos` runs
  `immich chat -p` locally and redacts the reply (known people/user names,
  file names, paths, links, UUIDs, emails, coordinates) before returning it;
  no images cross. It refuses while game mode is on. Still exposed: whatever
  the redacted answer says (counts, dates, albums, places), the question
  itself (to the cloud agent, and to TypeSafe for Jev's labels — also from
  `immich ask`), and anything a cloud agent with a shell can still read as
  this user by getting past `immich-guard` (`/mnt/nas/immich`, `api.key` — an
  all-permission key). omp -p reads piped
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
  2. Answer each part in its own `immich chat -p --mode json` run, so a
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
  ≤ 140 s) to stay inside the clients' 300 s tool timeout. `immich ask
  "question"` runs the same pipeline from a terminal and prints the answer
  without the cloud policy or redaction. Measured 2026-12-01 on nine trap
  questions × 3 (photos vs items, two-part questions, city vs country,
  English): 26/27, ~22 s per question; before the source check 23/27.
- Local model: `immich chat` runs `omp --profile immich --tools= --offline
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
  16k; nvidia-smi delta, projector included), 100 % GPU. `immich chat` replaces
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
  `immich chat` itself has no such checks, and the `ask_photos` description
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
- Album filing: `immich albums propose|review|apply` (from
  `home/modules/local-llm`, `immich-albums.py` + `immich-albums.html`;
  agents may run only `propose`, through `propose_albums`) files
  the key owner's assets that are in no album into albums that already
  exist. It never creates an album on its own, and never renames or deletes
  one: the user decides which albums exist. The one way to make an album is
  the page's New album button, where the owner types the name and confirms;
  it is created in Immich at once (empty, unshared, name without "/",
  refused if it already exists in any case) and picked for that group, and
  its photos go in at `apply`. A note asking for a new album is not acted
  on; the page offers New album with the note's name filled in. Reload
  albums re-reads the album list and day overlaps after changes in Immich.
  Opening the page and Reload albums both drop items that left "no album"
  since `propose` (filed by hand, added by an import, trashed); groups left
  empty disappear, and one shrunk under the minimum hides until the next
  `propose`. The only destructive action is moving photos the user
  marked to the Immich trash (below). Only that account is covered (the key is the admin's).
  `propose` groups by rules, not a model: the most common city is home
  (override with `--home CITY`, remembered); at home a gap over 6 h starts a
  new event, away from home shots up to 48 h apart in one country form a
  trip. Groups under 10 items are batched: neighbouring small groups in the
  same calendar month become one "loose photos" proposal (groups holding
  returned left-out photos keep their own card); `--no-batch` hides them in
  `Timeline/` instead. Every
  album with assets from the same calendar days is a candidate (up to five,
  with counts, one click to pick); the one with the most pre-fills the pick
  but is not approved. One album per photo: a group goes to one album, and
  photos that belong elsewhere are left out. `review` serves a page
  on 127.0.0.1 with a per-run token (host and token checked, thumbnails and
  previews proxied only for proposal assets): pick an album from a dropdown (shared
  albums marked, since adding exposes the items to the other account), skip,
  merge with the previous/next group (small groups between are included),
  split by day, or click thumbnails in one of three modes: view (default: a
  full-screen viewer on Immich's preview size, arrow keys to browse, L/D to
  leave out or mark there, F for browser full screen; videos show a still),
  leave out, or mark to delete (shift-click for a range; a corner ⤢ button
  still opens the viewer in those modes; "Mark all to delete" marks the whole
  group after a confirm, and puts an approved group back to review). Left-out photos stay in no album: they stay left out across
  `propose` re-runs, and when their group is applied `apply` puts them back
  in its place as a new group to review (no re-run needed); a `propose`
  re-run shows any group holding such returned items, however small.
  Delete marks are kept on the state, not on a group, so applying, merging,
  splitting or a `propose` re-run never drops one; a mark and a leave-out
  exclude each other. A free-text note per group (English or Indonesian) is read by
  `qwen3.5-immich:2b` through Ollama's `/api/chat` (`think: false`, JSON
  schema, temperature 0): it returns the album named in the note, a
  structure change (split by day, merge previous/next) and a target (album,
  no album). Code then resolves the album against the real list: a name
  written word for word in the note wins over the model's reading (the 2B
  model shortens names, and a shortened name can be another album's); a name
  that matches no album, or a request outside that set (create/rename an
  album, move single photos), comes back as not understood. The page shows
  the plan; only Confirm runs it, and a confirmed album target approves the
  group. A note may also ask a question ("are these in an album yet?"). Any
  "?" marks one, and a note that ends in "?" acts on nothing. A second call
  answers it from facts the code computes (every item is in no album yet,
  photo/video counts, dates, place, the picked album and whether it is
  shared, albums with photos from those days, how many are left out); an
  answer with a number not in those facts is replaced by the facts. The model is refused in game mode and unloaded when `review` exits.
  Measured 2026-12-01 against the real album list: every note mapped
  correctly (two phrasings per album, plus 13 split, merge, skip,
  unknown-album and new-album notes), ~0.8 s each once loaded. `apply` re-checks that items are
  still in no album and the album still exists, lists additions per album
  (shared and left-out counts marked), and adds them with `PUT /api/albums/{id}/assets` only on
  `y`. Files move to `Albums/<album>/` at the next storage migration (03:30).
  Then, with its own y/N, `apply` lists the photos marked to delete per group
  and moves those still in no album to the Immich trash
  (`DELETE /api/assets`, `force: false`): restorable for 30 days, then gone
  for good (one copy of the library). "n" keeps the marks for next time.
  State: `~/.local/state/immich-albums/proposals.json` (0600; asset IDs,
  places, notes, left-out and delete-marked IDs). Re-running `propose` keeps notes and album picks for groups
  that start with the same asset, and approvals only for unchanged groups;
  merges and splits are redone from the rules.
- Screenshot cleanup: `immich screenshots --album NAME [--names-only]
  [--apply]` (`home/modules/local-llm/immich-screenshots.py`, owner only;
  no MCP tool, so `immich-guard` refuses it for agents) stages the key
  owner's screenshots that are in no album in an album the owner already
  made, to clear junk by hand. Without `--album` it does nothing; the album
  name is never written into this repo, and it is never created. Detection
  is metadata, not a model: a filename starting with Screenshot / Screen
  Shot, or a PNG image with no camera EXIF (also catches PNG memes and
  downloads; `--names-only` keeps the filename rule only). A renamed or
  HEIC screenshot is missed. Trashed, archived and hidden assets and videos
  are skipped. Dry run by default (counts by rule, first ten files);
  `--apply` adds in batches of 250 and prints added / already there /
  failed (a refused batch counts as failed, the rest still run; exit 1 on
  any failure). Sharing is not checked: a shared album shows the items to
  its members. Files move to `Albums/<album>/` at the 03:30 storage
  migration and back to `Timeline/` once removed from the album. Offline
  checks: `python3 home/modules/local-llm/immich-screenshots.test.py`.
- Albums panel: plasmoid `com.yohanes.immichalbums`
  (`home/modules/local-llm/plasmoid-albums`), copied into
  `~/.local/share/plasma/plasmoids` like the game mode one. Its popup shows
  the counts from `immich albums status` (JSON from the local state file,
  no Immich call) and runs `immich albums panel ACTION` through the profile
  path: Propose, Review (starts
  the page as the transient user unit `immich-albums-review` and opens it),
  Stop review, and Apply (opens `apply` in ghostty, else konsole, so its y/N
  questions are answered there). The icon turns green while a review page
  runs. A running review page writes `review.json` (pid, URL; 0600) in the
  state dir and removes it on Ctrl-C or SIGTERM; `propose` and `apply`
  refuse while it exists, since the page would overwrite their result with
  its in-memory copy.
- Gaming: `immich game on|off|status` (agents: `game_mode`) frees the
  GPU on demand. `on` unloads every Ollama model, stops
  `immich_machine_learning` (its idle CUDA context alone holds ~0.8 GB) and,
  with the shared Immich key (`queue.read` + `queue.update`), pauses
  the faceDetection, facialRecognition, smartSearch, duplicateDetection, ocr
  and videoConversion queues. It records only the queues it paused itself in
  `~/.local/state/game-mode/paused`, and `off` resumes just those, so a
  backlog paused on purpose stays paused. The gallery stays up, but smart
  search fails while it is on. Without a key, ML jobs queued meanwhile fail
  and need a "Missing" re-run. `immich chat`
  refuses to start in game mode and unloads its model on exit. Restarting
  `immich.service` (e.g. a switch that changes it) brings the ML container
  back, so re-run `immich game on`.
- Panel toggle: plasmoid `com.yohanes.gamemode`
  (`home/modules/local-llm/plasmoid`), placed in the top panel left of the
  system tray. Click runs `immich game on|off` through the profile path; the gamepad turns green when it is on,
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
