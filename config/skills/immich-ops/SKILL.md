---
name: immich-ops
description: 'Work with the self-hosted Immich gallery on the desktop (photos.yohanesgre.com) as a cloud agent: answer questions about the photo library, check its health and job queues, crosscheck or upload a photo folder or Google Takeout, propose album filing, and toggle game mode. Everything goes through the immich-private MCP tools; there is no shell access to Immich.'
---

# Immich for agents

The gallery runs on the desktop host (`yohanes@desktop`, i5-8500, RTX 3050
6 GB). The modules are `home/modules/immich` and `home/modules/local-llm` in
`~/projects/dotfiles`; the AGENTS.md Immich section is the long-form
reference. This skill is the agent's runbook.

## The one rule

You reach Immich only through the `immich-private` MCP tools. There is no
other way in: `immich-guard` refuses, before they run, the owner's `immich`
command, `curl` to the API, the key and `.env.toml`, `docker`/`systemctl`/
`journalctl` on anything Immich, `psql`, `immich-go`, and the library and
state folders. A refusal is the rule working. Do not reword the command,
write a script, or look for another path; tell the user what you needed.

| Tool | Use it for | Changes anything? |
|---|---|---|
| `ask_photos` | Any question about what is in the library: counts, albums, places, people, dates, "find photos of …" | No |
| `immich_status` | Containers, GPU and game mode, free disk, queues with work, the latest import, album proposal counts | No |
| `check_folder` | "Is this folder already in Immich?": dry run over a local folder or Takeout | No |
| `upload_folder` | Upload a folder the user asked to upload | Only after the user clicks Yes in a desktop dialog |
| `check_takeout` | A Takeout extracted part by part: locations to set, media that can be deleted | No |
| `apply_takeout` | Set those locations and delete uploaded media (JSON kept), when the user asks | Only after the user clicks Yes in a desktop dialog |
| `propose_albums` | Group photos that are in no album into proposals for existing albums | No; the user reviews and applies |
| `game_mode` | `status`, or `on`/`off` when the user asks | Yes: frees or restores the GPU |

Everything else (pausing or resuming queues, job concurrency, CPU quotas,
restarts, album review and apply, deleting, the admin UI) is the user's.
Explain what to do and give them the command; see "Owner commands" below.

## Asking about the library

- One simple thing per `ask_photos` call. Split a two-part question into two
  calls; the local model can drop the second part.
- Say "photos", "videos" or "items" explicitly. Album sizes are items
  (photos and videos together).
- The answer comes from a 2B model on the desktop and is redacted (no names,
  file names, paths, links, IDs, coordinates). It flags numbers it could not
  ground. Counts can be slightly off; for totals that matter, say so and
  point the user at the admin UI.
- It refuses while game mode is on. Ask the user before turning it off.
- Never ask the user to paste file names, asset IDs or people's names into
  chat to work around the redaction.

## Folders and imports

1. Look at the folder locally if useful (file count, types, size; for a
   Takeout, `.json` sidecars without media and media without sidecars).
   Never list or print photo file names in chat unless the user asked for
   that exact item.
2. `check_folder` with the absolute path. It reports totals: assets found,
   how many the server already has ("server has duplicate"), local
   duplicates, files immich-go filters out. Report those counts. About a
   minute per 15 GB; a very large folder can time out: then ask the user to
   run `immich import check DIR`.
3. Only when the user asked for the upload: `upload_folder`. It returns at
   once; a dialog on the desktop shows the dry run and nothing uploads until
   the user clicks Yes. Then follow up with `immich_status` ("latest import"
   shows waiting, cancelled, uploading, done or failed, with the counts).
4. Files immich-go skips stay skipped. Report them; do not upload them
   another way.

### Takeout in parts

Google splits a Takeout into zips, and a photo's JSON often lands in a
different part. immich-go applies a sidecar only on a fresh upload, never
to a photo the server already has. When the user extracts parts one at a
time into the same folder (little free disk), per part:

1. `upload_folder` on the Takeout folder (user clicks Yes).
2. `check_takeout`: how many server assets get a location, how many media
   files can go (trashed ones too, their checksum kept), how many are kept
   (not on the server yet).
3. When the user asks: `apply_takeout` (user clicks Yes). It sets missing
   locations, deletes media the server has, keeps every JSON, and records
   what it deleted so a later part's sidecar still finds its asset.

Always the same folder for every part; never delete the JSON by hand.

The importer always passes `--pause-immich-jobs=false`, picks
`from-google-photos` for Takeout folders, and never creates albums for
"Photos from YYYY" folders.

## Reading `immich_status`

- Containers: `immich_server`, `immich_machine_learning` (CUDA),
  `immich_postgres`, `immich_redis`. "Exited" ML during game mode is normal.
- Queues with work, per queue: active, waiting, failed, PAUSED.
  - GPU-backed: `faceDetection`, `facialRecognition`, `smartSearch`,
    `duplicateDetection`, `ocr`, `videoConversion`.
  - CPU-only: `thumbnailGeneration`, `metadataExtraction`,
    `storageTemplateMigration`, `backgroundTask`, `sidecar`, `library`,
    `integrityCheck`, `backupDatabase`.
  - A paused queue is often deliberate (backlog control, game mode). Never
    suggest resuming GPU queues while game mode is on: their jobs fail with
    `ConnectTimeoutError … immich-machine-learning:3003`.
  - A paused `backupDatabase` means no nightly DB backup (02:00, 14 kept).
- "Error loading image" in the web UI is almost always missing thumbnails:
  `thumbnailGeneration` paused or behind a deep backlog. `integrityCheck`
  can queue thousands at once. The fix is the user resuming it and waiting.
- Disk: `/` (root SSD) holds Postgres, thumbnails, encoded video and the ML
  cache and is often near full; warn before a big import if it is low.

## Game mode

`game_mode on` unloads every Ollama model, stops the ML container and pauses
the GPU queues that were running (recording which); `off` restores exactly
those. The gallery stays up; `ask_photos` and smart search stop. Use `on`
or `off` only when the user asks. A restart of `immich.service` brings ML
back during game mode; the user re-runs `immich game on`.

## Albums

- `propose_albums` groups photos in no album by rules (home city, 6 h gaps,
  trips up to 48 h apart; small groups batched by month) and suggests
  existing albums. It never creates or renames albums.
- The user reviews on a local page (`immich albums review`) and applies
  (`immich albums apply`, with its own y/N for additions and for moving
  photos they marked to the trash). Never answer those prompts for them.
- The storage template files originals as
  `library/<user>/Albums/<album>/` or `…/Timeline/<y>/<MM>/`; the nightly
  migration (03:30) moves files after album changes.
- Some albums are shared with the second account. Ask before suggesting a
  merge into a shared album: it exposes those items to that person.

## Deleting

There is one copy of the library (one HDD, DB backups on the same disk, no
off-site backup or RAID yet). Phone backup is one-way: deleting in the
phone gallery does not touch the server. Agents never delete; deleting
happens in the Immich app or through `immich albums apply`, by the user.

## Owner commands

What to tell the user when something is theirs to do (they run these in a
terminal on the desktop):

```text
immich status                      health, queues, latest import
immich queues [all]                queues with work, or all
immich queues pause|resume QUEUE   pause or resume queues
immich ask "QUESTION"              checked local answer, not redacted
immich chat                        talk to the local photo agent
immich import check|upload DIR     crosscheck or upload a folder
immich takeout check|apply DIR     Takeout parts: set locations, free space, keep JSON
immich albums propose|review|apply file photos into existing albums
immich game on|off|status          free the GPU for games
```

Job concurrency and the storage template live in the admin UI
(Administration → Settings); CPU quotas are `cpus:` in
`home/modules/immich` (server 4.5, ML 1.5; the SFF chassis runs near 89 °C
under a full backlog, so raising them is the user's call).
