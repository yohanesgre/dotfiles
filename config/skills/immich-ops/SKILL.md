---
name: immich-ops
description: 'Operate the self-hosted Immich gallery on the desktop (photos.yohanesgre.com): import photo folders or Google Takeout, check or pause/resume job queues, fix "error loading image" (missing thumbnails), tune job concurrency and CPU quotas, and work around game mode. Use for Immich maintenance and imports. Not for questions about what is in the photos: use the ask_photos tool (immich-private) for those.'
---

# Immich operations

Maintenance of the Immich instance on the desktop host (`yohanes@desktop`,
HP EliteDesk 800 G4 SFF, i5-8500 6 cores, RTX 3050 6 GB). The module is
`home/modules/immich` in `~/projects/dotfiles`; its AGENTS.md section is the
long-form reference. This skill is the runbook.

## Privacy boundary (read first)

- A cloud agent never talks to Immich directly: no `curl` to the API, no
  reading `~/.config/immich/api.key` or `.env.toml`, no `docker exec`/`cp`/
  `inspect` into the containers, no `psql`, no raw `immich-go` or
  `immich-mcp-keyfile`, no reading `/mnt/nas/immich` or
  `~/.local/share/immich`. `immich-guard` refuses those commands in omp,
  opencode and Claude Code; a refusal is the rule working, not an obstacle
  to route around (no rewording, no script file, no other path).
- The entry points are the local tools: `ask_photos` (`immich-private`,
  already wired into the harness), `immich-import`, `immich-albums`,
  `game-mode`, this skill's `scripts/queues.sh`, `immich-chat` and
  `immich-ask` (the user runs those two), the admin UI at
  `https://photos.yohanesgre.com/admin`, and `systemctl`/`docker ps`/
  `docker logs`/`df` for the stack and disk.
- Library questions (counts, albums, places, people, "find photos of …") go
  through `ask_photos`. It answers locally and redacts. If no local tool can
  do the task, say so and stop; never reimplement a tool with the API.
- Keep asset-level detail (file names, people's names, GPS, asset IDs,
  checksums) out of chat unless the user asked for that exact item.
- The key at `~/.config/immich/api.key` has **all** permissions and exists
  for the local tools (photo MCP, `ask_photos`, `immich-import`,
  `game-mode`, `queues.sh`, the storage migration timer). Agents never read
  it.
- Anything that changes the library (uploads, deletes, metadata or date
  edits, album changes) happens only through a local tool, only after the
  user asked for that specific change, and never as a "fix" on the side.

## Facts

| Thing | Value |
|---|---|
| Web / API | `http://127.0.0.1:2283` locally, `https://photos.yohanesgre.com` publicly |
| Unit | `systemctl --user status immich` (oneshot, `docker compose`) |
| Containers | `immich_server`, `immich_machine_learning` (CUDA), `immich_postgres`, `immich_redis` |
| Originals | `/mnt/nas/immich` (HDD, btrfs) |
| Thumbs, DB, ML cache | `~/.local/share/immich/` (root SSD, often near full: check `df -h /` before big imports) |
| Key | `~/.config/immich/api.key`, rendered from `IMMICH_API_KEY` in `.env.toml`; read only by the local tools, never by an agent |
| Admin jobs page | `https://photos.yohanesgre.com/admin/jobs-status` |
| CPU quotas | in the module's compose (`cpus:`): server 4.5, ML 1.5 |
| Game mode | `game-mode on|off|status` (and the panel widget) |

Helper for everything below: `scripts/queues.sh` in this skill
(`~/.agents/skills/immich-ops/scripts/queues.sh`). It reads the key file
itself and never prints it.

```bash
Q=~/.agents/skills/immich-ops/scripts/queues.sh
$Q health              # containers, ping, GPU, game mode, disk
$Q status              # queues with work: active / waiting / failed / paused
$Q pause ocr smartSearch
$Q resume ocr smartSearch
```

## Queues

- GPU-backed (ML container or NVENC): `faceDetection`, `facialRecognition`,
  `smartSearch`, `duplicateDetection`, `ocr`, `videoConversion`.
- CPU-only on `immich_server`: `thumbnailGeneration` (libvips),
  `metadataExtraction`, `storageTemplateMigration`, `backgroundTask`,
  `sidecar`, `library`, `integrityCheck`, `backupDatabase`.
- While game mode is on, the ML container is stopped: never resume the
  GPU-backed queues then. Their jobs fail with
  `ConnectTimeoutError … immich-machine-learning:3003`. Turn game mode off
  first (the user's call), or leave them paused.
- `game-mode on` pauses only GPU queues that were running and records them in
  `~/.local/state/game-mode/paused`; `off` resumes exactly those. A queue the
  user paused on purpose stays paused. Do not resume queues someone else
  paused without asking: a pause is often deliberate (backlog control).
- Paused state lives in Redis and survives container restarts.

## Import a folder or Google Takeout

`immich-import` (from `home/modules/immich`) is the only way in. It runs the
pinned `immich-go` with the key read by the script, picks
`from-google-photos --include-unmatched --takeout-tag=false` when the folder
has JSON sidecars and `from-folder` otherwise, and always passes
`--pause-immich-jobs=false` (the default pauses five queues and then
**resumes them all**, undoing deliberate pauses and starting ML jobs while
game mode has the ML container stopped; happened 2026-12-01).

1. Inspect the folder (local files only): file count, types, size; for
   Takeout, `.json` sidecars without a matching media file and media without
   a sidecar.
2. Crosscheck, read-only: `immich-import check "$DIR"`. It hashes every
   file, asks the server, and prints immich-go's summary: what would upload,
   what the server already has, local duplicates, files skipped as trashed
   in Takeout, album adds. This answers "is this folder already in Immich?";
   report the counts. Full log: `~/.local/state/immich-import/`.
3. Upload, only when the user asked for it: `immich-import upload "$DIR"`.
   It reruns the dry run and shows its summary in a KDE dialog; the user
   clicks Yes there. Without a desktop session it refuses: give the user the
   command to run. If immich-go skips files you think should upload, report
   them; do not upload them another way.
   - "Photos from YYYY" folders are not albums; immich-go creates albums only
     for real Takeout albums.
4. After: `$Q status` to confirm no queue changed state; asset totals are in
   the admin UI. Thumbnails and ML for the new assets wait behind whatever
   backlog exists.

## "Error loading image" in the web UI

Almost always missing thumbnails: the asset exists but no thumbnail was
generated, so the web UI shows a broken image. Check `thumbnailGeneration`:
paused or a deep backlog. Resume it (CPU only, fine during game mode) and let
it drain; `integrityCheck` can queue thousands of missing thumbnails at once.

## Speed and load

- Measure before changing anything: `$Q health` (GPU %), per-container CPU
  (`docker stats --no-stream`), throttling of the server cgroup
  (`/sys/fs/cgroup/system.slice/docker-<id>.scope/cpu.stat`,
  `throttled_usec` growing fast = CPU-bound), HDD busy (`/sys/block/sda/stat`).
- GPU idle while the server sits at its quota means the server cannot feed
  ML fast enough. Fixes, in order: hardware transcoding on
  (`ffmpeg.accel = "nvenc"`, `accelDecode = true`), higher ML concurrency,
  then more server CPU.
- Job concurrency lives in the Immich system config (database), not in the
  repo: change it in the admin UI (Administration → Settings → Jobs), with
  the user's agreement. Current tuning: thumbnail 5, faceDetection 4,
  smartSearch 4, OCR 3, video 2, backgroundTask 3.
- More thumbnail concurrency does not help once the server is at its quota:
  libvips is already multithreaded.
- CPU quota: `cpus:` in the module is the durable value (a switch recreates
  the container). `docker update --cpus N immich_server` changes it live
  until the next restart. Raising it costs desktop headroom, and the SFF
  chassis runs the CPU near 89 °C under a full backlog: tell the user, and
  never raise it permanently without their yes.

## Health and recovery

- `systemctl --user restart immich` recreates the stack (about 30 s of
  downtime; queued jobs survive in Redis, in-flight ones retry). After a
  restart the ML container is back even if game mode is on: re-run
  `game-mode on`.
- DB backups: `/mnt/nas/immich/backups`, nightly at 02:00, 14 kept, done by
  the `backupDatabase` queue. A paused `backupDatabase` means no backups.
- Another Claude session may run `home-manager switch` at the same time;
  if the Immich unit changed, that restarts the stack mid-task. When a
  template change or migration fails with connection errors, check
  `docker ps` and wait for `immich_server` to be healthy before retrying.

## Albums and the folder layout on disk

The storage template files originals by album, so the HDD stays browsable
without Immich (the owner's exit plan). The live template lives in the admin
UI (Administration → Settings → Storage Template); at the time of writing:

```
{{#if album}}Albums/{{{album}}}{{else}}Timeline/{{y}}/{{MM}}{{/if}}/{{filename}}
```

Result: `/mnt/nas/immich/library/<user>/Albums/<album>/…` and
`…/Timeline/<year>/<month>/…` for assets in no album.

- Use triple braces `{{{album}}}`. Double braces HTML-escape the name (an
  apostrophe became `&#x27;` in the folder name).
- Immich strips `/` from album names in paths (`Group/Trip` → `GroupTrip`),
  so grouped albums use a ` - ` prefix instead (`<Group> - <Name>`). Other
  albums keep plain names, including catch-all albums the owner keeps on
  purpose.
- The template applies on upload only. Adding an existing asset to an album
  or renaming an album moves nothing until a `storageTemplateMigration` run:
  the `immich-storage-migration.timer` (nightly 03:30, after the 02:00 DB
  backup) starts it; `systemctl --user list-timers` and
  `journalctl --user -u immich-storage-migration` show it. To run it now:
  Administration → Jobs → Storage Template Migration → Start. Immich's own
  Nightly tasks settings have no option for this.
- An asset in several albums lands in one folder only (the first album the
  database returns).
- Some albums are shared with the second account on the instance. Check an
  album's `shared` flag (album details in the admin UI) before renaming or merging:
  renames show in the other account too, and merging an unshared album into
  a shared one exposes those items to that person. Ask first.
- People, faces and smart-search results live only in the Immich database,
  not on disk.

- To file assets that are in no album, use `immich-albums propose`, then
  `immich-albums review` (the user picks albums or writes notes and confirms
  on the page), then `immich-albums apply` (lists and asks y/N). It only adds
  to existing albums. Never create albums: the user decides which exist, and
  names become folders. The user runs `review` and answers `apply`; an agent
  may run `propose`. Photos marked to delete on that page go to the Immich
  trash only through `apply`'s separate y/N; never answer it for the user.
  Details in AGENTS.md.

## Deleting safely

- Phone backup is one-way. Deleting a photo in the phone's gallery (or with
  the app's "Free up space") does not touch the server; deleting inside the
  Immich app does, and lands in the server trash for 30 days.
- There is one copy of the library: one HDD, with the DB backups on the same
  disk. No off-site backup and no RAID yet (both future plans), so treat any
  server-side delete as final once the trash empties.

## Don't

- Don't call the Immich API, read `api.key` or `.env.toml`, exec into the
  containers, or query Postgres, for anything. Questions go through
  `ask_photos`; maintenance through the local tools in this skill. When
  `immich-guard` refuses a command, stop and tell the user what you needed.
- Don't resume GPU queues during game mode, or someone's deliberate pause.
- Don't run `immich-go` yourself; use `immich-import`.
- Don't print the API key, or put any secret in a command line you echo.
- Don't change `.env.toml`; the user owns it.
