# OpenCode Configuration — Changelog

Dated entries for `config/opencode/CONFIGURATION.md`, newest first. Moved out of CONFIGURATION.md 2026-09-24; full history in git. Append new entries here, not in CONFIGURATION.md.

## Dated entries (newest first)

## 2026-12-18 — herdr desktop app not managed by Nix (CLI only)

User: "herdr desktop di omarchy gk perlu install dari config nix, biar
install sendiri aja. yg penting cli-nya".

- `home/modules/upstream/default.nix` + `scripts/install-manual.sh`: dropped
  the `herdr-app` installer block. The desktop app installs and self-updates
  on its own (homeserver keeps the copy installed by the official installer;
  omarchy installs it by hand). Kept `herdr` (TUI) and `herdr-core` (`hc`) in
  the shared upstream hook so both hosts get/update the CLI.
- Updated the upstream module header comment and README layout line.
- Verified: dotfiles builds for `yohanes@cachyos` and `yohanes@omarchy`
  (`nix build --no-link ...activationPackage`) pass; `hs-switch --dry` passes;
  `hs-switch` rc 0 → generation 402 applied on homeserver (activation keeps
  the herdr-core block, no herdr-app installer); `herdr --version` (0.9.5),
  `herdr-core --version` (0.1.23), `herdr-app --version` (0.1.21) still
  installed on homeserver; `bash -n scripts/install-manual.sh` ok.

## 2026-12-18 — herdr desktop app + herdr-core for remote machines

User: "install herdr desktop dan buat machine herdr ini bisa diakses remote"
+ "ini herdrnya berlaku buat homeserver dan omarchy ya".

- `home/modules/upstream/default.nix` + `scripts/install-manual.sh`: added
  `herdr-core` (`hc`, the Herdr app runtime) and `herdr-app` (desktop app),
  both in the shared base so homeserver (common + cachyos) and omarchy get
  them. `herdr-core` self-updates with `herdr-core update` (holders keep
  terminals alive); `herdr-app` installs only when missing (the app updates
  itself, installer adds `~/.local/bin/herdr-app`, the launcher and icon).
  The existing `herdr` TUI (0.9.5) is separate and unchanged.
- `home/modules/herdr/default.nix`: `herdrWiring` now ensures systemd linger
  non-blockingly (`loginctl enable-linger` only when `Linger != yes`).
  herdr-core's remote clients connect over SSH, run `herdr-core connect`
  (checked in source: `connect_for_app` → `connect_or_start` on Linux, so it
  starts a stopped core), and linger keeps the core and its panes alive after
  logout. No new listening port: herdr-core stays on its Unix socket; access
  is the existing sshd over Tailscale (ufw allows tailscale0).
- Homeserver live install: `herdr-app` 0.1.21 (`~/.local/share/herdr-app`,
  desktop entry validated, icon present, `ldd` no missing libs),
  `herdr-core`/`hc` 0.1.23; `hc server status` → `keeps_running_after_logout:
  true`, `logout_linger_user: yohanes`; `herdr-core update` → updated:false;
  PATH-less remote discovery (`PATH=/usr/bin:/bin`) falls back to
  `~/.local/bin/herdr-core`; sshd :22 + tailscaled active, ufw tailscale0
  allowed, Tailscale IP 100.123.193.119.
- Verified: dotfiles builds for `yohanes@cachyos` and `yohanes@omarchy`
  (`nix build --no-link ...activationPackage`) pass; `hs-switch --dry` passes;
  `hs-switch` rc 0 → generation 401 applied on homeserver. Omarchy was not
  live-switched from here (`ssh yohanes@100.80.186.114` → port 22
  connection refused); its next `hm-switch` installs both via the shared
  upstream module.

## 2026-12-17 — pi installed properly (upstream + declarative config)

User: "install pi dgn proper dong."

- `home/modules/upstream/default.nix` + `scripts/install-manual.sh`: pi
  (`@earendil-works/pi-coding-agent`, bin `pi`) is now a bun global install
  next to omp/opencode, so every switch updates it (was a stale 0.84.3 from
  2026-08-25; now 1.10.0). README upstream list updated.
- New `home/modules/pi/default.nix` (imported from `home/common.nix`) owns
  `~/.pi/agent`:
  - `settings.json` (from `config/pi/settings.json`): default provider
    `opencode-go`, model `deepseek-v4.1-flash`, thinking `high` (same as
    omp's default role; `OPENCODE_API_KEY` comes from dotfiles env), and
    `defaultProjectTrust: "always"` so herdr/`pi -p` runs in user repos do
    not stall on the trust prompt.
  - `mcp.json` (from `config/pi/mcp.json`, merged with
    `dotfiles.mcp.extraServers` like omp): codegraph, engram, jev-mcp, and on
    the homeserver `immich-private` (bare commands resolve to the home
    profile, timeout converted ms -> seconds, tools exposed `direct` like the
    other harnesses). pi's own `/mcp` and `pi mcp add` write this file, so it
    is copied cmp-guarded with dotfiles winning, mode 0644 (not a store
    symlink).
  - `AGENTS.md`: symlink to `config/agents/RULES.md`; pi has no `@` import
    syntax, so the shared rules file is used directly. RULES.md/AGENTS.md
    harness lists updated.
  - extensions: `config/pi/extensions/immich-guard.ts` and
    `ringle-vault-guard.ts` copied per file (herdr owns its own
    `herdr-agent-state.ts` in the same directory). Same guards as omp/opencode;
    pi's built-in `bash`, `read`, `grep`, `find`, `ls`, `write`, `edit` tools
    are checked. Removed the empty leftover `cbmem.ts` (codebase-memory-mcp
    retired 2026-09-13).
  - skills: pi loads `~/.agents/skills` itself; legacy per-skill symlinks
    under `~/.pi/agent/skills` that pointed back there (duplicate-name
    warnings) are removed.
- `home/modules/herdr/default.nix`: `herdr integration install pi` now runs
  with omp/opencode, so `~/.pi/agent/extensions/herdr-agent-state.ts` stays
  current.
- Ringle MCP is not wired for pi yet: there is no `RINGLE_TOKEN_PI` (one
  token per harness per machine); add a token and an `mcp.json` entry when
  created.
- Homeserver docs/module comments list pi in the Immich privacy boundary.

Verified: `pi --version` -> 1.10.0; `pi mcp list` -> codegraph 1, engram 22,
jev-mcp 12, immich-private 8 tools all connected (direct); `pi auth check
--provider opencode-go --json` -> ready/api_key; `pi --list-models opencode-go`
lists `deepseek-v4.1-flash`; `pi --no-session -p --offline` reply `OK`
(extensions loaded, env key works); guard extensions tested directly with bun
(blocked immich key path + ringle write, allowed safe bash/read);
`bin/hs-switch` rc 0 and `herdr integration status` shows pi current (v9).

## 2026-12-12 — omp defaults moved to opencode-go, commandcode disabled

User: "update omp config, buat hapus modelpresets commandcode-codex dan disable
commandcode" + "defaultnya opencode sekarang".

- `config/omp/config.yml`: top-level `modelRoles` now carries the opencode-go
  map (`default`/`slow` `deepseek-v4.1-flash`, `plan` `glm-5.3-flash`,
  `designer` `mimo-v2.6-pro`, `smol`/`tiny`/`commit`/`vision`
  `mimo-v2.6-flash`), so the session default is `opencode-go/deepseek-v4.1-flash:high`.
- `modelPresets` drops `commandcode` and `commandcode-openai`; only
  `opencode-go` and `openai-codex` remain.
- `disabledProviders: [commandcode]` added, so the provider no longer appears in
  `/model` or `omp models` (116 models gone).
- `config/omp/agents/vision.md`: pin moved off the disabled provider to
  `opencode-go/mimo-v2.6-flash`. `config/omp/models.yml` keeps its commandcode
  `maxTokens` caps for a future re-enable (module comment updated).
- Live copy synced byte-for-byte (`config/omp/config.yml` == `~/.omp/agent/config.yml`).

Verified: `omp config get modelRoles --json` -> every role on `opencode-go`;
`omp config get disabledProviders --json` -> `["commandcode"]`; `omp config get
modelPresets --json | .value | keys` -> `openai-codex, opencode-go`; `omp models`
provider groups no longer list commandcode; `omp --mode rpc` `get_state` ->
`opencode-go/deepseek-v4.1-flash`.

## 2026-12-07 — Ladybird + Multica removed

User: "uninstall remove ladybird dan multica".

- `ladybird-bin` 2026.47.7 and `multica-bin` 0.12.1 removed with
  `pacman -Rns` (no dependents, no new orphans). Leftover
  `/usr/local/bin/multica` (stale 0.3.1 Go build from 2026-05-16, shadowed by
  the newer package binary) deleted too.
- `home/modules/pacman/default.nix` and `scripts/pacman-sync.sh`: `ladybird-bin`
  dropped from `aurPackages`/`AUR_PKGS`; the `vicinae-bin` note stays.
  `README.md` AUR bullet no longer names it. AUR list is now
  `ghostty-nightly-bin` + `vicinae-bin`.
- User data removed: `~/.config/Ladybird`, `~/.cache/Ladybird`,
  `~/.local/share/Ladybird` (4 MB profile + 10 MB cache),
  `~/.config/@multica` (Electron desktop data), `~/.multica` (daemon id, log,
  config with a `mul_` token, profiles) and `~/multica_workspaces` (47 MB of
  task workdirs). Every commit in those workdir clones was already reachable
  from `~/ollama-cluster` (`git log --not --all` empty for all five), so no
  unique work was lost; their `output/` dirs were empty.
- Stale `~/.cloudflared/config.yml` (733 B, 2026-05-11) removed with the same
  request: it described tunnel `e7597019…` (no credentials file here) for the
  old host's hostnames — `openclaw`, `multica`, `api.multica`, `cpm`,
  `dockge`, `infisical`, apex `yohanesgre.com` — none of which resolve in DNS
  any more. Nothing read it: no unit, script or repo references it, and the
  only running cloudflared is `cloudflared-nas.service` with `nas.yml`
  (tunnel `5a5df55e…`, hostnames `nas`/`panel`/`photos`, which do resolve).
  Kept the `*.json` credential files and `cert.pem` alone.

Verified: `/opt/ladybird`
(317 MB), `/usr/bin/ladybird`, `/usr/share/applications/org.ladybird.Ladybird.desktop`,
`/usr/local/bin/multica` and all six data dirs absent; `pacman -Qdtq` unchanged
(`gnome-desktop haskell-generically openbsd-netcat opencv`, all pre-existing);
`nix build` rc 0 for `yohanes@cachyos` and `yohanes@omarchy`;
`~/.cloudflared/config.yml` absent while `cloudflared-nas.service` stays
`active` and `nas.yml` still resolves to its Nix store path.

## 2026-12-05 — launcher: walker/elephant → vicinae (Super+Space)

User: "check launcher yg skrng, kalo gak salah pake service elephant jg tuh.
mau gw ganti dgn vicinae", then "pake keybind super + space buka vicinae".

- Old state: `walker` 2.17.2 + `elephant` 2.22.1 with 8 provider packages,
  `~/.config/walker/{config.toml,config.json}`, hand-written user units
  `walker.service` (--gapplication-service) and `elephant.service`, a local
  `~/.local/share/applications/net.local.walker.desktop` carrying
  `X-KDE-GlobalAccel-CommandShortcut`, and `[services][net.local.walker.desktop]
  _launch=Alt+Space` in `kglobalshortcutsrc`. None of it was in this repo.
- Removed: all 10 packages (`pacman -Rns`; `wl-clipboard` and `imagemagick`
  came in as elephant deps and had no other dependents), both units, the
  walker config dir, `~/.cache/elephant`, and the walker desktop entry. The
  `[services][net.local.walker.desktop]` / `[kwin] walker=` groups were deleted
  after `kbuildsycoca6`, so the Alt+Space binding is gone with them.
- New `home/modules/launcher/default.nix` (CachyOS profile):
  - `xdg.dataFile."applications/vicinae.desktop"` shadows the packaged entry
    (same content) and adds `X-KDE-GlobalAccel-CommandShortcut=true` plus
    `X-KDE-Shortcuts=Meta+Space`. kglobalacceld then registers `_launch` with
    Meta+Space as the default, so a fresh switch binds Super+Space without
    writing `kglobalshortcutsrc`; a later rebind in the KCM still wins. Exec is
    `vicinae toggle` (the package's `vicinae server --replace` would start a
    second server instead of toggling).
  - `home.activation.vicinaeService` enables the packaged
    `/usr/lib/systemd/user/vicinae.service` (no own unit, so the package's
    `--replace` ExecStart and its upgrade hook stay authoritative), after
    `pacmanSync`, and never blocks the switch.
- `home/modules/pacman/default.nix` + `scripts/pacman-sync.sh`: `vicinae-bin`
  added to the AUR list (prebuilt release; the AUR `vicinae` source package
  compiles the whole Qt app). README layout/AUR bullet updated.

Verified: `nix build` rc 0 for `yohanes@cachyos` and `yohanes@omarchy`;
`hs-switch` rc 0 on homeserver (activation reached `vicinaeService`, service
enabled+active); the generated desktop entry is the live one; with
`kglobalshortcutsrc` holding no vicinae group, injected real
`Meta+Space` (uinput) closed→opened→closed the window across runs, driven by
the KGlobalAccel component `vicinae.desktop` action `_launch`.

## 2026-12-05 — terminal-browser added to the shared upstream installers

User: "oke deh install di semua profile nix"

- `home/modules/upstream/default.nix` gains a terminal-browser block in the
  shared `home.activation.upstreamInstall`, imported by `home/common.nix`, so
  every host (`yohanes@cachyos`, `yohanes@omarchy`) gets it: an existing
  `~/.local/bin/terminal-browser` reports "present (not auto-updated)",
  otherwise the official installer
  (`curl -fsSL https://terminal-browser.sh/install | bash`, SHA256-pinned
  tarball) runs with `|| warn` so an offline switch never fails.
- Install-only is deliberate (bend precedent): the app is ~330 MB under
  `~/.local/share/terminal-browser`, its daemon serves live browser panes, and
  the installer's `setup` step (agent skill + kitty graphics in herdr's config)
  should not re-run on every switch. Manual updates: `terminal-browser upgrade`.
- README's upstream list and the module header record the tool.

Verified: `nix build --no-link` rc 0 for both hosts; the generated cachyos
activation script contains the "terminal-browser present/installing" branch;
the manual install is already v0.16.7, so the first switch takes the present
branch without downloading.

## 2026-12-04 — omp jev is `jev-mcp` only; dead `omp-jev` plugin removed, skill refs fixed

User: "pake jev-mcp aja dan cek skills, kalau ada yg masih pakai omp-jev benerin"

- `omp-jev` 0.1.1 (its only release) cannot load on omp 19: it builds on
  pi-tui's pre-19 `Component/Box`, replaced by the UiNode tree, so every
  `omp` start printed `Failed to load extension ... Export named 'Box' not
  found`. omp never had builtin `jev_*` tools; judgments come from the
  `jev-mcp` MCP server (12 tools, `@jkudish/jev-mcp` 0.15.0 through the
  `jev-mcp-keyfile` wrapper), which is enabled and working.
- Live drift removed: `~/.omp/plugins` still carried a user-scope `omp-jev`
  install from 2026-11-26 even though `home/modules/omp/default.nix` already
  documents "No jev *plugin* for omp". `omp plugin uninstall omp-jev` leaves
  `omp plugin list` empty, `omp models find glm` prints no extension error,
  and `omp mcp list` still lists `jev-mcp` with 12 tools.
- Skills still speaking the retired 6-tool question pack (`jev_check`,
  `jev_ask`, `jev_triage`, `jev_score`, `jev_models` — unscoped
  `rashedInt32/jev-mcp`) now use the 12-tool set:
  `orchestration/references/jev-layer.md` (gate → `jev_noul`, wave triage →
  `jev_classify` + `jev_verify`, review pre-filter → `jev_verify`, pre-merge
  → `jev_gate`), `reviewer` (findings → `jev_verify` + `jev_noul`), and
  `work-plans` (open/close → `jev_verify`). The text-only server has no
  `path` items or server-side reads, so the guidance pastes bounded text.
- `.env.toml.example` no longer claims `omp-jev` for omp (all three harnesses
  use `jev-mcp` via the wrapper), and `config/skills/sources.json` records the
  real omp registration (`jev-mcp-keyfile`, not `npx -y`).

Verified: live `jev_noul` from an omp session (`status: ok`, model
`jev-1.14.0`); `omp mcp list` = 12 `jev_*` tools; zero extension-load errors.

## 2026-12-05 — Flutter/Android environment owned by the repo

Elevarm Flutter Manager is dropping its Linux toolchain bootstrap, so the env it
needs now comes from here. Four consumers, four different files — that is why
the old single `.zshrc` block only ever reached one of them.

- `config/toolchain/flutter-android.sh` (new): the only place the values live.
  POSIX sh (uwsm runs `sh -n` and silently skips a failing fragment), no output,
  PATH entries only prepended when the directory exists and not already present,
  so re-sourcing is a no-op and a half-installed toolchain never injects a dead
  path. Reads non-PATH values from `environment.d/90-android-flutter.conf`, which
  therefore stays the editable file.
- `home/hosts/omarchy.nix`: `~/.zshenv` sources it (every zsh — interactive,
  login and scripts; a GUI app probing `$SHELL -lc 'command -v flutter'` never
  reads `~/.zshrc`), `~/.config/uwsm/env.d/50-flutter-android.sh` sources it for
  the Hyprland session's PATH, and the fragment's inline Flutter block is gone.
  `.zshenv` is unowned on this host: `home/modules/shell/zsh.nix` is
  CachyOS-only, `/etc/zsh/zshenv` is empty, and Omarchy ships only `~/.zshrc`.
  CachyOS keeps its Home-Manager-generated `.zshenv` (verified: ours is absent
  from that host's store output); parity there would use `programs.zsh.envExtra`.
- `home/modules/upstream/default.nix`: Google's Android CLI (`android`,
  open beta) from its official installer into `~/.local/bin`; `android update`
  self-updates. It is NOT the SDK cmdline-tools — `flutter doctor` never
  mentions it, and it manages the same SDK via `android sdk install|list|update`
  without Android Studio.

Why `environment.d` did not work on its own (measured on this machine):
systemd ignores `PATH` from those files — a throwaway `PATH=/tmp/envdprobe` plus
`ENVDPROBE=yes` in the same file landed the unrelated var and dropped PATH. GUI
apps also start as `systemd-run --scope` children of the compositor, which
inherits the compositor env rather than the manager env. `uwsm/env.d` is the
only route into that session.

Verified after the switch: `sh -n` clean on all three installed files, the
uwsm loader (`/usr/lib/uwsm/prepare-env.sh`) yields the expected PATH order,
`zsh -lc` and `zsh -ic` both resolve flutter/java/adb/sdkmanager/android,
`flutter doctor` reports Flutter + Android toolchain + Chrome + Linux all
green with no `flutter config`, and `android sdk list` sees the existing
packages.

Deliberately NOT configured: `flutter config --android-sdk/--jdk-dir`. Flutter
prefers its own config over the environment (`android/java.dart:233`,
`android_sdk.dart:83`), so it would become a second, invisible source of truth.
Also left alone: the JDK stays a tarball in `~/.local/opt` (`JAVA_HOME` is the
switch; Android Studio's JBR will outrank it automatically once installed), and
`ANDROID_AVD_HOME` stays at `~/.config/.android/avd` — moving it to the default
`~/.android/avd` would rewrite absolute paths inside two AVD files.

## 2026-12-04 — Omarchy zsh parity, codex MCP on mise, docs drift

Audit of `yohanes@omarchy` against the CachyOS layer after the user reported
missing autosuggestions/history behaviour.

- `home/hosts/omarchy.nix` fragment: sources `zsh-autosuggestions`
  (pacman package, installed by a new idempotent `omarchyZshAutosuggestions`
  activation; `sudo -n`, then `pkexec`), sets `HIST_FCNTL_LOCK`
  (`SHARE_HISTORY` was on without it) and adds the `zed -> zeditor` alias.
  `extract` was considered and dropped: GNU `tar -xf` already sniffs the
  compression and `bsdtar` covers zip/7z/rar, so it buys nothing here.
  The plugin is sourced after `zoptions`, i.e. after zsh-syntax-highlighting;
  both re-wrap the ZLE widgets on precmd, and the live shell renders the grey
  suggestion with syntax colors intact.
- `home/modules/codex/default.nix`: `codexMcpServers` resolved the binary from
  `~/.local/bin/codex` or `$PATH` only. On Omarchy codex is a mise tool
  (`~/.local/share/mise/installs/codex/latest/bin/codex`) and the activation
  PATH is nix-store-only, so the step printed "binary missing" and skipped
  every MCP registration. It now probes `~/.local/bin`, the mise install dir
  and the mise shims first. Verified: `~/.codex/config.toml` gained
  `codegraph` + `jev-mcp`, `codex mcp list` shows both enabled.
- README: the Omarchy host has not shipped bash since 2026-11-26; it documents
  the zsh/omarchy-zsh login shell, the fragment shortcuts, the mise-vs-upstream
  binary shadowing on that host, and that `.env.toml` reaches users through
  `environment.d` rather than the shell.

Second pass (same day): the remaining unmanaged surfaces.

- `home/hosts/omarchy.nix` fragment: nix + home-manager Tab completion.
  omarchy-zsh runs `compinit` inside `zoptions`, before the fragment is
  sourced, so `$NIX_PROFILES/*/share/zsh/site-functions` never reached it and
  `nix <Tab>` completed like a filename. The fragment now appends those dirs to
  `fpath` and registers the two functions with `compdef` (~0.2 ms). Re-running
  `compinit` instead would rewrite `~/.zcompdump` every shell (~140 ms with the
  extra dirs, verified).
- Flutter/Android toolchain moved into the repo: the exports were appended by
  hand to `~/.zshrc` and `~/.bashrc`, exactly the file `omarchy-setup-zsh`
  overwrites. They now live in the fragment, and the non-PATH half in
  `xdg.configFile` `environment.d/90-android-flutter.conf` (previously
  hand-written). That file had a `PATH=` line systemd ignores — dropped; the
  shell sets PATH. Both hand-written blocks deleted.
- README: the mise-shadowing note was wrong about ordering. `mise activate`
  prepends its shims via a precmd hook, so an interactive zsh resolves
  `omp`/`opencode`/`dsh` from `~/.bun/bin` for the first command of a session
  and from mise afterwards; `bash -lc` gets mise throughout. Nothing is broken
  (both copies are the same version today), but the note now matches the shell.
- Verified after the edits: interactive zsh resolves JAVA/ANDROID/AVD/CHROME,
  `adb` and `fvm`, `_comps[nix]=_nix`, autosuggest + syntax-highlighting
  widgets both live, `HIST_FCNTL_LOCK` on; a PTY test typed `echo HEL` against a
  seeded history and End-of-line accepted `LO_SUGGEST_OK` and ran it.

Still not ported, on purpose: `extract` (tar/bsdtar already cover it),
`CODEGRAPH_TELEMETRY=0` + `cgi`/`cgs` (no usage in the shell history; every MCP
config sets the var itself), the `unity` wrapper (DISPLAY/WAYLAND_DISPLAY are
already in the session; XAUTHORITY is unset but no xauth files exist either),
NIMBUS/profile inits (absent), and the fastfetch/nvim/ghostty configs Omarchy
owns.

## 2026-12-04 — omp `opencode_peer` removed

The OpenCode peer delegation path is gone from every host.

- `config/omp/extensions/opencode-peer.ts` and
  `config/omp/skills/opencode-peer/` deleted, so omp no longer registers the
  `opencode_peer` tool or advertises its skill.
- `home/modules/opencode/default.nix`: `peerSubagentPins`,
  `peerConfigContent`, `peerPassword`, `~/.config/opencode/peer-config.json`,
  the `opencode-peer-serve` unit and `opencodePeerServeReload` removed. That
  server existed only to serve peer runs.
- `home/modules/omp/default.nix`: the config sync never pruned, so it now
  deletes the retired extension and skill from hosts that already have them.
- `config/opencode/CONFIGURATION.md` lost the peer server section;
  `config/skills/orchestration/references/command-center.md` lost the
  `opencode_peer` withholding note.
- Migration: home-manager does not stop a service whose unit it removed. Run
  `systemctl --user disable --now opencode-peer-serve` once on each host that
  had it (it stays running across the switch otherwise).

## 2026-12-04 — server split: server modules, keys and docs removed

The machine's server role moved to a separate private repo built on this
flake's `homeManagerModules` + `lib.mkHome`, so dotfiles is personal config
again.

- Hosts are `yohanes@cachyos` (renamed from `laptop`) and `yohanes@omarchy`;
  `desktop`, `laptop`, `dell-xps13`, `dell-xps13-cachyos` and
  `home/hosts/desktop.nix` are gone.
- `home/modules/{nas,immich,local-llm,hermes}`, `config/hermes`, the three
  hermes scripts, `config/skills/immich-ops` and `docs/immich-workflow.html`
  moved out (deleted here).
- `scripts/hm-switch.sh`: no hostname mapping. `cachyos` from
  `/etc/os-release` `ID`, Omarchy from its install markers; an explicit host
  must be `cachyos` or `omarchy`; the script refuses on the server machine
  and points at that repo's switch. `--dry` added.
- `home/modules/env`, `config/zsh/extra.zsh`, `scripts/load-env.sh`: dropped
  the Discord/owner/Immich key exclusions, the leaked-env heal step and the
  Hermes per-profile load; `HERMES_HOME` and `OLLAMA_CONTEXT_LENGTH` are no
  longer exported from zsh (the server host sets both as session variables).
- `.env.toml.example`: server keys removed; they live in the private repo's
  env file. `scripts/validate.sh` no longer checks Hermes profiles; `herdr`
  no longer cleans `$HOME/apps/hermes/skills/luvus`.
- `AGENTS.md`, `README.md`, `docs/README.md`, `config/opencode/CONFIGURATION.md`
  and the pacman comment lost the NAS/Immich/Hermes rules. The immich-guard
  extension and plugin stay and allow everything where the guard binary is
  absent.
- The user removes the server keys from `.env.toml` before this lands: the
  env module no longer filters them.

## 2026-12-01 — OpenBot removed

OpenBot is no longer used. The Docker container, its module and its docs are
gone from every host.

- `home/modules/openbot` deleted; `home/profiles/cachyos.nix` no longer
  imports it, so desktop and laptop drop `openbot.service` on the next switch.
- `AGENTS.md`: OpenBot section removed. `README.md` layout lines updated.
- `scripts/validate.sh`: dropped the `/data/host-bun/bin` PATH fallback, which
  only existed for runs inside the OpenBot container.
- The `openbot-data` volume (session, provider sign-ins, conversations) is
  host state, not managed here; remove it with `docker volume rm openbot-data`.

## 2026-11-26 — steward model: mimo-v2.5 -> mimo-v2.6-flash#low

Delegating a commit task to `steward` failed immediately with
`Model mimo-v2.5 has been deprecated`. `mimo-v2.6-flash` is the direct
successor in the same flash tier, and `opencode.jsonc` already declares its
`none`/`low`/`medium` variants, so only the pin moved.

- `config/opencode/agents/steward.md`: `model:` -> `opencode-go/mimo-v2.6-flash#low`.
- `config/opencode/AGENTS.md`, `config/opencode/CONFIGURATION.md`: steward
  pin and routing references updated (`mimo-v2.5` -> `mimo-v2.6-flash`).
- `vision` stays on `opencode-go/mimo-v2.5` (omni-modal; no verified
  replacement, and its model pin is separate from steward).

## 2026-11-26 — Omarchy host applied (first machine), zsh, persistent env

First real `yohanes@omarchy` install (Omarchy 4.5.0-3, host
`dellxps13-omarchy`). Port itself landed in 13d7915; this entry records the
fixes it needed once actually switched.

- `scripts/hm-switch.sh`: auto-detect set `HOST=omarchy` but the whitelist
  below still rejected it. Added `omarchy` to the case and the error message.
- `home/common.nix`: `modules/openbot` moved to `home/profiles/cachyos.nix`.
  Its `ExecStartPre` polls Docker with `TimeoutStartSec=600`, and Docker is
  inactive on Omarchy, so the first switch hung until the start job failed.
  Desktop/laptop outputs keep openbot; Omarchy no longer installs it.
- Login shell: `omarchy-zsh` + `omarchy-setup-zsh`, then `chsh` to
  `/usr/bin/zsh`. The CachyOS zsh module (OMZ/p10k) stays out of the host.
  Omarchy keeps `~/.zshrc`; `home/hosts/omarchy.nix` writes
  `~/.config/dotfiles/shell.zsh` (PATH priority + hm-* aliases) and appends one
  idempotent source line at the bottom of `~/.zshrc`.
- `home/modules/env`: new `persistDotEnv` activation writes the same flat
  `.env.toml` keys to `~/.config/environment.d/90-dotfiles-env.conf` (0600),
  so keys survive a reboot for user services and the uwsm session. Real file,
  not `home.file`, because the Nix store is world-readable.
- `scripts/skills-sync.sh`: prepend `/usr/bin:/bin` to PATH. HM activation
  paths are nix-store-only, so the manifest parser's `python3` was not found
  and global skill sync silently skipped. Also fall back to `bunx` when `npx`
  is absent (Omarchy's `nodejs` ships only `/usr/bin/node`; npm/npx are a
  separate package), and run both installers with `< /dev/null` — npx was
  consuming the `while read` source list on stdin, so only the first source
  installed per activation.
- Not repo changes: `~/projects/ringle` cloned + `bun install` (the pull unit
  needs `cli/main.ts`), and `.env.toml` chmod 0600.

Verified: switch exit 0; Omarchy hypr/shell/ghostty/fastfetch/nvim untouched;
ringle pull `pulled 17, deleted 0`; openbot unit removed.

## 2026-11-26 — Goal H2H pins bumped to omp 19.2.0 / opencode 2.4.1; env-name launch fix

Fixes the `version_drift` watch item from the 2026-11-25 map rebuild:
multi-plan `/goal` (H2H command center) can launch again.

- `config/skills/goal/runtime/launch-profiles.ts` pins omp 18.17.0 -> 19.2.0
  and opencode 2.2.5 -> 2.4.1, with `launch-profiles.test.ts`,
  `acp-client.test.ts` (real smoke versions) and
  `references/command-center.md` changed in step. Nothing else changed: same
  `acp` argv, `--version` probe, agent names, ACP protocol version 1.
- Compatibility confirmed with the real ACK/echo/graceful-exit smoke
  (`GOAL_ACP_SMOKE=1`): omp 19.2.0 passes on its default model; opencode
  2.4.1 passes with `GOAL_ACP_MODEL=opencode/deepseek-v4.1-flash-free`. Its
  default model and every `opencode-go/*` model return `auth_required`
  ("An active OpenCode Go subscription is required"), an account issue, not
  an ACP one.
- Found while smoking, and fixed: `environmentNamesForUnit` forwarded every
  parent env name as `systemd-run -E`, and systemd rejects names like
  `SENTRY-TRACE` (set inside Claude Code sessions), so `start` failed with
  `unit_start_timeout` before the unit existed. `systemd-lifecycle.ts` now
  drops names that are not `^[A-Za-z_][A-Za-z0-9_]*$` (the variable just
  does not reach the harness), and `buildSystemdRunArgs` refuses them with
  `cgroup_invalid`. Two regression tests in `systemd-lifecycle.test.ts`.
- Tests: goal runtime 114/114 pass across all 8 files (acp-client 30,
  command-center 5, control-message 13, coordinator-state 35,
  launch-profiles 9, ownership-race 1, progress 16, systemd-lifecycle 5);
  both real smokes pass from a Claude Code session with `SENTRY-TRACE` set;
  `bun run typecheck` clean.
- Docs: watch item 1 in `architecture-orchestration.html` (plus its header
  chips, pin label and test card) and the watch item in
  `orchestration-wave-running.html` now say the drift is fixed.

## 2026-11-25 — Orchestration maps rebuilt for native lanes

User: "better to rebuild the maps make it better docs that reflect current
state".

- The three maps in `docs/` described the pane-era design (luvus panes,
  `wave-wait.ts`, `cli-reference.md`) replaced by native subagent lanes in
  `1004638` (2026-10-23). Rebuilt from a `path:line` inventory of the current
  orchestration, goal (incl. `runtime/`) and work-plans skills:
  - `architecture-orchestration.html`: `/goal` command center (H2H over ACP),
    coordinator, native lanes, worktrees, lane-verify, review, GitHub, state
  - `orchestration-wave-running.html`: one wave, 8 coordinator steps, exits
  - `architecture-orchestration-logging.html`: runlog/run-report/diagnosis
  Same filenames; shared nav between the three.
- `docs/README.md` (new): which docs are current state, which are dated.
- Watch item found while mapping: H2H `start` fails with `version_drift` on
  this machine (runtime pins omp 18.17.0 / opencode 2.2.5; installed omp
  19.2.0 / opencode 2.4.1). Single-plan `/goal` and `/orchestrate` are fine.
  Not fixed here.
- Verified: `check-svg-overlaps.py` clean on all three (14/12/8 nodes),
  `render-check.sh` fresh PNGs reviewed; selftests lane-verify 9/9, logging
  7/7; goal runtime tests 24/27 (3 = the version drift).

## 2026-11-25 — Shared agent rules file + Claude Code attribution off

User: "review agents.md integration with ringle. also check global agent rule
for claude code", then "Yes, fix them".

- `config/agents/RULES.md` (new): cross-harness rules (no `Co-Authored-By` /
  AI attribution). One source instead of a line per harness:
  - Claude Code: `claudeRingle` now ensures a second `@` import line in
    `~/.claude/CLAUDE.md` (the file itself stays unversioned)
  - omp: second `@` line in `config/omp/AGENTS.md` (inside OpenBot `~` is
    `/data`, and `~/projects` is mounted at `/data/projects`, so it resolves)
  - opencode: second `instructions` entry; the duplicate line in
    `config/opencode/AGENTS.md` removed
  - codex: `home.file.".codex/AGENTS.md"` links to it (codex has no `@`
    imports). Codex still has no ringle MCP or GLOBAL.md.
- Claude Code: `claudeRingleVaultGuard` also sets `attribution.commit` and
  `attribution.pr` to `""`. A CLAUDE.md rule alone does not stop Claude
  Code's own trailer. The deny rule path now uses `config.home.homeDirectory`.
- Applied live: `~/.claude/CLAUDE.md`, `~/.claude/settings.json`,
  `~/.omp/agent/AGENTS.md`. opencode and codex take effect on the next switch.
- Verified: desktop, laptop and omarchy build; generated settings step run
  twice on a scratch home (second run no-op, existing keys kept); Claude Code
  dropped its attribution instruction right after the live settings change.

## 2026-11-25 — `yohanes@omarchy` host

User: "plan omarchy host, however just name the alias yohanes@omarchy".

- Omarchy on top of CachyOS conflicts (its guard rejects CachyOS, it replaces
  `/etc/pacman.conf`, swaps the kernel, and its dotfiles overlap Home
  Manager's), so the target is a fresh Omarchy ISO install with a slimmer host.
- `home/profiles/cachyos.nix` (new): pacman, zsh, ghostty, fastfetch, neovim,
  moved out of `home/common.nix`. `desktop.nix` and `laptop.nix` import it.
- `home/hosts/omarchy.nix` (new) + flake alias `yohanes@omarchy`: shared base
  only. Comments list what Omarchy owns, the two remaining overlaps
  (`~/.config/opencode`, a second `claude` binary) and manual prerequisites
  (Nix, nopasswd sudo for nix-gc, Docker group for openbot, `.env.toml`).
- `scripts/hm-switch.sh`: auto-detects Omarchy from `/usr/share/omarchy` or
  `~/.local/share/omarchy` before the hostname mapping (an unknown hostname
  used to fall back to `dell-xps13`, i.e. the CachyOS profile).
- Verified: desktop and laptop outputs match the previous commit (same
  home-files list, same activate script apart from store hashes, same package
  references; only fontconfig cache filenames differ). `yohanes@omarchy`
  builds, `bash -n` passes, home-files are only `environment.d`, `opencode`,
  `systemd`, `.local/bin` and `.local/share/applications`. Detection tested
  with a fake `~/.local/share/omarchy`. Not applied on any Omarchy machine.

## 2026-11-25 — Activation hardening after config review

User: "let's review this nix dotfiles configuration", then "Yes, fix them".

- Home Manager joins every activation snippet into one `set -eu -o pipefail`
  script, so `exit` in a snippet ends the whole switch. `pacmanSync` (no
  pacman) and `codexMcpServers` (no codex) used `exit 0`, silently skipping
  every later step; `goalH2HDependencies` used `exit 1` five times, aborting
  the switch. All three now warn and skip with `if/else`.
- `loadDotEnv` no longer `eval`s `.env.toml` into the activation shell; the
  export + `systemctl --user import-environment` run in a subshell. Before,
  later steps (`bun install -g --trust`, `npx skills`, `@latest` installers)
  ran third-party code with every secret in their environment.
- `openbot.service`: `dotfiles/.env.toml` is masked with a read-only
  `/dev/null` bind at both container paths of `~/projects`. Takes effect on
  `systemctl --user restart openbot`.
- `scripts/pacman-sync.sh` gains `fastfetch` (drifted from the Nix list);
  the upstream module comment no longer claims `tmux` comes from pacman.
- Verified: `nix fmt --check`; both `desktop` and `laptop` activation
  packages build; `bash -n` passes on the generated `activate`; no top-level
  `exit 0` remains in it. Not yet switched.

## 2026-11-25 — ringle vault write guard for AI harnesses

User: agents must not write to `~/Obsidian/ringle` (Remotely Save syncs local
changes as the human's own edits, so an agent could forge `review: approve`;
ringle `DESIGN.md` §18). Reads stay allowed. Defence in depth only: shell
commands can still write.

- Claude Code (`home/modules/claude/default.nix`, activation
  `claudeRingleVaultGuard`): jq merge that only adds
  `permissions.deny` entries `Edit(//home/yohanes/Obsidian/ringle/**)` and
  `Edit(~/Obsidian/ringle/**)` to `~/.claude/settings.json` (unmanaged file;
  idempotent, never removes). `Edit` rules cover Edit/Write/NotebookEdit.
- opencode (`config/opencode/opencode.jsonc`): `permission` string `"allow"`
  became `{"*":"allow","edit":{"*":"allow","~/Obsidian/ringle/**":"deny",
  "/home/yohanes/Obsidian/ringle/**":"deny"}}` (same effective policy plus the
  deny; `edit` covers edit/write/patch).
- omp (`config/omp/extensions/ringle-vault-guard.ts`, synced by
  `home/modules/omp`): no declarative path permission exists
  (`tools.restrictedFolders` prompts on reads too), so a `tool_call` hook blocks
  `edit`/`write`/`ast_edit` targeting the vault.
- hermes: no documented path-scoped write deny found; not changed.

## 2026-11-24 — ringle memory service wired into Claude Code, opencode, omp + CLI

User: wire the ringle memory service (`~/projects/ringle`, Cloudflare Worker,
MCP at `$RINGLE_URL/mcp`, bearer token per harness per machine) into the three
harnesses and install its CLI.

- `.env.toml.example`: `RINGLE_URL`, `RINGLE_TOKEN` (CLI), and
  `RINGLE_TOKEN_CLAUDE_CODE` / `_OPENCODE` / `_OMP` placeholders (tokens come
  from `bun run token <name> <harness> <device>` in the ringle repo).
- opencode (`config/opencode/opencode.jsonc`): `mcp.ringle` remote server,
  `{env:RINGLE_URL}/mcp` + `Authorization: Bearer {env:RINGLE_TOKEN_OPENCODE}`;
  top-level `instructions: ["~/Obsidian/ringle/_agents/GLOBAL.md"]` (`~/`
  expanded, missing file skipped silently). `protocol` option left at `auto`.
  `CONFIGURATION.md` gains a ringle row.
- omp: `config/omp/mcp.json` `ringle` http server (`${RINGLE_URL}`,
  `${RINGLE_TOKEN_OMP}` expanded by omp); new `config/omp/AGENTS.md` (one
  `@~/Obsidian/...GLOBAL.md` import) synced to `~/.omp/agent/AGENTS.md` by
  `ompSyncConfig` (`AGENTS.md` added to the module's file list).
- Claude Code (`home/modules/claude`): activation `claudeRingle` runs
  `claude mcp add-json --scope user ringle ...` once (guarded by `mcp get`),
  storing literal `${RINGLE_URL}` / `${RINGLE_TOKEN_CLAUDE_CODE}` (Claude Code
  expands at load), and appends the `@~/Obsidian/ringle/_agents/GLOBAL.md`
  import to `~/.claude/CLAUDE.md` if absent.
- CLI: new `home/modules/ringle` installs wrapper `~/.local/bin/ringle` ->
  `bun ~/projects/ringle/cli/main.ts`.
- Not changed: openbot module. The container mounts `~/.omp` but passes no
  `RINGLE_*` env and does not mount the vault, so its omp sees an unexpanded
  `ringle` entry (failed connection) and an unresolved GLOBAL.md import.

## 2026-11-24 — Claude Code skills mirror `~/.agents/skills`

User: "I think we need to sync claude code skill configuration with this
dotfiles".

- Claude Code reads only `~/.claude/skills`, which held 15 hand-made links +
  6 Paseo-managed dirs, so most canonical skills were invisible to it.
- New activation `skillsClaudeLinks` in `home/modules/skills/default.nix`
  (after `skillsLinks` + `skillsSyncGlobal`): every `~/.agents/skills/<name>`
  with a `SKILL.md` gets a relative link
  `~/.claude/skills/<name> -> ../../.agents/skills/<name>`. Real dirs (Paseo)
  are never clobbered; only links into `~/.agents/skills` are pruned (dangling
  or skipped). `~/.claude/skills` is kept a real directory.
- `claudeSkip` excludes names bundled in Claude Code itself: `code-review`,
  `claude-api`, `steward`.
- Verified: activation package builds; the extracted step ran live → 188
  mirrored + 6 Paseo dirs, 0 dangling, skip names absent; re-run idempotent.

## 2026-11-24 — Gloss removed

User: "let's remove \"gloss\" app".

- Deleted `home/modules/gloss/` (Rust CLI, Plasma 6 QML plank/applet, tests,
  recorded fixtures) and its import in `home/common.nix`.
- `config/opencode/CONFIGURATION.md`: Gloss section removed. `README.md`:
  `gloss` dropped from the module list. `.env.toml.example`: the
  `GEMINI_API_KEY` block removed — gloss was its only consumer.
- System cleanup (the module's activation left these outside Nix control):
  removed plasmoid `~/.local/share/plasma/plasmoids/org.gloss.translator`, the
  panel widget, `Meta+Ctrl+G` shortcut entry, `~/.config/gloss/` (key) and
  `~/.cache/gloss/` (redb lookup cache).
- Verified: `scripts/hm-switch.sh` exit 0; `gloss` no longer on PATH; `~/.config/gloss/config.toml` symlink gone; `org.gloss.translator` absent
  from `plasma-org.kde.plasma.desktop-appletsrc` and `kglobalshortcutsrc`.

## 2026-11-24 — Claude Code + Claude Desktop via official upstream artifacts

User: "let's install claude code and claude desktop", then "better to use
official upstream approach than os package manager or nixpkgs".

- New `home/modules/claude/default.nix` (imported in `home/common.nix`), both
  installs from Anthropic's own artifacts, never nixpkgs/AUR:
  - Claude Code: `claude.ai/install.sh` native installer (checksum-verified,
    launcher `~/.local/bin/claude` -> `~/.local/share/claude/versions/`);
    switches run `claude update`, which is a no-op when current.
  - Claude Desktop: Anthropic publishes Linux only as an apt repo / `.deb`
    (beta, Ubuntu/Debian; docs tell Arch users to run the CLI). Activation
    reads the repo `Packages` index, installs the newest `amd64`/`arm64`
    stanza into `~/.local/opt/claude-desktop/<version>` only when the version
    changes, verifies the index SHA256, keeps the Debian layout (Electron
    finds `resources` relative to the binary), and points `current` at it.
    655 MB payload; older versions are pruned. `chrome-sandbox` is removed:
    a user-owned copy of the root-owned SUID helper cannot work and only
    disables the fallback userns sandbox.
  - Wrapper `~/.local/bin/claude-desktop`, `com.anthropic.Claude.desktop`
    (absolute Exec + actions), hicolor icons copied from the payload, and
    `xdg-mime default` for `x-scheme-handler/claude`.
- `home/modules/pacman/default.nix`: the AUR conflict query is now guarded
  with `|| true`. Activation runs under `set -eu` + pipefail, so
  `pacman -Qq ghostty ghostty-shell-integration ghostty-terminfo` returning 1
  (none installed) killed the whole switch before `installPackages`.
- Verified: switch exit 0; `claude --version` -> `2.1.331 (Claude Code)`;
  `claude-desktop --version` -> `6.28899.6`; `ldd` no missing libs; window
  renders (global-shortcut dialog); rerun reports "claude-desktop 6.28899.6
  up to date" with no re-download; `xdg-mime query default
  x-scheme-handler/claude` -> `com.anthropic.Claude.desktop`.

## 2026-11-24 — Ladybird browser via AUR `ladybird-bin`

User: "let's install ladybird browser".

- `home/modules/pacman/default.nix`: `aurPackages` gains `ladybird-bin`
  (repack of the official `ladybird_2026.47.7-1~ubuntu26.04_amd64.deb` from
  `apt.ladybird.org`; the repo has no `ladybird` and the AUR `ladybird`
  package compiles the same tag from source with vcpkg/cmake/ninja). No
  `aurConflicts` entry — nothing in the repos provides `ladybird`.
- `scripts/pacman-sync.sh`: same AUR list.
- `README.md`: AUR bullet now names both prebuilt packages.
- Verified: `pacman-sync` installed `ladybird-bin`; `/usr/bin/ladybird` and
  `org.ladybird.Ladybird.desktop` present, `ldd` resolves every lib.

## 2026-11-16 — Hermes yohanes: Spotify plugin + OpenCode Go default/DeepSeek fallback

User: "i need agentic assistant for spotify" and "lets add opencode-go as default then deepseek official api as fallback".

- `config/hermes/profiles/yohanes/config.yaml`: `model` now `opencode-go` / `deepseek-v4.1-flash` at `https://opencode.ai/zen/go/v1`; `fallback_providers` = `deepseek` / `deepseek-flash` at `https://api.deepseek.com/v1`. `spotify` added to `platform_toolsets.cli` and `.discord`.
- Live `yohanes` profile: official `spotify` plugin v2.1.0 installed/enabled; toolset enabled for CLI + Discord; PKCE login (no client secret) with redirect `http://127.0.0.1:43827/spotify/callback`; Spotify developer app renamed `Hermes Yohanes` and the old `:8888` redirect removed.
- Verified: `hermes -p yohanes status` reports `deepseek-v4.1-flash` / `OpenCode Go`; `hermes fallback list` shows the DeepSeek entry; a one-shot completed on the new default; `spotify_search` and `spotify_playlists list` returned live data; gateway restarted.
- Note: the Spotify plugin install is Hermes-managed, not dotfiles-managed; rerun `hermes -p yohanes plugins install spotify` on a fresh profile.

## 2026-11-06 — git-workflow: drop stale `omos/` worktree branch prefix

User: "let's check why gitworkflow creating worktree with omos/"

- `config/skills/git-workflow/SKILL.md` and `.agents/skills/git-workflow/SKILL.md`:
  worktree branches use the same conventional type form as every other branch
  (`feat/`, `fix/`, `chore/`, `docs/`); a lane is identified by its
  `.worktrees/<slug>` path, not a branch namespace.
- `config/skills/work-plans/SKILL.md`: the dedicated plan worktree branch is
  `<type>/<plan>` (the plan's primary change type) instead of `omos/<plan>`.
- Why: `omos/` was the namespace of the deleted oh-my-opencode-slim `worktrees`
  skill (removed in `af99d80`); the prefix outlived it through lexa's
  git-workflow copy (`9eec56b`) and the global generalization (`ca60dba`).
- Also updated lexa's project-local `.agents/skills/git-workflow/SKILL.md`.
- Verified: `grep -rn omos config/skills .agents/skills` returns nothing;
  `bash scripts/validate-skills.sh` passes (37 skills, 5 pre-existing warnings).

## 2026-11-06 — omp `opencode-go` preset mirrors `commandcode`

User: "update omp model preset, make opencode-go align with commandcode"

- `config/omp/config.yml`: `modelPresets.opencode-go.modelRoles` now carries the
  same role -> model/thinking map as `modelPresets.commandcode`, translated to
  opencode-go ids (both gateways expose the same models, only the id
  namespacing differs): `slow` = `deepseek-v4.1-flash:max` (was
  `glm-5.3-flash:high`), `plan` = `glm-5.3-flash:high` (was `glm-5.3:high`),
  and `smol`/`tiny`/`commit`/`vision` = `mimo-v2.6-flash` with no explicit
  level (previously `:low`, and `vision` was `glm-5.3-flash:low`). A comment on
  the preset marks the pair as lockstep.
- Top-level `modelRoles` untouched — it stays the commandcode/openai-codex
  hybrid, and the preset must be selected explicitly.
- Verified: every selector matches an `omp models opencode-go` row supporting
  that thinking level; `bash scripts/hm-switch.sh` rc 0, repo file == live
  `~/.omp/agent/config.yml`, `omp config get modelPresets` shows the new map;
  one-shot `omp -p` runs on `deepseek-v4.1-flash:max`, `glm-5.3-flash:high` and
  `mimo-v2.6-flash` each answered `ok`.

## 2026-11-06 — omp browser relay always on

User: "make browser-relay always on"

- `config/omp/config.yml`: added `browser: { relay: true, headless: false }`.
  Every omp session now defaults `browser.open` to the user's signed-in Chrome
  through the local CDP relay; `app: { relay: false }` opts out per call and
  `PI_BROWSER_RELAY` still overrides. Also pulled back runtime drift written by
  omp's setup wizard: `setupVersion: 2 -> 3`, `update: { auto: true }`.
- No systemd unit: omp lazily starts the relay daemon under its machine-global
  broker at `127.0.0.1:9224` when a browser consumer appears, so "always on" is
  a persisted setting, not a service. `~/.omp/browser-relay/extension` stays
  user-installed (Load unpacked in `chrome://extensions`).
- Goal H2H runtime pin bumped omp 18.16.0 -> 18.17.0 (`launch-profiles.ts`,
  both test files, `references/command-center.md`) — the installed binary was
  already 18.17.0, so the repo gate failed `version_drift` before this change.
- Verified: `omp config get browser.relay` → `true`; `bash scripts/hm-switch.sh`
  rc 0 (`omp: synced config.yml`), repo and `~/.omp/agent/config.yml` identical;
  `GET /json/version` on 9224 → 200 with `ompExtensionVersion: 18.17.0` and
  `/json/list` returns the live Chrome tabs.

## 2026-11-05 — herdr replaces luvus (reversal of 2026-09-23)

User: "lets change luvus with herdr. i want to go back using herdr instead"

Repo state:
- `home/modules/luvus/` deleted; `home/modules/herdr/default.nix` added and
  imported from `home/common.nix`. Activation `herdrWiring` runs after
  `systemd` and `upstreamInstall`: stops the luvus units/server, removes the
  luvus artifacts (binary, `~/.luvus`, `~/.config/luvus`, OpenCode `luvus-v2`
  and skill copy, OMP `luvus.ts` and `skills/luvus`,
  `~/.agents/skills/luvus`, plus the Claude, Letta and Hermes skill copies),
  then runs `herdr integration install omp|opencode`
  and writes `herdr --skill` to `~/.agents/skills/herdr`,
  `~/.config/opencode/skills/herdr` and `~/.omp/agent/skills/herdr`
  (cmp-guarded; upstream owns the content).
- `home/modules/upstream/default.nix` and `scripts/install-manual.sh`: the
  luvus installer is replaced by herdr (`herdr update` when upstream, else
  `https://herdr.dev/install.sh` with `HERDR_INSTALL_DIR=~/.local/bin`).
- `home/hosts/desktop.nix`: `luvus-server`, `luvus-web` and `luvus-tunnel`
  units plus the Cloudflare-tunnel comment block removed;
  `scripts/luvus-pair.sh` deleted.
- `config/opencode/cli.json` plugins `["./luvus-v2"]` -> `["./herdr-opencode"]`.
  Herdr registers the same V2 entry (and `./herdr-tui-session.js` in
  `tui.jsonc`), so the cmp-guarded copy activation and the integration agree
  in either order.
- Comments/docs updated (`README.md`, `config/zsh/path.zsh`,
  `home/modules/{manual,packages,omp,opencode}`, `CONFIGURATION.md`); the
  `goal` and `opencode-peer` skills now say Herdr. Historical docs
  (`docs/*.html`, `docs/smoke/*`, `plugins/opencode-subagents/RESEARCH.md`)
  keep their luvus references as point-in-time artifacts.
- Goal H2H runtime pins bumped to the versions the same switch installed:
  omp 18.13.3 -> 18.16.0, opencode 2.2.0 -> 2.2.5 (`launch-profiles.ts`, both
  test files, `references/command-center.md`). Without this the standard
  `@latest` installer run leaves validation failing `version_drift`.

Live state: `herdr 0.9.5` at `~/.local/bin/herdr`; `herdr integration status`
reports `omp: current (v10)` and `opencode: current (v13)`; the luvus binary,
state dir, skill copies, OMP extension and systemd units are gone and no luvus
process remains.

Account state removed on user follow-up ("i think we can remove this, also luvus
cloudflare tunnel"): the `luvus` tunnel
(`93f311c4-c6b6-4413-8aad-36e638016684`), the `luvus.yohanesgre.com` CNAME and
the `Luvus Web` Access app are deleted (their policy went with the app);
`~/projects/luvus-opencode-pulse` was archived to
`~/.local/share/archives/luvus-opencode-pulse-2026-11-05.tar.gz` (5.8 MB, 838
entries, includes the uncommitted working tree) and deleted. Luvus skill copies
in `~/.claude`, `~/.letta` and `~/apps/hermes` were also removed and added to
the `herdrWiring` cleanup. The `chore/luvus-web-cf-tunnel` branch is left in
place as history (3 commits not merged into `main`, also pushed to `origin`).

Evidence: `nix build '.#homeConfigurations."yohanes@desktop".activationPackage'`
rc 0; `bash scripts/hm-switch.sh desktop` rc 0 with `herdrWiring` reporting the
removals, integrations and skill syncs; repo/live `cli.json` byte-identical
(`cmp`); `bash scripts/validate.sh` 399 passed / 0 failed / 2 skipped;
`bash scripts/check-secrets.sh` PASS; `cf tunnels list` → `[]`; the zone has no
`luvus` DNS record; no `Luvus Web` Access app; `dig +short luvus.yohanesgre.com @1.1.1.1` → empty.

## 2026-10-29 — Paseo removed

Paseo is no longer used, so the whole Nix wiring is gone rather than left
dormant.

Repo state:
- `home/modules/paseo/` — deleted.
- `home/common.nix` — `./modules/paseo` import removed.
- `home/hosts/desktop.nix` — `paseo-tunnel` unit removed (the luvus tunnel
  stays).
- `flake.nix` / `flake.lock` — `nixpkgs-paseo` input, its `outputs` argument
  and the `paseoPkgs` `extraSpecialArgs` removed; lock regenerated.
- `home/modules/packages.nix` — the nixpkgs-package exception comment is gone;
  the "no nixpkgs packages in the profile" rule has no exceptions again.
- `AGENTS.md` — Paseo section removed.

Account state still to clean up by hand (not repo state): Cloudflare tunnel
`7df182c4-9b53-4b03-85d8-922ae5a98f30` and the `paseo.yohanesgre.com` CNAME;
local state `~/.paseo/` and `~/.config/paseo/paseo.env` (holds
`PASEO_PASSWORD`).

## 2026-10-28 — OpenBot server: Docker container managed by Nix

User: "okay let's just use docker. but we use nix for the docker. declarative is good lol"

Replaced the custom `openbot-server-flake` wrapper/profile and its systemd
unit with the official OpenBot Docker image, declared in
`home/modules/openbot/default.nix` and imported from `home/common.nix`.

Repo state:
- `home/modules/openbot` — `openbot.service` runs
  `docker run --rm --name openbot` with the release's `seccomp.json`
  (`sha256-ZlKJ…`), `no-new-privileges`, `--shm-size 1g`, `--stop-timeout 60`,
  log rotation, and the `openbot-data` volume at `/data`.
- Image is pinned to `ghcr.io/nightly-labs/openbot:0.52.1`; upgrade by bumping
  `version` and the seccomp hash together.
- The unit waits for the Docker daemon, removes a stale container, and restarts
  on failure. The host daemon is pacman's; only `pkgs.docker-client` comes from
  nixpkgs. User linger was already enabled, so it starts at boot.
- `AGENTS.md` — OpenBot section (unit, image pin, data volume, login/mobile
  commands, removal).

Account state:
- Old user unit `openbot-server.service` disabled and removed; old profile
  `~/.local/state/nix/profiles/openbot` removed (openbot-ctl,
  openbot-server-flake).
- Container started; image pulled. Login and provider setup happen in the app
  after `docker exec -it openbot openbot login`; no secret enters the Nix store.

### Host omp CLI for OpenBot agents (not a custom provider)

- Removed the custom ACP agent and `/data/.config/OpenBot/custom-agents.json`.
- `home/modules/openbot` mounts `~/.bun` read-only at `/data/host-bun`,
  `~/.omp` read-write, and `~/projects` read-write at `/data/projects`.
  It does **not** mount `~/.pi`: that mount made the managed Pi runtime exit
  (1), which broke the Pi and DeepSeek providers.
- `/usr/local/bin/omp` is a wrapper that runs host omp 18.13.2 inside the
  container with the host `.omp` credentials. OpenBot agents keep their
  OpenCode/DeepSeek provider and shell out to `omp -p ...` under
  `/data/projects`.
- Verified `omp --version` from the container PATH and a nested
  `omp -p "Reply with the single word OK"` returned `OK` (host MCP servers
  `codegraph`/`jev-mcp`/`engram` warn because their host paths are not in the
  container); DeepSeek is `available` and Pi is `sign-in-required` (runtime
  error fixed).
- The generated unit was applied directly because `hm-switch` is still blocked
  by the unrelated missing `ghostty-git`; the Nix module is the source of truth
  and the next successful switch reconciles it.

## 2026-10-28 — Ghostty: AUR prebuilt nightly (`ghostty-nightly-bin`), not the repo package

User: "let's change ghostty package from direct upstream. i want to always get latest version of ghostty and pacman is not that updated" → "current ghostty latest version is 1.4" → "make sure dont build/rebuild every hm-switch"

Evidence: `cachyos-extra-v3/ghostty` = 1.3.1-2.2 (`extra/ghostty` 1.3.1-2), the
nixpkgs pin 1.3.1, upstream tag `v1.4.0` = 2026-10-27. Ghostty officially builds
only macOS binaries, so on Linux "latest" comes from the AUR. `ghostty-git`
(source) was tried first and rejected with proof: build 1 died in `zig fetch`
(segfault on the codeberg dep), build 2 fetched all deps then failed with
`package not found` for `zigimg`/`uucode`/`translate_c` — zig 0.17 leaves
dependency *archives* in `zig-global-cache/p/` while the PKGBUILD passes that
dir as `--system` (expects unpacked packages). AUR comments report the same plus
a CachyOS glibc/SFrame zig-linker failure. `ghostty-nightly-bin` repackages the
CI build of ghostty master (2026-10-27, r18451.g68640f3): no toolchain, no
compile.

Repo state:
- `home/modules/pacman/default.nix` — `aurPackages = [ "ghostty-nightly-bin" ]`,
  `aurConflicts = [ ghostty ghostty-shell-integration ghostty-terminfo ]`.
  `pacmanSync` (still `entryBefore installPackages`): repo packages → remove the
  repo trio when present (`pacman -R`, no cascade) → install missing AUR
  packages via `yay` (fallback `paru`), non-blocking `|| warn`.
- No rebuild per switch: activation only runs the helper when
  `pacman -Qq ghostty-nightly-bin` fails, so an installed ghostty is never
  rebuilt. Updates ride a plain `yay -Syu` (date-based pkgver).
- `scripts/pacman-sync.sh` — mirrored AUR block; the repo step no longer
  `exit 0`s before it.
- `README.md` — package-boundary bullet `AUR (prebuilt)`; pacman layout line.

Account state: repo `ghostty` 1.3.1 replaced by `ghostty-nightly-bin`; a running
ghostty keeps the old binary until restarted.

## 2026-10-28 — Paseo daemon: Nix-managed, published through Cloudflare Tunnel

User: "lets install this paseo sh and expose it with cloudflare tunnel" → "how about install it with nix?"

Paseo (coding-agent control plane: daemon + CLI, Apache-2.0) runs on this host
and is reachable at **https://paseo.yohanesgre.com**.

Repo state:
- `flake.nix` — new pinned input `nixpkgs-paseo` (rev `d3b13ad`, 2026-10-24) because
  the main nixpkgs pin has no `paseo`; passes `paseoPkgs` as `extraSpecialArgs`.
- `home/modules/paseo/default.nix` — `home.packages` entry plus the
  `paseo.service` systemd user unit. ExecStart is the store path from
  `paseoPkgs.paseo` (not `~/.bun`). Hardening: `NoNewPrivileges`, `PrivateTmp`,
  `ProtectSystem=full`, `ProtectKernel*`, `RestrictSUIDSGID`, `LockPersonality`,
  `RestrictAddressFamilies`. `ProtectHome` stays off because the agents Paseo
  drives need `$HOME` (repos, credentials, their own configs) — this is a
  package/runtime boundary, not a sandbox.
- `home/common.nix` — imports `./modules/paseo`.
- `home/hosts/desktop.nix` — `paseo-tunnel` unit: `cf tunnels run paseo` with
  `CLOUDFLARE_ACCOUNT_ID=8e10f6d35f35bc539a885f0fa9c7039f`, `Restart=always`.
- `.env.toml.example` — `PASEO_PASSWORD` placeholder only; the real value lives
  in `.env.toml` (gitignored) and `~/.config/paseo/paseo.env` (0600).
- `AGENTS.md` (repo root) — Paseo section (endpoint, auth, version caveat,
  removal) plus a repo-wide `.env.toml` secret rule: never read/print it;
  document new variables in `.env.toml.example` only. `config/opencode/AGENTS.md`
  stays OpenCode-specific.

Account state (not repo state):
- Tunnel `paseo` `7df182c4-9b53-4b03-85d8-922ae5a98f30`, remotely managed
  (`config_src=cloudflare`), ingress `paseo.yohanesgre.com -> http://127.0.0.1:6767`,
  catch-all `http_status:404`.
- DNS: proxied CNAME `paseo.yohanesgre.com -> 7df182c4-….cfargotunnel.com`.

Secrets: `~/.config/paseo/paseo.env` (mode 600), referenced by
`EnvironmentFile`; never in the Nix store. It sets `PASEO_PASSWORD`,
`PASEO_LISTEN=127.0.0.1:6767`, `PASEO_HOSTNAMES=paseo.yohanesgre.com`,
`PASEO_APP_BASE_URL=https://paseo.yohanesgre.com`,
`PASEO_CORS_ORIGINS=https://paseo.yohanesgre.com`. The daemon rejects other
Host headers (verified: `paseo…` 200, `evil.example` 403) and requires
`Authorization: Bearer $PASEO_PASSWORD` on `/api/*` (`/api/status` 401 without,
200 with). `/api/health` is public.

Version caveat: nixpkgs carries **0.12.0**; the App Store app is **0.13.2**.
The app's `isVersionMismatch` only badges the daemon, it does not block the
connection. Bump via `overrideAttrs` (version/src/npmDepsHash) if a feature
needs 0.13.x.

Removal: drop the import + module (and `paseo-tunnel`), `home-manager switch`,
`nix-collect-garbage -d`; delete `~/.paseo/` and `~/.config/paseo/` for state.
The tunnel/DNS side is account state: `cf tunnels delete 7df182c4-…` and delete
the CNAME.

## 2026-10-22 — omp `commandcode-openai` preset: `default` → `gpt-6.1-sol:auto`

User: "for commandcode-openai, use sol 6.1 with auto thinking effort. this is for omp only."

Change (repo): `config/omp/config.yml` — `modelPresets.commandcode-openai.modelRoles.default`
`commandcode/deepseek/deepseek-v4.1-flash:high` → `openai-codex/gpt-6.1-sol:auto`. All other
roles stay as they were (`slow`/`plan` keep `gpt-6.1-sol:medium`/`:high`, the commandcode
open-weight roles are untouched), so the preset still crosses commandcode with one closed
OpenAI model. No opencode-side file changed.

`:auto` is a first-class selector suffix (`off|minimal|low|medium|high|xhigh|max|auto|inherit`,
`omp://models.md`) and resolves per turn, capped by `providers.autoThinkingMaxEffort` (omp
default `xhigh`); the session's level follows the suffix when the preset is switched.

Evidence: `omp config get modelPresets --json` → `commandcode-openai.modelRoles.default` is
`openai-codex/gpt-6.1-sol:auto`; runtime selector check — `omp -p --model
openai-codex/gpt-6.1-sol:auto` ran on `openai-codex/gpt-6.1-sol` and the session recorded the
auto-resolved effort (`low` on a trivial prompt), while a `:max` control recorded `max`, so the
suffix parses and auto resolves dynamically; `bash scripts/validate.sh` 2176 passed, 0 failed.

## 2026-10-22 — every `swe` agent on deepseek-v4.1-flash raised to max reasoning effort

User directive: "for every swe agents that are using dsf 4.1 flash, update it to use max effort."
`deepseek-v4.1-flash` advertises `low,high,max` (`omp models find`), so `#max` is a native
effort, not a custom variant. Scope is the three `swe` agent definitions, not the other
flash-based roles (`researcher`/`general` stay `#high`, `steward`/`vision`/`explore` stay `#low`).

Change (repo):
- `config/opencode/agents/swe.md` — `model: opencode-go/deepseek-v4.1-flash#high` → `#max`.
- `config/omp/agents/swe.md` — added `thinkingLevel: max` (model stays `@task`, i.e.
  `commandcode/deepseek/deepseek-v4.1-flash`, so other `@task` consumers are unaffected).
- `home/modules/opencode/default.nix` — `peerSubagentPins.swe`
  `opencode/deepseek-v4.1-flash-free#high` → `#max`; the triage comment now records the
  override (4 max / 2 high / 3 low).
- `config/opencode/CONFIGURATION.md` — agent pin summary line.
- `config/omp/skills/opencode-peer/SKILL.md` — peer pin table splits `swe` out at `#max`.

Effect: `hm-switch` restarts `opencode-peer-serve` (see `opencodePeerServeReload`), so peer
runs pick up the pin; the user's own opencode harness picks up the agent file on copy/next start.
## 2026-10-22 — `/goal` command center and harness-to-harness communication

- `/goal` separates planning-only, one-plan inline execution and concurrent
  multi-plan supervision. The active session remains the command center;
  each executing plan has one coordinator harness, with native subagents for
  its lanes. Standalone work-plans still uses design-thinking and waves without
  implicit orchestration.
- Added shared ACP v1 runtime with pinned SDK 2.0.1, thin OMP/OpenCode native
  `h2h_control` bindings, exact no-work acknowledgment, explicit work delivery,
  scoped permission review, cancellation and quiescence-gated release.
  Linux lifecycle containment uses transient user-systemd units and cgroups;
  no extra broker, private-RPC fallback or per-lane harness is introduced.
- Explicit coordinator model and effort are selected and confirmed per session
  before acknowledgment. Unsupported or stale settings fail closed; later drift
  blocks work and requires reconciliation. No global model/account changes.
- External registry/ownership/journal state records approval revisions,
  dependencies, resource conflicts, attempts and significant observations.
  Progress distinguishes lifecycle, coordinator-owned plan/lane state and
  freshness. Token activity, a completed turn and child DONE are not goal success.
  Findings reopen the same plan; prior evidence and counters remain preserved.
  Wave/action displays use coordinator-owned `iter`/`next_action` metadata;
  absent actions remain unknown rather than being inferred from checkboxes.
- Managed OMP coordinators omit the external peer helper while retaining native
  Task delegation. This registration boundary is not an OS sandbox.
- Repository Check 7c now installs frozen dependencies without lifecycle scripts,
  typechecks the shared runtime and runs its deterministic regression suite.
  Actual authenticated harness execution is a separately approved smoke.
- Home Manager installs pinned runtime dependencies before host bindings.
  Existing external storage and migration backups are unchanged; no repeat
  status migration or live entrypoint activation is part of this source change.
  Rollback: prevent new launches, reconcile owned coordinators, preserve the
  registry/evidence, then restore affected entrypoints. Reverting files does
  not prove running coordinators stopped.

Verification: all four actual OMP/OpenCode host/coordinator combinations passed
on one frozen shared core, including native lane children and bound reports.
Two-plan execution used distinct linked worktrees and overlapping acknowledged
coordinators. Exact-session manager recovery, interrupted startup, coordinator
crash, permission denial, cancellation and quiescent release were exercised;
history recovery is not live reattachment.

Gates: 112 runtime tests passed (2 optional live-smoke skips), strict typecheck,
89 workflow helper checks, 37-skill conformance (5 warnings), and repository
validation 385 passed / 0 failed / 4 legacy/home-file skips. Dependency activation
passed five isolated HOME cases; this was not live activation. Independent
runtime, registry, workflow and installation reviews approved their scopes.

## 2026-10-22 — Standalone work plans, native orchestration lanes, external tracking

- `work-plans` retains `design-thinking`, dependency-ordered waves, and verification checkpoints. Default execution uses the current session in one worktree; plan-only requests do not start implementation.
- Explicit orchestration uses one harness/coordinator per plan and built-in subagents for lanes. Concurrent plans use separate coordinator instances. Removed pane layout, per-lane harness runners, CLI-only runtime restrictions, and sentinel wait scripts.
- Failed checks and review findings return to planning in the same `plan.md`, preserving completed/merged work, existing PRs, frozen acceptance, and counters. Structured lane-attempt results live in `plan.md`; lane heartbeats stay three lines.
- `plan-root.sh` resolves an external XDG state root keyed by the canonical Git common directory. Linked worktrees share it; checkout-contained paths and repository-root symlink aliases are rejected.
- `plan-event.sh` serializes shared TIMELINE appends. Migration shares that lock, stages and validates a complete store, preserves verified backups, and atomically quarantines originals outside repositories instead of recursively deleting live sources. Conflicts, omitted nonempty roots, unsafe paths, and races fail explicitly.

Verification: resolver 16, validator 22, timeline 5, migration 30, lane verification 9, logging 7 checks passed. Actual external lifecycle and migration CLI smoke passed; two native subagents validated one plan from separate worktrees without changing coordinator tracking. Eight routing scenarios passed. Independent migration and native-workflow reviewers approved after their findings were fixed.

Repository validation: `bash scripts/validate.sh` → 383 passed, 0 failed, 4 skipped; skill validation scanned 37 skills with 5 warnings. Initial worktree plugin checks needed the existing plugin dependency directories linked into the worktree; no dependency versions or test expectations changed.

Live cutover: 11 completed plans / 37 files and 101 timeline entries migrated to the resolver-derived external root; all 11 plans validated through the activated skill entrypoint. The missing designer-model-pin timeline event was explicitly backfilled from its existing report after preserving an original backup. A separate 98-byte POC run log was retained verbatim outside the repo, not converted into a fabricated plan. Original sources remain in external backup/quarantine with recovery manifests.

Activation is temporary and uncommitted: four skill links and two command links point to the verified `omos/work-plans-storage` worktree, with previous link targets backed up. Preserve that worktree until integration; a future home-manager switch may restore managed links. No commit, push, PR, merge, or home-manager switch was performed.

## 2026-10-22 — MCP upkeep: engram v3.0.0 → v3.5.2 (+3 agent tools), jev-mcp 0.14.5, codegraph already current

Asked whether codegraph, jev-mcp or engram had upstream updates.

Findings:
- **codegraph** 1.6.2 installed = npm `@colbymchenry/codegraph` latest and GitHub release `v1.6.2` (2026-10-03). No change.
- **jev-mcp** `@jkudish/jev-mcp` 0.14.3 → 0.14.5. Both releases are dependency-only (0.14.4: TypeSafe SDK 0.7.0; 0.14.5: Hono 4.13.13, "no tool behavior changes"). Tool surface unchanged at 12; the dotfiles install already tracks `@latest`, so no repo change.
- **engram** 3.0.0 → 3.5.2 (2026-10-21). The agent MCP profile grows 19 → 22 tools, adding `mem_consolidate`, `mem_judge_many`, `mem_session_finalize`; all 19 previous names remain. Upstream highlights since 3.0.0: atomic consolidation with plan/confirm + ownership checks, compact search, paginated observation history, explicit prompt sharing, local project aliases, session-owned Pi lifecycle, bundled-store upgrade recovery. The OpenCode adapter keeps the same `ENGRAM_BIN`/`ENGRAM_URL`/`ENGRAM_PORT` (default 7437) contract; the v3.0.0→v3.5.2 diff is the Memory Protocol prompt text, V2 foreign-location ownership filtering, global-authority revocation, and `windowsHide`.

Change (live): backed up the store first (`sqlite3 .backup` → `~/.engram/backups/engram-pre-3.5.2-20261022.db`, 11 MB, 746 observations / 279 sessions / 634 prompts verified in the copy), then stopped `engram-serve`, installed the checksum-verified tarball to `~/.local/bin/engram`, and started the unit. jev-mcp updated in place with `bun install -g --trust @jkudish/jev-mcp@latest`. The live OpenCode plugin was refreshed with the same cmp-guarded copy the activation performs (it loads on the next OpenCode start).

Change (repo):
- `home/modules/upstream/default.nix` — engram pin `v3.0.0` → `v3.5.2` (`engram_3.5.2_linux_amd64.tar.gz`); comment now states the vendored adapter and binary are bumped together.
- `config/opencode/plugins/engram.ts` — re-vendored byte-for-byte from upstream tag `v3.5.2` (1335 lines, was 1218).
- `home/modules/opencode/default.nix` — vendored-plugin comment updated to v3.5.2.
- `config/opencode/CONFIGURATION.md` — server table (codegraph v1.6.0 → v1.6.2, engram v3.5.2 / 22 tools), engram history paragraph, engram plugin bullet (tag, line count, tool count, tarball), and the config-key paragraph.

Evidence: release `checksums.txt` SHA256 `106a43ca8f43a27c2c260a6787151c3be6d91c5ed3d5e454e6140527adf92e01` matched the downloaded tarball; `engram --version` 3.5.2; `/health` reports `version: 3.5.2` with the same `instance_id` and the unit active; `engram stats --all` unchanged at 746/279/634; a live stdio handshake of `engram mcp --tools=agent` lists 22 tools including the three new names; `engram search` returns real memories; `engram doctor` keeps the pre-existing `session_project_directory_mismatch` warning (6 findings, data-level). jev-mcp wrapper handshake lists the same 12 `jev_*` tools at 0.14.5. `bash scripts/validate.sh` → 1464 passed, 0 failed, 4 skipped; `nix build '.#homeConfigurations."yohanes@desktop".activationPackage'` rc 0. No commit, no switch (live binary/plugin updated directly).

## 2026-10-16 — Luvus `opencode.pulse` module unlinked; dotfiles activation kept but gated off

User asked to disable the Luvus module for OpenCode, then narrowed the ask: unlink it, but keep the code ("don't remove entirely").

Change (live): `luvus module run opencode.pulse stop` → `{"type":"module_command","log_id":13}`; the detached `bun ~/projects/luvus-opencode-pulse/src/watcher.ts` process is gone (`pgrep -af luvus-opencode-pulse` empty). Then `luvus module unlink opencode.pulse` → `{"type":"ok"}`: `luvus module list` → `"modules": []` and `luvus module info opencode.pulse` → `module_error: "no module opencode.pulse"`. Nothing was deleted — the module repo, `~/.luvus/modules/config/opencode.pulse/settings.json` and `~/.luvus/modules/state/opencode.pulse/*` (settings, sequence, monitor, `opencode-pulse.watcher.log`) all remain, and `~/.luvus/modules.json` is `{"modules": []}`.

Change (repo): `home/modules/luvus/default.nix` gains a file-local `enableOpencodePulseModule = false` and the `luvusOpencodePulseModule` activation is wrapped in `lib.mkIf` — code intact, never runs, and no switch re-links the module. `config/opencode/CONFIGURATION.md`: the 2026-09-26 pulse section becomes a short current-state "unlinked" block (what it did, where it lives, how to re-enable); its status-model/limits prose is now owned by the module repo's README (`## Status model`, `## Known limits`) instead of being duplicated here. The `attention.sound` rationale bullet notes the unlink.

Effect: OpenCode panes go back to Luvus's native detection plus the stock `luvus-v2` ownership integration — the authoritative `agent.report` publishes, the per-child/headless `pulse` dock rows and the module-provided AGENTS titles are gone. `cli.json` (`attention.sound: true`, `plugins: ["./luvus-v2"]`) is unchanged.

Evidence: `nix build '.#homeConfigurations."yohanes@desktop".activationPackage'` rc 0; the built activation script carries the `luvusShell` and `luvusWiring` entries and **no** `opencode.pulse` / `luvusOpencodePulseModule` string — `mkIf false` drops the attribute entirely rather than emitting an empty activation entry. `nix-instantiate --parse home/modules/luvus/default.nix` and `nix fmt -- --check flake.nix home/` clean. `deadnix` is not installed on this box (check skipped; the new `let` binding is used).

## 2026-10-16 — omp: `opencode_peer` extension — OpenCode free models by agent-to-agent delegation

User wanted OpenCode's free models (`opencode/glm-5.3-flash-free`, `opencode/deepseek-v4.1-flash-free`) usable from omp (first as "a plugin or extension"), then redirected the shape twice: "just make it agent to agent communication" and "i think opencode run is better". Final design: an omp extension that hands a prompt to a real OpenCode agent via `opencode run` and returns its reply, with per-peer conversation continuity.

Findings (opencode v2.0.30, all measured live):
- **The free-tier gate keys on the OpenCode-minted session, not on any request header.** `POST https://opencode.ai/inference/openai/v1/chat/completions` with the stored `OPENCODE_API_KEY` → `403 FreeTierError: OpenCode's free tier can only be used from within OpenCode` (confirms and closes the 2026-10-11 survey — that entry's "not a known unlock" stands for headers). The local server's **stateless** `POST /api/experimental/generate` → `503 ServiceUnavailableError` for these models *even on the live background service*, so it cannot back a provider. A **session-bound** `POST /api/session/{id}/generate` does work (`{"data":{"text":"PONG"}}`) but is text-only (prompt in, text out — no tool calls, no system prompt): a chat model, not a coding one.
- **`opencode run` is the working transport and pins the model with `-m`**: `opencode run -m opencode/glm-5.3-flash-free "Reply with exactly: PONG"` → `PONG` (47 s cold; `deepseek-v4.1-flash-free` ~3–5 s warm).
- **Continuity requires the minted id.** `opencode run` mints `ses_…` on turn 1 and `-s <that id>` continues the conversation (proved: `BANANA` written turn 1, recalled turn 2). A **caller-supplied id is rejected by the same gate** — `-s ses_peer_test_glm01` → `403 FreeTierError` — so the extension always reads the id back out of the stream and never invents one.
- **`--format json` is NDJSON and the exit code is not a failure signal**: `step_start` / `text` (`part.text`) / `tool_use` (`part.tool`) / `step_finish` / `error` (`error.message`), with `rc 0` even when the provider call failed (the `403` arrived as an `error` event). The extension parses the stream instead of trusting `rc`.
- **Both free models report a 200,000-token context and 32,000 max output at $0** — `GET /api/model` on the live server: `limit.context 200000`, `limit.output 32000`, `cost 0` (input/output/cache); variants `low`/`high`/`max` = reasoning effort; `glm-5.3-flash-free` also accepts video/pdf input where `deepseek-v4.1-flash-free` takes text/image. The 200k window covers the **whole peer session** (history + tool output + prompt), so the extension additionally caps a single `prompt` at 120,000 characters.
- **A peer's reach is the whole OpenCode config, not just `cwd`.** "Remember the code word MANGO" made the peer call `execute` (OpenCode's JS sandbox) → `tools.engram.mem_save({...})` → `mem_judge`, writing observations **#759/#760 into the real engram store** as a side effect of a throwaway prompt (both hard-deleted afterwards; `engram conflicts list` is back to 0). Tool names seen: `shell` (direct command) and `execute` (sandbox).
- **Local server HTTP API auth is Basic `opencode:<password>`** (`~/.config/opencode/service.json` `.password`, or `OPENCODE_PASSWORD`) — captured by pointing the CLI at a listener I controlled; it is *not* `Bearer <password>`. Unused by the final design, recorded for future HTTP work.
- **The runtime config API cannot set agent models**: `PATCH /api/experimental/config` (`Config.Patch`) accepts only `shell`. The runtime lever is `OPENCODE_CONFIG_CONTENT`, and it **merges** over the on-disk config rather than replacing it — verified on a throwaway server (systemd transient unit, port 4602) with `{"agents":{"explore":{"model":"opencode/glm-5.3-flash-free"}}}`: `explore` resolved to `glm-5.3-flash-free` while the other agents kept their file pins and every MCP server stayed connected. Variant suffixes are accepted (`-m …deepseek-v4.1-flash-free#low` → `LOW-OK`).
- **…but the variable only lands where the config is LOADED.** Set on the *client* (`opencode run`) it is silently ignored, because agent definitions resolve in the server that owns the config — against the shared background service the spawned child kept the FILE pin (`muse-spark-1.3-contributor`), while the identical spawn under `--standalone` took the override (`glm-5.3-flash-free`), read back from the child session's model.
- **Two traps on the way to a peer-scoped server.** (1) Passing the JSON through a systemd unit's `Environment=` silently corrupts it: systemd strips the double quotes, so the process received `{agents:{explore:{model:…}}}` — invalid JSON that opencode ignores, and the service kept the file pins. The fix is `OPENCODE_CONFIG=<path>` with the JSON in a file; `OPENCODE_CONFIG` merges like `CONTENT` (verified on a throwaway server: `explore` took the override while the other agents and all 8 MCP servers stayed intact). (2) A changed unit file does not reach the running process — the switch wrote the new unit and stopped/started it, yet the service still had the old environment until an explicit `daemon-reload` + restart, so the module now does that itself.

Luvus route explored and dropped (the user's first suggestion): `luvus agent start … --kind opencode` + `agent send --wait --until idle` is the natural agent-to-agent path, but the only launcher that can pin a model — `opencode mini -m …` — is **not detected** by Luvus (`agent explain` → `authority: process_tree`, `state_evidence.source: no_positive_state_evidence`), so `agent send` refuses with `agent_not_ready` (only raw `pane send` + Enter would work). The full TUI *is* detected but cannot pin a model: `OPENCODE_CONFIG_CONTENT='{"model":"opencode/deepseek-v4.1-flash-free"}'` did not take — the peer came up `Build auto · GLM-5.3 OpenCode Go · max`. Hence the direct-subprocess design.

Change (repo):
- `config/omp/extensions/opencode-peer.ts` (new): registers the `opencode_peer` tool — `prompt`, plus `peer` (conversation lane; module-state `ses_…` per name, shared across subagent sessions), `model` (`glm` | `dsf`, default `glm`), `agent` (default `build`), `cwd`, `new`, `timeout_ms` (default 600 s), `switch_auth`. Returns the peer's text and appends `[peer used: …]` when the peer called tools. Three further behaviours:
  - **Free-limit recovery**: a limit-shaped failure (`QuotaExceeded` / `RateLimitError` / 429 — deliberately not the FreeTierError gate text, which no account switch can clear) rotates the integration's stored account with `opencode auth switch <integration> <credential>` and retries the same prompt in place, forward-only and bounded by the credential count, reporting each switch in the result.
  - **Lane serialization**: calls sharing a `peer` are chained, so two concurrent calls cannot drive one OpenCode session at once; different lanes never block each other.
  - **Subagent pins through a peer-scoped server**: `peerSubagentPins` in `home/modules/opencode/default.nix` pins every subagent-capable agent to a free model with a per-role reasoning effort — `architect`/`reviewer`/`designer` `glm-5.3-flash-free#max`, `swe`/`researcher`/`general` `deepseek-v4.1-flash-free#high`, `steward`/`vision`/`explore` `deepseek-v4.1-flash-free#low`. The `opencode-peer-serve` systemd unit serves them on 127.0.0.1:49375, reading `~/.config/opencode/peer-config.json` through `OPENCODE_CONFIG`, and every peer run is aimed there with `--server` + the unit's loopback password. The user's own harness and Luvus panes keep using the shared service and therefore their `opencode-go/*` pins. So peer runs need neither `--standalone` (+5.5 s per call) nor a client-side env: agent definitions resolve in the server that *loads* the config.
- `config/omp/skills/opencode-peer/SKILL.md` (new): the **omp-only** delegation playbook — when to delegate and when not, the tool contract, the 200k/32k/$0 limits, lane semantics, the side-effect warning, and failure modes. It installs into omp's own agent dir (`~/.omp/agent/skills/`) only, so opencode/codex are not offered it.
- `home/modules/omp/default.nix` — `ompSyncConfig` also copies `config/omp/extensions/*.ts` and `config/omp/skills/<name>/SKILL.md` (cmp-guarded, per-file, **no pruning**: those dirs also hold `luvus.ts` and `skills/luvus`, owned by `luvus integration install omp` / `luvus skill enable`), and the header comment now lists both.
- `home/modules/opencode/default.nix` — the peer-scoped service: `peerSubagentPins`, the generated `~/.config/opencode/peer-config.json`, the `opencode-peer-serve` systemd unit (port 49375, loopback password, `Restart=on-failure`), and an activation that reloads + restarts the unit after a switch so a pin edit actually reaches the running server.

Evidence: `omp -p --auto-approve -e config/omp/extensions/opencode-peer.ts "Call opencode_peer … prompt='Reply with exactly: PEER-OK' model='dsf'"` → `PEER-OK`; two calls in one session (`peer='smoke'`) → `OK` then `MANGO`; `opencode run --agent plan` + free model → `PONG`; after the switch, the same smoke **through the installed path** (`~/.omp/agent/extensions/opencode-peer.ts`, byte-identical to the repo, `luvus.ts` intact) → `PEER-OK`; a bogus alias returns the `Unknown model` error instead of spawning a peer; `nix fmt -- --check flake.nix home/` rc 0; `bash scripts/check-secrets.sh` PASS; `bash scripts/validate.sh` 1464 passed / 0 failed / 4 skipped (1468); `bash scripts/hm-switch.sh` rc 0 (`omp: synced extensions/opencode-peer.ts`, `omp: synced skills/opencode-peer/SKILL.md`).
- **Free-limit recovery proven deterministically**: a throwaway PATH shim made `opencode run` emit a `429` while delegating `auth list`/`auth switch` to the real binary; the tool detected it, rotated `"OpenCode Console 2" → "OpenCode Console"`, retried after each switch, stopped bounded, and reported `[auth switched to … after a limit error, and it still failed]`. The real account change was then restored (`opencode auth switch opencode "OpenCode Console 2"` → active confirmed back).
- **Peer-scoped pins proven end-to-end**: `opencode-peer-serve` active on 127.0.0.1:49375; `GET /api/agent` there returned **9/9** agents on the triaged free pins with the correct provider, model *and* variant — asserted only once the list had populated and `seen == 9` (see the false-pass note) — while 49374 still reported the `opencode-go/*` file pins. Supporting: `-m …#low` → `LOW-OK` (effort suffixes accepted); env→agent-model merge proven on throwaway servers 4602/4603/4604 (the override applied, the other agents and all 8 MCP servers stayed intact). Triage: first pass 9 items / 7 auto / 2 review, effort pass 8 auto / 1 review, 0 invalid.
- **Skill discovery proven**: `omp -p` reading `skill://opencode-peer/SKILL.md` returned the limits table (200,000 / 32,000 for both free models), so the skill is discovered in omp's own agent dir.
- **Service-wide pins tried, then reverted (live, user-approved both ways)**: restarting the shared service with the same `OPENCODE_CONFIG_CONTENT` (`opencode service restart`; pid 3292415 → 3866753, port unchanged) put **all nine agents** on the triaged free pins — `GET /api/agent` showed the right provider, model *and* variant — and a **non-standalone** run that spawned an `explore` subagent produced a child on `opencode/deepseek-v4.1-flash-free#low`, with no private server and no per-call cost. But the user's own opencode harness is a *client of that same service*, so this repinned its subagents too: the leak the user identified when declining a global env export. Reverted by restarting the service without the variable (pid 4029102; agents back on their `opencode-go/*` file pins, verified: `explore` `muse-spark-1.3-contributor`, `architect` `deepseek-v4.1-flash#max`). Conclusion: free subagent pins belong to a peer-scoped server — a dedicated pinned service or `standalone: true` — never to the shared service.
- A check of this kind reported a **false pass twice**: it compared only agents present in the expected map, so an empty agent list — which these servers return for the first seconds after boot — printed nothing and "matched" (once as `9/9 match: True` against a freshly restarted service, once as `0/9 match: True` against the peer service). Every pin assertion must now see the list populated and `seen == 9` before it can pass.

Notes / gotchas:
- **A peer turn is not side-effect free** and its reach exceeds `cwd`: the peer runs under OpenCode's own envelope (`config/opencode/opencode.jsonc` sets a global `permission: allow`), not omp's approval gate, and it inherits every configured MCP. The default agent is now **`build`** — write-capable, so a peer turn can edit files in `cwd`; pass `agent: "plan"` to restrict it to non-edit tools. Shell and engram-memory writes are possible either way, which is why the result footer names the tools used.
- Peer sessions live in module state, so they survive the turn but not the process; pass `new: true` to reset a lane. Free-tier limits are enforced upstream by OpenCode, not here — a `403`/`429` surfaces as the tool's error text.
- The switch also reported `omp: synced config.yml` (live had drifted from the repo again); per the module, runtime-only omp keys are not tracked and are dropped by the sync.
- **The subagent pins are deliberately NOT in `config/opencode/agents/*.md`.** Editing those files was tried first and reverted on user instruction; the pins live in `peerSubagentPins` inside `home/modules/opencode/default.nix` and are served only by the peer-scoped service. The repo's `opencode-go/*` agent pins therefore stay authoritative for the user's own opencode sessions and Luvus panes, and only peer-spawned subagents ride the free tier. All pins are static — no jev (or any other judgment call) runs at runtime.

## 2026-10-16 — omp: `commandcode-openai` preset (open-weight commandcode + one OpenAI GPT for plan/review)

User wanted a preset crossing commandcode (their open-weight gateway) with an OpenAI GPT, using `gpt-6.1-sol` for plan and review; then asked for `slow` → `deepseek-v4.1-flash:max` and `vision` → `mimo-v2.6-flash` in the commandcode role map.

Findings:
- **`commandcode` is the open-weight gateway** — 92 rows: deepseek(6), z-ai+zai-org GLM(7), xiaomi MiMo(5), Qwen(11), moonshotai Kimi(5), MiniMaxAI(3), meta(7), mistral, meituan, stepfun, tencent, nvidia, inclusionai, poolside, sakana, stealth — plus closed rows (claude 11, gpt 11, google 7).
- **commandcode's own `gpt-6.1-sol` row is degraded**: `api: openai-completions`, `reasoning: false`, no thinking efforts, cost 0. The pay-per-token **`openai` provider has no credential here** (no `OPENAI_API_KEY`, no auth entry); `openai-codex` is the only reachable OpenAI route, and its `gpt-6.1-sol` is the real reasoning model (efforts low→max, 500K ctx, $2/$10).
- **`reviewer.md` pins `model: "@plan"`**, so "plan and review" is one knob.
- `commandcode/xiaomi/mimo-v2.6-flash` sends image input (vision-capable) but advertises **no thinking efforts** — the vision selector must carry no `:level`; `commandcode/deepseek/deepseek-v4.1-flash` advertises low/high/max, so `:max` is valid.

Change (repo): `config/omp/config.yml` gains `modelPresets.commandcode-openai` — commandcode open-weight roles with `plan: openai-codex/gpt-6.1-sol:high` and `slow: openai-codex/gpt-6.1-sol:medium` — while both `modelPresets.commandcode` and `commandcode-openai` move `vision` → `commandcode/xiaomi/mimo-v2.6-flash`, and `commandcode` moves `slow` → `commandcode/deepseek/deepseek-v4.1-flash:max`.

The **active** top-level `modelRoles` is set to the preset's roles, so `commandcode-openai` *is* the live setup — storing a preset does not change the active map, and the omp activation copies the repo file over the live one, so a live-only switch would be reverted on the next `hm-switch`. `slow`/`plan`/`vision` now resolve to `openai-codex/gpt-6.1-sol:medium` / `openai-codex/gpt-6.1-sol:high` / `commandcode/xiaomi/mimo-v2.6-flash`.

Evidence: `omp config get modelPresets --json` lists all four presets with the new roles; runtime `/modelpreset list` over `omp --mode rpc` returned `commandcode, commandcode-openai, openai-codex, opencode-go` (`agentInvoked: false`); `omp models find` resolved all three selectors (`commandcode/deepseek/deepseek-v4.1-flash` ×2, `openai-codex/gpt-6.1-sol` ×1, `commandcode/xiaomi/mimo-v2.6-flash` ×1); `omp config get modelRoles --json` on the live copy shows the activated `slow`/`plan`/`vision`; repo and live `config.yml` are byte-identical.

Note: the repo top-level `modelRoles` had drifted from the live one (a terminal preset switch rewrote the global roles, and the repo still carried `plan: commandcode/zai-org/GLM-5.3:high`). That drift is now resolved — the top-level equals `modelPresets.commandcode-openai` in repo and live — so `hm-switch` is a no-op for omp. `defaultThinkingLevel` stays `auto`; omp-owned runtime keys (`dev.autoqaConsent`, `codexResets`) are not tracked in the repo, so a sync drops them.

## 2026-10-12 — Luvus Web published through a Cloudflare Tunnel (`cf tunnels`) behind Access email OTP

User asked for the Luvus browser client reachable from the public internet, and to research Cloudflare's newer "publish an app from the machine" flow.

Findings:
- **`cf` (Cloudflare CLI `1.0.0-beta.14`, already installed) owns Tunnels end-to-end — no `cloudflared` package exists on this box.** `cf tunnels quick-start <url>` publishes a local URL under an ephemeral `trycloudflare.com` hostname (with `--allowed-mail` adding a built-in Access email gate); `cf tunnels create|config update|token|run|login` manage named tunnels whose ingress lives in the API (docs call the route a "Published applications" entry). `cf tunnels run <name>` downloads and drives its **own** cloudflared — here `~/.config/.wrangler/cloudflared/2026.10.0/cloudflared`, reused from Wrangler's cache — so the connector needs no nix package and no local config file.
- **`luvus web` is deliberately loopback-only** and answers only its loopback address plus the hosts given via `--public-url`/`--origin` (DNS-rebinding guard). The transport provider owns reachability/TLS; Luvus keeps pairing, browser tickets and origin checks. So a tunnel is *the* supported way to publish it — never a raw port forward.
- **Two Cloudflare accounts** are reachable from this login, so every account-scoped `cf` call (and the tunnel unit) needs `CLOUDFLARE_ACCOUNT_ID`.
- **One-time PIN is no longer automatic** in current Zero Trust orgs (the Cloudflare IdP replaced it): an Access app created with `allowed_idps: []` rendered only the two Google IdPs. Creating a `onetimepin` IdP and pinning `allowed_idps` to it produced the email-code login page.

Change (repo): `home/hosts/desktop.nix` gains three desktop-only systemd user units plus a header comment recording the whole chain and its ids.
- `luvus-server` — `Type=oneshot` + `RemainAfterExit` + `KillMode=process`, `ExecStart=%h/.local/bin/luvus server start`. Deliberate: the unit guarantees a server after boot, but can never SIGTERM the daemonised server's panes, and `luvus server start` is a verified no-op while one runs.
- `luvus-web` — `luvus web --control --no-open --port 4174 --public-url https://luvus.yohanesgre.com --origin https://luvus.yohanesgre.com`, `Requires=luvus-server`, `Restart=on-failure`.
- `luvus-tunnel` — `%h/.bun/bin/cf tunnels run luvus` with `CLOUDFLARE_ACCOUNT_ID`, `Restart=always`.
- `scripts/luvus-pair.sh` — mints or re-reads a pairing link without a TTY: the default restarts the unit and reads the link the **new** bridge logged (`_PID`-filtered, so a stale line can never be handed out), `--current` re-reads the current bridge's link inside its 300s window without revoking paired browsers, `--unit`/`--host` retarget it for another bridge, `--no-clip` skips the clipboard. stdout is the link alone, so `link=$(bash scripts/luvus-pair.sh)` works; status and warnings go to stderr.

Cloudflare-side state is API state (not repo state) and was created with `cf` (authenticated login; `CLOUDFLARE_ACCOUNT_ID=8e10f6d35f35bc539a885f0fa9c7039f`):

```bash
cf tunnels create --name luvus --config-source cloudflare
cf tunnels config update 93f311c4-c6b6-4413-8aad-36e638016684 \
  --body '{"config":{"ingress":[{"hostname":"luvus.yohanesgre.com","service":"http://127.0.0.1:4174"},{"service":"http_status:404"}]}}'
cf dns records create -z yohanesgre.com \
  --body '{"type":"CNAME","name":"luvus.yohanesgre.com","content":"93f311c4-c6b6-4413-8aad-36e638016684.cfargotunnel.com","proxied":true,"ttl":1}'
cf zero-trust identity-providers create --body '{"name":"One-time PIN login","type":"onetimepin","config":{}}'
cf zero-trust access applications create --body '{"name":"Luvus Web","domain":"luvus.yohanesgre.com","type":"self_hosted","session_duration":"24h","allowed_idps":["<onetimepin IdP id>"],"policies":[{"name":"Owner email OTP","decision":"allow","include":[{"email":{"email":"<owner address>"}}]}]}'
```

Ids in play: tunnel `93f311c4-c6b6-4413-8aad-36e638016684`; Access app `53e9f60a-c0aa-4397-8475-5d566f61d269` (`aud ea11815a11f8432b4bfdcff34058b03924394cb6da9811516e2273d34beae724`), policy `cc986dcd-8315-418a-9806-c44f35db8c00`, One-time PIN IdP `f4bb74d7-0440-4ffc-a807-919500616792`; Zero Trust team `yohanesgre.cloudflareaccess.com`. The tunnel token is a credential and is deliberately stored nowhere in the repo — `cf tunnels run` fetches it through the authenticated login.

Verification (live, 2026-10-12):
- `systemctl --user is-active/is-enabled` → `luvus-server`, `luvus-web`, `luvus-tunnel` all active+enabled; `systemctl --user restart luvus-web` and `restart luvus-tunnel` both return to a serving state.
- Loopback: `curl -H 'Host: luvus.yohanesgre.com' http://127.0.0.1:4174/` → 200 `<title>Luvus Web`; `Host: evil.example.com` → 403 with the bridge's own "does not answer to this host name" body.
- Public: `curl https://luvus.yohanesgre.com/` → 302 to `yohanesgre.cloudflareaccess.com/cdn-cgi/access/login/luvus.yohanesgre.com`; the login page offers `Send login code` + email input and no Google button (Google IdPs still exist on the account, they are simply not allowed for this app).
- Tunnel→origin leg proven with a temporary second ingress hostname (`luvus-check.yohanesgre.com`, DNS record + ingress rule deleted afterwards): it returned **Luvus's own 403 host-guard body**, i.e. edge → tunnel → cloudflared → `127.0.0.1:4174` reached the bridge (a 502/timeout would have been the failure signature).
- `cf tunnels connections list --tunnel-id …` shows only the systemd connector after the throwaway connector was stopped, with `status: healthy` per connection.
- `nix flake check --no-build` rc 0, `nix fmt -- --check flake.nix home/` clean, `deadnix -L --fail` clean.
- `scripts/luvus-pair.sh` exercised against a throwaway transient bridge (`systemd-run --user --unit=luvus-pair-test --collect … --port 4176`, stopped and collected afterwards): `--current` → that bridge's link; mint → restart plus a **different** fresh link; unknown unit → rc 2 with a clear message; `--current` against the real bridge whose link was already older than 300s → rc 1 with the actionable hint. The mint path was deliberately not run against the live unit (it would revoke the user's pairing); the real unit/host defaults were covered by that rc-1 run and by a manual read of the live journal. Production untouched afterwards: same `MainPID` (926772), `NRestarts=0`, loopback 200, public 302.

Notes / gotchas:
- **Pairing is per bridge process.** Every `luvus-web` restart (boot, hm-switch, crash) invalidates paired browsers, and the bridge only prints a link when it *starts* — under systemd there is no terminal to press Enter in, and no CLI or UHP method can mint one (checked: `luvus help all`, `luvus uhp capabilities`). Use `bash scripts/luvus-pair.sh` (restart + read the new bridge's link); `--current` re-reads the current link without revoking when it is still inside its 300s window. Raw equivalent: `journalctl --user -u luvus-web.service -n 6 | grep -o 'https://luvus\.yohanesgre\.com/#pair=[A-Za-z0-9_-]*'` (one tab, 5-minute window). After pairing, more links can be minted from the web UI's **Devices** panel without any restart.
- `--control` means a paired browser types into real PTYs; the Access email-OTP gate (owner address only, 24h session) is what keeps that off the public internet. Origin-side `config.originRequest.access.*` enforcement is intentionally not set — edge Access is the documented gate for a published application, and the loopback bridge is unreachable by any other path.
- A temporary Access **service token** test (`TEMP verify` policy, token deleted afterwards) never authenticated at the edge (`service_token_status:false` even after the rule persisted and other config propagated). Root cause not investigated; not needed, because the routing proof above used the temporary hostname instead. Do not re-derive this as "service tokens are broken" without a fresh test.
- `cf tunnels run` depends on this login's OAuth refresh staying valid. If the tunnel ever fails to come up at boot, `journalctl --user -u luvus-tunnel.service` shows the reason and `cf auth login` restores it.

## 2026-10-11 — omp: commandcode free-tier max_tokens cap + free-model gate survey

User wanted omp to reach free models on opencode and commandcode (proposed a localhost proxy rewriting `x-opencode-session`). Surveyed the real gates before building anything.

Findings:
- **`opencode-go` free tier already works from omp** — `opencode-go/longcat-2.5-preview-free` → `OK` with no changes. (`space-bunny-free` → `400 Model is unavailable`, model-specific.)
- **`opencode-zen/*-free` → `403 FreeTierError: OpenCode's free tier can only be used from within OpenCode`.** Key-independent (the same API key works from the opencode client), and NOT cleared by any client header tried: `x-opencode-session`, `x-opencode-session-id`, `x-opencode-client` ∈ {tui, cli, opencode-cli, desktop, server, app}, `X-Session-Id`, `x-session-affinity`, `User-Agent` ∈ {opencode/cli, opencode/2.0.26, opencode/2.0.26 (cli)}, `x-opencode-project`. ⇒ the proposed header-rewriting proxy is **not a known unlock**; not built. (MITM capture attempt failed too — Bun ignores `HTTPS_PROXY`.)
- **`commandcode` free is not gated** — the failure was body shape: `400 INVALID_REQUEST_BODY: max_tokens (64000) must be between 0 and 32768`.

Change:
- `config/omp/models.yml` (restored — `gmi-cloud` retirement had deleted it) caps `maxTokens: 32768` on the four commandcode `:free` rows via `providers.commandcode.modelOverrides`.
- `home/modules/omp/default.nix` — re-adds `models.yml` to the managed `files` list, drops the stale-delete block, header comment updated.

Verified live (`omp -p --no-tools`): `commandcode/inclusionai/ling-3.1-flash:free` `OK`, `commandcode/poolside/laguna-s-2.1-free` `OK`, `commandcode/stealth/glyph-cluster:free` `OK`; `commandcode/inclusionai/ling-3.0-flash-sante:free` → `404 This model is unavailable for free` (paid-only upstream now; the override is harmless).

Evidence: `bash scripts/validate.sh` rc 0 (1462 passed, 0 failed, 4 skipped); `bash scripts/check-secrets.sh` PASS; `bash scripts/hm-switch.sh` rc 0 (`omp: synced models.yml`); live `~/.omp/agent/models.yml` present.

## 2026-10-11 — browser-use MCP removed (user request: kept breaking)

User: the browser-use MCP keeps breaking; delete it — another alternative will be chosen later. Removed end-to-end (config + nix + live artifacts).

- `config/opencode/opencode.jsonc` — `browser-use` MCP entry + comment removed.
- `config/opencode/browser-use-llm-proxy.py` — deleted (existed only to inject `x-opencode-session` for browser-use's LLM client).
- `home/modules/opencode/default.nix` — dropped the `browser-use-mcp` wrapper (`uvx --from 'browser-use[cli]==0.13.10'`), the `xdg.configFile."opencode/browser-use-llm-proxy.py"` link, and the `browser-use-llm-proxy` systemd user service.
- `home/modules/env/default.nix` — dropped the `writeBrowserUseKey` activation (wrote `~/.config/browser-use/key` from `.env.toml`).
- `home/modules/browser-use/default.nix` — module deleted; `home/common.nix` import removed. This also removes the Chrome desktop `--remote-debugging-port=9223` launcher override and the `~/.config/browseruse/config.json` copy (both existed only for browser-use's CDP attach). `agent-browser` runs its own Chromium and is unaffected.
- `home/modules/codex/default.nix` — no longer registers `browser-use`; adds an idempotent `codex mcp remove browser-use` for a stale entry.
- `.env.toml` / `.env.toml.example` — `OPENCODE_BROWSER_USE_API_KEY` removed.
- `config/opencode/CONFIGURATION.md` — stack MCP count 8→7, MCP table 9→8 and row removed, gotcha bullet, json block, enabled-MCP sentence, browser-use routing/attachment sections, key-provisioning paragraph, and the removal log updated.
- Live cleanup after switch: `browser-use-llm-proxy` unit stopped/removed, `~/.config/browseruse` + `~/.config/browser-use` removed, Chrome desktop overrides removed (+ `update-desktop-database`), `browser-use-mcp` wrapper gone.

Evidence: `bash scripts/validate.sh` rc 0 (1462 passed, 0 failed, 4 skipped); `bash scripts/hm-switch.sh` rc 0 (`Stopping units: browser-use-llm-proxy.service`); live — `systemctl --user is-enabled browser-use-llm-proxy` → not-found, unit file absent, `~/.config/opencode/browser-use-llm-proxy.py` absent, `command -v browser-use-mcp` empty, `codex mcp get browser-use` → "No MCP server named 'browser-use' found", grep browser-use in live `~/.config/opencode/opencode.jsonc` = 0, port 49381 free.

## 2026-10-11 — designer: model pin → `opencode-go/mimo-v2.6-pro` (design judgment split from implementation)

`config/opencode/agents/designer.md` and `swe.md` both pinned `opencode-go/deepseek-v4.1-flash#high`, so the design specialist and the implementer were the same model. The revamped Lexa frontend workflow splits judgment (design) from transcription (implementation) and needs a distinct design model; the owner named MiMo Pro V2.6, and `opencode models` confirms `opencode-go/mimo-v2.6-pro` exists.

No `#effort` suffix: `opencode.jsonc` declares custom variants only for `mimo-v2.6-flash` and `mimo-v2.5`, so a suffix on `mimo-v2.6-pro` is unverified.

- `config/opencode/agents/designer.md` — `model: opencode-go/deepseek-v4.1-flash#high` → `model: opencode-go/mimo-v2.6-pro`; the designer-skill prompt bullet gains one sentence: a project may declare its own frontend workflow skill (Lexa declares `.agents/skills/frontend-workflow/`); when present it is that project's operating procedure and it comes first.
- `config/opencode/CONFIGURATION.md` — current-state model-pin summary line split so it no longer contradicts the pin: `swe` = `opencode-go/deepseek-v4.1-flash#high`; `designer` = `opencode-go/mimo-v2.6-pro` (2026-10-11 — design judgment split from implementation for the Lexa frontend workflow).

No other agent pin touched (`architect`/`reviewer`/`researcher`/`steward`/`vision` unchanged).

Evidence: `bash scripts/validate.sh` rc 0 (1463 passed, 0 failed, 4 skipped); `bash scripts/check-secrets.sh` PASS; `nix flake check --no-build` rc 0 (`all checks passed!`); `bash scripts/hm-switch.sh` rc 0; live — `grep -n "model:" ~/.config/opencode/agents/designer.md` → `4:model: opencode-go/mimo-v2.6-pro`, `readlink -f ~/.config/opencode/agents/designer.md` → `/nix/store/bg5dxn1j0pgz6dm1ldk96xmdq1ys2icf-hm_agents/designer.md` (every other `*-hm_agents/designer.md` in the store still holds the old pin).

## 2026-10-11 — jev: standardize on @jkudish/jev-mcp (12 tools) across opencode + codex + omp

User flagged that omp's jev differed from opencode's, then asked to align them, retire gmi-cloud, add engram to omp, and rewrite the omp model roles with jev. Root cause: the **unscoped npm name `jev-mcp` is a different project** (`rashedInt32/jev-mcp`, 6 question-pack tools: classify/score/check/ask/triage/models); `jkudish/jev-mcp` publishes as the scoped **`@jkudish/jev-mcp`** (12 judgment tools).

- `config/opencode/opencode.jsonc` — `jev-mcp` command → `["jev-mcp-keyfile"]`; comment rewritten to the 12-tool set + the no-key-file caveat.
- `home/modules/opencode/default.nix` — new `jev-mcp-keyfile` wrapper (mirrors `browser-use-mcp`): exports `TYPESAFE_API_KEY` from `~/.config/typesafe/key` (0600) into the child, then `exec "$HOME/.bun/bin/jev-mcp"`. This build reads the key ONLY from the env (no `JEV_KEY_FILE` fallback), so the wrapper is the single key path.
- `home/modules/upstream/default.nix` — `bun remove -g jev-mcp` + `bun install -g --trust @jkudish/jev-mcp@latest` (package swap; the bin stays `~/.bun/bin/jev-mcp`).
- `home/modules/codex/default.nix` — jev-mcp migrated to `$HOME/.nix-profile/bin/jev-mcp-keyfile` (one-time remove while the entry still points at `bin/jev-mcp`).
- `home/modules/env/default.nix` — key comment corrected (the file is read by the wrapper, not by jev-mcp itself).
- `config/opencode/AGENTS.md` — "Jev" section rewritten for the 12 tools; records that this build is text-only, so the old `jev_triage` server-side path reads are gone.
- `config/opencode/CONFIGURATION.md` — MCP table row, gotcha bullets, json block, codex-sharing and key notes updated.
- `config/skills/sources.json` — `jkudish-jev-mcp` source (skill `jev`); installed globally to `~/.agents/skills/jev`.

omp side (no omp changelog; recorded here): `config/omp/mcp.json` gained the same `jev-mcp` (wrapper) **and** an `engram` entry (`/home/yohanes/.local/bin/engram mcp --tools=agent`, shared with the `engram-serve` unit) — omp's own memory stays off (`memory.backend: "off"`, `memories.enabled: false`). `config/omp/models.yml` was deleted (it defined the only custom provider, gmi-cloud); the activation now removes the stale live copy. `config/omp/agents/*.md` were ported to the updated repo skills (retiring the live-only `agents-*` clones), gained the jg → codegraph → grep/glob routing, and had every model pin removed so they inherit the session model. `config/omp/config.yml` dropped the invalid `task.defaultIsolation` key and the dead `retry.fallbackChains` (openrouter is not a configured provider), synced the runtime display settings, and now carries the jev-decided role mapping plus `modelPresets.commandcode` / `modelPresets.opencode-go`.

Evidence: `bash scripts/validate.sh` rc 0 (1463 passed, 0 failed, 4 skipped); `bash scripts/hm-switch.sh` rc 0; live — `~/.bun/bin/jev-mcp` handshake = 12 tools (`@jkudish/jev-mcp` 0.14.1), `codex mcp get jev-mcp` = the wrapper, omp `-p` `jev_noul` returned a real TypeSafe verdict, omp MCP list = engram 19 / codegraph 1 / jev 12, `reviewer` subagent inherits `commandcode/deepseek/deepseek-v4.1-flash`, live `models.yml` gone, no `gmi-cloud`/`MiniMax` left in the live omp config.

## 2026-10-08 — steward: efficiency pass (quick path, one-call jg, dead codegraph rung)

User: make steward quicker on simple chores. Same treatment as swe, adapted to the upkeep role:

- `config/skills/steward/SKILL.md` (live via symlink): new **Quick path** section — read-only check, single gate run, one-file no-commit fix run directly (command, quoted result, report), skipping §1 routing + §2 workflow; §0 hard limits always apply; everything mutating or multi-step keeps the full path. E: new "gate cannot run" case (skipped + cause, never passed). Batching line added. Gate-run routing row now loads `completion-verification` only when the run backs a commit/release.
- `config/opencode/agents/steward.md`: jg routing now one chained call `command -v jg >/dev/null && jg "<query>"`, rc gate → `grep`/`glob`; dead `codegraph` rung removed (steward has no codegraph grant).
- `config/opencode/AGENTS.md`: jg matrix rows for `swe` (stale wording from the earlier pass) and `steward` updated to the chained-call form.
- `config/opencode/CONFIGURATION.md`: steward row updated.

Evidence: `bash scripts/validate.sh` rc 0 (1463 passed, 0 failed, 4 skipped; steward-run); `bash scripts/hm-switch.sh` rc 0 (steward-run); live greps: Quick path = 1, chained jg = 1, no-codegraph note = 1, AGENTS.md chained rows = 2, CONFIGURATION efficiency notes = 2. Committed same day; no push.

## 2026-10-08 — agents: jg auth preflight dropped (designer, researcher, reviewer, architect)

Follow-up to the swe pass: the `installed+authenticated` phrasing implied an extra check before every jg query. All four prompts now run `jg "<query>"` directly and treat failure (missing or unauthenticated) as the fall-through signal. Restricted-shell agents keep the direct-run form because their grants match `jg *` per command (a chained `command -v jg && jg ...` would miss the allow and hit `ask`/`deny`); swe's and steward's chained one-liners stay (`shell: *` covers them).

- `config/opencode/agents/designer.md:60`, `config/opencode/agents/researcher.md:67`, `config/opencode/agents/reviewer.md:154`, `config/opencode/agents/architect.md:57-59` — routing lines rewritten; grants unchanged.
- `config/opencode/CONFIGURATION.md` — all four rows noted.

Evidence: `bash scripts/validate.sh` rc 0 (1463 passed, 0 failed, 4 skipped; steward-run); `bash scripts/hm-switch.sh` rc 0 (steward-run, both passes); live greps: `installed+authenticated` = 0 in all four agent files, `fails fast` = 1 in each, `auth preflight dropped` = 4 in CONFIGURATION.md. Committed same day; no push.

## 2026-10-08 — swe: efficiency + error-handling pass on skill + agent

User: swe burns calls on ceremony; asked first for thinking/tool-call efficiency, then for error handling on tool calling and skill loading. antislop + design-thinking were analysis lenses only; prompt-level trims, no behavior change.

- `config/skills/swe/SKILL.md` (live via symlink): new **Size first** section (small = ≤1 file, cause known, no contract change → skip governing-skill load, memory read only when the area is new); skill discovery matches names/descriptions already in context (`skills-sync.sh --list` demoted to fallback, saves one shell call per task); "ask if still unsure" → "state the assumption and proceed" (envelope denies `question`); repro rule gains a docs/config/refactor escape hatch; verify prefers one gate command, "cannot run" → skipped with cause; codegraph note replaced by full nav order (`jg` single chained call + exit-code gate → `codegraph_explore`, error/empty falls through → `grep`/`glob`); missing memory file declared not-an-error; skill-load failure → repo patterns + stated assumption; batching rule added.
- `config/opencode/agents/swe.md`: routing line now one call `command -v jg >/dev/null && jg "<query>"`, exit 1 → fall through; `jg doctor` preflight removed.
- `config/opencode/CONFIGURATION.md`: swe row + skills routing line updated.

Evidence: `bash scripts/validate.sh` rc 0 (1467 checks, 4 skipped; steward-run); `bash scripts/hm-switch.sh` rc 0 (steward-run; dirty-tree warning only); live greps post-deploy: jg guard in `~/.config/opencode/agents/swe.md` = 1, "Size first" in `~/.agents/skills/swe/SKILL.md` = 1, efficiency note in `~/.config/opencode/CONFIGURATION.md` = 1. Committed same day; no push.

## 2026-10-07 — orchestration: wait scripts drop `effect` (v4 catchAll drift) for plain poll loops

Both wait scripts crashed on `effect@4.0.1` — `Effect.catchAll` is gone (renamed `catch`); Bun resolves `effect` from its global install cache because the skill scripts carry no local `node_modules`. Fallback chosen over the one-word Effect migration to remove the hidden cache dependency.

- `config/skills/orchestration/scripts/{lane-wait,wave-wait}.ts` — plain async Bun loops (`node:fs` `existsSync` poll every 200ms + bounded deadline, ENOENT-race tolerant); no `effect`/`Data.TaggedError` import; CLI contracts, stdout/stderr strings, exit codes 0/1/2 unchanged.
- `config/skills/orchestration/references/lane-dispatch.md` — "file-sentinel watch + Effect timeout" → "file-sentinel watch, 200ms poll + bounded timeout".
- Live `~/.agents/skills/orchestration/scripts/*` are symlinks to the dotfiles copies — already live; no sync step, and no hm-switch needed for the scripts (the live `CONFIGURATION.md` copy updates on the next hm-switch).

Evidence: 8 acceptance tests (success/timeout/bad-argv/wave-all/`--any`/pending/missing) + live smoke through the `~/.agents` path (exit 0 success, exit 1 timeout); `bash scripts/validate.sh` rc 0 (steward-run); committed same day, no push.

## 2026-10-06 — models: researcher → deepseek-v4.1-flash#high; steward → mimo-v2.5#low (jev-picked efforts)

User request; supersedes the same-day muse swap for these two agents — built-in `explore` keeps `muse-spark-1.3-contributor#low`. Efforts picked by jev.

- `jev_ask` (jev-1.13.0) over both roles: researcher `high` (confidence 0.99, `max` 0.01), steward `low` (0.90, `none` 0.08); both `action: act`.
- `config/opencode/agents/researcher.md` → `opencode-go/deepseek-v4.1-flash#high` (native efforts verified: low/high/max pass; medium/none → `Variant unavailable`); `config/opencode/agents/steward.md` → `opencode-go/mimo-v2.5#low`.
- `config/opencode/opencode.jsonc` — new `providers.opencode-go.models.mimo-v2.5` custom variants (`none`/`low`/`medium`): the Go model exposes no native variants (`opencode run` rejects every effort id as "Variant unavailable"), but the OpenAI-compatible `reasoning_effort` param is API-verified on the endpoint (`none` → 0 reasoning tokens; low/medium/high accepted).
- Docs: CONFIGURATION.md pins paragraph + variants sentence + steward/researcher rows + skills routing line; AGENTS.md routing bullet + 6 steward rows (`Cheap \`mimo-v2.5\``).
- Runtime proof (server DB `session_v2.model`): researcher smoke session resolved `{"id":"deepseek-v4.1-flash","providerID":"opencode-go","variant":"high"}`; steward smoke `{"id":"mimo-v2.5","variant":"low"}` — agent-md `model: provider/model#variant` parsing confirmed working.

Evidence: `bash scripts/validate.sh` rc 0 (1463/0, run by steward); `bash scripts/hm-switch.sh` rc 0, live symlink greps ≥1 for both new pins; both subagent smoke tests spawned on the new pins (`STEWARD_OK` / `RESEARCHER_OK`). No commit, no push.

## 2026-10-06 — models: space-bunny-free → muse-spark-1.3-contributor (researcher/steward/explore)

Request: swap every space-bunny pin. Interim pick in the same session was LongCat 2.5 Preview Free, dropped when LongCat turned out to have no thinking variants (`opencode run --model opencode-go/longcat-2.5-preview-free#low` → `Error: Variant unavailable … low`; `#none`/`#high` also rejected, default only).

- `config/opencode/opencode.jsonc` — `agents.explore.model` → `opencode-go/muse-spark-1.3-contributor#low`; removed the `providers.opencode-go.models.space-bunny-free` custom `low` variant block (no consumers; muse's `low` is native — minimal/low/medium/high/xhigh all accepted).
- `config/opencode/agents/steward.md` → `opencode-go/muse-spark-1.3-contributor#low`; `config/opencode/agents/researcher.md` → `opencode-go/muse-spark-1.3-contributor` (default variant; extended thinking kept by request — API probes show default reasoning above explicit `#xhigh`, e.g. 849 vs 283 reasoning tokens on a PONG probe).
- `config/opencode/{CONFIGURATION.md,AGENTS.md}` — pin paragraph, steward/researcher rows, cheap-model routing references updated; the browser-use free-model example is now `longcat-2.5-preview-free`.
- Privacy: Contributor tier = prompts/completions used to train future Meta models, availability limited to Meta-permitted regions (OpenCode docs; both Go and Zen free variants). Explicitly rejected for private repos on 2026-09-24; user re-chose it and opted in. Go pricing $0.10/$0.20 per M, 1M ctx.
- Urgency context: `space-bunny-free` went upstream-unavailable mid-session (`Upstream request failed: Model is unavailable`; the first `steward` spawn failed on it) — the swap fixes that class of failure.

Evidence: `opencode run --model opencode-go/muse-spark-1.3-contributor "Reply with exactly: PONG"` → PONG (default; `#minimal`/`#low`/`#medium`/`#high`/`#xhigh` all accepted); post-switch `steward` subagent spawned on `opencode-go/muse-spark-1.3-contributor` and replied `STEWARD_OK`; JSONC parses (comment-strip + `JSON.parse`); `bash scripts/validate.sh` rc 0 (1463 passed / 0 failed); `bash scripts/hm-switch.sh` rc 0 with live symlinks repointed to new store paths; the running server picked the config up without a restart (config watcher), so `opencode service restart` was not needed. No commit, no push.

## 2026-10-06 — skills: anti-slop added (miqdadbadjuber/anti-slop, 6 skills, global install)

Request: install https://github.com/miqdadbadjuber/anti-slop in OpenCode. Route chosen: the dotfiles externalized-skills system (not the upstream `npx antislop-ai` installer) so the set stays declared in `sources.json` and survives hm-switch.

- `config/skills/sources.json` — new `project`-scope source `miqdadbadjuber-anti-slop` (repo `miqdadbadjuber/anti-slop`, MIT, 4.5k stars, upstream v3.2.20): `antislop` (core filter: 38 rules + Delivery Gate), `antislop-ui`, `antislop-copywriting`, `antislop-human`, `antislop-layoutmobile`, `antislop-code`; `updated` → 2026-10-06.
- Installed globally: `bash scripts/skills-sync.sh --global --source miqdadbadjuber-anti-slop` → `npx skills add … -a universal --copy` from `$HOME`, 6 dirs copied to `~/.agents/skills/` (skills.sh assessment per skill: Safe / 0 alerts / Low Risk).
- No `~/.config/opencode/skills/` copy (canonical single root preserved), no AGENTS.md pointer block (OpenCode loads them by description; the harness surfaced all 6 live in the installing session).
- `config/opencode/CONFIGURATION.md` — Skills System gains an anti-slop bullet.

Evidence: 6 × `~/.agents/skills/<skill>/SKILL.md` present; `~/.agents/skills/antislop/VERSION` = 3.2.20; `sources.json` parses (python json.load); `skills-sync.sh --global --check` rc 0; repo starred. Update path: `npx antislop-ai --update` or `npx skills update -g`; optional mode preference `npx antislop-ai --mode during|after|ask` → `~/.config/antislop/settings.json` (default asks per session). No hm-switch, no commit this session.

## 2026-10-03 — memory: icm → engram v3.0.0 (OpenCode 1.x/2.x plugin + MCP); 209 curated memories migrated

Motivation: icm's always-warm ONNX daemon (1.5 GB RSS + 512 MB swap idle) and per-session extraction drains (~2.4 GB peak each, queue backlog 2,485 rows) were untenable with 6 concurrent OpenCode sessions — the earlier caps kept systemd-oomd from killing app cgroups but not the load itself. Engram v3.0.0 (Gentleman-Programming, Go/MIT, 2026-10-01) shipped upstream OpenCode 2.x support (dual-major plugin), removing the V2 blocker that had ruled it out in September; the user chose it over further icm slimming and over ai-memory (Rust, wiki markdown, optional vectors).

- `home/modules/upstream/default.nix` — icm install pin removed; engram pinned to v3.0.0 (`engram_3.0.0_linux_amd64.tar.gz`, SHA256 `22bbfd81ee9071a04d446f653842c383a3101b594e8829519a63a7c747602e69` verified against release `checksums.txt`) → `~/.local/bin/engram`.
- `home/modules/opencode/default.nix` — `icm-http`/`icm-drain` units and `opencodeSyncIcmPlugin` removed; `opencodeSyncEngramPlugin` (vendored `config/opencode/plugins/engram.ts`, cmp-guarded, removes stale `icm.ts`) and `engram-serve` systemd user unit added (`%h/.local/bin/engram serve`, `Restart=on-failure`, `RestartSec=3`).
- `config/opencode/plugins/engram.ts` — upstream v3.0.0 vendored byte-for-byte (dual-major: V1 `server` + V2 `setup`; type-only SDK import, zero runtime deps). `config/opencode/plugins/icm.ts` deleted.
- `config/opencode/opencode.jsonc` — `engram` MCP entry with absolute command (`/home/yohanes/.local/bin/engram mcp --tools=agent`): bare `engram` produced `NotFound: ChildProcess.spawn` in the running server; absolute path is PATH-independent.
- Agent/memory refs swept: `agents/{swe,steward}.md` permission envelopes (`icm_memory_*`/`icm_wake_up`/`icm_feedback_*` → `engram_mem_*`), `agents/researcher.md` namespace (`tools.icm.*` → `tools.engram.*`), `AGENTS.md` Memory/Compaction/Recovery/Prompt-Templates, `config/skills/{goal,orchestration,work-plans}` tool refs.
- Migration: 209 curated icm rows (all projects — icm was global cross-project memory, not dotfiles-only) via transient `.tmp/migrate-icm.py` + idempotency ledger (`.tmp/icm-migrated-ids.txt`); topic key suffixed `#<icm-id>` because engram upserts on `(project, topic_key)`. Buckets: dotfiles 80, lexa 69, cookinggame 27, global (errors-resolved) 24, luvus-opencode-pulse 4, football-manager 3, personal (preferences) 2. Raw `context-*` auto-captures (~15k) intentionally not migrated; icm DB + binary kept as archive.

Evidence: `bash scripts/validate.sh` rc 0 (1463/0); `nix build '.#homeConfigurations."yohanes@desktop".activationPackage'` rc 0; hm-switch applied generation `6zmbp3fm5zk622fs8niv6p5bybamlzwd-home-manager-generation` (engram-serve started, icm-http stopped, stale icm plugin removed); `engram --version` 3.0.0; `engram-serve` active, 127.0.0.1:7437 listening; `engram stats --all` → 209 observations; `engram projects list` matches the buckets; 4 cross-project spot checks found; `opencode mcp list` → `✓ engram connected`; migration re-run `migrated=0 skipped=209 failed=0`. `engram doctor` rc 0 (1 pre-existing warning: `ambiguous_active_runtime_sessions` in project `lexa`). No commit, no push.

Caveat: CLI `engram search` from a dotfiles cwd does not surface `global`/`personal`-scoped rows (scope stored correctly; cross-project surfacing is MCP-layer — verify `mem_search` after a full OpenCode restart). Follow-ups: restart OpenCode and confirm engram MCP recall; optionally checkpoint/prune the icm archive.

## 2026-10-03 — Cloudflare agent setup: 5 remote MCP servers + `cf` CLI rule

- `config/opencode/opencode.jsonc` — added 5 official Cloudflare remote MCP servers to the `mcp` block after `jev-mcp`: `cloudflare` (`https://mcp.cloudflare.com/mcp`), `cloudflare-docs` (`https://docs.mcp.cloudflare.com/mcp`, public, no auth), `cloudflare-bindings`, `cloudflare-builds`, `cloudflare-observability`. The four non-docs servers declare `"oauth": {}`; OAuth is triggered by `opencode mcp auth`. JSONC validated (comment-strip + `JSON.parse`).
- `config/opencode/AGENTS.md` — `## Tool Selection` gains a final bullet: prefer the `cf` CLI for Cloudflare interaction unless the project has a Wrangler configuration file.

The optional `cf` CLI item is now enabled (binary `~/.bun/bin/cf` v1.0.0-beta.12 was already installed and authenticated — no install or login needed); AGENTS.md gained the cf-vs-Wrangler rule, and CONFIGURATION.md's `cf` section notes it.

Applied via hm-switch; live `~/.config/opencode/opencode.jsonc` symlink repointed to a new nix store path containing the five `cloudflare*` entries. No commit.

Verification: MCP servers loaded in-session after activation; `cloudflare.get_user` via Code Mode returned the account (`yohanesgre@gmail.com`) — OAuth already active, no `opencode mcp auth` prompt needed. `cf` CLI (`~/.bun/bin/cf` v1.0.0-beta.12) also already authenticated (`cf auth whoami`: `authenticated:true`, OAuth token at `~/.config/cloudflare/config/default.json`, tokenValid:true), so no `cf auth login` run. Skills: 16 Cloudflare skills installed globally to `~/.agents/skills/` via `npx skills add cloudflare/skills --skill '*' --yes --global` (PromptScript backend skips them by design).

## 2026-10-03 — icm: capped daemon + coalesced drain; systemd-oomd stopped killing app cgroups

User report: "icm keeps breaking my other apps — often on full load, crashes some apps." Journal confirmed whole app cgroups being killed: ghostty transient scopes (`systemd-oomd killed 2449 process(es)` Oct 01 23:55, `1391` Oct 02 23:02) and a vivaldi service (`killed 489 process(es)`, `Failed with result 'oom-kill'`). Machine sat at ~15G RAM + ~6.1G physical zram (18.1G compressed of 23.2G swap) ≈ 21G/23G effective memory. ICM was a top contributor: `icm-http` held 1.87G zram swap (RSS 255–370M) and each per-session detached `icm extract-pending` drain loads the fastembed model; with multiple opencode sessions the ~2.25G / ~400% CPU bursts landed inside terminal cgroups, so oomd's highest-usage-cgroup pick killed the terminal (with its opencode sessions), not icm.

- `home/modules/opencode/default.nix` — `icm-http.service` gains `Nice=10`, `CPUWeight=20`, `IOWeight=20`, `CPUQuota=200%`, `MemoryHigh=1800M`, `MemoryMax=2560M`, `MemorySwapMax=512M`. New `icm-drain.service` (oneshot, no `Install`/`WantedBy` — not started at boot): `ExecStart=%h/.local/bin/icm extract-pending --limit 10`, `Nice=10`, `CPUWeight=20`, `IOWeight=20`, `CPUQuota=150%`, `MemoryMax=2560M`, `MemorySwapMax=512M`, `TimeoutStartSec=900`.
- `config/opencode/plugins/icm.ts` — `icmDrainDetached()` now spawns `sh -c "systemctl --user cat icm-drain.service >/dev/null 2>&1 && systemctl --user start --no-block icm-drain.service || icm extract-pending --limit 10"` (detached): concurrent sessions coalesce into one capped drain, and a pressure kill can only hit the drain cgroup. Direct spawn remains the fallback when the unit or user D-Bus is unavailable. Tuning comment updated.
- `config/opencode/CONFIGURATION.md` — icm plugin bullet documents the caps and why.

Measurement tuning: the first pass used `MemoryHigh=1G` (daemon) / `MemoryHigh=1500M` (drain). Draining under 1500M showed the process in `D` state in `__mem_cgroup_handle_over_high`, re-reading the 1.1G model cache from disk (reclaim thrash) — D-state for minutes with ~1% CPU. Measured a real drain unthrottled: `Processed 10 rows (fastembed), extracted 36 facts, dequeued 10.` — 2G max + 256M swap hit exactly, ~98s CPU. Final caps give ~300M headroom; `MemoryHigh` removed from the drain (hard `MemoryMax` only).

Evidence: `nix build '.#homeConfigurations."yohanes@desktop".activationPackage'` rc 0 (generation `85q4rw7b`); live `systemctl --user show`: `icm-http` → `CPUQuota=200%`, `MemoryHigh=1800M`, `MemoryMax=2560M`, `MemorySwapMax=512M`, `Nice=10`, `CPUWeight=20`, `IOWeight=20`; `icm-drain` → `CPUQuota=150%`, `MemoryMax=2560M`, `MemorySwapMax=512M`, `MemoryHigh=infinity`; a manual `systemctl --user start icm-drain` finished rc 0 after 10 rows / 36 facts; runtime `set-property` overrides reverted so live values match the file. Daemon `MemorySwapCurrent` 1.87G → 0 after restart. Applied via hm-switch. No commit.

## 2026-10-02 — orchestration: PR-first close-out; review moves to the merge gate

Motivation: per-lane review sat before PR creation, making each lane's close-out serial (`reviewer → PR → CI`). New order: a lane that is green commits/pushes/opens its PR immediately — no reviewer before the PR exists — then one `reviewer` per lane runs over the open PR concurrently with CI; the merge gate requires CI green AND the lane's reviewer pass green. Reviewer findings route back to the lane (same pane/worktree, `--session` resume; fix → push → CI re-runs; a diff-changing rebase needs re-review). Reviewer fail/timeout is not green: PR stays open, merge blocked. Lanes stay edge-independent — each closes out as it turns green.

- `config/skills/orchestration/SKILL.md` (499 lines): pipeline, execution graph, lane-lifecycle line, autonomy envelope, Phase 5 review wave + auto close-out, and break-point wording reordered to `close-out (PR) → review ∥ CI → merge(CI ∧ review)`. Also resolved the flagged worktree-removal contradiction: pre-merge removal needs explicit user approval; post-merge removal needs none inside the loop.
- References: `jev-layer.md` (pre-filter before close-out; pre-merge check now takes the reviewer verdict), `lane-dispatch.md` + `cli-reference.md` (`--any` lets a lane's close-out start early), `edge-cases.md` (main can move under an open PR — re-check mergeability before merge; only a diff-changing rebase needs re-review), `scripts/wave-wait.ts` docstring.
- `goal/SKILL.md` + `commands/{goal,orchestrate}.md` follow the new order; `work-plans/SKILL.md` adds the lane heartbeat rule — a lane stays WORKING while its PR is open through review/CI, flips DONE at merge or terminal park.
- Verification: jev advisory checks — internal consistency 0.81 yes, safety-preserved (reviewer still gates every merge) 0.77 yes. `bash scripts/validate-skills.sh --manifest config/skills/sources.json` rc 0 (37 skills, 5 pre-existing warnings). Line counts: orchestration 499 (≤500), goal 234, work-plans 192. No commit, no push.
- Docs refreshed in the same change: `docs/architecture-orchestration.html` + `docs/orchestration-wave-running.html` updated to the PR-first order (SVG labels, run sequence, wall-clock table, watch cards, re-pointed line refs; snapshot date 2026-10-02; the resolved worktree-removal watch card removed). Verified: `check-svg-overlaps.py` rc 0 on all 3 SVGs (14/13/7 nodes), `render-check.sh` rc 0 fresh PNGs.
- Post-change review (`reviewer`): APPROVE WITH NITS, applied — fix-push must be re-reviewed before merge, reviewer-absence fallback wording unified (removed the "PR never merges" vs recorded-self-review contradiction), wave-running timeline relabeled so it reads lane → PR opens (review) → merge, stale HTML header comments dated, `edge-cases.md:1-29` + two pre-existing refs corrected. One MED pushed back with evidence: PRs #15–#17 are squash-merged on `main` (`ebd9e80`/`fa77ab7`/`fa9dac7`, ancestors of main) — the old smoke doc's "open, not merged" note predates the merge; the architecture card now cites the SHAs. Re-verify green: `validate-skills.sh` rc 0; SVG checker rc 0 on all 3 SVGs; `render-check.sh` rc 0; `orchestration/SKILL.md` 499 lines.

## 2026-10-01 — caveman mode gains a Structure layout spec (benchmark-selected "v3")

Complaint: caveman saved tokens but packed facts into run-on fragment walls. A controlled generation benchmark in worktree `.worktrees/bench-caveman-structure` (branch `bench/caveman-structure`) compared 5 output-style conditions (raw caveman / v2 / v3 / v4 / prose control) × 6 tasks × 4 runs = 150 replies, blind-scored with jev (readable, structure, compression, completeness) plus char counts.

Result: v3 (caveman word rules + Structure layout) is the stable winner — best overall 0.96 (confidence 0.95); readability 3.335 vs raw 3.261, structure 2.753 vs 2.673, compression 2.806 vs 2.570, ~40% shorter than raw; completeness trade-off bounded (~0.2 below raw). v2 out (completeness 2.089); v4's completeness line showed no gain over 30 samples (2.311 vs 2.278, inside noise); prose posts the highest completeness at 2× length. Rankings stable across all 4 runs. Evidence: `bench/RESULTS-stability.md` (+ `RESULTS.md`, `RESULTS-compare.md`, conditions/tasks files).

- `config/opencode/AGENTS.md` § Caveman Mode gains **Structure — layout for every reply** (conflict rule, reply shape, answer-first, one fact per line, blank lines between topics, header/short-answer caps, code placement, send check).
- Agent prompts `swe`/`architect`/`researcher`/`designer`/`steward` drop the "Ultra-terse fragments" wording — the fragment mandate fought the layout spec — and now carry the Structure layout reference. `reviewer` (full prose) and `vision` unchanged.
- `CONFIGURATION.md` updated (harness note + AGENTS.md section summary). commandcode/hermes stay compression-only. Applied via hm-switch.

## 2026-10-01 — orchestration: runner dispatch is pane-only; steward worktree chores are explicitly lanes

A live regression: the Lexa orchestrator session (pane 8) stopped using luvus pane dispatch — from Oct 1 01:23 every lane runner (`secrets-cleanup` ×3, `release` v2026.5.0/5.1/5.2, `installer-hardening` ×2, `installer-account` ×2) ran headless via the shell tool (`bash .worktrees/<slug>-runner.sh`, `background: true`), so `opencode run` executed under the orchestrator session with progress only in `<slug>-return.md.tmp` — no pane, nothing to watch or reuse. Earlier the same session dispatched correctly through `lane-layout.ts` + `luvus pane run` (panes 90/22/23).

- **Pane-only dispatch, everywhere**: `SKILL.md` (§4.2 dispatch, Break points, Standing guardrails), `references/lane-dispatch.md` step 4, and `references/cli-reference.md` (lane driving + canonical runner) now state that `luvus pane run <pane> bash <runner>` is the ONLY runner dispatch form — `bash <runner>` via the shell tool, foreground or `background: true`, is a dispatch violation (stop it, re-dispatch via a pane, record the deviation), regardless of route (simple, single-lane, steward worktree chore).
- **Mechanical guard**: the canonical runner template now carries a TTY preflight — `[ ! -t 0 ] && [ ! -t 1 ]` → `FAST EXIT: runner outside a pane (no TTY)` — so a headless spawn refuses instead of running hidden.
- **Steward split**: `SKILL.md` previously said steward is subagent-only ("never a lane") while §4.2 and the de-facto release flow used "steward lane". Now explicit: worktree/branch upkeep (release prep) runs as a **steward lane** (canonical runner, visible pane); in-place upkeep (docs sync, hygiene, dep bumps) stays a serialized **`steward` subagent** (hardened gate, control checkout). Same split mirrored in `goal/SKILL.md` guardrails.

`SKILL.md` is capped at 500 lines; the additions were offset by compressions elsewhere (Layout/Model/Forbidden/Autonomy/Read-only bullets shed detail that already lives in `references/`), landing at 498. Watch item: the central run log has no dispatch-mode field, so `run-report.sh` cannot flag this class directly (the TTY preflight covers it mechanically). Evidence: `bash scripts/validate-skills.sh --verbose` → rc 0 (37 skills, 5 pre-existing warnings). Committed, not pushed.

## 2026-10-01 — git-workflow skill: merge instructions now reference the local gate (CI runs at release prep only); gitleaks rationale updated.

Global `config/skills/git-workflow/SKILL.md` synced with the Lexa CI change (Lexa PR #163): CI no longer runs on PRs there, release-prep only. Two claims made false were fixed and made generic across repos — the merge precondition is now the project's local gate (with an instruction to check the repo's CI triggers instead of assuming a PR gate), and the no-secrets rationale now says secret scanning runs in release CI while the local gate checks staged filenames.

## 2026-09-30 — crumb pilot: the sub-wave, run for real

The crumb execution contract shipped as design and selftests; this is the first live run of it. One lane, two disjoint crumbs, two worker panes. Wall **119s vs 289s** serial — **−58.8%**, clearing the ≥25% gate. Zero scope violations. Per-join lane-verify GREEN on both crumbs. The green set is committed at `d59bee0` and landed to `main` in this change.

What it ships: `work-plans/scripts/selftest-plan-check.sh` (8 checks: well-formed crumb plan, shared file with and without a direct edge, edge to a missing id, missing gate, `files: —` placeholder, space-separated resource overlap, legacy plan without `## Tasks`) and `ORCH_SINCE` in `run-report.sh` (+3 selftest checks: `1d` window, `<N>h` and literal `YYYY-MM-DD` cutoffs, empty window).

Evidence: `selftest-logging.sh` 7/7 → exit 0, `selftest-plan-check.sh` 8/8 → exit 0, `selftest-lane-verify.sh` a–i → exit 0, `bash scripts/validate-skills.sh` rc 0 (37 skills, 5 pre-existing warnings). Committed, **not pushed**.

## 2026-09-30 — atomic-task dispatch: crumbs in lanes

A lane used to be one opaque task: one worker, one worktree, one shot at a vague "done". That makes disjoint work sequential, and it makes an over-broad failure expensive — a single bad edit costs the whole lane. This lands atomic-task dispatch, where a lane carries several **crumbs** (atomic tasks) whose file sets are provably disjoint, so they can run in parallel and fail independently. It went design → POC → real build: the design pass fixed the granularity unit and the rollback unit, the POC proved the sub-wave dispatch shape, and only then did the skill text change.

- **work-plans**: plans now document `## Acceptance` + `## Tasks` as crumb tables (id, files, done-when). `scripts/plan-check.sh` enforces what prose cannot — crumb file sets must be mutually disjoint, ids unique, every acceptance criterion reachable from some crumb, every crumb assigned to a lane. The declared-vs-enforced split is the point: the plan declares, `plan-check` refuses to pass a plan that lies.
- **orchestration**: `references/crumb-execution.md` is the execution contract — **sub-wave** dispatch (a wave is a set of crumbs that are disjoint from each other), one worker pane per crumb, a `lane-verify.sh` run on **each** join, and the **commit-between-sets** rule: a wave's crumbs are committed before the next wave begins, so rollback never has to disentangle another crumb's commits.
- **lane-verify**: `scripts/lane-verify.sh` is the per-join gate — snapshot, scoped gates, verdict, and rollback on failure. `--lane` filters gates to the declared crumb union; manifest paths must be contained in the worktree, and `..` manifests, non-git worktrees, and malformed manifests are refused (exit 2) with nothing executed. One joining crumb failing rolls back that join and fails the lane; siblings are untouched.
- **Failure policy**: snapshot-then-verify-then-rollback per join, never a blind `git reset`. New files absent from the snapshot are deleted on rollback; a refused or interrupted verify leaves the prior snapshot state intact rather than half-reverted.

**Adversarial review chain**: the build went through review, which found 1 SEV on the destructive path plus 6 MED findings and a batch of NITs — all fixed, re-review approved. The destructive-path SEV is why rollback is snapshot-scoped and containment-guarded at all. `scripts/selftest-lane-verify.sh` (scenarios a–i) is the standing evidence that those fixes hold: out-of-scope file caught with a RED verdict, clean tree GREEN with `rc=` markers, rollback restoring modified + deleted files, `..`/malformed/non-git refusals, `--lane` gate filtering with the declared union honored, containment guards, and both refused-snapshot cases.

The logging selftest from the demo lane is folded in as a separate commit: `scripts/selftest-logging.sh` closes the standing watch item "no automated test for runlog/report" and was itself produced by the first live lane run through the new logging loop — the feature dogfooding its own observability path.

Evidence: `bash scripts/validate-skills.sh` → rc 0 (37 skills, 5 pre-existing warnings); `selftest-lane-verify.sh` scenarios a–i all `ok` → exit 0; `selftest-logging.sh` all 4 checks pass → exit 0; `bash -n` clean on `plan-check.sh`, `lane-verify.sh`, `selftest-lane-verify.sh`; plan compat check 9/9 status plans GREEN. Committed, **not pushed**.

## 2026-09-30 — orchestration run logging: central log, report, diagnosis loop

Orchestration runs had no cross-run observability: nothing recorded which repo, plan, or lane a run belonged to, so slow or repeatedly-failing lanes could only be diagnosed from memory. This adds an always-on but **advisory** run log plus a report and a written improvement loop. Advisory means the logger can never fail a lane — `runlog.sh` exits 0 on any error (missing `jq`, unwritable path, no git) and every step is guarded.

- **Central log**: `config/skills/orchestration/scripts/runlog.sh <lane|plan> key=value ...` appends one compact JSON line per event to `~/.local/state/orchestration/runs.jsonl` — a single log for all projects, overridable with `ORCH_LOG`. A relative `ORCH_LOG` is hardened: it is not resolved against the caller's cwd, so a lane running in a worktree cannot scatter the log.
- **Repo attribution**: every event carries a `repo` field computed from `git rev-parse --git-common-dir` (with a `--show-toplevel` fallback for the main worktree, where the common dir is the relative `.git`). This is the worktree-correctness fix — a lane in `.worktrees/<plan>-<lane>` logs the main repo name, not the worktree name. `repo` is reserved; callers cannot override it.
- **Report**: `scripts/run-report.sh` reads that one log and prints lanes grouped by repo/plan, plans, failures, and signals (repeated failures for the same repo/plan/lane, `iter>1` rework churn, slowest top-10 lanes, recent `fix` events), with the `ORCH_REPO` env filter applying to every section. The `fix` event type is the convention that closes the loop: a diagnosis that changes behavior is logged as a `fix`, so the next report shows what was already corrected.
- **Diagnosis loop**: new `config/skills/orchestration/references/run-diagnosis.md` — report → root cause → smallest fix → re-measure → log the `fix`. It maps each signal (lane `rc≠0`, plan `verdict != DONE`, repeated failures, `iter>1`, stable slow lanes) to the owning text and its evidence file, and restates the single-writer discipline so a rule is never duplicated across two files.
- **Wiring**: the `cli-reference.md` runner template plus a new § Run log, `lane-dispatch.md` dispatch logging, and the `SKILL.md` close-out step. `SKILL.md` is now at its 500/500 line cap.
- **Architecture viz**: `docs/architecture-orchestration-logging.html` (hand-authored SVG subsystem/flow/risk panels) — checker and `vision` verified.

Evidence: `bash scripts/validate-skills.sh` → rc 0, 37 skills, 5 pre-existing warnings; `bash -n` clean on both new scripts. E2E samples: a cross-repo demo log producing dotfiles + lexa rows, and a fixture exercising repeated-failure, `iter>1`, and `fix` detection. No push; no other files touched.

## 2026-09-30 — swe skill + agent prompt compression

Prompt-compression pass on the two `swe` prompts. Wording-only: dedupe plus prose tightening, **zero rules or behavior removed** (verified by line diff). Skill `config/skills/swe/SKILL.md` 4586 → 4059 B (−11.5%); agent `config/opencode/agents/swe.md` 2348 → 2303 B. No permission change, no `steps` change, no routing change — the jg-first line, memory two-tier contract, design-authority rule, and deny-by-default envelope are intact.

Jev advisory scores, before → after: skill efficiency 1.20 → 2.07 (the intended win), skill quality 2.99 → 2.97 (noise-level, still max); agent efficiency 1.95, agent quality 2.98 (advisory only, no regression signal).

Gate: `bash scripts/validate.sh` → 940 passed / 0 failed / 4 skipped, exit 0. YAML frontmatter re-parsed on both files (`name`/`description`; `description`/`mode`/`model`/`steps: 60`/`permissions` 18 rules unchanged). Installed copies (`~/.config/opencode/agents/swe.md`, `~/.agents/skills/swe/SKILL.md`) are nix-store symlinks into this repo and still serve the old bytes until the next home-manager activation. No CONFIGURATION.md change needed (its `swe` row documents behavior and permissions, both unchanged). No commit, no push.

## 2026-09-30 — gloss module review fixes: drop the sycoca step, wire the hotkey

Adversarial review of the gloss Nix module (approve-with-nits) left two user-facing MEDs plus code NITs and required docs.

- **MED-1** — `home/modules/gloss/default.nix` ran `kbuildsycoca6 --noincremental` after copying the plasmoid, justified by a false premise. Plasma 6 applet discovery does not go through KSycoca (the live `ksycoca6_*` DB carries no applet IDs; `kpackagetool6 -t Plasma/Applet --list` scans `~/.local/share/plasma/plasmoids/` directly). The call is deleted; the comment now says a new directory is picked up on plasmashell's next start, and that the plan's original `kpackagetool6 --generate-index` does not exist in KF6.
- **MED-2** — the widget promised `Meta+Ctrl+G` but set no `globalShortcut` and never called `lookUpSelection()`. `main.qml` now defaults `Plasmoid.globalShortcut` to `Meta+Ctrl+G` (imperatively, only while empty, so a user-picked sequence survives) and runs the selection lookup when the popup expands; a rendered `GLOSS_FIXTURE` is left alone. The "Configure Gloss → Keyboard Shortcuts" page is real — plasma-desktop's `AppletConfiguration.qml` injects `ConfigurationShortcuts.qml` for every applet.
- **Code NITs** — `src` is now a `lib.fileset.toSource` union (a widget/test edit no longer rehashes the crate; `postUnpack` dropped); unused `config` module arg dropped; `version` read from `Cargo.toml`; the key activation gained `trap 'rm -f "$_tmp"' EXIT`, a `chmod 600` repair before the `cmp`, and a corrected comment (the env var may also exist via the env module).
- **Docs** — `README.md` module list gains `gloss`; `config/opencode/CONFIGURATION.md` gains a Gloss section.

Gates: `nix flake check --no-build`, `nix fmt -- --check flake.nix home/`, `deadnix -L --fail flake.nix home/`, and `nix build --offline '.#homeConfigurations."yohanes@laptop".activationPackage'` (100 tests in-sandbox); `qmllint` rc 0 on all widget `.qml` and the offscreen `qml6` smoke clean. No hm-switch, no commit, no push.

## 2026-09-29 — implementation delegation upgraded to a global MUST

Bounded implementation-code changes now dispatch `swe` by default in every project — via the `subagent` tool or the project's orchestration lane. The primary lands docs, tracking, and non-behavior upkeep directly; inline exceptions are category-scoped (comments, formatting, single-literal fixes). Dispatch requires a settled brief (decision ref, exact files, acceptance criteria, test commands) because `swe` denies `question`/`subagent` and cannot clarify mid-task. A project's `AGENTS.md` may override the rule. Files: `config/opencode/{AGENTS.md,CONFIGURATION.md}`.

## 2026-09-29 — orchestration: co-wave lanes run as a batch (concurrency fix)

The dispatch order read literally serial — `lane-dispatch.md` said "one lane at a time", so co-wave lanes the graph declares independent were started and waited one by one (1–2 lanes live at once). Now steps 1–3 run once per wave, step 4 fires EVERY lane before any wait (`luvus pane run` is non-blocking), worktree setups run concurrently, and the wait joins the wave.

- `config/skills/orchestration/references/lane-dispatch.md` — order rewritten: batch dispatch; serialize only shared-file collisions + the `steward` subagent; a wait timeout is not a dead lane (`luvus pane status` first).
- `config/skills/orchestration/SKILL.md` §4.1/§4.2 — worktrees created before any per-lane setup, setups concurrent; new "Wave dispatch is a BATCH" rule (dispatch-one/wait-one is a deviation).
- `config/skills/orchestration/references/cli-reference.md` — wait section documents both forms.
- New `config/skills/orchestration/scripts/wave-wait.ts` — joins N return files (`--any` returns on the first lane so its reviewer can spawn early; default timeout 600000 ms; exit 0/1/2 like `lane-wait.ts`).
- `config/skills/orchestration/references/jev-layer.md` — dispatch-time checklist gains `batch-dispatched` (all wave lanes fired before any wait).
- Post-review hardening (same day, `reviewer` approve-with-nits): the canonical lane runner clears stale return files before starting (a present file always belongs to the current run); the concurrent per-worktree setup form is pinned; `wave-wait.ts` guards unreadable files and parses `--timeout` strictly; the wait docs note the shell-timeout ceiling.
- Smoke follow-ups (same day): the canonical lane runner strips ANSI SGR from lane return captures; `lane-layout.ts` preflights foreign tab panes (fail-fast, zero mutations) and gains a best-effort rollback with empty-id guards; lane-dispatch step 3 documents the anchor-tab invariant.
- Viz pages: `docs/architecture-orchestration.html` (dependency map) and `docs/orchestration-wave-running.html` (parallel-wave runtime view) — both checker-clean and render-verified.

## 2026-09-29 — designer design-systems corpus

- Vendored 113 OpenDesign design-system packages into `config/skills/designer/references/design-systems/` (7.49 MB stripped; selection.json + PROVENANCE pin + generated INDEX/index.json).
- New `scripts/design-systems-sync.sh` (`--sync --add --report --check --index --list`); `--check` wired into `scripts/validate.sh`.
- `designer` skill: +9-line route section pointing at INDEX.md (<=2 packages per consult).
- Corpus gate fix (same day): `pkg_sha256` pins `LC_ALL=C` (collation-dependent aggregate hash passed in dev en_US.UTF-8 but failed CI under C — 113/113 `sha mismatch`); new `--rehash` regenerates PROVENANCE deterministically (guards against missing/empty package dirs, idempotent); all 113 hashes refreshed. CI-equivalent `LC_ALL=C validate.sh --ci` → 379 passed / 0 failed.

## 2026-09-29 — Fix `brainstorm-studio` frame-template placeholder collision

`scripts/frame-template.html` carried a second `<!-- CONTENT -->` token inside its own CSS comment header. `server.cjs` replaces only the *first* occurrence, so that one won: pushed screens were injected into the CSS comment block and every companion page rendered blank. Both comment lines now say "the CONTENT marker" in plain prose, leaving exactly one occurrence — the real placeholder.

- `config/skills/brainstorm-studio/scripts/frame-template.html` — 2 comment lines reworded (no behavior/template change).

Local patch to an externalized skill; `CONFIGURATION.md` unchanged (it inventories skill *sets* and wiring, not per-file patches — that belongs in this log). No commit, no push.

## 2026-09-29 — Install Cloudflare `cf` CLI via upstream activation

Cloudflare's new agent-oriented CLI (`cloudflare/cf`, open beta 1.0.0-beta.5, announced 2026-09-28) is not in nixpkgs, so it follows the fast-moving-tool policy (upstream installers, not nixpkgs): bun global install in the `upstreamInstall` activation, re-run on every hm-switch for latest upstream. Verified live before wiring: `cf --help`, `cf cli search "deploy a worker"`, `cf tools` (2936 MCP tool definitions), `bun install -g --trust cf@latest` → `~/.bun/bin/cf` 1.0.0-beta.5, bins `cf` + `cloudflare`, running on system node 24.21.0.

- `home/modules/upstream/default.nix` — new `cf` block after `jev-mcp`: `bun install -g --trust cf@latest`, `is_upstream` guard, non-blocking `warn`.
- `home/modules/manual/default.nix` — activation comment list gains `cf`.
- `config/opencode/CONFIGURATION.md` — new current-state section (what it is, install path, node >=22 runtime, community-check snapshot, no OpenCode integration yet).

Context: nixpkgs has no `cf` (checked `nix eval nixpkgs#cf` + `nix search nixpkgs 'cloudflare'` 2026-09-29 — only the old `cloudflare-cli` 5.1.7) and lags fast-moving tools, so the existing upstream pattern applies. Community check: `github.com/cloudflare/cf` 209 stars, last push 2026-09-28 (passes 100-star / 3-month bar; repo 1 week old, 1 fork — young beta).

Gates: validate.sh --ci exit 0 (38 passed / 0 failed / 4 skipped); nix fmt clean; hm-switch exit 0 (generation 170); cf 1.0.0-beta.5 runs (--version + cli search). No commit, no push.

## 2026-09-28 — `architecture-viz` vertical-fit check in overlap checker

The overlap checker only tested horizontal fit, so a node whose last text line sat flush against (or past) the bottom of its own box passed — the vertically-squashed case the 2026-09-28 hardening pass didn't cover. A vertical-fit rule closes it: node text landing within 12px of a node box's top or bottom edge is flagged. The reference file and the skill itself now carry the baseline/height recipe that produces compliant boxes, plus the explicit "boxes sized from the top only" anti-pattern, and SKILL.md routes detail graphs (the denser, tighter case) at the same sizing discipline.

- `config/skills/architecture-viz/scripts/check-svg-overlaps.py` — new vertical-fit check: last baseline within 12px of a node box's bottom (and text near the top edge) is flagged.
- `config/skills/architecture-viz/references/layout-rules.md` — baseline/height sizing recipe + the "boxes sized from the top only" anti-pattern.
- `config/skills/architecture-viz/SKILL.md` — box sizing guidance and detail-graph guidance for the tighter layout.

Gates: `validate-skills.sh --manifest config/skills/sources.json` exit 0 (37 skills, 5 pre-existing warnings). No commit, no push, no stage.

## 2026-09-28 — `call-graph` folded into `design-thinking`

One r17x entry point, per user decision. The 2026-09-24 review had kept `call-graph` standalone (real usage: 5 invocations / 3 reads), but the two skills duplicated the same paradigm and `design-thinking` already routes its other materials by reference file — the answer material now lives the same way. The gist's four files (`DESIGN_THINKING` / `OPT_DESIGN_GRAPH` / `OPT_GRAPH_PROTOCOL` / `ECALL_GRAPH_IN_YOUR_AGENTS`) now map 1:1 onto design-thinking's four references.

- `config/skills/design-thinking/references/call-graph.md` (new; was `config/skills/call-graph/references/output-format.md`, superset of the gist's ECALL file) — paradigm header added, output contract unchanged.
- `config/skills/design-thinking/SKILL.md` — router gains the answer row; description absorbs the call-graph triggers (how-it-works, caller/callee, request path, trace, upstream/downstream, Indonesian phrases) and drops the sibling pointer; `Pipelines` + `Common mistakes` gain the answer-mode lines.
- Dependents updated: `explorer` description, `brainstorm-studio`, `architecture-viz` (description + body), `researcher` agent route, `AGENTS.md` (researcher delegation + tool-selection rows; live copy updates at next hm-switch), `sources.json` keep (34→33), `CONFIGURATION.md` (researcher route row; inventory 34→33 dirs; 22→21 local; 2 r17x → 1). Stale `~/.agents/skills/call-graph` symlink removed — the live skill scan already serves the merged skill.
- Gates: `validate-skills.sh --manifest config/skills/sources.json` exit 0 (37 skills, 5 pre-existing warnings); `bash scripts/validate.sh --ci` exit 0 (38 passed / 0 failed / 4 skipped). No commit, no push, no nix rebuild, no hm-switch.

## 2026-09-28 — Enable OpenCode's built-in attention sounds (`attention.sound`)

OpenCode v2.0.18 defaults `attention.sound` and `attention.notifications` to `false`, so the built-in `opencode.notifications` TUI plugin (`packages/tui/src/feature-plugins/system/notifications.ts`, `attention.ts`) was silent. Meanwhile Luvus 0.14.2 never queues its own cues for panes whose state is written by `agent.report` / `integration_report` — which is every pane the `opencode.pulse` module publishes — so neither the Luvus blocked nor the done cue fired. `attention.sound: true` turns on the OpenCode-side cue instead: question / permission / done / subagent_done / error. It is independent of Luvus's own notification sounds, which stay enabled. `attention.notifications` stays off. The same edit synced the previously live-only `session` block (`permissions: "autoaccept"`, `thinking: "show"`) from the live file into the repo copy, so both copies are now byte-identical.

- `config/opencode/cli.json` — gains `attention: { "sound": true }` and the `session` block (live copy matched).
- `config/opencode/CONFIGURATION.md` — new `### TUI prefs (cli.json)` subsection with the current file contents and the cue/independence notes; no dated entry added there (that file is current-state only).

No commit, no push, no nix rebuild, no hm-switch.

## 2026-09-28 — Add `build` to jg/Jev routing docs

The built-in `build` agent already held the widest permissions — `opencode.jsonc` sets `default_agent: "build"` with `"build": { "mode": "all" }` and no permission envelope, so it inherits the global `permission: allow` (shell `*`, `execute`, every MCP tool including `codegraph_*` and `jev-mcp_*`) — but the jg/Jev routing docs only listed the custom agents. This documents `build` explicitly so the routing rules are complete for it; no config change (no `build.md`, `opencode.jsonc` untouched).

- `config/opencode/AGENTS.md` — jg routing matrix gains a `build` row — blanket allow (global `permission: allow`; no agent envelope) — with the same universal order; Jev direct-call list now names the built-in `build` as reaching jev via the blanket allow, distinct from the nested `jev-mcp_*` envelopes.
- `config/opencode/CONFIGURATION.md` — agent-prose "other agents cannot call it" corrected (build can, via blanket allow); per-agent table gains a `build` row (built-in, `mode: all`, blanket allow, routing documented now); § Behavior search Permissions + Codegraph grants bullets note build's blanket-allow access; AGENTS.md digest enumerations include build.
- `config/opencode/opencode.jsonc`, `config/opencode/agents/` — untouched (no `build.md` created).

No commit, no push, no nix rebuild.

## 2026-09-28 — Harden `architecture-viz` verify loop; skill committed

The skill's mandatory verify loop was only as trustworthy as its checkers, and review found both could bless a broken map. `render-check.sh` happily reused a stale PNG from a previous edit, so a changed template could be "verified" against the old render; it now fails when the screenshot is older than its input. `check-svg-overlaps.py` was hardened to parse what it actually documents — compact path syntax (`M x y L x y …`), a count guard against a truncated element list, segment-through-node-box intersection, and exit codes `0` clean / `1` overlaps found / `2` checker error, with no raw tracebacks leaking to the caller. The false-clean routes those two gaps opened are closed. The checker's required DOM contract is now documented, and the eval suite follows the repo convention (notes + assertions + generated fixtures + README, 5 evals including a non-trigger and a scale case) instead of a bare spec list. This commit lands the previously-untracked `config/skills/architecture-viz` dir, so the `skillsLinks` activation owns the symlink rather than a manual one.

- `config/skills/architecture-viz/scripts/render-check.sh` — freshness guard; a PNG older than the template aborts the verify loop.
- `config/skills/architecture-viz/scripts/check-svg-overlaps.py` — compact-path parsing, count guard, segment-through-node-box, rc 0/1/2, no tracebacks.
- `config/skills/architecture-viz/references/layout-rules.md` — documents the DOM contract the checker parses.
- `config/skills/architecture-viz/evals/{evals.json,setup_fixtures.sh,README.md}` — 5 evals (non-trigger + scale included) with notes, assertions, generated fixtures.
- `config/opencode/CONFIGURATION.md` — local-authored viz entry notes the hardened checker + committed dir.

Gates: `validate-skills.sh --manifest config/skills/sources.json` exit 0 (38 skills, 5 pre-existing warnings), `--dir config/skills/architecture-viz --strict --verbose` 0 warnings, `check-svg-overlaps.py assets/template.html` rc 0, `python3 -m json.tool evals/evals.json` OK. Committed, not pushed.

## 2026-09-28 — Add `architecture-viz` skill; sync vision model docs to `mimo-v2.5`

New local-authored skill `config/skills/architecture-viz` (34th committed dir; 22 local): turns a codebase into a self-contained HTML architecture map — hand-authored SVG dependency graph, boot timeline, subsystem panels, watch items — with the layout discipline learned from the CookingGame viz iteration (wide corridors, orthogonal elbows, labels attached to their own segment) plus a mandatory verify loop. Bundles `scripts/check-svg-overlaps.py` (deterministic label/line/box/arrowhead lint), `scripts/render-check.sh` (headless chromium screenshot), `references/layout-rules.md`, `assets/template.html`, `evals/evals.json`. Wired as `~/.agents/skills/architecture-viz` → repo path via a manual symlink matching the `skillsLinks` activation; `validate-skills.sh --manifest` green (38 skills), the new skill strict-clean.

- `config/opencode/agents/vision.md` — no change: already pins `opencode-go/mimo-v2.5` (dotfiles == live, confirmed by diff; the stale CONFIGURATION text was the drift, not the config).
- `config/opencode/CONFIGURATION.md` — vision model references (agent-list prose + agent-table row) corrected `mimo-v2.6-flash` → `mimo-v2.5`; committed-skills counts 33→34 dirs / 21→22 local; local-authored list gains the viz skill.
- `config/opencode/AGENTS.md` — Vision Delegation names the pinned model instead of "model-agnostic — inherits the session model".
- `config/opencode/opencode.jsonc`, `config/skills/sources.json` — untouched.

No commit, no push, no nix rebuild — `~/.config/opencode/{AGENTS,CONFIGURATION}.md` stay on the current store build until the next hm-switch (the vision pin itself was already live). The user preference is also encoded in the skill: vision delegation names `opencode-go/mimo-v2.5`.

## 2026-09-28 — Grant `codegraph` to `designer`; annotate `steward` as codegraph-free

Resolves the doc-vs-enforcement gap left by the jg expansion: the universal fallback order (`jg → codegraph → grep/glob`) claims a codegraph rung that the `steward` and `designer` permission envelopes did not actually have (neither holds `execute` nor `codegraph_*`). Jev judgment `add_designer_only` 0.73 — designer benefit 0.77, steward benefit 0.27 (no). `steward` keeps no codegraph and its matrix row now says so instead of claiming the rung.

- `config/opencode/agents/designer.md` — added `execute` / `*` and `codegraph_*` / `*` allow rules after the `skill` allow (Code Mode needs both: `execute` to reach the namespace, `codegraph_*` to pass the deny-all base for the nested call); body routing line notes the `tools.codegraph.codegraph_explore` path. Design-only boundary and `edit` rules untouched.
- `config/opencode/AGENTS.md` — routing matrix: `designer` row now records the `execute` + `codegraph_*` grant; `steward` row Order cell is `jg when authed → grep/glob (no codegraph permission)`.
- `config/opencode/CONFIGURATION.md` — `designer` agent-table row lists the codegraph/`execute` grant and keeps `jg → codegraph → grep/glob`; `steward` row states no codegraph grant; § Behavior search gained a **Codegraph grants** bullet listing which agents hold the grant (designer in, steward out) with the Jev numbers.
- `config/opencode/opencode.jsonc` — untouched.

No commit, no push, no nix rebuild. `scripts/validate.sh` green.

## 2026-09-28 — Add `designer` to `jg` routing (exclusion reversed)

The earlier 2026-09-28 `jg` expansion excluded `designer` as "not a code-lookup agent". A Jev re-judgment overrules that: designer genuinely benefits from jg (0.91), grep/glob alone is insufficient (0.24), and `include_narrow` scored 0.95 at confidence 0.93. Reason: designer reviews implementations for design drift, responsiveness, and accessibility, and grounds specs in existing UI code — both need codebase search beyond grep/glob.

- `config/opencode/agents/designer.md` — added the two allow rules (`shell` / `jg *`, `shell` / `command -v jg`) directly after the `shell: *` ask, so later specific rules override the ask and jg is frictionless; body gained one routing line (jg when `command -v jg` succeeds and it is authenticated → else codegraph → `grep`/`glob`). Design-only / never-edit-implementation boundary untouched.
- `config/opencode/AGENTS.md` — routing matrix row `designer`/`vision` split: `designer` gets its own row matching `reviewer` (`shell: *` ask with explicit `jg *` + `command -v jg` allow, frictionless), `vision` keeps no grant (image-only, no shell, not applicable).
- `config/opencode/CONFIGURATION.md` — `designer` agent-table row notes the narrow jg grant and first-rung routing; § Behavior search `Permissions` bullet and the § Summary agent list now include `designer` among the narrow-grant agents.
- `config/opencode/opencode.jsonc` — untouched.

Routing order unchanged for the set: `jg` (installed AND `jg doctor` authenticated) → codegraph `codegraph_explore` (`.codegraph/` present) → `grep`/`glob`. No commit, no push, no nix rebuild.

## 2026-09-28 — Expand `jg` routing to `architect`/`reviewer`/`steward`

Drift found: the `AGENTS.md` § "Behavior search (`jg` — jevgrep)" routing matrix claimed `architect`/`reviewer`/`designer`/`steward` had "no jg grant", but enforcement disagreed — `steward`'s `shell: *` allow let jg run, `reviewer`/`designer` `shell: *` ask silently blocked frictionless jg, `architect` had no shell at all so jg was impossible. Goal: jg effectively used across the code-lookup agents. Jev judgment `expand_narrow_grants`, confidence 0.99, P=1.00.

- `config/opencode/agents/architect.md` — added narrow `shell` allow for `jg *` + `command -v jg` after the `execute` allow (its first shell capability); body routing line added after the Read-only paragraph. Read-only + Code Mode caveats intact.
- `config/opencode/agents/reviewer.md` — added the same two allow rules directly after the `shell: *` ask (later specific rules override the ask); body routing line added. Full-prose output mandate intact.
- `config/opencode/agents/steward.md` — no permission change (`shell: *` already allows jg); body routing line only.
- `config/opencode/AGENTS.md` — routing matrix rewritten from 3 data rows to 6: `swe`, `researcher`, `architect`, `reviewer`, `steward`, `designer`/`vision`.
- `config/opencode/CONFIGURATION.md` — agent-table rows for `steward`/`architect`/`reviewer` and the § Behavior search `Permissions` bullet updated; the § Summary sentence no longer says "narrow `shell` grant for `researcher` only".
- `config/opencode/opencode.jsonc` — untouched.

`designer` deliberately excluded: not a code-lookup agent. Routing order for the expanded set: `jg` (installed AND `jg doctor` authenticated) → codegraph `codegraph_explore` (`.codegraph/` present) → `grep`/`glob`. No commit, no push, no nix rebuild.

## 2026-09-28 — Remove `davila7-claude-code-templates` source entry

`config/skills/sources.json`: the `davila7-claude-code-templates` block (repo, `game-development` skill, scope `project`) removed — user reports the source is no longer used. Sources 21 → 20.

- No orphan cleanup: `game-development` was never in `keep`/`keepNested`, no `config/skills/game-development/` dir, no symlink, no other file (md/sh/json/nix) referenced the repo or the skill.
- `config/opencode/CONFIGURATION.md` needed no edit (never mentioned the entry).

Gates: `python -m json.tool` OK, `scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0 (37 skills, 5 pre-existing warnings), `grep -c "davila7/claude-code-templates" config/skills/sources.json` 0. No commit, no push.

## 2026-09-28 — Remove `Unity-Technologies-skills` source entry entirely

`config/skills/sources.json`: the `Unity-Technologies-skills` block (repo, 22 skills, ondemand note) removed — zero mentions left, no per-project repo record. Local project use is raw `npx skills add Unity-Technologies/skills` only. `CONFIGURATION.md` needed no edit (never mentioned the entry). Gates: `python -m json.tool` OK, `scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0 (37 skills, 5 pre-existing warnings), `grep -ri unity config/skills/sources.json` 0. No commit, no push.

## 2026-09-28 — Drop `arvindrk-extract-design-system-wired` source entry

Tombstone removed; upstream never re-added. No behavior change.

- `config/skills/sources.json`: removed source `arvindrk-extract-design-system-wired` (repo `arvindrk/extract-design-system`, scope already `dropped` since 2026-09-24). Sources 20 → 19 (working-tree count; the 2026-09-24 removal of `obra-superpowers-wired` is uncommitted).
- No orphan cleanup needed: `extract-design-system` was never in `keep`, no `config/skills/extract-design-system/` dir (removed 2026-09-24), no `~/.agents/skills/extract-design-system` symlink, no other file references it.
- `config/opencode/CONFIGURATION.md` counts unchanged (33 dirs / 21 local / 12 wired — entry described a source record, not a dir).

## 2026-09-28 — Nuke local-infra skills `lexa-cli` + `docs-hub`

Two unused local-authored skills removed; committed skill set 35 → 33 dirs (23 → 21 local, 12 wired unchanged). Nothing routes to them after the repoints below.

- `config/skills/lexa-cli/` + `config/skills/docs-hub/` (`git rm -rf`, staged; `docs-hub` carried `agents/openai.yaml`, `private_SKILL.md`, `scripts/list_docs.py`). `lexa-cli` removed wholesale (SKILL + tree).
- `config/skills/sources.json`: `keep` 35 → 33 (drop `lexa-cli`, `docs-hub`). JSON re-validated with `python3 -m json.tool`.
- `config/skills/steward/SKILL.md`: docs-sync route repointed to `documentation` only (dropped the `docs-hub` publish cell at the chore table); §2 requires list drops `docs-hub` (line 66).
- `config/opencode/CONFIGURATION.md`: committed-skills counts 35 → 33 dirs, local 23 → 21; local-infra group now `transcribe`/`nix`.
- `~/.agents/skills/`: removed the stale per-skill symlinks `lexa-cli` + `docs-hub` (both were dangling `-L` links into the deleted repo dirs; no real dirs touched).
- Gates: `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0; `bash scripts/validate.sh` all pass. No commit, no push.

## 2026-09-28 — Unity skills `project` → `ondemand`; 22 global copies removed

Unity-Technologies/skills (22 skills) no longer install globally on hm-switch — they are per-project only now.

- `config/skills/sources.json`: `Unity-Technologies-skills` scope `project` → `ondemand` (skills list, repo, per-project note preserved; note now names `--source Unity-Technologies-skills`).
- `scripts/skills-sync.sh`: `_scope_filter` accepts a space-separated scope list; `--source` matches `project` + `ondemand` (new `SELECTABLE_TSV`), `--all`/`--global` bulk stay `project`-only; error text now "no project/ondemand source matches".
- `scripts/validate-skills.sh`: `ondemand` added to the accepted scope set (was rejecting the Unity entry).
- `~/.agents/skills/`: backed up 22 real Unity dirs to `~/.agents/skills.backup/unity-2026-09-28/` and removed them from the global root (guard: `[ -d ] && [ ! -L ]`; no symlinks touched).
- Gates: `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0. `bash scripts/skills-sync.sh --global --check` still exits 1 but reports **no Unity line** — missing count dropped 55 → 33, exactly the 22 Unity skills; the remaining 33 are pre-existing unrelated drift (cloudflare `sandbox-sdk`, `game-development`, nextlevelbuilder, openai, paramchoudhary, vercel, wexxwuther, vasilyu never globally installed). No commit.
- Per-project restore: `bash scripts/skills-sync.sh --source Unity-Technologies-skills --project <dir>`.

## 2026-09-28 — Phase 3: de-wire remaining `obra/superpowers` set (obra wired 0); `writing-plans` reauthored local bare

Third and final de-wiring pass. Six verbatim upstream copies with 0 loads were deleted outright; `writing-plans` stays under its own name as a local bare skill. `obra/superpowers` now has 0 wired skills.

| Upstream (removed) | Result |
|---|---|
| `brainstorming` | deleted (superseded by `brainstorm-studio`) |
| `finishing-a-development-branch` | deleted (integration menu folded into `git-workflow`) |
| `subagent-driven-development` | deleted (handoff now `orchestration`) |
| `systematic-debugging` | deleted |
| `test-driven-development` | deleted |
| `writing-skills` | deleted |
| `writing-plans` | local bare (name kept) |

- `config/skills/`: reauthored `writing-plans/SKILL.md` bare (save path `.agents/plans/YYYY-MM-DD-<feature-name>.md`, handoff to `orchestration`, no `superpowers:` refs; `plan-document-reviewer-prompt.md` kept). Deleted `brainstorming/`, `finishing-a-development-branch/`, `subagent-driven-development/`, `systematic-debugging/`, `test-driven-development/`, `writing-skills/` (`git rm -r`, staged).
- Repoints (before delete): `skill-first` (`brainstorming`→`brainstorm-studio`; `systematic-debugging`→prose); `git-workflow` config + `.agents` copies (finishing menu inlined compact as the integration menu); `steward` push/PR row drops the finishing skill; `brainstorm-studio` description drops the plain-`brainstorming` pointer; `docs-hub` SKILL + `private_SKILL` drop the dead `docs/superpowers` plan pointer; `omp/agents/brainstormer.md` autoload + deferral → `brainstorm-studio`; `CONFIGURATION.md` wiring drops the "defers core process to `brainstorming`" clause.
- `config/skills/sources.json`: `keep` 41 → 35 (remove 6); `obra-superpowers-wired` entry deleted; `obra-superpowers-dropped` extended to all 14 upstream skills with the phase-3 note. Validated with `python3 -m json.tool`.
- `config/opencode/CONFIGURATION.md`: counts 41 → 35 dirs (22 local / 19 wired → 23 local / 12 wired), obra wired 7 → 0, `writing-plans` added to the local process group.
- Gates: `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0; `bash scripts/validate.sh` all pass.
- **Reload required**: `hm-switch` to drop the stale `~/.agents/skills/` symlinks — not run in this change. No commit made.

## 2026-09-28 — Phase 2: drop 3 dead upstream skills, reauthor `verification-before-completion` as local `completion-verification`

Second de-wiring pass over the `obra/superpowers` wired set. Four verbatim upstream copies had 0 loads ever; three were deleted outright, the fourth — a live gate referenced by name — was re-authored as a local bare skill.

| Upstream (removed) | Result |
|---|---|
| `dispatching-parallel-agents` | deleted (dead) |
| `using-git-worktrees` | deleted (dead) |
| `executing-plans` | deleted (dead) |
| `verification-before-completion` | local bare `completion-verification` |

- `config/skills/`: created `completion-verification/SKILL.md` (~28 lines, bare — no scripts, no `superpowers:` prefix; description kept verbatim; evidence-before-claim gate: run command, read output, then claim). Deleted `dispatching-parallel-agents/`, `using-git-worktrees/`, `executing-plans/`, `verification-before-completion/` (`git rm -r`, staged).
- Repoints: `steward/SKILL.md` (gate row + requires list), `systematic-debugging/SKILL.md`, `writing-skills/SKILL.md` `verification-before-completion` → `completion-verification`. `writing-plans/SKILL.md` and `subagent-driven-development/SKILL.md` dropped all `executing-plans` / `using-git-worktrees` refs to plain prose (no replacement skill this phase). No remaining refs to the 3 deleted names.
- `config/skills/sources.json`: `keep` 44 → 41 (remove 4, add `completion-verification`); `obra-superpowers-wired.skills` 11 → 7; `obra-superpowers-dropped` gains the 4 names + phase-2 note. Validated with `python3 -m json.tool`.
- `config/opencode/CONFIGURATION.md`: counts 44 → 41 dirs (21 local / 23 wired → 22 local / 19 wired), `obra` 11 → 7, `completion-verification` added to the local process group.
- Gates: `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0; `bash scripts/validate.sh` all pass.
- **Reload required**: `hm-switch` to drop the stale `~/.agents/skills/` symlinks and pick up `completion-verification`, plus an opencode restart — neither run in this change. No commit made.

## 2026-09-28 — De-wire three `obra/superpowers` process skills into local bare copies

`obra/superpowers` wired set 14 → 11. Three skills the repo carried as verbatim wired copies were re-authored as local bare skills so their process can evolve in-repo without the `--wired --force` overwrite hazard:

| Wired (removed) | Local bare (new) |
|---|---|
| `using-superpowers` | `skill-first` |
| `requesting-code-review` | `review-request` (keeps `code-reviewer.md` inside) |
| `receiving-code-review` | `review-response` |

- Why: they route core behavior by name across agents and `AGENTS.md`, so they must be editable in-repo; the wired copies pinned an upstream we do not control and `--wired --force` would clobber local edits. Bare rewrites drop the `superpowers:` prefix and the `references/` platform files.
- `config/skills/`: created `skill-first/`, `review-request/{SKILL.md,code-reviewer.md}`, `review-response/`; deleted `using-superpowers/`, `requesting-code-review/`, `receiving-code-review/`.
- Repoints: `subagent-driven-development/SKILL.md` `../requesting-code-review/code-reviewer.md` → `../review-request/code-reviewer.md` (4 refs, incl. the final-review wording); `executing-plans/SKILL.md` dropped the `../using-superpowers/references/` parenthetical; `writing-skills/SKILL.md` replaced two dead `references/` links with plain-text runtime-dir guidance.
- `config/skills/sources.json`: `keep` swaps the 3 names for the 3 new ones (still 44 dirs); `obra-superpowers-wired.skills` 14 → 11; new provenance source `obra-superpowers-dropped` (scope `dropped`) records the three upstream skills and the replacement. Validated with `python3 -m json.tool`.
- `config/opencode/CONFIGURATION.md`: counts updated to 21 local / 23 wired (was 18/26), `obra` 14 → 11, new names added to the local process group.
- Gates: `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0; `bash scripts/validate.sh` all pass.
- **Reload required**: the new skills need a `hm-switch` (recreates the `~/.agents/skills/` symlinks; the 3 stale ones were removed here) and an opencode restart — neither run in this change. No commit made.

## 2026-09-28 — `jg` pilot findings folded into routing docs

Pilot: `.tmp/pilot-jg.md` (jg 0.4.2, dotfiles repo + one unindexed scratch project; `jg doctor` pass — auth now done). No permission or routing-order change; this is a correctness patch to how the existing rung is judged.

- `End context.` is **not** a completeness sentinel — SIGINT (rc 130) partial output ends with it. Callers must gate on the exit code: `0` complete, `2` incomplete, `1` failed, `130` interrupted. rc 2 was not reproducible; treat missing context as unknown.
- Validation/usage errors print to **stdout, not stderr** (stderr empty) — a stdout-only parser can read an error line as context.
- rc 0 with **locations-only** results is not an answer: a config question returned 23 correct file leads and 0 source excerpts, so the follow-up grep was still needed. Locations-only → drop to `grep`/`glob`.
- **codegraph is blind to JSONC/Markdown config** (no symbol entries for `opencode.jsonc` / agent MD) and returned unrelated plugin TS for a config question. Config-shaped questions go straight to grep; codegraph stays for real code.
- Cost 3 s (small tree) → 31–41 s (this repo); `--concurrency 1` ~33% slower, no quality gain. `jg` ignores the codegraph index entirely (works unindexed).
- Takes effect at the next `hm-switch` (agent prompt files are symlinked into `~/.config/opencode/agents/`); no opencode restart needed for prompt-only edits.
- Takes effect at the next `hm-switch` (agent prompt files are symlinked into `~/.config/opencode/agents/`); no opencode restart needed for prompt-only edits.
- Touched: `config/opencode/AGENTS.md` § Behavior search (4 new rules: exit codes, stdout errors, locations-only fallback, codegraph config blindness), `config/opencode/CONFIGURATION.md` § Behavior search (auth now verified, exit-code + evidence-quality bullets, routing line notes the gate).

## 2026-09-28 — Behavior search `jg` (jevgrep) wired into agents

- Installed `jg` 0.4.2 from npm `@dzhng/jevgrep` to `~/.local/bin` (`npm install -g --prefix $HOME/.local`); a plain global install fails `EACCES` on `/usr/lib/node_modules`. Requires Node 22+ (v24.21.0 present). Not Nix-managed.
- Installed the `jevgrep` skill globally: `npx skills add dzhng/jevgrep --skill jevgrep --global --yes` → `~/.agents/skills/jevgrep`. Recorded in `config/skills/sources.json` as `dzhng-jevgrep` (scope `project`, `updated` bumped to 2026-09-28) so `scripts/skills-sync.sh --source dzhng-jevgrep` restores it. Note: `npx skills add --global` is the CLI's global-install flag; the recorded scope is `project`, and `skills-sync.sh --global` includes the project scope in addition to user scope.
- **Auth is pending and is the user's step**: `jg doctor` reports `Run jg auth or use jg auth --provider NAME --stdin.` The user runs `jg auth --provider opencode` (or the `--stdin` form); no agent runs it or handles the secret. Until then jg falls through to the fallback chain.
- `config/opencode/agents/researcher.md`: added `shell` allows for `jg *` and `command -v jg` only — the first shell access in that envelope; every other shell command stays denied. Prompt boundary line updated from "you have NO `shell`" and the inline-tool list now names jg.
- `config/opencode/agents/swe.md`: one routing line (jg first when `command -v jg` succeeds, else codegraph → `grep`/`glob`); permission envelope unchanged.
- `architect`/`reviewer`/`designer`/`steward` untouched — no jg grant.
- `config/opencode/AGENTS.md`: new § Behavior search (`jg` — jevgrep) with the per-agent routing matrix and the universal fallback order (jg → codegraph → `grep`/`glob` → `researcher`).
- `config/opencode/CONFIGURATION.md`: new § Behavior search section, plus the researcher and swe table rows and the AGENTS.md section list updated.

## 2026-09-27 — Share OpenCode MCP servers with Codex

- Added `home/modules/codex/default.nix`, imported by `home/common.nix`; Home Manager activation idempotently registers `browser-use`, `codegraph`, and `jev-mcp` with Codex via `codex mcp add`, preserving unrelated `~/.codex/config.toml` settings.
- Browser-use uses `browser-use-mcp` (key from `~/.config/browser-use/key`) with the existing localhost proxy/model settings; codegraph and jev-mcp use their bun-global executables.

## 2026-09-26 — Luvus `opencode.depth` module extracted to standalone repo, renamed `opencode.pulse`

- The Luvus module formerly vendored at `config/luvus/modules/opencode-depth/` is now a standalone publishable project at `~/projects/luvus-opencode-pulse` (the repo root is the module root); the vendored copy was deleted from dotfiles.
- Module id renamed `opencode.depth` → `opencode.pulse`, display name "OpenCode Pulse", default `source` setting `opencode/pulse`; state dir `opencode.pulse`, dock row id `pulse`, watcher log `opencode-pulse.watcher.log`.
- Dotfiles home-manager activation `home.activation.luvusOpencodePulseModule` (`home/modules/luvus/default.nix`) now links `$HOME/projects/luvus-opencode-pulse` and probes `luvus module info opencode.pulse`. Unchanged semantics: warn-only, `$DRY_RUN_CMD`-gated, no-op when already linked to that path.

## 2026-09-26 — `opencode.depth` fallback location tagging (PR #14)

- `client.listShellsWithLocation()` returns the `/api/shell` envelope's `location.directory` alongside the shells; the existing `listShells()` delegates to it with an unchanged return shape.
- The zero-directory unscoped fallback now tags the shells it returns with that envelope location via `reconcileShellsByDirectory`, so the directory enters `trackedShellDirectories` and a later scoped empty response drops them normally. Fixes the phantom-`working` case: a missed `shell.exited` on a fallback-tracked shell no longer retained a stale live shell, because the directory was known but untracked.
- A `null` envelope location keeps the previous behavior — the `hasDirectorylessShells()` skip still protects a truly location-less fallback.
- Proofs: test-toggle runs over `config/luvus/modules/opencode-depth/` — the new fallback-tagging cases fail with tagging disabled and pass with it enabled; the existing `hasDirectorylessShells()`-skip case still fails when the skip is removed and passes when restored.
- Merged as PR #14 (squash `c1e65b2`).

## 2026-09-26 — `opencode.depth` hardening (PR #13)

- `unmappedRoots()` is now subtree-scoped for live-work presence: a headless root stays in the dock/monitor while any descendant holds a live shell or is active, past the 120 s done window. The done window itself stays root-only, so an idle long-terminal root still disappears as before. This retires the PR #12 limit "`unmappedRoots()` still ignores live shells".
- The zero-directory unscoped `GET /api/shell` fallback reconcile is now skipped while any tracked shell has no known directory. Without that guard, a successful empty response to the unscoped listing could wipe a live shell that simply had no directory known yet.
- `shellDirectories()` ordering made explicit: tracked-shell directories first, then event directories, then session directories, deduped and sliced at 16 — so a shell's own directory survives the cap when the shell is live.
- Each fix has a regression test, verified failing before the fix and passing after.
- Merged as PR #13 (squash `b18c44a`).

## 2026-09-26 — `opencode.depth` live-shell tracking (PR #12)

- `opencode.depth` now treats any live shell of a mapped session tree as `working`, so a pane no longer falls to `done`/`idle` when the execution goes terminal while a shell is still running. Tracking is incremental over SSE: `shell.created` adds (`data.info.metadata.sessionID` + `data.info.id` + `location.directory`), `shell.exited` removes (`data.id`), `shell.deleted` is ignored.
- Backfill/reconcile uses the **location-scoped** shell endpoint — `GET /api/shell?location[directory]=<enc>`, one request per known directory (the session's `location.directory` plus every directory seen in a `shell.created` event), deduped and bounded at 16 with the remainder sliced. Gotcha: the unscoped listing is not a valid substitute, so a directory that fails to answer keeps its already-known shells while a successful empty response drops only that directory's shells. The merged result is guarded by a monotonic `shellVersion`, so an exit delivered over SSE mid-fetch can never be resurrected by a stale list.
- Limits corrected: the earlier "a detached background shell is unobservable" claim is now wrong. The model-facing shell tool cannot request `background: true` at all — only harness-only shells run detached — and the public shell payload carries no background/foreground discriminator, so all live shells count as working. `unmappedRoots()` still ignores live shells, so a lane held only by a shell can be hidden from the dock after the 120 s terminal window. Reviewer NITs accepted (zero-directory fallback, >16-directory slicing).
- Merged as PR #12 (squash `5fcfa8d`).

## 2026-09-26 — `opencode.depth` Luvus module (PR #11)

- New Luvus module `config/luvus/modules/opencode-depth/` (Bun/TS) — watches OpenCode's public HTTP/SSE surface and publishes **authoritative** pane status through UHP `agent.report` (authority `integration_report`, source `opencode/depth`), plus per-child/headless-lane dock rows, Luvus Bar counts, and aggregate AGENTS titles. Pane status is now authoritative (`integration_report`) instead of Luvus's native screen scraping; the stock `luvus-v2` integration keeps reporting root-session identity only (ownership; luvus-managed, untouched).
- Activation: `home.activation.luvusOpencodeDepthModule` in `home/modules/luvus/default.nix` links the module when unregistered or linked elsewhere — warn-only, never fails the switch. Watcher starts detached via the `[[startup]]` launcher (atomic pidfile, single-instance, revived by the `pane.created`/`pane.closed` hooks). Commands: `luvus module run opencode.depth start|stop`; monitor pane opens manually (`luvus module pane open opencode.depth monitor --placement overlay`). Settings: `source`/`ttl_s` (≥60s, default 900)/`max_rows`/`bar`/`title`.
- Known limits: a detached background shell (`bash` with `background: true`) is unobservable (background *subagent* sessions are mapped via `parentID`); durable-log replay is resync-via-poll; `blocked` from permission requests is not reproducible under the global `permission: allow`.
- Merged as PR #11 (squash `f3ffcbe`).
- Later superseded: the module now also reports `blocked` for a pending server-visible `question` form (`metadata.kind = "question"`), which still fires under the global `permission: allow`.

## 2026-09-25 — reviewer low-confidence escalation cap + eval-7-standard

- Skill revision `248862f4` (live) changed the Depth routing rule: confidence below 0.6 escalates one tier, **capped at `standard`** unless a risk area is present — uncertainty alone is not a reason for a deep hunt. Rationale: the previous free escalation burned deep-hunt budget on ambiguous-but-benign changes.
- Eval suite grew 7 → 8 cases. `eval-7-standard` added: moderate no-risk warehouse refactor; asserts MED edge findings, a test gap, no SEV, and APPROVE / APPROVE WITH NITS.
- Eval files touched: `config/skills/reviewer/evals/setup_fixtures.sh` (+ eval-7 fixture block), `config/skills/reviewer/evals/evals.json` (+ case 7), `config/skills/reviewer/evals/README.md` (+ fixture row, routing-verification section).
- Validation after `opencode reload`: clean 8-case run, 36/36 assertions pass. Routing observed — deep: eval-0, eval-1; standard: eval-2, eval-3, eval-6, eval-7; quick: eval-5; none: eval-4. All three tiers now exercised.
- Files: `config/opencode/CONFIGURATION.md` (reviewer depth-routing entry: escalation cap + 8-case/36-assertion suite), `docs/configuration-changelog.md`. No commit, no push.

## 2026-09-25 — reviewer skill depth routing and Jev cross-checks

- Reviewer skill revision `f93f1a18` added diff-size/risk depth calibration, tool-call hygiene, and clean-review output budget; revision `cbe5f8e6` is final and live.
- Final behavior: one `jev_classify` over the change summary routes `quick` / `standard` / `deep`; risk overrides routing, with security, money, or data-integrity hunks forced to `deep`; escalation is allowed, de-escalation is not. Advisory Jev cross-checks use one findings `jev_ask` for SEV/MED reports or standard/deep reports with findings; quick + NIT-only skips it. Jev unreachable means manual routing.
- OpenCode caches skills server-side. After any skill edit, run `opencode reload` or new sessions may execute the stale cached copy; this silently invalidated two eval iterations.
- Validation: reviewer 7-case eval suite passed 32/32 on final revision.
- Files: `config/opencode/CONFIGURATION.md`, `docs/configuration-changelog.md`.

## 2026-09-25 — plugin bun tests wired into validation

- `scripts/validate.sh` now runs the scoped `gh`, `opencode-go-limit`, and `opencode-subagents` bun suites as one check. Missing bun SKIPs; test failures FAIL. Closes researcher-speedup follow-up left open after PR #10.

## 2026-09-25 — opencode-go-limit poll cadence

- `opencode-go-limit` footer poll cadence changed from 60s to 5min. `session.idle` refresh trigger retained.

## 2026-09-24 — entries moved from CONFIGURATION.md "Recent changes" (2026-11-25)

- 2026-09-24 — **Revert: `luvus-state` overlay plugin removed; stock luvus opencode V2 integration only.** Why: user preference for the upstream integration. What changed: `cli.json` plugins back to `["./luvus-v2"]` (live + repo), repo `config/opencode/luvus-state/` deleted, live `~/.config/opencode/luvus-state/` deleted, `opencodeSyncLuvusState` activation removed from `home/modules/opencode/default.nix`. State now comes from the stock `luvus-v2` integration (ownership-only; state screen-scraped). Consequence: the false done/blocked cues on background subagents / unfocused tabs that the overlay fixed may return; cues are currently enabled (`sound_on_done`/`sound_on_blocked` = true). `luvus-v2` untouched (luvus-managed). No hm-switch, no TUI restart, no commit this session. Keeps the 2026-09-24 overlay entry below as history.

- 2026-09-24 — **fix(opencode-subagents): resumed subagents show as running.** Why: OpenCode v2 keeps the last idle `outcome` on a session and never clears it on resume; `subagentStatus` checked `outcome` before the live status, so a resumed (done→running) subagent stayed "done" in the sidebar label, running-first ordering, and the "N run" aggregate. Fix: live running takes precedence; `outcome` applies only when not running. Tests: regression cases for resumed-after-failed/interrupted/succeeded — `bun test` 62 pass / 0 fail. Files: `config/opencode/plugins/opencode-subagents/{types.ts,variants.test.ts}`, this file.

- 2026-09-24 — dotfiles-local git-workflow override: new project-local skill `.agents/skills/git-workflow/SKILL.md` (mirrors the global skill with control-checkout amendments — work in the main worktree commits directly on `main`, no branch/PR; worktree-isolated work keeps branch → push → PR → merge; releases direct in the control checkout, tag after). The global skill stays strict for other projects. `.gitignore` gains a tracked-path exception for hand-authored overrides under `.agents/skills/` (upstream-installed skills stay ignored). Files: `.agents/skills/git-workflow/SKILL.md`, `.gitignore`, this file.

- 2026-09-24 — **New `luvus-state` overlay plugin: authoritative agent state reported to Luvus via `agent.report` (stops screen-scraping).** Why: OpenCode V2 screen-scraped state reported false done while a background subagent ran — repro 2026-09-24 00:00:04 local, `state_source: no_positive_state_evidence` — plus a late blocked cue that only appeared on tab visit. What it does: reports agent state with precedence `blocked > working > done-edge > idle`, cold-hold, coalescing/backoff/lease heartbeat, source `opencode.state`. Files: `config/opencode/luvus-state/{package.json,reducer.js,transport.js,tui.js,reducer.test.js,reporter.test.js}`; new `opencodeSyncLuvusState` cmp-guarded activation in `home/modules/opencode/default.nix` (real files, like the other plugins — bun/opencode resolve imports from realpath); registered in `cli.json` as `"plugins": ["./luvus-v2", "./luvus-state"]`. Tests: `bun test` in the live dir — 22 pass / 0 fail (reducer + reporter). `luvus-v2` stays luvus-managed/untouched. Stopgap until the plugin is verified live: `~/.luvus/config.json` `notifications.sound_on_done`/`sound_on_blocked` = `false` (temporary mute of the false cues). **Form-sync fix + live verification passed**: live `tui.js` now issues `session.form.sync` before `list` — the stale cached form had pinned a false `blocked`; repro2 held `working` (authority `integration_report`) for the full 88s window covering a 75s background subagent, zero false done; cues re-enabled (`sound_on_done`/`sound_on_blocked` back to `true`) after verification. Live `CONFIGURATION.md` picks this entry up at the next hm-switch (nix-store symlink; no switch run this session); repo dir `config/opencode/luvus-state/` needs `git add` before that switch (untracked files are invisible to the flake).

- 2026-09-24 — model switch: every current-state `opencode-go/mimo-v2.5` pin → `opencode-go/mimo-v2.6-flash` (researcher #medium, steward #low, vision #none, built-in explore #none); the custom `none`/`low`/`medium` reasoning-effort variants moved to `providers.opencode-go.models."mimo-v2.6-flash".variants`. Same price tier (0.14/0.28 per M); the 30.1k req/5h quota figure is carried over from v2.5 and unverified for v2.6-flash. omp vision: `opencode/mimo-v2.5-free` → `opencode/mimo-v2.6-flash-free` (the v2.5 free id is no longer in the catalog). Historical banners keep their original model names. Files: `config/opencode/{opencode.jsonc,AGENTS.md,CONFIGURATION.md}`, `config/opencode/agents/{researcher,steward,vision}.md`, `config/omp/agents/vision.md`. Variant resolution + reasoningEffort acceptance on v2.6-flash pending a post-hm-switch smoke test.

- 2026-09-24 — narrow-check jev scorecard follow-up: Plugins section gains the missing `icm.ts` bullet (stack overview and banners already listed it — jev 0.05 no); AGENTS.md caveman exemptions now name `vision` alongside `reviewer` (vision runs compressed prose, not caveman — jev classify 0.87) and the Code Mode namespace list gains `tools["jev-mcp"]`. Scorecard passes at 0.8: role↔body (7 agents), notes, icm reachability, secrets, commands, docs lists/rows. Files: `config/opencode/CONFIGURATION.md`, `config/opencode/AGENTS.md`.

## 2026-09-24 — wired upstream tracking: --report + hardened --wired

- `scripts/skills-sync.sh --wired --report` (new): shallow-clones each wired upstream, compares against the committed copy (ignoring `.openskills.json`, normalizing the `hidden: true` strip) and prints a per-skill drift table (`same | behind | local-mods | missing-upstream`) with upstream sha/date. Read-only; never npx; exit 0. `--report` without `--wired` exits 2.
- `--wired` writer hardened: skips `local-mods` skills unless `--force`; strips `.openskills.json` after copy; records `upstream_sha` + `upstream_imported` on the source entry after a refresh. Usage header updated. `config/skills/frontend-design/.openskills.json` removed (install artifact).
- First live report: same=7, behind=3 (finishing-a-development-branch, systematic-debugging, test-driven-development), local-mods=16, missing-upstream=0. Conservative default: upstream rewordings since import count as local-mods, so all refreshes stay review-gated.
- Verified: `bash scripts/validate.sh` + `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0 (48 skills). No commit.

## 2026-09-24 — dropped extract-design-system

- Removed `config/skills/extract-design-system` on user request (unused; wired copy from arvindrk/extract-design-system, upstream idle since 2026-06-19). `sources.json`: source re-scoped `wired` → `dropped` with a reinstall note; `keep` 45→44; `updated` bumped. CONFIGURATION.md inventory 44 dirs (18 local, 26 wired); designer routing row removed; stale `~/.agents/skills/extract-design-system` symlink removed.
- Verified: `bash scripts/validate.sh` + `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0 (48 skills). No commit.

## 2026-09-24 — design-graph folded back into design-thinking

- Merged per Jev review (`docs/reviews/skills-review-2026-09-24.md`; `jev_ask` A_fold 0.62, merge flagged by both triage passes). `design-graph` was promoted to a standalone skill on 2026-09-08 for independent auto-discovery; 48h usage was 0 invocations / 0 direct reads and the promotion rationale no longer held (0.26).
- `references/design-graph.md` (138 lines) moved under `config/skills/design-thinking/`; design-thinking's router gains the interface row and its description absorbs the UI triggers (screens/components/layouts/user flows, Surface<C,V,N>, Indonesian UI phrases); `call-graph` stays standalone.
- Dependents updated: `designer` (+evals README), `brainstorm-studio`, `goal`, `call-graph` description, `orchestration` note, `sources.json` keep (46→45), CONFIGURATION.md inventory (45 dirs; 18 local, 27 wired; 2 r17x). Stale `~/.agents/skills/design-graph` symlink removed.
- Verified: `bash scripts/validate-skills.sh --manifest config/skills/sources.json` exit 0 (49 skills). No commit.

## 2026-09-24 — jev as the background triage layer (scripts/tools + subagent waves)

- `AGENTS.md` § Jev gains a background-work block: (1) *dispatch* — prefer one `jev_ask` over a proposed background wave with the Parallel Execution Checklist as checks (disjoint files, independent outputs, self-contained prompts; non-interactive + safe-unattended for scripts/tools); a failing check is a signal to fix/serialize/foreground, never a block; (2) *script/tool output* — redirect background runs to `.tmp/<name>.log`, then `jev_triage` the log as a `path` item (`failed` / `needs_action`) on completion or mid-run to decide wait/intervene/kill, pulling only the flagged tail into context; (3) *subagent reports* — write-capable background children write the full report to `.tmp/<name>.md` and reply with only path + one-line status; the parent triages the report before reading it (read-only children keep the inline report; § Caveman Mode exceptions apply). § Parallel Execution Checklist now names the checklist as the default `jev_ask` pack for a wave.
- `orchestration/references/jev-layer.md`: fourth point — background wave triage at dispatch + return (lanes/children); triage paragraph: artifacts must sit below the server's allowed root (worktree + `.worktrees/` sibling qualify; `/tmp` refused).
- **Live probe:** `jev_triage` with 3 `path` items — `/tmp/opencode/*.log` → `file_access` errors ("Path is outside the allowed roots"); repo file served; response `file_roots: ["/home/yohanes/projects/dotfiles"]` (server cwd = workspace). The 150-line doc item cost 13.9k input tokens, none entering main context. Model `jev-1.13.0`. Hence the workspace-relative `.tmp/` rule.
- Jev on the draft: `jev_check` 0.63 uncertain → diagnostic `jev_ask` pack located the flaw (hard-dependency implication 0.70); revised text → advisory 0.15, caveman-conflict 0.19, over-trigger 0.36, dispatch-scope 0.82 (control test pinned `noul` = P(yes): 0.96/0.02).
- **Optimality follow-up (jev review of the landed change):** `jev_score` 2.05/3 "sound with gaps" (action `review`); `jev_ask` pack flagged stale summary 0.69, unbounded artifact 0.64, coverage 0.74, overhead 0.47. Fixed: `orchestration/SKILL.md:179` summary now lists four points (gate, background dispatch/return, review, pre-merge); long artifacts must be bounded before triage (`tail` — jev reads the file whole; oversized items fail rather than truncate, `JEV_MAX_STATE_CHARS` default 200k chars); dispatch + checklist scope broadened to parallel waves "background or issued together" (file-conflict risk is not background-specific). Block stays in AGENTS.md (overhead 0.47 — not disproportionate).
- **Reviewer pass (pre-commit):** APPROVE WITH NITS, no SEV — 4 MEDs fixed: `file_roots` is reported by `jev_triage` only (not every call); the redirect needs `mkdir -p .tmp` first (`.tmp/` absent in the repo); the unsourced "64k request context" replaced by the installed-surface cap (`JEV_MAX_STATE_CHARS` 200k chars/item, fail-not-truncate); jev-layer return triage now matches `lane-wait.ts` printing the last ~4000 chars before triage. NITs: dispatch split (wave `jev_ask` pack vs single risky command `jev_check`); caveman exceptions noted for read-only children; lane-artifact rule rephrased to "below the allowed root" (`.worktrees/` sibling qualifies).
- Diff also carries a pre-existing newest-first reorder of two prior 2026-09-24 entries (content unchanged).
- **Verified:** `bash scripts/validate.sh` pass (38 pass / 0 fail / 4 skip) both rounds; `bash scripts/hm-switch.sh` exit 0 both rounds; live `~/.config/opencode/AGENTS.md` shows the new text (`default triage path` ×1, `file_roots` ×2, `Bound long logs first` ×1, `parallel wave (background or issued together)` ×2 — dispatch + checklist). Committed in one commit on `main`; pushed to `origin/main`.
- Files: `config/opencode/AGENTS.md`, `config/opencode/CONFIGURATION.md`, `config/skills/orchestration/{SKILL.md,references/jev-layer.md}`, this file.

## 2026-09-24 — compressed thinking: steward + explore #low (bunny)

- `space-bunny-free` (reasoning-capable per catalog) gains a custom `low` reasoning-effort variant in `opencode.jsonc` (`providers.opencode-go.models.space-bunny-free.variants`; array form). `none` was tried first and is **rejected upstream** (`invalid_request_error`) — not defined.
- Pins: `steward` → `opencode-go/space-bunny-free#low`; built-in `explore` → `opencode-go/space-bunny-free#low` (via `agents.explore.model`). `researcher` stays on the default variant — extended thinking kept by request; all other agent pins unchanged.
- Smoke (`opencode run --standalone`, fresh config): `#none` → upstream `invalid_request_error`; `#low` → clean `OK`. Identical trivial prompt: default variant 221 reasoning tokens vs `#low` 7; prior live `explore` children on the default variant burned 26-30k reasoning tokens each — the compression target.
- Real-task `explore` smoke post-switch (`#low`, steps 12): repo-wide grep task returned 6/6 hits matching an independent grep, `tokens_reasoning` 14.
- Why: user request — speed for the mechanical/search agents; reasoning tokens add TTFT with no quality need.
- Files: `config/opencode/{opencode.jsonc,agents/steward.md,CONFIGURATION.md}`, this file.

## 2026-09-24 — researcher/explore depth + speed pass (nested fan-out)

- `researcher`: `steps` 40 → 16; answer-first budget added (stop at the first evidence-complete answer; no broad sweeps, no re-verification, no extra context). Fan-out tightened: ≤2 independent codebase lookups stay inline; `explore` children only for ≥3 independent lookups, cap 3 → 2 children per run, one wave only (incomplete children become reported gaps, never a second wave); child prompts carry a quick-pass budget (answer exactly this question, ≤~6 tool calls, stop at the first complete answer, terse `path:line` report).
- Built-in `explore` (config `agents.explore`): `steps: 12` added — hard cap for nested children. `subagent_depth` stays 3: depth 2 would reject `explore` itself (`depth >= limit`; top-level session 0, child 1, `explore` 2) and 3 already blocks depth-3 spawns.
- `AGENTS.md`: delegation caps updated (≤2 `explore` children per fan-out, ≥3-lookup fan-out threshold, quick-pass child budget, one-wave rule); codebase-exploration prompt template gains the depth budget.
- Why: user request — researcher/explore nested sessions too slow/too deep. Model pins unchanged (`opencode-go/space-bunny-free`).
- Files: `config/opencode/agents/researcher.md`, `config/opencode/opencode.jsonc`, `config/opencode/AGENTS.md`, `config/opencode/CONFIGURATION.md`, this file.
- Applied via `scripts/hm-switch.sh` (exit 0); live symlinks verified (`researcher` steps 16, `explore` steps 12). Takes effect on new subagent sessions.

## 2026-09-24 — fastfetch: logo top aligned with first text row

- `logo.padding.top` 1 → 3 so the kitty image's first row lands on the `user@host` title row (the module list starts with three blank rows).
- Verified with a numbered text-logo substitution: logo row 1 == title row.


## 2026-09-24 — fastfetch: colors forced with `display.pipe: false`

- Output showed black-and-white when `NO_COLOR` was set or stdout was not a TTY (fastfetch auto-enables pipe mode). Added `display.pipe: false` so the Catppuccin palette and kitty logo are always emitted.
- Verified: piped runs and `NO_COLOR=1` runs now carry the full truecolor palette (OS `#F38BA8`, WM `#A6E3A1`, PC `#F9E2AF`, values `#CDD6F4`); Ghostty render unchanged (image + palette).

## 2026-09-24 — fastfetch: separator, info expansion, Catppuccin Mocha palette

- Replaced the chevron separator with two-space spacing (`display.separator`).
- Added the title and system-state rows (Uptime, Load avg, Processes, Init), Graphics and Network sub-groups (OpenGL/Vulkan/OpenCL; Local IP/DNS), Wallpaper, TPM, CPU cache, BTRFS, and Brightness, plus footer Date/Locale/Fastfetch/Palette.
- Replaced ANSI 31/32/33/36 with the Catppuccin Mocha truecolor palette: OS `#F38BA8`, WM `#A6E3A1`, PC `#F9E2AF`, footer labels `#6C7086`, and values `#CDD6F4`. Deployed and live-verified: truecolor escapes confirmed; kitty logo intact.

## 2026-09-24 — fastfetch: icon+label keys, Cores row, user-readable RAPL

- Changed all module rows to icon+label keys; `display.key.width: 18` keeps values aligned.
- Added per-core `Cores` Thermal row.
- Added `scripts/rapl-user-access.sh` and applied its `/etc/udev/rules.d/99-rapl-readable.rules`; `CPU W` now shows live package watts.
- GPU rows remain hidden pending an NVML fix: kernel module `610.57.04` mismatches library `615.71` until reboot/driver sync.

## 2026-09-24 — question policy + one-level fan-out

- `AGENTS.md`: prefer proceeding over blocking `question` calls (reversible choices → recommended default + stated assumption; `question` reserved for irreversible/ambiguous forks); one-level fan-out (`explore` children are leaves, no child spawns); dedupe research branches before spawning.
- `researcher.md`: child prompts must state leaf-only; skip questions already covered in-run or by siblings.
- Why: browser-use session forensics — one `question` call idled 4h12m (80.5% of session wall-clock); 8 depth-3 spawn failures; 1,361 external calls with 1,055 in `explore`.

## 2026-09-24 — fastfetch: Thermal sub-group

- Added Thermal before Power: board, chipset, and NVMe/SSD temperatures via hwmon, plus self-hiding fan RPM and GPU temp rows (live-verified).
- `gpupower` is now power-only (`nvidia-smi --query-gpu=power.draw`); temperature moved to Thermal.
- Machine limits: no readable RAM/DIMM temperature or power sensor (only SPD EEPROM `ee1004`); motherboard temperatures are available, but motherboard power is not software-readable (no Super I/O rails); CPU RAPL `energy_uj` is root-only, so `cpupower` hides when unreadable.
- NVIDIA kernel module `610.57.04` vs NVML library `615.71` mismatch keeps GPU rows hidden until reboot/driver sync.

## 2026-09-24 — fastfetch: power sub-group last + CPU temp + guarded power rows

- Moved Power to the bottom of the PC group, after Display.
- CPU row now appends `{temperature}` from coretemp hwmon.
- Added self-hiding `command` rows: `gpuusage` in Compute; `cpupower` and `gpupower` in Power; `case` guards filter broken `nvidia-smi` text.
- RAPL `energy_uj` is root-only on this desktop, so `cpupower` hides when unreadable. Current `nvidia-smi` NVML mismatch (`Driver/library version mismatch`, library 615.71) keeps GPU rows hidden until driver sync/reboot resolves it.

## 2026-09-24 — fastfetch groups preset: nested sub-groups

- Introduced nested sub-group headings (`custom` rows, bold group color, no separator) and nested tree rails (`│ ├`/`│ └`).
- WM group nests Session/Theme/Terminal.
- PC group nests Firmware/Compute/Memory/Storage/I/O/Media/Power/Display.
- Power/camera rows stay silent on hardware without them.
- Deployed and verified live (kitty logo intact).

## 2026-09-24 — fan-out caps + explorer fast paths

- Delegation caps: ≤3 parallel `researcher` spawns and ≤3 `explore` children per fan-out; excess questions batch into those children (`AGENTS.md`, `researcher.md`). Fan-out is the most expensive pattern — use the fewest agents that cover the work; check the usage footer before heavy fan-out.
- `explorer` skill gains retrieval fast paths: `gh`/raw-URL ladder for GitHub source, batched raw-preferring web fetches (children no longer scrape rendered HTML).

## 2026-09-24 — fastfetch groups preset: IO/audio/capability rows

- PC group += `bootmgr`, `netio`, `diskio`, `sound`, `codec`, `camera`.
- Verified live: camera silent; no camera hardware.
- Logo, palette, separator unchanged.

## 2026-09-24 — fastfetch groups preset expanded with device info

- PC group += `chassis`/`bios`/`board`/`cpuusage`/`physicaldisk`/`battery`/`poweradapter`.
- WM group += `de`/`lm`.
- New rows use fastfetch `{icon}` substitutions.
- Logo, palette, separator, and existing keys otherwise unchanged.

## 2026-09-24 — fastfetch config → LierB groups preset

- Switched active preset to LierB groups (OS/WM/PC color groups).
- Adapted deprecated numeric format placeholders for fastfetch 2.68.1 (`{pacman}`, `{name}`, `{cores-logical}`, `{freq-max}`).
- Added penrose-sky kitty image logo (600x600, resized from upstream 1080x1080).
- Preserved full-info as `full-info.jsonc`.

## 2026-09-24 — fastfetch config → LierB full-info preset

- Switched module layout to LierB/fastfetch full-info (all modules, upstream order).
- Kept the kitty image logo.
- Pinned `$schema` to 2.68.1.
- Preserved the adapted HyprFlux theme as `config/fastfetch/hyprflux.jsonc` for switching back.

## 2026-09-24 — jev usable frequently: nested `jev-mcp_*` allows + key-file hardening + AGENTS.md cadence

- **Root cause (live-audited):** nested MCP calls are gated twice — outer `execute` (Code Mode) **and** a per-tool allow named `<server>_<tool>`. No custom agent allowed `jev-mcp_*`, so the wildcard deny blocked jev in every subagent even where `execute` was allowed; only the primary session (global `permission: "allow"`) could call it. Plain `jev_*` / `jev_check` actions do not match server `jev-mcp`.
- **Permissions:** added `- action: jev-mcp_*` to `architect`, `researcher`, `reviewer`, `swe` (after the wildcard deny, alongside `codegraph_*`). `designer` / `steward` / `vision` deliberately excluded (they also lack `execute`).
- **Key-file hardening:** `home/modules/env` gains `writeTypeSafeKey` — extracts `TYPESAFE_API_KEY` from `.env.toml`, writes `~/.config/typesafe/key` (0600, cmp-guarded) on every switch. The `opencode.jsonc` jev-mcp entry drops its `environment` block: the daemonized service can start with an empty `TYPESAFE_API_KEY`, an empty string is not nullish, and jev-mcp's precedence (`TYPESAFE_API_KEY ?? JEV_API_KEY ?? key file`) means it would win over the file and poison every judgment with an auth error. Browser-use now uses the equivalent file-based path: `home/modules/env` writes `~/.config/browser-use/key` (0600) and `browser-use-mcp` injects it into the child, so no process-environment key is required.
- **Cadence:** new AGENTS.md § Jev — frequent cheap typed judgments (`jev_check` one yes/no; `jev_ask` ≤64 questions over ONE shared state in a single request — the batch lever; `jev_triage` ≤50 items, `path` items read server-side, one request per item), triggers (ambiguous decisions, plan/design sanity, pre-commit self-check, diff pre-filter, borderline classification), advisory-only contract (never a completion signal; never replaces reviewer/CI/evidence; skip on error/abstain). `jev-layer.md` gains `jev_models` in the tool list + the subagent-permission note.
- **Cost/limits** (docs.typesafe.ai, fetched 2026-09-24): $42/B input tokens, output free; 1,200 req/min, 250k tok/s; 64k request context (32k state side); official bench: 13 questions batched = 12.2x cheaper / 10x faster than singles — prefer `jev_ask`.
- **Verified:** `bash scripts/validate.sh` exit 0 (46 pass / 0 fail / 4 skip); after the switch, a `researcher` subagent called `tools["jev-mcp"].jev_models()` successfully (previously permission-denied); `~/.config/typesafe/key` written 0600 by the activation; primary-session jev OK.
- Files: `config/opencode/agents/{architect,researcher,reviewer,swe}.md`, `config/opencode/opencode.jsonc`, `config/opencode/{AGENTS.md,CONFIGURATION.md}`, `config/skills/orchestration/references/jev-layer.md`, `home/modules/env/default.nix`, this file.

## 2026-09-24 — fastfetch theme → adapted HyprFlux

- Replaced the initial hand-rolled config with an adapted HyprFlux theme (910★, MIT, pinned `$schema` 2.68.1).
- Added `config/fastfetch/logo.png` (Kitty-protocol image logo) and linked it via `home/modules/fastfetch/default.nix`.
- Adapted named ANSI colors to Tokyo Night truecolor hexes, added the KDE `de` row, removed a duplicate `display` row, and fixed the palette footer and trailing commas.

## 2026-09-24 — browser-use MCP added

- Added pinned `browser-use[cli]==0.13.10` stdio MCP through the Home Manager `browser-use-mcp` wrapper (`uvx --from 'browser-use[cli]==0.13.10' browser-use --mcp`) for user-requested LLM-driven autonomous browser tasks; the pin prevents silent `uvx` upgrades, while upstream CLI/API changes remain a degradation risk.
- Routes LLM calls through localhost `http://127.0.0.1:49381/v1` via the `browser-use-llm-proxy` systemd user service, which forwards `/v1/*` to OpenCode Go `https://opencode.ai/zen/go/v1/*`, injects a per-process UUID `x-opencode-session` header required for external clients, strips hop-by-hop headers, and streams responses. The wrapper still reads `~/.config/browser-use/key` and exports it to the MCP child as `OPENAI_API_KEY`; `opencode.jsonc` keeps only the proxy base URL and model environment values, with no `OPENAI_API_KEY` mapping. Dedicated source key: `OPENCODE_BROWSER_USE_API_KEY`; `BROWSER_USE_API_KEY` belongs to Browser Use Cloud.
- Final model: `mimo-v2.6-flash`, the cheapest Go model passing browser-use's strict `json_schema` structured-output check. `deepseek-v4.1-flash` fails that check, so the earlier DeepSeek/Kimi routing and fallback are no longer the final wiring.
- **File-based key fix:** `home/modules/env` gains `writeBrowserUseKey`, which extracts `OPENCODE_BROWSER_USE_API_KEY` from `.env.toml` and writes `~/.config/browser-use/key` (0600, cmp-guarded) on every switch. The `browser-use-mcp` wrapper consumes that file, mirroring `writeTypeSafeKey` for jev. Reason: a TUI-spawned daemonized service ignores systemd user environment, and `service set env` is ignored by the respawn path; env interpolation therefore caused empty/missing credentials. The file-based wrapper removes that daemon-environment footgun.
- **Final browser attachment:** browser-use now attaches to the user's running **Google Chrome** via CDP, not a copied or isolated profile. Repo-managed `config/browseruse/config.json` sets the default `browser_profile` to `{ "id": "0638303e-…", "default": true, "cdp_url": "http://127.0.0.1:9223" }` for the local `Dev` profile (`--profile-directory="Profile 2"`).
- **Declarative conversion:** Added `home/modules/browser-use/default.nix`, imported from `home/common.nix`, to provision `config/browseruse/config.json` to `~/.config/browseruse/config.json` with `browserUseSyncConfig` (cmp-guarded copy) and render Chrome desktop overrides with `browserUseChromeDesktop` (cmp-guarded `sed` output from `/usr/share/applications/*.desktop`, followed by `update-desktop-database`) on every switch. The config is copied, not symlinked from `/nix/store`, because browser-use rewrites `config.json`/tool state; dotfiles source wins on the next switch. Desktop files are regenerated from system launchers so distro updates are picked up.
- **Chrome/CDP setup:** Chrome runs with `--remote-debugging-port=9223 --user-data-dir=/home/yohanes/.config/google-chrome --profile-directory="Profile 2"`. Rendered overrides at `~/.local/share/applications/google-chrome.desktop` and `~/.local/share/applications/com.google.Chrome.desktop` add `--remote-debugging-port=9223 --user-data-dir=/home/yohanes/.config/google-chrome` to every `Exec` line. Why this shape: use the real profile without a copy; Chrome 154's default-data-dir restriction accepts the port only when explicit `--user-data-dir` is present (switch presence satisfies the restriction).
- **Run requirement and caveats:** Chrome must be running from an overridden launcher or browser tools fail. The port is localhost-only, but local processes can control the browser. The agent acts on real profile tabs two-way; `browser_close_all` closes real tabs. The Vivaldi route is abandoned and its desktop override was reverted; a live Vivaldi instance may hold port 9222 until restart (harmless).
- **Verified live (2026-09-24):** `browser_navigate` opened a new tab in the user's Chrome and `browser_extract_content` returned the page heading.
- Uses `mimo-v2.6-flash` for tool calls and vision via the localhost proxy. Free Go/Zen models such as `space-bunny-free` are OpenCode-client-only, so external agents require a paid key. Grants browser + filesystem access, so use for scoped autonomous tasks only.
- Survey chose `browser-use/browser-use` (116k stars, active) as complement to `agent-browser`; rejected `ChromeDevTools/chrome-devtools-mcp` and `microsoft/playwright-mcp` as redundant with built-in browser tools, `BrowserMCP/mcp` as stale with one contributor, and `browserbase/mcp-server-browserbase` as archived. Repo: https://github.com/browser-use/browser-use.

## 2026-09-24 — opencode-subagents overflow popup table

- Added a host dialog for hidden subagents with a deterministic two-line table: agent, title, status, elapsed time, tokens, and cost on line one; model on line two.
- Session time now uses each session's own duration, with running work taking precedence over stale resume idle data.
- Added scrollbar-reservation alignment handling, a render-based alignment guard, and stable running-before-done/error ordering.

## 2026-09-24 — fastfetch configuration added

- Added `config/fastfetch/config.jsonc` with the CachyOS built-in logo, Nerd Font icons, an inline truecolor `{##RRGGBB}` palette, custom bar characters, and grouped system/session/hardware/network modules ending in the terminal color palette.
- Added `home/modules/fastfetch/default.nix` to deploy the config declaratively; imported it from `home/common.nix`.
- Added `fastfetch` to the pacman package list in `home/modules/pacman/default.nix`.

## 2026-09-24 — icm extraction cadence tuned

- `EXTRACT_EVERY` 3 → 6: raw tool output is enqueued every 6th call; `DRAIN_EVERY` stays 10, so detached `icm extract-pending` runs about every 60 tool calls.
- `icm extract-pending --limit` 30 → 10: each drain processes 10 items, with roughly half the previous extraction volume.
- Why: each drain cold-loads its ONNX model (~31s, ~400% CPU, ~2.1GB RSS); rarer, smaller bursts reduce fan noise. Live plugin copy already synced; service reload required for effect.

## 2026-09-24 — researcher GitHub tools + inline external research

- New `config/opencode/plugins/gh.ts` registers six read-only GitHub tools (`gh_search_code`, `gh_search_repos`, `gh_search_issues`, `gh_repo`, `gh_file`, `gh_api`) wrapping the authenticated `gh` CLI via `execFile` — fixed read-only subcommands, validated args, 20 s timeout, 40 KB output cap; unit tests in `config/opencode/plugins/gh.test.ts`.
- `researcher` gains `action: gh / resource: "*" / effect: allow` plus inline external-research rules (independent `webfetch`/`websearch`/`gh_*` calls in one parallel step; `explore` children only for codebase fan-out) and fetch hygiene (raw/API over HTML, batched fetches, avoid slow proxy endpoints, no identical retry).
- `librarian` skill gains a retrieval fast-paths section (gh tools / `shell` / raw-URL ladder for GitHub; batched raw-preferring web fetches).
- `home/modules/opencode/default.nix` gains a store-sourced copy activation (`opencodeSyncGhPlugin`) so the plugin deploys from any checkout/worktree.

## 2026-09-24 — icm MCP → plugin tools + icm-http warm daemon

- Removed the `icm` MCP entry; `config/opencode/plugins/icm.ts` now registers 31 tools under the `icm` namespace with unchanged exposed ids.
- Added the `icm-http` systemd user service (`icm serve --http 127.0.0.1:11435`) and split heavy semantic work over HTTP from cheap CLI work. One warm embedding model replaces duplicate per-client models, reducing repeated model loads and CPU use.
- Files: `config/opencode/{opencode.jsonc,plugins/icm.ts,AGENTS.md,CONFIGURATION.md}`, `home/modules/opencode/default.nix`, this file.
- Verified: service active; `/health` reports `{"status":"ok","has_embedder":true}`; scratch smoke passed all 6 endpoints; live plugin calls returned 1,987 memories and 15 topics.
- Restart OpenCode to unload the removed MCP entry; live `~/.config/opencode/opencode.jsonc` already matches the repo.

> 2026-09-24 — **Vision agent moved to `opencode-go/mimo-v2.6-flash` (default variant), user preference.** Flash is vision-capable per catalog and stronger than the free bunny; the original vision breakage was the `#none` variant (indefinite hang), not the model. Pin deliberately has **no variant** — `#none` must never be used on flash; `#low`/`#medium` are valid if latency matters. Smoke: same generated invoice image, exact transcription incl. `INVOICE #A-4217` + tallest-bar right. Fallback unchanged: `deepseek-v4-flash-vision-exp`. Files: `config/opencode/agents/vision.md`, `config/opencode/CONFIGURATION.md`, this file.

> 2026-09-24 — **Vision agent fixed: `mimo-v2.6-flash#none` (hangs) → `opencode-go/space-bunny-free`.** All three prior vision pins on flash were either broken (`#none` never returns) or unverified. Candidate scan from models.dev: 30 opencode-go models accept image input; picked bunny for free tier + consistency with the other cheap agents. Smoke test (generated invoice image: header `INVOICE #A-4217`, three line items incl. `Total due $137.50`, 3-bar chart): bunny transcribed every string exactly and identified the tallest bar correctly. Fallback stays `deepseek-v4-flash-vision-exp` ($0.15/$0.60, purpose-built, also vision-capable per catalog). Files: `config/opencode/agents/vision.md`, `config/opencode/CONFIGURATION.md`, this file. Note: `providers.opencode-go.models.mimo-v2.6-flash.variants` (`none`/`low`/`medium`) now has zero consumers — kept for now, removal is a separate call.

> 2026-09-24 — **Cheap-agent model switch to `opencode-go/space-bunny-free` after benchmark + reliability findings (user-approved).** Direct-HTTP benchmark (zen/go, identical prompt): `mimo-v2.6-flash` 150-174 gen t/s but TTFT 1.8-29.4s, intermittent `400 Upstream request failed: Model is unavailable` + read timeouts — jev reliability judgment **0.90 yes (unreliable)**; `mimo-v2.5` stable but slow (50-63 total t/s); `space-bunny-free` 167-184 total t/s, TTFT 1.3-1.6s, and passed live tool-call + subagent-delegation smoke tests (cost 0); `muse-spark-1.3-contributor` ~160 total t/s but Contributor tier **trains on prompts/completions**, region-limited, heavy hidden reasoning (226-1760 tok) — rejected for private repos. **Bug:** `mimo-v2.6-flash#none` never returns (indefinite hang, reproduced via direct API and CLI; `#low`/`#medium` fine) — `explore` was pinned to exactly that variant. Chunk-gap analysis ruled out local CPU/network as the latency source (p50 0-277ms, max ≤850ms; variance lives in provider-side TTFT). Switched `explore` + `researcher` + `steward` to `space-bunny-free`; `vision` left on `mimo-v2.6-flash#none` (broken, needs a vision-capable replacement). Go usage at test time: monthly 86% (resets 2026-09-26). Files: `config/opencode/{opencode.jsonc,AGENTS.md,CONFIGURATION.md}`, `config/opencode/agents/{researcher,steward}.md`, this file. Takes effect at next hm-switch.

> 2026-09-24 — **Dead config weight + full engram removal (user-approved).** Deleted dead weight: `config/opencode/skills/` (empty dir, never mapped — nix can't materialize empty dirs), stock `config/nvim/lua/plugins/example.lua`, unused `config/nvim/.neoconf.json` (no neoconf consumer plugin). Purged engram integration entirely: `config/engram/` (config.json), `home/modules/engram/` + its `home/common.nix` import, go-install block in `home/modules/manual/default.nix` (module now a no-op stub) and `scripts/install-manual.sh`, engram MCP entries in `config/omp/mcp.json` + `config/opencode/opencode.jsonc` (3 MCPs left: icm, codegraph, jev-mcp), live docs (`CONFIGURATION.md` MCP table/tree/sample/key note, `README.md` layout, `home/modules/{packages,omp,pacman}` comments, `config/zsh/path.zsh` PATH comment, `config/skills/swe/SKILL.md` layering note). System: `~/.local/bin/engram` removed; `~/.engram/engram.db` (20M user data) kept. Files: those above + `docs/research/engram-replacement.md` (status note), this file.

> 2026-09-24 — jev review follow-up (F3/F4): designer's unscoped `edit` allow documented as prompt/skill-enforced (design-artifact boundary binding; a project may narrow the envelope in its own config); architect's `execute` allow documented as Code Mode-only (no fs/process; codegraph MCP) so the read-only claim holds. No permission semantics changed — clarity only. Jev pre-fix: designer gap 0.72 yes; architect execute 0.78 yes. Files: `config/opencode/agents/{designer,architect}.md`, this file.

> 2026-09-23 — jev config review applied (F1/F2/F5): swe/steward permission envelopes swapped dead `engram_mem_*` allows (engram MCP disabled) for `icm_memory_*`/`icm_wake_up`/`icm_feedback_*` — restores icm memory for both agents, matching this file's agents table; MCP Servers table now lists jev-mcp (4); AGENTS.md `opencode.json` → `opencode.jsonc`. Jev findings before fix: dead refs 0.96 yes, icm reachability 0.20 no; health 1.53/3 (risky band). Deferred: designer edit-scope enforcement gap (F3, jev 0.92), architect execute note (F4, informational). Files: `config/opencode/agents/{swe,steward}.md`, `config/opencode/AGENTS.md`, this file.

> 2026-09-23 — **Final review of the skill refactor (independent `reviewer`): approve with nits — ship; all findings applied.** The reviewer confirmed the split is lossless vs the 565-line pre-split monolith and re-verified the pinned forms against luvus 0.14.2 / opencode v2.0.15. Fixes: (MED) `goal/SKILL.md` Phase 3's leftover in-loop/DONE writer instruction removed (pointer to `orchestration` § Plan close-out) — closes the last double-writer seam; (MED) the lane runner now persists `rc=` into `<slug>-return.md` (the file's appearance = runner finished, not success) with the docs/lane-wait/SKILL reworded + a new "lane return with rc≠0" break point; (LOW) CONFIGURATION tracked-claim + stale `/design-thinking` tree line, `work-plans` § Validate wording, `lane-layout.ts` anchor-workspace guard + strict `/^[0-9]+$/` anchor; (NIT) `plan-check.sh` whitespace-collapse + plan-name validation (`[a-z0-9-]`), dependency-entry `mem_save` ref, reproduce note; (pre-existing) `lane-dispatch.md` researcher fan-out wording (foreground, per AGENTS.md) + `plan-template.md` table separator. Re-verified: core smoke suite 26/0, fix suite 11/0, validate-skills exit 0 (50 skills, 7 warnings), `orchestration/SKILL.md` 484 lines. Files: `config/skills/{goal,orchestration,work-plans}/**`, `config/opencode/CONFIGURATION.md`, `docs/smoke/skill-pipeline-2026-09-23.md`, this file.

> 2026-09-23 — **Smoke test of the goal/orchestration/work-plans pipeline — 26 pass / 2 fail, 10 edge cases.** Report kept at `docs/smoke/skill-pipeline-2026-09-23.md` (under `docs/`; `status/` is gitignored — the file is untracked until committed). Validated live: `plan-check.sh` GREEN on the real DONE plan + 6 failure fixtures; `lane-wait.ts` argv/timeout/present/late-file; `lane-layout.ts --dry-run` N=1/3/9 + arg rejection (`--max-per-tab 0`, `--master-ratio 2`, missing `--lanes`); dependency edges acyclic; all 14 skill-relative refs resolve; MCP reachability icm/jev/codegraph OK. Fixed during the run: `goal/SKILL.md` now points at `~/.agents/skills/work-plans/assets/plan-template.md` (was an unresolvable `assets/…` ref). Open findings: `lane-layout.ts` rejects N=0 vs the SKILL's N=0 claim, invalid-JSON exits 1 not 2, `--anchor` unvalidated, duplicate lane names accepted; `plan-check.sh` misses FAILED-without-report, state-enum validation, and miscounts a 3-line status.md without a trailing newline (`wc -l`). **Fix pass (same day):** E1–E7 fixed and re-verified — `lane-layout.ts` now usage-validates empty lanes / invalid JSON / non-numeric anchor / duplicate lane names; `plan-check.sh` enforces FAILED-has-report, validates the state enum, and counts records (`awk 'END{print NR}'`) not newlines; `orchestration/SKILL.md` N=0 claim corrected. Re-run: core suite 25/0, fix suite 11/0, real `steward-agent` plan still GREEN. **Closeout (E8 + E10):** `bash scripts/hm-switch.sh` (hostname `homestation`→`desktop`) exit 0, `/orchestrate` live. **Nix gotcha:** untracked files are invisible to the flake — the hm-managed command needed `git add config/opencode/commands/orchestrate.md` + a re-switch; skills are unaffected (their activation symlinks the repo path). `Edge cases` extracted to `orchestration/references/edge-cases.md` (SKILL 499→480 lines); core suite re-run 26/0. Pre-existing drift surfaced (not from this session): `skills-sync.sh --global --check` reports 33 externalized skills missing (network-dependent, non-fatal). Files: `docs/smoke/skill-pipeline-2026-09-23.md`, `config/skills/goal/SKILL.md`, `config/skills/orchestration/{SKILL.md,scripts/lane-layout.ts,references/edge-cases.md}`, `config/skills/work-plans/scripts/plan-check.sh`, `config/opencode/commands/orchestrate.md`, this file.

> 2026-09-23 — **Tool/MCP audit of the goal/orchestration/work-plans skills — dead engram memory calls replaced with icm.** The skills' memory references pointed at the DISABLED `engram` MCP (`engram.enabled: false` in `opencode.jsonc`): `mem_save` / `mem_context` / `mem_current_project` in `goal/SKILL.md` (181/184/213), `orchestration/SKILL.md` (guard/close-out/compaction-recovery memory calls), `orchestration/references/lane-dispatch.md:109`, `work-plans/SKILL.md` (106/135), and the bundled `work-plans/assets/plan-template.md` (25/31). All replaced with the active `icm` tools: `mem_save` → `icm_memory_store`, `mem_context`/`mem_current_project` → `icm_wake_up` + `icm_memory_recall`. `orchestration` Runtime now names both MCP namespaces reached through `execute` (`tools["jev-mcp"].*` advisory judgments, `tools["icm"].*` memory). Everything else audited valid: `subagent`/`question` tools, `execute` Code Mode, `luvus`/`opencode run`/`bun`/`plan-check.sh` shell calls; no `herdr`/`opencode2`/`task()`/`delegate()`. Post-fix jev tool-ref check: goal **0.84**, orchestration **0.86**, work-plans **0.87** — all yes. Also aligned `work-plans/assets/plan-template.md:4` state enum to `PLAN | WAIT | WORKING | DONE | FAILED` (matched the skill's definition; it had listed only `PLAN | WORKING | DONE`). Files: `config/skills/{goal,orchestration,work-plans}/**`, this file.

> 2026-09-23 — **Skill dependency model made explicit (design-thinking + jev-judged): `goal → {orchestration, work-plans}`, `orchestration → work-plans`, `work-plans` standalone leaf.** Each skill declares its edges in frontmatter `metadata.requires` + a body `## Requires` section: `goal` requires `orchestration` + `work-plans`; `orchestration` requires `work-plans`; `work-plans` declares `requires: []` + a § Standalone leaf statement (its `/goal` example removed). Single-writer resolved per jev (close-out ownership: orchestration 1.00, action `act`): `goal` writes the OPEN only (plan.md / status.md PLAN / TIMELINE / acceptance freeze) and its Close-out is now a pointer; `orchestration` § Plan close-out is the sole owner of the final flip (`plan-check.sh` + jev closure judgment + `report.md`/`status.md` DONE|FAILED/TIMELINE/`icm_memory_store`). `goal` Phase 3 drops the pre-DONE plan-check. Jev: revised design soundness **0.90 yes** (initial design **0.20 no** — it still embedded the double writer); gap-vs-model after edits: goal 0.42→**0.77 yes**, orchestration 0.45→**0.73 yes**, work-plans leaf **0.96 yes**. Files: `config/skills/{goal,orchestration,work-plans}/SKILL.md`, this file.

> 2026-09-23 — **work-plans gains an advisory jev judgment at both ends of a plan.** `config/skills/work-plans/SKILL.md` § Jev judgment: at open, `jev_triage` on `plan.md` (path item, read server-side) checks `scope_bounded` / `acceptance_verifiable` / `graph_valid` / `no_placeholders`; before flipping DONE/FAILED, `jev_check` on the frozen acceptance + `report.md` + `status.md` checks that every criterion has matching evidence and the artifacts agree. Advisory only — `plan-check.sh` + the artifact rules stay authoritative; jev never opens, blocks, or closes a plan. Wired into the pipeline: `goal` Phase 3 runs the open judgment before the execution gate; `orchestration` runs the closure judgment before DONE/FAILED; `orchestration/references/jev-layer.md` cross-references it. Demo on the historical `status/steward-agent/plan.md`: scope_bounded yes, no_placeholders yes, acceptance_verifiable **no**, graph_valid uncertain. Files: `config/skills/work-plans/SKILL.md`, `config/skills/goal/SKILL.md`, `config/skills/orchestration/{SKILL.md,references/jev-layer.md}`, this file.

> 2026-09-23 — **`orchestration` skill gains an advisory jev judgment layer; `/goal` command names the handoff.** Wired `jev-mcp` into `config/skills/orchestration/SKILL.md` as an ADVISORY pre-filter (never replaces the human gate, the `reviewer` subagent, CI, or the evidence rule; never a completion signal): `jev_check` pre-checks the frozen plan at the execution gate; `jev_triage` pre-filters each lane's `git diff` (passed as a `path` item → read server-side, diff never enters orchestrator context) with scope/acceptance/secrets/offscript checks before the `reviewer` runs; `jev_check` on the PR pre-merge. New break point: jev unavailable/abstain → skip + fall back to the reviewer path. Runtime surfaces note MCP tools arrive via `execute` (`tools["jev-mcp"].*`). `config/opencode/commands/goal.md` rewritten to name the goal→orchestration handoff (one-off `jev_triage` over the 6 changed docs gave no herdr/opencode2 and no dangling refs; the `goal.md` coherence signal drove the rewrite). Files: `config/skills/orchestration/SKILL.md`, `config/opencode/commands/goal.md`, this file.

> 2026-09-23 — **`goal` skill split: orchestration extracted to a standalone `orchestration` skill + `/orchestrate` command.** `goal` is now the goal *lifecycle* only (intake → classify → design → protocol → track → handoff → close-out); the execution plane moved into the new `orchestration` skill (`config/skills/orchestration/SKILL.md`): main-session guard, simple/complex routing, execution gate, Phase 4 (isolate/dispatch/return), Phase 5 (verify/loop/review/merge + hardened gate + plan close-out), break points, edge cases, standing guardrails. Moved with it: `references/lane-dispatch.md`, `references/cli-reference.md`, `scripts/lane-layout.ts`, `scripts/lane-wait.ts` (now `~/.agents/skills/orchestration/...`; internal cross-refs re-pointed). `goal` keeps Phase 0–3 + a Handoff section + goal-side guardrails; `status/<plan>/plan.md` stays the single plan of record. New command `config/opencode/commands/orchestrate.md` loads `orchestration` directly for an already-frozen plan. The canonical `goal` skill already runs on luvus (herdr→luvus port, working tree, uncommitted at time of write); no `herdr` remains in `config/skills/` or `config/opencode/commands/`. `sources.json` `keep` gains `orchestration`. Files: `config/skills/{goal/SKILL.md,orchestration/**}`, `config/opencode/commands/orchestrate.md`, `config/skills/sources.json`, this file.

> 2026-09-23 — **researcher tool-boundary fix (no `shell`) — aborted with no report.** Session `ses_f3140fcf5ffevQdXmgSWaQTo7b` (researcher, "Audit custom opencode plugins V2 health") ended `finish=error` / `error.type=aborted` at seq 281 with no merged report. Cause: the task required system-level checks (`which opencode`, `opencode version`, nix-store plugin-loader path), but `researcher` has **no `shell` permission** while the injected `config/opencode/AGENTS.md:19` advertises `shell` as a built-in tool — so the model passed shell commands to `execute`. `execute` is the V2 **JS Code Mode sandbox** (no `child_process`/`require`/fs) — all 15 calls failed `Unexpected token` (seq 114–281), it looped, ignored its own successful `explore` child (built-in `explore` **has** `shell`; 68 shell calls, returned `opencode v2.0.15` + binary/loader paths), and was interrupted. Fix: `config/opencode/agents/researcher.md` body now states the boundary — you have NO `shell`; never pass shell commands to `execute` (MCP tools only: `tools.codegraph.*`/`tools.icm.*`/`tools.browser.*`); delegate every system-level command (binary discovery, `which`/`readlink`, version checks, `ls`/`find`, nix-store paths, build/tooling state) to an `explore` child; never re-verify a child's system findings inline. Permissions unchanged (still read-only). Files: `config/opencode/agents/researcher.md`, this file. Takes effect at next hm-switch (agents are nix-store symlinks).

> 2026-09-23 — **`TYPESAFE_API_KEY` verified live; env-restart footgun recorded; jev-mcp 0.5.0 exposes a different tool set than its README.** The key lives only in `~/projects/dotfiles/.env.toml` (top-level, `apikey_…` — `.env.toml.example` placeholder corrected from `ts-…`); there is no `~/.env.toml`. Two consumers, both verified: new interactive zsh gets it from `config/zsh/extra.zsh`, and `home/modules/env` imports it into the systemd user env on every `hm switch` (`systemctl --user show-environment` → present). **Footgun:** the opencode background service is daemonized and inherits the environment of whatever launched it, *not* the systemd user env — `opencode service restart` from a shell that predates the key leaves `{env:TYPESAFE_API_KEY}` empty for the `jev-mcp` child (observed: service env had 0 `TYPESAFE` lines after a restart from a stale shell, 1 after restarting from a key-bearing shell). Restart the service from a shell that has the key (or after `hm`), and relaunch long-running agent TUIs, because MCP env is resolved once at process start. Live proof of the credential: `jev_models` (called over MCP stdio with the key) returned `active_model: jev-latest` + the model catalog. **Tool-set mismatch:** `jev-mcp@0.5.0` publishes 6 generic question-pack tools — `jev_classify`, `jev_score`, `jev_check`, `jev_ask`, `jev_triage`, `jev_models` — not the `jev_review` / `jev_verify` / `jev_assess_change_risk` / `jev_check_requirement` set documented in its README, so the advertised diff-review gate is not available from this build; use `jev_ask`/`jev_check` packs or omp-jev (which has its own planner/dispatcher/decide surface) instead.

> 2026-09-23 — **herdr replaced by luvus; omp config added to dotfiles; jev installed for both harnesses.** (1) Multiplexer cutover: `home/modules/upstream/default.nix` + `scripts/install-manual.sh` install `luvus` (`LUVUS_INSTALL_DIR=~/.local/bin`, v0.14.2) instead of herdr; new `home/modules/luvus` deletes the herdr leftovers (`~/.local/bin/herdr`, `~/.config/herdr`, `~/.omp/agent/extensions/herdr-omp-agent-state.ts`, `~/.agents/skills/herdr`) and runs `luvus integration install omp|opencode` + `luvus skill enable` (bundled release-matched skill → `~/.agents/skills/luvus`, `~/.config/opencode/skills/luvus`, `~/.omp/agent/skills/luvus`). `config/skills/herdr/` deleted; the `/goal` lane dispatch is ported (`config/skills/goal/`): `lane-layout.ts` rewritten for luvus (`pane split --auto`, `pane run`, one atomic UHP `layout.apply` per tab) and verified for both the single-tab master+grid and the overflow-tab path. (2) **`cli.json` is no longer a nix-store symlink**: `luvus integration install opencode` rewrites it (adds `"plugins": ["./luvus-v2"]`) and replaced the link with a real file, so it is now cmp-guarded-copied by `opencodeSyncCliJson` with the repo copy carrying the plugin entry. (3) New MCP **`jev-mcp`** (TypeSafe Jev typed decision layer, `bun install -g --trust jev-mcp`, bin `jev-mcp`) — live judgments require `TYPESAFE_API_KEY` (`.env.toml.example`). (4) omp config is now declarative: `config/omp/{config.yml,mcp.json,models.yml,agents/*.md}` copied to `~/.omp/agent` by `home/modules/omp` (copy, not symlink — omp persists settings into config.yml at runtime) plus `omp install omp-jev` on every switch (omp-jev judgments stay disabled until `/jev enable`).

> 2026-09-23 — **Headroom proxy removed; `opencode-go` "Invalid API key" root-caused to a bad auth *account*, not the proxy; MCPs + plugin/tool sync disabled; CLI reinstalled clean.** Root cause chain: `opencode auth login opencode` (the **"OpenCode Console account" device-OAuth** method) stores an OAuth credential on integration `opencode` that (a) outranks the OpenCode Go API-key account for `opencode-go/*` calls and (b) is **rejected by zen/go**. Verified upstream: `st_…` OAuth → `/zen/v1/models` **200** but `/zen/go/v1/usage` **401 `Unauthorized`**; `sk-…` API key → 200 on both. No OAuth token works for Go (4 tested, incl. the 2026-09-05 "Personal" one); the Console OAuth path is a trap. Controlled repro, single variable: OAuth account present → `Failed to drain Session: AI.Error: Invalid API key` (10:04:03/25/48, right after the 10:03:41 login); account deleted → 3 clean `opencode run` passes (`mimo-v2.5`, `deepseek-v4.1-flash#max`, `mimo-v2.6-flash-free`). Correct connect path: `opencode auth login opencode-go --method key` (or `/connect` → OpenCode Go → API key) — **never** the Console account. Headroom was exonerated, then removed anyway per request: a bogus bearer returns the upstream's **byte-identical** `401 AuthError: Invalid API key.` direct *and* through :8787 (both `/v1/chat/completions` and `/v1/responses`); no header → upstream `Missing API key.`; a valid key → **200 through the proxy**. Headroom holds no key of its own (`~/.headroom/` had only beacon locks + `ccr_store.db`), and `headroom/providers/opencode/runtime.py` states it "reuses the user's own API keys (env / `opencode auth`)"; its only credential feature is `headroom copilot-auth` (GitHub Copilot device flow, `wrap opencode --copilot-subscription`) — **no OpenCode Console/zen auth support exists in 0.37/0.38**. Removed: 3 systemd user units (`headroom-opencode-go`/`-opencode`/`-openrouter`) stopped+disabled+deleted, `uv tool uninstall headroom-ai` (drops `headroom`, `headroom-cache-ttl`), `~/.headroom` (38 MB); plus dead CLI baggage — 242 MB stale `~/.opencode/bin/opencode2`, `~/.opencode` (57 MB), ~1.5 GB bun cache, beta profile ×4, 6.5 GB old session DB, `~/.cache/yay/opencode-bin` (disk 50 → 71 GB free). Resulting config: `opencode.jsonc` drops all three `providers.*.settings.baseURL` overrides (catalog endpoints used directly — only the `mimo-v2.5` variants block remains) and all 3 MCPs are `enabled: false`; `home/modules/opencode/default.nix` has `opencodeSyncPlugins`/`opencodeSyncIcmPlugin`/`opencodeSyncTools` inside a `/* DISABLED … */` block so `~/.config/opencode/{plugins,tools}` stay absent. Re-enable MCPs/plugins by restoring `enabled: true` and deleting those comment markers. **Same day (resolved):** once the user connected their own console API key and `opencode run --model opencode-go/deepseek-v4.1-flash#max "say OK"` returned `OK`, the diagnostic was lifted — MCPs `codegraph` + `icm` back to `enabled: true` (engram stays `false`, as before) and the three plugin/tool sync activations un-commented, then `hm switch` re-copied `~/.config/opencode/{plugins,tools}`. Files: `config/opencode/opencode.jsonc`, `home/modules/opencode/default.nix`, this file.

> 2026-09-13 — **rtk MCP removed (third-party, redundant)**. The `rtk-mcp` MCP server (`ousamabenyounes/rtk-mcp` v0.1.0) had a hardcoded command allowlist (no `opencode`, pipes, redirects), no shell semantics, and was unmaintained. The V2 `rtk` plugin (`config/opencode/plugins/rtk.ts`) now auto-rewrites every `shell` command through `rtk rewrite` — no allowlist needed, handles `&&`/`;`/`|`. The MCP was strictly redundant. Reverted the `rtk_*` agent permission rules (commit d0560e4) from all 6 agents. Removed binary `~/.local/bin/rtk-mcp`. Kept the plugin; kept `icm`, `engram`, `codegraph` MCPs. Files: `config/opencode/opencode.jsonc`, `config/opencode/AGENTS.md`, `config/opencode/agents/{researcher,swe,reviewer,architect,steward,designer}.md`, `home/modules/upstream/default.nix`, this file.

> 2026-09-13 — **rtk MCP tool (`rtk_run_command`) allowed for custom subagents**. Every deny-by-default agent (`researcher`/`swe`/`reviewer`/`architect`/`steward`/`designer`) now carries `- action: rtk_* / resource: "*" / effect: allow` alongside `codegraph_*` and `execute`/`shell`, fixing `Unknown tool 'rtk.run_command'` when subagents call `tools.rtk.run_command(...)`. `vision` skipped (no `shell`/`execute`, purely image analysis). Verified: `grep -l 'rtk_*' ~/.config/opencode/agents/*.md` lists all 6 edited files. Files: `config/opencode/agents/{researcher,swe,reviewer,architect,steward,designer}.md`, this file.

> 2026-09-13 — **ICM OpenCode plugin ported to the V2 plugin API**. `config/opencode/plugins/icm.ts` rewritten from V1 (`import type { Plugin } from "@opencode-ai/plugin"` + named-export `Plugin = async ({ $, directory }) => ({ ...hooks })`) to the v2.0.2 shape `export default { id: "icm", async setup(ctx) { … } }`. Findings from the installed v2.0.2 binary (196 MB, not stripped): there is **no server-side `@opencode/plugin` module** — only `@opencode/plugin/tui` is host-registered (see 2026-09-08 subagents banner) — and **no `Plugin.define`**; the loader validates the default export against `{ id, effect | setup }` and rejects V1 with `Plugin must export a default definition with an id and an effect or setup function.` So the file imports nothing and uses the global `Bun` (same zero-import pattern as `rtk.ts`; a bare `@opencode/plugin` import cannot resolve server-side). Hook mapping: `tool.execute.after` → `ctx.tool.hook("execute.after", event)`, event `= { tool, sessionID, agent, messageID, id, input, status, result | error }`, `result = { output, content, metadata }`; `experimental.session.compacting` → `ctx.session.hook("compaction", event)` with `event.messages`; `experimental.chat.system.transform` → `ctx.session.hook("context", event)` with `event.system` (parts `{ type:"text", text }`, awaited per model request → deduped per `event.sessionID`). `session.created` (log-only) dropped — no direct V2 equivalent. Behavior preserved: every 3rd tool call enqueues `icm extract --enqueue -p <project>` (cap 8000; text from `result.content`), every 10th enqueue forks detached `icm extract-pending --limit 30`; compaction enqueues the last 20 assistant messages (cap 4000) + drain; `wake-up --project` + `recall-project --limit 5` injected once per session. Sync unchanged (`home.activation.opencodeSyncIcmPlugin` still copies the single file — no `package.json`/`node_modules` needed). Verified: `bun build --target=node` bundles clean; behavior smoke test (Node + fake global `Bun`) covers 3rd-call enqueue, 8000 cap, 10-enqueue detached drain, compaction slice/drain, per-session dedupe, and missing-binary disable. Files: `config/opencode/plugins/icm.ts`, this file.

> 2026-09-13 — **ICM OpenCode plugin added declaratively** (replaces imperative `icm init --mode hook`). New `config/opencode/plugins/icm.ts` — the `rtk-ai/icm` project's OpenCode plugin that wires four hook layers: (0) `tool.execute.after` — extracts facts from tool output every N calls (enqueue-only with batched drain to avoid per-call fastembed model reloads, see issue #239); (1) `experimental.session.compacting` — extracts from the last 20 assistant messages before compaction; (2) `session.created` — logs session start; (3) `experimental.chat.system.transform` — injects the project's wake-up pack and top-N recalled memories into the system prompt once per session (keyed by sessionID). Synced as a real mutable file (not a nix-store symlink) via new `home.activation.opencodeSyncIcmPlugin` in `home/modules/opencode/default.nix`, matching the existing pattern for `opencodeSyncPlugins` and `rtk.ts`. Files: `config/opencode/plugins/icm.ts`, `home/modules/opencode/default.nix`, this file.

> 2026-09-13 — **rtk auto-rewrite ported to the V2 plugin API (working)**. opencode v2.0.2 dropped the V1 server-side `tool.execute.before` hook; `rtk init -g --opencode` (rtk v0.49.0) emits a V1 named-export plugin (no `default`) that the v2.0.2 loader rejects: `Plugin must export a default definition with an id and an effect or setup function`. Correct V2 shape: `export default { id, setup(ctx) }`, where `ctx` exposes domains incl. `tool` (`{reload, transform, hook}`). Port: `ctx.tool.hook("execute.before", cb)`; `cb` payload is `{ tool, sessionID, agent, messageID, id, input }` and may mutate `input.command` before execution. `config/opencode/plugins/rtk.ts` does that for `shell`/`bash` via sync `Bun.spawnSync(["rtk","rewrite",cmd])`, swapping the command when the rewrite differs. Verified live: raw `git status` → rtk-compact output; payload shape confirmed with a throwaway probe. Files: `config/opencode/plugins/rtk.ts`, `home/modules/opencode/default.nix` (`opencodeSyncPlugins` copies it as a real file), this file. Same day: removed ~3.8 GB of dead `@opencode-ai/*` beta/v1 global packages + bun cache (superseded by `@opencode/cli@2.0.2`; `opencode2` is now an alias of `@opencode/cli`).

> 2026-09-13 — **Code Mode requires an explicit `execute` permission** (codegraph was unreachable for subagents until fixed). The agent permission envelope `* deny` + `codegraph_*` allow was NOT enough: the model's `execute` call failed with `No tool named "execute" is currently available`, so no MCP/Code Mode tool could be called (root cause of `researcher` replying it had no codegraph access). Fix: added `- action: execute / resource: "*" / effect: allow` to `researcher`/`swe`/`reviewer`/`architect` (built-in `explore` already had it). Verified: `researcher` and `swe` now call `tools.codegraph.codegraph_explore(...)` → DONE. Also confirmed no stale `tools["codebase-memory-mcp"]` remains in `config/skills` or `~/.agents/skills` (0 hits; only `CONFIGURATION.md:37` historical banner and stale `instruction_blob` cache rows in `~/.local/share/opencode/opencode.db`, which are not injected). Files: `config/opencode/agents/{researcher,swe,reviewer,architect}.md`, this file.

> 2026-09-13 — **codegraph replaces codebase-memory-mcp (hard cutover)**. `codebase-memory-mcp` is removed entirely — MCP server entry, all agent permission rules, installer blocks, and the live-only artifacts (`~/.config/opencode/agents/codebase-memory*.md`, `~/.config/opencode/skills/codebase-memory/`, `~/.config/opencode/plugins/cbm-augment.ts`); the `codebase-memory-mcp` binary + cache were uninstalled (~321M freed). New MCP: `codegraph` (`"command": ["codegraph", "serve", "--mcp"]`, `CODEGRAPH_TELEMETRY=0`), v1.6.0 via `bun install -g --trust @colbymchenry/codegraph`; the default server exposes **one** tool, `codegraph_explore` (Read-equivalent — verbatim source + call paths + blast radius in one call); the other 7 tools stay disabled unless `CODEGRAPH_MCP_TOOLS` allowlists them. No account-wide store: **every project needs its own index** — run `codegraph init` in the project root; no `.codegraph/` directory means the server is inactive (fall back to grep). `.codegraph/` is gitignored. Code Mode namespace: `tools.codegraph.codegraph_explore(...)`; OpenCode permission action `codegraph_*` (wildcard, mirrors the old `codebase_memory_mcp_*` convention). `researcher`/`swe`/`reviewer`/`architect` each carry a single `codegraph_*` allow; `researcher` fan-out is now `explore` only (`codebase-memory-scout` gone). Subagents don't see MCP initialize guidance — prompts must name `codegraph_explore` (or the `codegraph explore` CLI). Installers (`home/modules/upstream/default.nix`, `scripts/install-manual.sh`) now bun-install codegraph with the existing guard/warn style. Files: `config/opencode/opencode.jsonc`, `config/opencode/AGENTS.md`, `config/opencode/agents/{researcher,swe,reviewer,architect}.md`, `config/skills/{explorer,swe,reviewer,architect,goal}/SKILL.md`, `home/modules/upstream/default.nix`, `home/modules/{packages,manual/default}.nix`, `scripts/install-manual.sh`, `.gitignore`, `README.md`, this file. Per-project ergonomics: zsh helpers `cgi` (init-or-sync the cwd/nearest-ancestor index, then print `status`) and `cgs` (`codegraph status "$@"`) added to `config/zsh/extra.zsh`; both forward an optional path.

> 2026-09-12 — **reasoning-effort variants wired for the mimo subagents** (speedup request). OpenCode v2 model variants live under `providers.<id>.models.<model>.variants` and are an **ARRAY** of `{ id, settings?, headers?, body? }` — NOT a record. A record is rejected (`configuration normalization diagnostic … skipped malformed recognized value`) and drops the **whole provider block** (baseURL included). Added to `config/opencode/opencode.jsonc`: `providers.opencode-go.models."mimo-v2.5".variants` = `[{id:"none",settings:{reasoningEffort:"none"}},{id:"low",…"low"},{id:"medium",…"medium"}]`. Selection is the model `#variant` suffix: `researcher` → `mimo-v2.5#medium` (coordinator — keeps reasoning for fan-out/merge), `steward` → `mimo-v2.5#low` (mechanical), `vision` → `mimo-v2.5#none`; built-in `explore` pinned explicitly via `agents.explore.model = "opencode-go/mimo-v2.5#none"` so scouts don't inherit the researcher's medium. Verified via `session_v2`: the `model` column carries the variant, and `tokens_reasoning` is >0 for medium/low and 0 for none. Files: `config/opencode/opencode.jsonc`, `config/opencode/agents/{researcher,steward,vision}.md`, this file.

> 2026-09-12 — **steward delegation trigger strengthened** (routing smoke test). Natural `opencode run` prompts (no agent names, no "delegate" wording) showed `researcher` routed correctly for exploration asks, but `steward` was NOT used — the primary ran repo status / validation / doc-drift checks inline, ignoring the "every upkeep chore MUST route to `steward`" mandate. Fix: (1) `config/opencode/agents/steward.md` description rewritten trigger-rich and imperative ("Use PROACTIVELY and ALWAYS for any repo status/health check … delegate even a single trivial-looking check"), because the subagent tool surfaces that description to the primary; (2) `config/opencode/AGENTS.md` Tool-Selection bullet + Agent-Selection table now state that read-only/trivial checks (a bare `git status`, "is it clean", "do checks pass", docs drift) MUST still be delegated — never run inline. Re-test with the same natural prompts: upkeep → `steward`; combined health-check → `researcher` + `steward` (both verified via `session_v2` parent_id). Files: `config/opencode/agents/steward.md`, `config/opencode/AGENTS.md`, this file.

> 2026-09-12 — gate hardening + docs sync + `mode: subagent` limitation recorded. `scripts/validate.sh` Check 1b fixed: `nix fmt` now redirects stdin (`</dev/null`, fixes the bare-`nixfmt` empty-stdin abort) and the dead legacy `nixpkgs-fmt` fallback was removed; the deadnix check now probes `nix run nixpkgs#deadnix -- --version` and SKIPs when the tool cannot be provided, instead of failing a healthy repo for environmental reasons. Surfacing the previously-masked real issues then required cleaning `home/modules/skills/default.nix`: removed the unused `home` let-binding (and the now-orphaned `config` module arg) and ran `nix fmt` on it. `validate.sh` now **33 PASS / 0 FAIL / 4 SKIP**, exit 0. Docs synced: the embedded `opencode.jsonc` sample regains `"experimental": { "subagent_depth": 3 }`, and the Stack Overview no longer calls `AGENTS.md` "manual sync" (it is a Nix symlink, `home/modules/opencode/default.nix:9`). **Separate but important — `mode: subagent` is NOT a hard primary gate**: the subagent TOOL only rejects children with `mode === "primary"`; `opencode run --agent <subagent-only>` resolves the name directly and bypasses the TUI's `mode !== "subagent"` filter, so `researcher`/`steward`/`vision` CAN be launched as primary. OpenCode v2.0.2 offers no config to block this (`experimental.policies` supports only the `provider.use` action; `default_agent` validation is a separate code path). A CLI PATH-shadowing guard wrapper was prototyped and **rejected as too hacky**; a real fix needs an upstream `agent.use` policy action or a `mode` check inside `Agent.resolve`. Files: `scripts/validate.sh`, `home/modules/skills/default.nix`, `config/opencode/CONFIGURATION.md`.

> 2026-09-12 — **nested subagents enabled**: added `"experimental": { "subagent_depth": 3 }` to `config/opencode/opencode.jsonc`. Root cause (opencode v2.0.2 runtime): the subagent tool reads `entries.experimental?.subagent_depth ?? 1` and errors `Subagent depth limit reached` when `depth >= limit`; depth counts ancestors — top-level session = 0, a `subagent` child = 1, its children = 2. The default `1` silently blocked EVERY configured fan-out at runtime: `researcher` → `explore`/`codebase-memory-scout` (this file, 2026-09-12 fan-out entry) and `reviewer` → async per-lane reviewers. Set to `3` (user request: headroom beyond the currently-needed one level of leaf children; recursion is still bounded by the per-agent `subagent` permission rules — `researcher` denies all but `explore`/`codebase-memory-scout` — and by `steps` caps, so depth only widens what nested fan-out can chain, it does not enable unbounded recursion). SDK type gotcha: `types.gen.d.ts:1566` lists a top-level `subagent_depth`, but the runtime only reads the nested `experimental` key — use nested. Verified at depth 2: a hard 5-thread `researcher` task spawned 5 `explore` children (SQLite `session_v2` parent_id) and merged all 5. Files: `config/opencode/opencode.jsonc`, this file.

> 2026-09-12 — **supersedes the two 2026-09-12 entries below**: `researcher` + `steward` are now **subagent-only** (`mode: subagent`) and `/goal`'s subagent plane is no longer read-only-only. `steward` (non-behavior upkeep) runs as a **mutating subagent** in the control checkout — no worktree isolation — with a **hardened gate** (`goal/SKILL.md` Phase 5: serialize one at a time; node owns named files; never touch `status/<plan>/**` or a lane's files; no commit/push; orchestrator runs the frozen gate + `git diff` scope check vs the delegated subgraph and reverts out-of-scope/gate-fail). Application-behavior mutation stays on worktree-isolated herdr lanes (`swe`/`designer`); `steward` is removed from lane roles (`lane-dispatch.md` step 4, `cli-reference.md` runner `ROLE`). Read-only subagents unchanged (`architect`/`researcher`/`reviewer`). Tradeoff (accepted by user): a mutating subagent has no worktree isolation; the hardened gate verifies but cannot prevent concurrent-write races, so mutating subagents are serialized and scope-bound. Files: `config/opencode/agents/{researcher,steward}.md`, `config/opencode/AGENTS.md`, `config/skills/goal/{SKILL.md,references/lane-dispatch.md,references/cli-reference.md}`, this file.

> 2026-09-12 — researcher/steward maximized for token savings (user request; both run on `opencode-go/mimo-v2.5`). `researcher` (`config/opencode/agents/researcher.md`): `subagent` is now `deny *` + `allow explore` + `allow codebase-memory-scout` (leaf-only, no recursion), so it can fan out read-only children; body gains a mandatory fan-out rule (≥2 independent lookups → parallel children foreground, one per question, cap = question count, terse merge; no `background: true` — a background child returns only a session id and the run can end before merge); description enriched with trace/flow triggers so the parent selects it more often. `config/opencode/AGENTS.md`: researcher delegation promoted from "by default" to mandatory (primary MUST delegate; parallel `researcher` allowed only for disjoint scopes — overlap forbidden), and steward routing made explicit — one Agent-Selection row per chore class (git lifecycle / docs sync / hygiene / release / deps / gates) plus a Tool-Selection mandate "route every routine upkeep chore to `steward`, not `swe`". Enforcement is prompt-level only (no hard permission gate); no `steps`/model change. Nested subagents are V2-supported (a child uses its own `subagent` permissions); recursion is prevented by denying `researcher`/`architect`/`swe`/`general` as children. Caveat: fan-out cuts cost/quota per token, not total tokens — the cap is the independent-question count; `mimo-v2.5` quota is 30.1k req/5h. Files: `config/opencode/agents/researcher.md`, `config/opencode/AGENTS.md`, `config/skills/goal/SKILL.md`, `config/skills/goal/references/lane-dispatch.md`, this file. Takes effect at next hm-switch (nix-store symlinks; the goal skill live-links from dotfiles).

> 2026-09-12 — removed the last two orphans: `sqlite-database-expert` and `ui-toolkit-web` (no upstream, no license, referenced by nothing). `git rm`; dropped from keep. Committed set 48 → **46 dirs** (19 local + 27 wired); validator 50 SKILL.md / 8 warnings, 0 errors. Orphan cleanup complete — 5 removed in total: `cc-design`, `react-doctor`, `loop-engineering`, `sqlite-database-expert`, `ui-toolkit-web`.

> 2026-09-12 — audit fixes applied + `loop-engineering` dropped: (1) removed the non-standard `hidden: true` from `agent-browser/SKILL.md:5` and added a strip step to `skills-sync.sh --wired` so upstream re-imports stay clean; (2) `sources.json` now records `JuliusBrussee/caveman` as a wired source (7 skills) — the refresh overwrites customizations, so diff first; (3) killed the silent-sync failure: `skills-sync.sh` uses `mktemp -d` instead of a hardcoded `/tmp/opencode`, and the hm-switch activation runs `--global --check` and prints a WARNING when skills are still missing. `loop-engineering` removed (30-line orphan API contract for a runtime not in the repo). Committed set 49 → **48 dirs** (21 local + 27 wired); validator 52 SKILL.md / 11 warnings (`hidden` warning gone). Remaining orphan candidates for decision: `sqlite-database-expert`, `ui-toolkit-web`.

> 2026-09-12 — dropped `react-doctor` from the committed set: React-specific, so it belongs to React projects, not the global root. `git rm -r config/skills/react-doctor`; removed from `sources.json` keep; committed set 50 → **49 dirs** (29 local + 20 wired). Nix manages global only — no project scope was added to the manifest; `nix`/hm-switch will not provision stack-specific skills. Upstream (for projects that want it): `millionco/react-doctor` ships `skills/react-doctor`. Validator 53 SKILL.md, 0 errors. Still under review: `loop-engineering`, `sqlite-database-expert`, `ui-toolkit-web` (same orphan/no-source profile).

> 2026-09-12 — dropped `cc-design` from the committed set: orphaned (no agent/command/skill referenced it), no recorded upstream or license. `git rm -r config/skills/cc-design`; removed from `sources.json` keep; committed set 51 → **50 dirs** (30 local + 20 wired). Validator 54 SKILL.md, 0 errors. Still under review: `loop-engineering`, `react-doctor`, `sqlite-database-expert`, `ui-toolkit-web` (same orphan/no-source profile).

> 2026-09-12 — reviewer reports now human-friendly by contract: new `config/skills/reviewer/references/human-friendly-reports.md` owns report writing + design — 10-second verdict test, plain-language rules (verdict first, verb-first fixes, ≤3-line paragraphs, bullets over prose, no pasted audit prose), Problem → Fix → Why card shape, page recipe, diagram/table rules, anti-patterns, pre-flight checklist, and a worked before/after. `reviewer/SKILL.md` routes to it in both the text output format and the HTML section; `assets/review-report.html` gains a verdict lede line, verb-first fix bullets, table CSS, and commented optional blocks (top fixes, all-findings table). Origin: the first HTML audit report scored 7/10 on design but its cards still contained the raw audit prose — design without rewriting still fails. HTML stays strictly on explicit user request; automation (goal lanes, subagent reviews) keeps the cheap text format.

> 2026-09-12 — skills vendoring overhaul (aggressive split): `config/skills/` commits only **51** skills (31 local-authored + 20 wired upstream exceptions); **124** third-party dirs removed from git. Provenance lives in committed `config/skills/sources.json`; externalized skills install **globally on every hm-switch** via new `scripts/skills-sync.sh --global` (`npx skills add … -a universal --copy` from `$HOME` → `~/.agents/skills/`), or per project on demand. `~/.agents/skills` changed from a whole-dir symlink to a **real directory**: committed skills are per-skill out-of-store symlinks, externalized skills are npx-installed siblings — so a global install never mutates the repo. Retires `npx openskills` + the untracked `~/.agents/.skill-lock.json` as provenance. Repo skills 28 MB → 1.6 MB (1519 tracked files deleted); committed set 189 → 55 SKILL.md (externalized re-added at switch). Validator gains `--manifest` (asserts committed keep/wired skills exist); `validate.sh` Check 7 wires it; `check-secrets.sh` exclusion list dropped. Docs synced (`README.md`, `AGENTS.md` load fallback, `reviewer.md`, `swe` skill discovery line). Backup refs: branch/tag `skills-full-20260912`.

> 2026-09-12 — standardized on `opencode` (v2): the `opencode2` alias is no longer needed. `@opencode/cli` ships both `opencode` and `opencode2` bins (same binary), and v2 is now the `latest` dist-tag (`2.0.1`); the `beta` tag moved back to the old v1 prerelease line (`0.0.0-beta-19507`). Install target fixed `@opencode/cli@beta` → `@opencode/cli@latest` in `home/modules/opencode/default.nix` (`opencodeBunInstall`) + `scripts/install-manual.sh` — the old target would have downgraded the live 2.0.1 to v1 beta on the next switch. Renamed every operational `opencode2` reference to `opencode` in `config/skills/goal/{SKILL.md,references/cli-reference.md,references/lane-dispatch.md}` + `config/skills/brainstorm-studio/visual-companion.md`, and refreshed the pin in `cli-reference.md` (`v0.0.0-beta-19425` → `2.0.1`). Also refreshed this file's current-state drift (stack overview, agent/plugin lists, main-config sample). Changelog history keeps the old name.

> 2026-09-12 — `goal` skill: `steward` added as a **mutation lane role** (lane roles now `swe`/`designer`/`steward`), scoped to non-behavior upkeep (deps, docs sync, hygiene, release chores, gate runs) so small mechanical mutation nodes run on the cheap `mimo-v2.5` instead of burning `swe`. Decision (design-thinking/graph-protocol): steward **mutates**, so it belongs on the goal mutation plane (herdr lane), never the read-only `subagent` plane (`lane-dispatch.md` — subagent never mutates; a mutating subagent would edit the shared control checkout and break isolation + the orchestrator guard). Cheapness comes from the role/model, not from the subagent tool; task size never waives isolation. New E break point: steward lane meets an application-behavior change → WAIT + re-dispatch to `swe`/`designer`; steward never absorbs behavior changes. Edits: `config/skills/goal/SKILL.md` (delegation lane-role list, §4.2 discovery roles, standing guardrail, Break points) + `config/skills/goal/references/lane-dispatch.md` (step 4 role list) + `config/skills/goal/references/cli-reference.md` (runner `ROLE="<swe|designer|steward>"`). Outside `/goal`, steward stays a normal delegated agent/subagent for small upkeep.

> 2026-09-12 — `goal` lane panes now close at plan close-out (user request, reverses the 2026-09-12 persistent-pane entry below): panes persist *through* the loop (visible progress, scrollback for inspection, same-pane follow-up, `opencode2 --session` resume of a lane dead before DONE) and are closed only when the plan reaches DONE/FAILED. New "Plan close-out (goal reached)" step in `SKILL.md` §5 + `lane-dispatch.md` step 8: the orchestrator closes every lane pane it created (`herdr pane close <pane-id>`, only its own panes) once all lanes are closed out (PRs merged, or terminally parked/reported) or the plan closes FAILED, then removes merged worktree/branch and finalizes tracking; a pane-close failure is non-fatal (report + continue); the plan is not DONE until its panes are closed. Per-lane mid-loop closing stays forbidden (resume/inspection would break). Runner `exec`s the shell as before — it never closes its own pane; `cli-reference.md` runner comment + "Drive a lane" line updated. Files: `config/skills/goal/{SKILL.md,references/lane-dispatch.md,references/cli-reference.md}`.

> 2026-09-12 — new `steward` agent + repo-authored `steward` skill for routine repo upkeep, keeping expensive implementer tokens for `swe`. `config/opencode/agents/steward.md`: thin envelope, `mode: all`, model `opencode-go/mimo-v2.5` (same cheap class as `researcher`), `steps: 40`, deny-by-default permissions — read/glob/grep/list/edit/shell/external_directory/skill + engram `mem_*` (4) allow, webfetch/websearch/question/subagent deny (codebase-memory omitted — not needed, saves tokens). `config/skills/steward/SKILL.md`: chore router (git status/stage/commit/branch/worktree/stash, docs sync, repo hygiene, release, dependency bumps, gate runs) with conservative gates — commits only when explicitly asked, never pushes/tags/rewrites history unprompted, destructive needs confirmation, `.env`/secrets refused, behavior changes handed to `swe`; defers all git mutation to `git-workflow`. Also updated `config/opencode/AGENTS.md` (Agent Selection Rules + one steward row) and `config/opencode/CONFIGURATION.md` (this banner, Agents table row, model-pin line, repo-authored exceptions, routing boundary). No `opencode.jsonc`/`default.nix`/MCP change — `agents/` and `config/skills` are whole-dir symlinks, so files are auto-discovered at the next hm-switch.

> 2026-09-12 — `config/opencode/AGENTS.md` tool calls migrated to OpenCode V2 (source: V2 docs `docs/tools` + `docs/agents` + `docs/mcp-servers`). New "Tool Calling (V2)" section: subagent delegation is the `subagent` tool — `subagent(agent, description, prompt, background?)` — not V1 `task()`/`delegate()` (all 4 call-sites fixed: caveman subagent line, parallel research, tool failures, parallel checklist); MCP + browser tools are Code Mode namespaces reached through `execute` (`tools.engram.*`, `tools["codebase-memory-mcp"].*`, `tools.rtk.*`, `tools.browser.*`), not direct tools; rtk shell guidance now `rtk <cmd>` prefix in the `shell` tool or `tools.rtk.run_command(...)` via `execute`. Codebase-memory section intro notes the Code Mode namespace. Files: `config/opencode/AGENTS.md` + `CONFIGURATION.md`. Live `~/.config/opencode/AGENTS.md` is a nix-store symlink — takes effect at next hm-switch.

> 2026-09-12 — `goal` CLI dispatch is now deterministic — kills the repeated `--help` probing observed during `/goal` runs (`opencode2 run --help`, `herdr pane run --help`, `herdr agent --help`). Root cause: `references/lane-dispatch.md` gave partial herdr syntax, no canonical `opencode2 run` invocation or runner template, and contradicted itself (`herdr agent start/prompt` vs "no opencode2 kind — use `pane run`"); nested herdr `--help` prints only the top-level help, so every probe was a wasted nondeterministic step. New `config/skills/goal/references/cli-reference.md` pins exact signatures (herdr 0.9.0: `pane layout/split/run/read/close`, `tab create`, `agent …`; opencode2: `run --auto --model --agent` with positional message, no `--prompt`) plus a canonical lane-runner template (`opencode2 run … | tee tmp`, atomic `mv` to `<slug>-return.md`, `exec` shell), and states plainly: do NOT probe `--help`. `SKILL.md` runtime + §4.2 and `lane-dispatch.md` intro + steps 4/5 rewritten to point at it and drop the `agent start/prompt` lane path. Files: `config/skills/goal/{SKILL.md,references/lane-dispatch.md,references/cli-reference.md}`.

> 2026-09-12 — `brainstorm-studio` spec review gate now offers an explicit "just approve" path: at the user review gate the user picks one of three — **just approve** (spec is final; stop, no plan or implementation), **approve + plan** (invoke writing-plans), or **changes** (revise + re-run self-review). Replaces the old two-step "review spec" then separate "want a plan?" prompt. Process-flow graph collapses the `User wants a plan?` diamond into labeled edges from `User reviews spec?`; checklist item 8/9 and the Implementation section rewritten; `spec-document-reviewer-prompt.md` purpose says "ready to finalize or hand to planning". Files: `config/skills/brainstorm-studio/{SKILL.md,spec-document-reviewer-prompt.md}`.

> 2026-09-12 — `goal` lane panes are now persistent + visible (user request): a lane runs foreground in its own herdr pane so progress is watchable live — never detached or backgrounded — and the pane is NOT closed at DONE; the runner returns it to its shell so scrollback stays for inspection and the pane is reusable (same-pane follow-up, or `opencode2 --session` resume of a lane that died before done). Completion is still the durable `<slug>-return.md` file-sentinel (`lane-wait.ts` behavior unchanged), not scrollback. Updated `config/skills/goal/SKILL.md` (graph lane lifecycle, delegation bullets, layout reflow line, §4.2 dispatch, §4.3 return + lane lifecycle, lane-dead break point, graph Boundary) and `config/skills/goal/references/lane-dispatch.md` (steps 3/4/5/7) + `config/skills/goal/scripts/lane-wait.ts` docstring. Read-only nodes unchanged: `architect`/`researcher` stay inline `subagent`, `reviewer` stays async `subagent`.

> 2026-09-12 — `brainstorm-studio`/`brainstorming`/`writing-plans`: the writing-plans handoff is now optional — the approved spec is a valid terminal state. Flow gains a "User wants a plan?" decision before invoking writing-plans; checklist/implementation sections ask first instead of mandating it. Specs and plans are local-only artifacts: never committed or pushed by any skill, left unstaged for the user and gitignored (studio dir fully ignored; spec/plan dirs gitignored if tracked). `architect` routes to writing-plans only when a plan is requested. Files: `config/skills/{brainstorm-studio,brainstorming,writing-plans,architect}`.

> 2026-09-12 — researcher-first delegation rule in `config/opencode/AGENTS.md` (design-thinking graph-protocol). Applied the graph-protocol to the delegation policy itself: node = build/primary session, A = delegate(`researcher`) for exploration/research, E = primary hand-explores instead of delegating (the break being closed) + MCP-absent grep fallback + web-down fetch chain, R = subgraph (project/exact question/known qnames/evidence contract/WHY) in every researcher prompt, boundary = prompt subgraph in / findings graph out. Tool Selection now states **delegate to `researcher` by default** for multi-file exploration and all web research; inline only cheap single-file lookups. Added codebase-exploration and web-research prompt contracts (evidence: `path:line`+snippet; versioned sources; never invent APIs); parallel research → background `task()` to `researcher`. Agent Selection table now marks researcher "default — always delegate" for API/library research and codebase exploration. Takes effect at next hm-switch (AGENTS.md is a nix store symlink).

> 2026-09-12 — `goal` lane layout redesigned with design-graph (variant C, master + grid): the orchestrator keeps a fixed left master column (full height, ~34%), lanes tile a balanced grid to the right instead of repeated `--direction right` splits into skinny columns. New `config/skills/goal/scripts/lane-layout.ts` (`--anchor <pane> --lanes '<json>' [--master-ratio --min-w --min-h --dry-run]`) computes columns/rows (target tile aspect ~2:1, min 60x16 cells), splits the grid deterministically (verified herdr `--ratio` semantics: original pane keeps r, new pane gets 1−r), sets each pane cwd = its worktree, and overflows N beyond one tab's capacity to extra lane-only tabs. Wired into `references/lane-dispatch.md` step 3 (layout once per wave, after all worktrees) + `SKILL.md` §4.2. Tested live in a scratch tab: N=1 (master+lane), N=2 (cwd map /tmp + /home), N=3 ([2,1] L-grid, master 78), N=9 (overflow → 8-lane tab + 1-lane tab).

> 2026-09-12 — `goal` skill updated graph-first (design-thinking) to match two runtime changes: (1) herdr lane panes are now short-lived — the runner writes the lane report/return atomically to `<slug>-return.md` (temp + `mv`) as the LAST step, then `herdr pane close "$HERDR_PANE_ID"`; pane scrollback is gone at DONE, so the return file is the record. `scripts/lane-wait.ts` rewritten from `herdr pane wait-output` to a file-sentinel watch (`<return-file>`, 200ms bounded poll + Effect timeout, exit 0/1/2), and `lane-dispatch.md` step 4/5/7 + SKILL §4.2/§4.3 updated (dead-before-done lane still resumes via opencode2 `--session`). (2) `reviewer` subagents may now fan out background/async: the former "single foreground; background/parallel fan-out banned" rule is lifted for `reviewer` only (one per lane, read-only → collision-free, stable reviewer↔lane map, findings return to own lane). Phase 5 review is now an async per-lane wave; close-out is per-lane (a lane commits/pushes/PRs as soon as its own reviewer is green — lanes are edge-independent), `report.md`/DONE stay wave-level. New break points: lane closed before return persisted (WAIT + re-dispatch, never read scrollback); reviewer timeout/failure ≠ green.

> 2026-09-11 — exported global skills: `goal` (goal loop), `work-plans` (status/ tracking; plan-check root via `git rev-parse`), `git-workflow` (generic git discipline). Lexa keeps a project-local `git-workflow` override (git-only, self-contained). OpenCode `commands/` is now nix-managed from `config/opencode/commands/` (`/goal`).

> 2026-09-11 — researcher graph-first fix (design-thinking): drew the routing graph, closed its broken edges. `researcher` gained codebase-memory read tools (11: search_graph/trace_path/get_code_snippet/query_graph/get_architecture/search_code/get_graph_schema/list_projects/index_status/detect_changes/check_index_coverage) — the `explorer` skill referenced graph tools the permission envelope denied; added a `call-graph` route for trace/how-it-works questions (was funneled into pattern search). `explorer` rewritten as the locate subgraph: trigger-rich description, graph-first structural routing with grep for literals, fallback when MCP absent/index stale/denied, evidence contract (`path:line` + quoted snippet), explicit zero-hit reporting ("not found in <scope>" + searches run), scope-bounding (skip node_modules/dist/build/.git/generated), parallel searches, cap + truncation note. `librarian` rewritten as the external subgraph: version discipline (read manifest/lockfile first, target the pinned version, state mismatch), source chain (versioned official docs → repo source@tag incl. tests → releases/issues → community), fetch fallback chain (webfetch → websearch raw/mirror → user paste + mark unverified), evidence contract (claim + URL + version + snippet; never invent APIs; conflicts shown), output format. Both skill descriptions now carry trigger lists. Skills live-link from dotfiles; `researcher` agent takes effect at next hm-switch.

> 2026-09-11 — dropped the `playwright` MCP (`bun x @playwright/mcp`): browser automation is the `agent-browser` CLI skill (0.27.0, `~/.local/bin/agent-browser`), already the AGENTS.md-mandated workflow (snapshot-first, no vision). Removes the stray `.playwright-mcp/` browser-state dir from workspaces; `.gitignore` guards it anyway. `extract-design-system` keeps its own Node `npx playwright install chromium` — unaffected. Live `opencode.jsonc` takes effect at next hm-switch (nix store symlink).

> 2026-09-11 — designer skill rewritten graph-first (design-thinking method): two modes (Produce/Review) with explicit break points (no authority → ask; gate fails → no handoff; artifact vs project system → project wins; implementation better → update artifact), Project authority section (project-declared system/paths/gate win), Produce pipeline (authority → design-graph for flows/void states → tokens → exact-value artifact → gate → handoff), artifact anatomy (tokens, surfaces + Surface<C,V,N> void states, state matrix, layout, motion, a11y, copy), and a Handoff contract making the artifact the thing swe implements verbatim; specialist routing (design-graph / frontend-design / design-system-patterns / extract-design-system) replaces the duplicated frontend-design aesthetics prose; Review mode with severity+evidence grading and drift-routes-back-to-design rule; description now carries the trigger list ("Load before touching any design artifact or reviewing UI"). Agent deduped to a single skill pointer (removed the redundant workflow/build-gate line and the dead skill-load-fallback clause). Eval suite persisted at `config/skills/designer/evals/` (2 prompts, 8 assertions; smoke + no-hint runs 8/8 new vs 5/8 old — void states, handoff contract, graph routing the discriminators; authority discovery non-discriminating).

> 2026-09-11 — reviewer hardened: `reviewer` skill now enforces CONFIRMED/SUSPECTED evidence, no-diff handling (never invent findings on an empty change), change-vs-pre-existing scope split, explicit verdict criteria, and severity calibration by impact; permissions add `external_directory *` (reads outside the workspace, incl. /tmp) plus `cd *` and read-only git expansion (grep/ls-files/rev-parse/rev-list/merge-base/cat-file/describe/shortlog/stash list+show/worktree list/remote -v+show/branch --show-current+--list); skill `*` allow so a project-local review skill can load, and a Project authority section makes project-declared review rules win over the skill's defaults; reviewer is now caveman-exempt (full-prose output; `caveman` skill denied) so findings keep their nuance; on-request-only HTML report mode (bundled `assets/review-report.html`; sole permitted writes are `.reviews/*` (repos) and `~/.local/share/opencode/reviews/*` (non-repos), dirs created via allowlisted `mkdir -p`). Eval suite persisted at `config/skills/reviewer/evals/` (7 fixtures; iteration 2 separated revised vs old skill 92% vs 81%).

> 2026-09-11 — exported the architect process to the repo-authored, harness-agnostic `architect` skill (harness contract, stage-by-artifact router, ADR status-graph lifecycle, wrap-up format). The opencode `architect` agent is now a thin envelope (identity + permissions + skill pointer); other harnesses wire the same skill into their own agent. Re-added `architect` to the repo-authored exceptions.

> 2026-09-11 — dropped the `architect`/`planner` wrapper skills: `brainstorm-studio` already owns the design stage and `writing-plans` the plan. The `architect` agent is now a read-only single-stage router over vendored processes: `brainstorm-studio` (text-only) / `system-design` + `architecture` (lasting decision → ADR) / `writing-plans`; parent persists each artifact. Added `skill *` allow to `architect`, `designer`, `researcher` — routing was permission-blocked (only `swe`/`reviewer` had it). ADR management moved into the architect prompt: status vocabulary (proposed/accepted/deprecated/superseded/obsolete/rejected), scan-classify with evidence (scope exists/code agrees/premise holds/still recommended), stale-vs-irrelevant rules, explicit audit mode returning `## ADR status changes`, `last-reviewed` anti-rot, parent persists/commits + `manage_adr` registration. Architect gained codebase-memory read tools (search_graph/detect_changes/get_code_snippet/check_index_coverage) as optional enrichment — relevance checks are graph-grounded when the MCP is installed/indexed, and fall back to read/grep/glob + `git log` otherwise; never blocking. Default ADR dir `.agents/adr/`, project-declared location wins.

> 2026-09-11 — removed stale `brainstormer` role skill; `brainstorm-studio` is now the brainstorming entry point and adopts the `design-thinking` graph-first paradigm (draw the design as a graph; route by material to `design-thinking` / `design-graph` / graph-protocol / `call-graph`; carry the graph into the spec). Added a read-only/headless note to `brainstorm-studio` so the read-only `architect` agent can still use it text-only. Updated architect agent routing, architect/planner spec-source refs, and the repo-authored exceptions list.

> 2026-09-11 — renamed repo-authored role skills, dropped the `agents-` prefix: `agents-architect`→`architect`, `agents-brainstormer`→`brainstormer`, `agents-designer`→`designer`, `agents-explorer`→`explorer`, `agents-librarian`→`librarian`, `agents-planner`→`planner`, `agents-reviewer`→`reviewer`, `agents-swe`→`swe` (`agents-sdk` kept — vendored upstream). Updated frontmatter `name`, agent routing refs (`config/opencode/agents/*.md`), `.gitignore` comment, reviewer `evals/`+`assets/` self-refs, and the two-tier memory paths (`~/.agents/memory/swe.md`, `<repo>/.agents/memory/swe.md`).

> 2026-09-11 — `swe` memory is two-tier: project `<repo>/.agents/memory/swe.md` (gitignored) + skill-owned `~/.agents/memory/swe.md` (cross-project, machine-local). Read both project-first; write project by default, promote repo-independent lessons. Plus conditional MCP layer (engram `mem_*` + codebase-memory read tools) only when both installed; `swe` permissions allow them (engram action names inferred from the `codebase_memory_mcp_*` convention — verify after hm-switch).

> 2026-09-11 — stack conventions moved to project-local skills: removed default `frontend`/`backend`/`cli` + all stack variants (`tanstack-*`, `backend-effect-bun`, `cli-bun-effect`, `bun-runtime`, `effect-ts`, `effect-v3-to-v4`, `tailwind-4-docs`, `tailwind-design-system`, `tiptap`). Dropped `swe/available-skills.toml` — agent discovers skills itself. Global keeps agent roles, quality/workflow, general skills.

> 2026-09-11 — Agent Skills standard (agentskills.io): fixed `physics-3d-collision` invalid YAML + 6 `ckm:` names (→ dir name); added `scripts/validate-skills.sh` wired into `validate.sh` Check 7 + CI. Validator recognizes Claude Code extensions (`argument-hint`/`user-invocable`/`disable-model-invocation`); leftover 23 warnings = 13 vendor-only-key skills + 9 long bodies — accepted as-is (no vendored-frontmatter edits)

> 2026-09-11 — agents genericized (Option A): global agents no longer hardcode project structure (`app/`/`server/`/`shared/`/`cli/`, wireframes submodule, TanStack/Effect stack pins). `swe` is now a general SWE; `designer` defers design paths/build gates to the project's `AGENTS.md`/`.opencode`. Project-specific rules stay in the owning repo (lexa). Option C (split global vs per-project roster) deferred — memory topic `opencode/agent-genericization`

> 2026-09-11 — model pins (quality-first): architect/reviewer `opencode-go/deepseek-v4.1-flash#max`, swe/designer `#high`; researcher/vision `opencode-go/mimo-v2.5`

> 2026-09-11 — agent consolidation: explorer+librarian→`researcher`; architect+brainstormer+planner→`architect`; `designer` design-only (no app code); `swe` sole implementer

> 2026-09-11 — agent IDs renamed: `designer`, `explorer`, `librarian` (dropped `-jr` suffix); agent files + AGENTS.md + goal skill refs updated

> 2026-09-10 — cbm-augment V2 fix (default export id + setup/setup, V1 server kept)

> 2026-09-08 — subagents TUI crash fix (prop-drilled context, `@opencode/plugin/tui` specifier, dropped `@opencode-ai/plugin` dep)

> 2026-09-07 — no pinned `model` (session follows TUI selection, subagents inherit); cli.json syncs `tabs.layout: vertical`

> 2026-09-06 — v2 cleanup (v1 archived, plugins removed except herdr, rtk MCP added, agents V2-native)


## Historical sections (moved 2026-09-24)

## DCP (`dcp.jsonc` — archived 2026-09-06)

Removed with the plugin purge. Upstream DCP slowed (focus moved to Sleev), V1-only (V2 breaks all V1 plugins), and our copy referenced stale V1 tool names. V2 native compaction (`buffer: 10000` in opencode.jsonc) covers the basics. File archived at `~/.config/opencode-archive-v1-20260906/dcp.jsonc`; mapping dropped from default.nix. Revisit if a V2-compatible DCP/Sleev integration appears.


## Removed 2026-09-07

- **CommandCode (CC)** — full removal: pacman `command-code` pkg (`/usr/bin/commandcode`), `cc-proxy.service` user unit (npx commandcode-api-proxy :8787, held CC_API_KEY), `~/.commandcode/` data, `~/.local/bin/cc-key`. `/usr/bin/cc` untouched (gcc symlink, separate pkg). opencode-go/zen gateway unaffected — direct auth verified post-removal.
- **gmicloud provider** — dropped per user request (3 providers remain: opencode-go, opencode, openrouter); auth entry removed from `auth.json`.


## Headroom compression proxy (2026-09-07 → **removed 2026-09-23**) — historical

**Removed 2026-09-23** per user request (see top entry): units `headroom-opencode-go`/`-opencode`/`-openrouter` stopped, disabled and deleted; `uv tool uninstall headroom-ai`; `~/.headroom` deleted; `opencode.jsonc` baseURL overrides dropped. Ports 8787-8789 are free. Setup below is historical, kept for reference.

69k★ `headroomlabs-ai/headroom` v0.37.0, installed via `uv tool install "headroom-ai[all]"`. Three systemd user units, one per upstream (native `--openai-api-url` routing):

| Unit | Port | Upstream | Kompress ML |
|---|---|---|---|
| `headroom-opencode-go.service` | 8787 | https://opencode.ai/zen/go | on (primary) |
| `headroom-opencode.service` | 8788 | https://opencode.ai/zen | off |
| `headroom-openrouter.service` | 8789 | https://openrouter.ai/api | off |

opencode.jsonc `providers.<id>.settings.baseURL` used to point at `http://127.0.0.1:87xx/v1` (dropped 2026-09-23). Beacons off, rate-limit off, default `coding` profile (cache mode, prefix-safe, file reads never lossy).

**Gotchas learned**: (1) `x-headroom-base-url` header routing (shim-style) 502s silently in 0.37.0 — use native `--openai-api-url` per upstream instead; one instance per upstream. (2) auth.json zen tokens go stale; live tokens ride per-request from opencode. (3) `--port` omitted = default 8787, collides. (4) **Auth is pure passthrough** (measured 2026-09-23): bogus bearer → the upstream's byte-identical `401 AuthError: Invalid API key.` direct *and* through the proxy (both `/v1/chat/completions` and `/v1/responses`); missing header → upstream `Missing API key.`; the proxy holds no credential, so a client-side auth fault can never be a headroom fault. (5) No OpenCode Console/zen OAuth support exists (0.37/0.38) — the only credential feature is `headroom copilot-auth` (GitHub Copilot device flow).


## V1 Archive (`~/.config/opencode-archive-v1-20260906/`)

Archived 2026-09-06 during opencode2 migration:

| Path | Content |
|------|---------|
| `opencode.json` / `.bak` / `.pre-cmd-removal` | v1 main config (presets gmicloud/opencode-go, provider gmicloud MiniMax M3/M2.7, plugins omo-slim+dcp, remote MCPs) |
| `oh-my-opencode-slim/` | prompt overrides (`opencode-go/*_append.md`) |
| `.oh-my-opencode-slim/` `.ocx/` `.opencode/` | plugin caches |
| `oh-my-opencode-slim.json.backup` + `.managed-copy` | OMO-slim preset config |
| `live-v1-more/` | round 2: `commands/design.md` (dead `cc-design` ref), `service.json` (v1 service password), `tools/image.ts` (v1 SDK import), `skills/codemap` + `skills/simplify` (omo-bundled) |
| `dotfiles-more/` | dotfiles-side round 2: `tools/image.ts`, `skills/codemap/`, `skills/simplify/` |
| `dotfiles/` | dotfiles-side v1: opencode.json, oh-my-opencode-slim.json, tui.json (omo TUI plugin), package.json, skills/oh-my-opencode-slim |
| `skills-opencode-final/` | round 3: `clonedeps/deepwork/verification-planning/worktrees` (dotfiles-side omo-era dupes) + `live/` (live copies incl. `reflect`, moved to canonical `config/skills/`) |
| `live-v1-more/skills-backup/` | `*.backup` leftovers from live skills dirs |
| `dotfiles-dot-opencode/` | `~/projects/dotfiles/.opencode/` project-local v1 (opencode.json + `plugin: ["list"]`, package manifests; 62M node_modules deleted, dir removed) |
| `engram-config.json.backup` | stale `~/.engram/config.json` backup |
| `beta/` | beta profile: `opencode/` (o2 config) + `o2` wrapper script |
| `tui.json.managed-copy`, `tui.json.backup`, `tui.json.bak` | v1 TUI configs |
| `*.backup` / `*.bak` | all other backups (agents, cli, dcp, CONFIGURATION) |

Removed from dotfiles (git deletions, uncommitted): `config/opencode/opencode.json`, `config/opencode/oh-my-opencode-slim.json`, `config/opencode/tui.json`, `config/opencode/package.json`, `config/opencode/skills/` (entire dir: oh-my-opencode-slim, codemap, simplify, clonedeps, deepwork, reflect→moved to `config/skills/`, verification-planning, worktrees), `config/opencode/tools/image.ts`, `config/opencode/plugins/*`. Removed from `home/modules/opencode/default.nix`: `tui.json` + `oh-my-opencode-slim.json` + `skills` mappings; activations rewritten (`opencodeBunInstall` targets `@opencode-ai/cli@beta`, `opencodeFixPlugins` replaced by `opencodeSyncTools`).
Deleted (not in dotfiles, not archived — regenerable/quit): live `node_modules/` (87M).
Beta profile deleted: `~/.config/opencode-beta/opencode/`, `~/.local/bin/o2` (use `opencode2` + main profile now; `google-chrome/` + data dirs under opencode-beta left untouched).


## Design Decisions (recent; full history in git)

- 2026-11-16: added `spotify-api` skill (`config/skills/spotify-api`, mirrored into the Hermes `yohanes` profile `productivity/`): legacy `/me/tracks*` write endpoints return 403 for this app — likes go through `PUT|DELETE /me/library?uris=`, checks through `/me/library/contains`, playlist create through `POST /me/playlists` (`/users/{id}/playlists` is 403), and playlist deletion is `DELETE /playlists/{id}/followers`. Bundled `spotify_*` tools remain the default for playback and single-track playlist edits.

- 2026-09-09: deleted 7 omo-era skills (codemap, clonedeps, worktrees, deepwork, simplify, reflect, verification-planning); dropped `simplify` from AGENTS.md refactor template, removed dead slim Check 4 from validate.sh, debranded SOUL.md. Lane isolation covered by `using-git-worktrees`; no live cross-refs remain.

- 2026-09-06: v2 migration — archived v1 (opencode.json, omo-slim, gmicloud preset/provider, remote MCPs), removed plugins (herdr-agent-state restored from beta profile), deleted beta profile + `o2` wrapper, main profile minimal + shell/lsp/compaction/playwright. Custom agents migrated to native V2 (temperature + V1 permission blocks dropped, model-agnostic). Skills back to single root (`config/skills/` canonical, incl. rescued `reflect`). rtk MCP added (`run_command`; auto-rewrite plugin deferred). engram 1.15.7→1.20.0. default.nix activations rewritten for `@opencode-ai/cli@beta`. Compaction migrated to native V2 (`buffer`, dropped ignored `reserved`/`prune`).
- Removed 2026-09-05: `lexa-swarm` skill (user request; source `config/skills/lexa-swarm` deleted, backup kept at `~/.agents/skills.backup/`)
- Fixed 2026-09-08: opencode2 stale-version bug — `opencodeBunInstall` + `install-manual.sh` updated deprecated `@opencode-ai/cli@beta` (stalled 19271) while live `opencode2` bin actually comes from `@opencode/cli@beta` (19296). Targets switched to `bun install -g --trust @opencode/cli@beta`, so every `home-manager switch` re-resolves `@beta` → latest.
- Added 2026-09-05: `design-thinking` skill (SKILL.md router + refs/design-thinking.md, design-graph.md, graph-protocol.md, output-format.md; source r17x gist). Single ID; no AGENTS.md rule needed (auto-discovery).
- Updated 2026-09-08: `design-thinking` reframed as graph-first paradigm (umbrella: program A/E/R + orchestration delegation). Promoted its two materials into standalone skills for independent auto-discovery: `call-graph` (how-it-works/caller/trace answers, ts-fence call graph; refs/output-format.md moved out) and `design-graph` (interface Surface<C,V,N>; refs/design-graph.md moved out). All three cross-link as one r17x paradigm. Refs verified in sync with gist revision 06f999d (local = condensed paraphrase, same sections; output-format.md superset of gist's ECALL file).
- Added 2026-09-05: `/design-thinking` command (`~/.config/opencode/commands/design-thinking.md`, mirrors `design.md` pattern; loads skill, routes $ARGUMENTS). Global commands dir unmanaged by home-manager — file lives only in ~/.config.
- Chose engram over opencode-mem (no API key)
- Agent family + routing skills (2026-08-13): thin agents, thick skills, deny-by-default
- Nested skill dirs: opencode uses dir basename as ID — collisions displace (tested); variants keep unique names
- DB folded into backend (no separate skill); system design → architect, design artifacts → designer
- Skills installed globally only; never vendored in repos (gitignore `.agents/`)
- Removed 2026-08-13: Cloudflare MCP×6, Postgres MCP, lexa MCP, commandcode Go-proxy, cloudflared
