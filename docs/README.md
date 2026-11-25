# docs/

## Current state

Kept in step with the config. Update them in the same change as the config.

| File | What it shows |
|---|---|
| `architecture-orchestration.html` | Orchestration architecture: `/goal` command center (H2H), coordinator, native subagent lanes, state on disk |
| `orchestration-wave-running.html` | One wave from frozen plan to merge, with every exit (WAIT, FAST EXIT, replan, FAILED) |
| `architecture-orchestration-logging.html` | Run log (`runlog.sh`, `run-report.sh`) and the diagnosis loop |
| `configuration-changelog.md` | Dated log of every config change, newest first |

The three maps are static HTML (no JS, no CDN) built with the `architecture-viz`
skill. After editing one, run its checks:

```bash
python3 ~/.agents/skills/architecture-viz/scripts/check-svg-overlaps.py docs/<file>.html
bash ~/.agents/skills/architecture-viz/scripts/render-check.sh docs/<file>.html /tmp/viz.png
```

## Dated snapshots

Records of a point in time. They are not updated when the config changes.

| Folder | Contents |
|---|---|
| `research/` | Decision research (e.g. replacing icm with engram, 2026-10-03) |
| `reviews/` | Dated reviews (skills review, 2026-09-24) |
| `smoke/` | Smoke-test reports; lanes A–C test the pane-era scripts removed on 2026-10-23 |
