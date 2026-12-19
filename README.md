# yohanes dotfiles — Nix flake + home-manager

Reproducible dotfiles for `x86_64-linux`: CachyOS (`cachyos`) and an Omarchy host. Nix flakes + home-manager declare config only; binaries come from pacman/upstream. https://github.com/yohanesgre/dotfiles

## Install

No clone — direct from GitHub flake:

```bash
sh <(curl -fsLS https://nixos.org/nix/install) --no-daemon   # or --daemon (needs sudo)
source ~/.nix-profile/etc/profile.d/nix.sh
nix run github:nix-community/home-manager -- switch --flake github:yohanesgre/dotfiles#yohanes@cachyos -b backup
# hosts: cachyos | omarchy
```

`omarchy` is for a machine installed from the Omarchy ISO (Arch + Hyprland). It applies the shared base only and leaves packages, the login shell (`omarchy-zsh`, then `chsh` to it), nvim, fastfetch and the terminal to Omarchy; see `home/hosts/omarchy.nix` for prerequisites and the files both sides still touch. `scripts/hm-switch.sh` picks it automatically when `/usr/share/omarchy` or `~/.local/share/omarchy` exists. The `hm*` shortcuts live in `~/.config/dotfiles/shell.zsh`, which the host appends to the bottom of Omarchy's `~/.zshrc`.

With clone (dev):

```bash
git clone https://github.com/yohanesgre/dotfiles.git ~/projects/dotfiles
cd ~/projects/dotfiles
bash scripts/bootstrap.sh --host cachyos --full   # nopasswd + Nix + switch; add --remote for no-clone
# manual: scripts/install-nix.sh [--no-sudo|--daemon], then scripts/hm-switch.sh cachyos
```

Bootstrap one-liner without clone:

```bash
curl -fsSL https://raw.githubusercontent.com/yohanesgre/dotfiles/main/scripts/bootstrap.sh | bash -s -- --remote --host cachyos --full
```

Prereqs: Nix 2.35+ with flakes (`experimental-features = nix-command flakes`), `git`, `curl`.

### Omarchy

Omarchy (Arch + Hyprland) keeps ownership of packages, nvim, fastfetch and the
terminal. The login shell is zsh from `omarchy-zsh`; the host owns `~/.zshrc`
and only sources a dotfiles fragment for what Omarchy does not ship
(zsh-autosuggestions, `HIST_FCNTL_LOCK`, `zed`, nix Tab completion). The
Flutter/Android environment is NOT in that fragment — it lives in
`config/toolchain/flutter-android.sh`, sourced from `~/.zshenv` (every zsh,
including the `$SHELL -lc` probe GUI apps use), `~/.config/uwsm/env.d`
(PATH for the Hyprland session) and `environment.d` (non-PATH for systemd
services). The `omarchy` host imports only the shared base (no
`home/profiles/cachyos.nix`):

```bash
git clone https://github.com/yohanesgre/dotfiles.git ~/projects/dotfiles
bash ~/projects/dotfiles/scripts/install-nix.sh --daemon
bash ~/projects/dotfiles/scripts/hm-switch.sh   # auto-detects Omarchy
```

One-time extras, outside the flake:

```bash
sudo pacman -S zsh omarchy-zsh && omarchy-setup-zsh
chsh -s /usr/bin/zsh                 # or `omarchy-setup-zsh` then relogin
git clone git@github.com:yohanesgre/ringle.git ~/projects/ringle && (cd ~/projects/ringle && bun install)
```

Flutter/Android toolchain (user-space, ~14 GB, mutable — deliberately not
declared in Nix; `sdkmanager`/`avdmanager` must be able to write):

```bash
# JDK: tarball, not pacman — JAVA_HOME stays the single switch. Flutter prefers
# a configured jdk-dir, then Android Studio's JBR, then JAVA_HOME, so pointing
# JAVA_HOME at ~/android-studio/jbr later needs no config change.
mkdir -p ~/.local/opt && tar -xzf jdk-21*.tar.gz -C ~/.local/opt

# Android SDK + cmdline-tools into ~/Android/Sdk, accept licenses:
~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager --licenses

# fvm (+ the global SDK that puts flutter/dart on PATH via ~/fvm/default/bin)
curl -fsSL https://fvm.app/install.sh | bash
fvm global 3.32.0

# Google's Android CLI (optional; `android sdk install|list|update` without
# Android Studio). Installed by the upstream activation, `android update` refreshes.
```

No `flutter config --jdk-dir/--android-sdk`: those would outrank the
environment and become an invisible second source of truth. With
`~/.config/flutter/settings` absent, env is the only answer — and every
consumer reads the same file.

`.env.toml` keys are imported into the current systemd user manager and, since
2026-11-26, persisted to `~/.config/environment.d/90-dotfiles-env.conf` (0600)
so they survive a reboot for user services and the uwsm session.

## Shortcuts

After first switch (`home/modules/shell/zsh.nix`):

```bash
hm           # scripts/hm-switch.sh (auto host)
hm-remote    # scripts/hm-switch.sh --remote (no clone)
hm-check     # nix flake check --no-build
hm-fmt       # nix fmt
hm-validate  # scripts/validate.sh
```

## Layout

```
flake.nix                   # nixpkgs-unstable + home-manager; mkHome (2 homeConfigurations); devShells; nixfmt
home/common.nix             # platform-neutral shared imports (every host)
home/profiles/cachyos.nix   # CachyOS layer: pacman, zsh, ghostty, fastfetch, neovim
home/hosts/cachyos.nix      # CachyOS host: imports the profile
home/hosts/omarchy.nix      # Omarchy host: shared base only, no CachyOS profile
home/modules/pacman/        # declarative pacman + AUR list, synced every switch (CachyOS profile)
home/modules/launcher/      # vicinae launcher: Super+Space desktop entry + user service (CachyOS profile)
home/modules/upstream/      # bun / codegraph / rtk / engram / herdr (+ core) / terminal-browser / android CLI / omp / pi / dsh / jev-mcp / cf installers
home/modules/manual/        # manual activation hook (no-op; installers live in upstream/)
home/modules/               # shared: env, mcp, opencode, codex, omp, pi, dsh, claude, ringle, herdr, nix, skills
                            # CachyOS profile: pacman, shell (zsh), terminal (ghostty), fastfetch, neovim
                            # claude/ = Claude Code + Desktop (upstream installers), ringle MCP, settings
                            # dsh/ = DeepSeek Harness global MCP patch + shared instructions + Chrome webapp
                            # pi/ = pi coding agent: settings, MCP servers, shared instructions, guard extensions
                            # ringle/ = ringle CLI wrapper + 5-min read-only vault pull timer
                            # nix/ = weekly auto garbage collection (systemd user timer + sudo)
config/                     # raw configs symlinked via xdg.configFile (omp + some opencode files: copied, see modules)
config/toolchain/           # flutter-android.sh: the one Flutter/Android env file (POSIX sh, three consumers)
config/agents/RULES.md      # global agent rules shared by Claude Code, omp, opencode, codex, dsh
config/skills/              # committed skills only: local-authored + wired upstream exceptions
config/skills/sources.json  # externalized skill sources (per-project install manifest)
scripts/                    # bootstrap, install-nix, setup-nopasswd-sudo, hm-switch, pacman-sync,
                            # install-manual, load-env, validate, validate-skills, check-secrets,
                            # skills-sync, design-systems-sync, rapl-user-access
```

Server modules are not here: they live in a separate private repo that builds
on this flake's `homeManagerModules` and `lib.mkHome`.

## Package boundary

- **Omarchy host** — Omarchy owns packages (`omarchy update`), nvim, fastfetch, ghostty and `~/.zshrc`; `home/profiles/cachyos.nix` is not imported there. It also ships several AI CLIs as mise tools (`claude`, `codex`, `opencode`, `oh-my-pi`) that shadow the upstream/bun copies in `PATH`: `mise activate` prepends its shims after the fragment's PATH block, so an interactive shell resolves `omp`/`opencode`/`dsh` from `~/.bun/bin` only on the first command of a session (the precmd hook has not run yet) and from mise afterwards. Non-interactive shells (`bash -lc`) get mise throughout. Configs are shared either way (same `~/.claude.json`, `~/.config/opencode`, `~/.omp`), but the binaries are not: the dotfiles installs still run and update on every switch.
- **Nix** — declarative config only (dotfiles, symlinks, activation scripts). No nixpkgs CLI packages (policy 2026-09-07): they conflict with the Arch/CachyOS base system and GPU apps hit nixGL mismatch; Nix is package isolation, not a runtime sandbox. `home.packages` exceptions: `meslo-lgs-nf` (ghostty), `stdenv.cc.cc.lib` (opencode sharp), and the `jev-mcp-keyfile` wrapper script.
- **pacman/CachyOS** — stable CLI (git/curl/jq/ripgrep/fd/fzf/bat/eza/zoxide/nodejs/npm/go/neovim/fastfetch/zsh/p10k), declared in `home/modules/pacman` and installed if missing each switch. GUI/GPU/DE/browsers/gaming also come from pacman (avoids nixGL mismatch) but are installed by hand, not declared. Not used on the Omarchy host, where Omarchy owns packages.
- **AUR (prebuilt)** — `ghostty-nightly-bin` and `vicinae-bin`: the repos ship `ghostty` 1.3.1 while upstream master is ahead (1.4.0 tagged 2026-10-27, no official Linux binaries; `ghostty-git` does not build with zig 0.17), and the launcher's AUR source package compiles the whole Qt app. Same pacman activation installs them via `yay`/`paru` — only when missing, never rebuilt on a switch — after removing the repo trio `ghostty`/`-shell-integration`/`-terminfo`; updates ride `yay -Syu`.
- **Upstream > pacman** — if a tool ships `curl|sh`/`go install`/`npm`/`cargo`, prefer it over `pacman -S` (avoids distro lag). Installers run/update every switch.
- **Dev shells** — `nix develop` pins per-project only (`default`: nodejs_22+go, `node24`); nothing global.

## Secrets

`.env.toml` (gitignored, mode 0600) is loaded by `home/modules/env` into the systemd user environment and, since 2026-11-26, persisted to `~/.config/environment.d/90-dotfiles-env.conf` (0600) so user services and the uwsm session get the keys without a shell. CachyOS additionally sources it from zsh (`config/zsh/extra.zsh`); the Omarchy fragment relies on the session environment. Never commit secrets. Secret keys may stay in `.env.toml` as legacy local values (the activation prints a legacy warning with the key name only) or be left empty for a reviewed `bws-helper` profile used through the local-first wrapper `local-first-run`; non-secret values always stay local.

The three personal API keys (`TYPESAFE_API_KEY`, `DEEPSEEK_API_KEY`, `OPENCODE_API_KEY`) are materialized together by `home/modules/env`: non-empty local values in `.env.toml` win with a legacy warning (BWS not called); empty all three to fetch them from the owner-registered `dotfiles-env` BWS profile (project `05fc2cb4-92c2-43a5-8206-b52500bb2c43`). A mixed local/empty set or any helper/secret failure fails closed and leaves the existing `~/.config/typesafe/key` and `environment.d/90-dotfiles-env.conf` untouched. The reviewed profile command (`dotfiles-env-render-bws`) runs in the home-free helper daemon and writes only a transient 0640 spool file; activation validates it and atomically installs the key file and environment.d conf as 0600 and imports the keys into the current systemd user manager. `.env.toml` variables not managed here are preserved with the same quoting; `config/zsh/extra.zsh` and `scripts/load-env.sh` skip empty managed keys so BWS-derived session values are not overwritten.

Omarchy uses Arch + Hyprland (not NixOS). Dotfiles ships the renderer/installer scripts and `local-first-run`, not the helper daemon or profiles. To enable BWS there, do it on Omarchy itself: install the bitwarden-helper system bundle with its own existing `omarchy` machine-account credential (`/etc/bitwarden-helper/credentials/omarchy`, root:root 0600; never reuse the homeserver token), register the same `dotfiles` project UUID in the local helper config with profile `dotfiles-env`, `credential = "omarchy"`, and the `dotfiles-env-render-bws` store path from `readlink -f "$(command -v dotfiles-env-render-bws)"`, keep `/run/bitwarden-helper/spool` root:yohanes 2770, then run `scripts/hm-switch.sh omarchy` and relogin for `environment.d`. Never configure Omarchy from the homeserver. Enable the tracked pre-commit guard once per clone:

```bash
git config core.hooksPath .githooks
```

`scripts/check-secrets.sh` scans staged index content before commit and every tracked file in `validate.sh` and CI. `bash scripts/check-secrets.sh --history` audits every reachable blob for a one-off history check. If you ever suspect a leak in history, rotate the key first; deleting the commit is not enough.

## Workflow

```bash
git pull && hm cachyos         # switch (auto host if omitted)
hm-check && hm-validate       # flake check + validation suite
nix flake update              # bump inputs (commit flake.lock)
hm-fmt                        # format before commit
```

## Validation

```bash
nix flake check --no-build
nix fmt -- --check flake.nix home/
nix run nixpkgs#deadnix -- -L --fail flake.nix home/
bash scripts/validate.sh --ci   # all above + repo checks + skill validation
```
