# yohanes dotfiles — Nix flake + home-manager

Reproducible dotfiles for `x86_64-linux`: CachyOS desktop and `dell-xps13` (aliases `laptop`, `dell-xps13-cachyos`), plus an Omarchy host. Nix flakes + home-manager declare config only; binaries come from pacman/upstream. https://github.com/yohanesgre/dotfiles

## Install

No clone — direct from GitHub flake:

```bash
sh <(curl -fsLS https://nixos.org/nix/install) --no-daemon   # or --daemon (needs sudo)
source ~/.nix-profile/etc/profile.d/nix.sh
nix run github:nix-community/home-manager -- switch --flake github:yohanesgre/dotfiles#yohanes@dell-xps13 -b backup
# hosts: dell-xps13 | laptop | desktop | omarchy
```

`omarchy` is for a machine installed from the Omarchy ISO (Arch + Hyprland). It applies the shared base only and leaves packages, the login shell (bash), nvim, fastfetch and the terminal to Omarchy; see `home/hosts/omarchy.nix` for prerequisites and the files both sides still touch. `scripts/hm-switch.sh` picks it automatically when `/usr/share/omarchy` or `~/.local/share/omarchy` exists. The `hm*` shortcuts below are zsh aliases, so on Omarchy run `scripts/hm-switch.sh` directly or add them to `~/.bashrc`.

With clone (dev):

```bash
git clone https://github.com/yohanesgre/dotfiles.git ~/projects/dotfiles
cd ~/projects/dotfiles
bash scripts/bootstrap.sh --host dell-xps13 --full   # nopasswd + Nix + switch; add --remote for no-clone
# manual: scripts/install-nix.sh [--no-sudo|--daemon], then scripts/hm-switch.sh dell-xps13
```

Bootstrap one-liner without clone:

```bash
curl -fsSL https://raw.githubusercontent.com/yohanesgre/dotfiles/main/scripts/bootstrap.sh | bash -s -- --remote --host dell-xps13 --full
```

Prereqs: Nix 2.35+ with flakes (`experimental-features = nix-command flakes`), `git`, `curl`.

### Omarchy

Omarchy (Arch + Hyprland) keeps ownership of packages, the login shell, nvim,
fastfetch and the terminal. The `omarchy` host imports only the shared base
(no `home/profiles/cachyos.nix`):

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
flake.nix                   # nixpkgs-unstable + home-manager; mkHome (5 homeConfigurations); devShells; nixfmt
home/common.nix             # platform-neutral shared imports (every host)
home/profiles/cachyos.nix   # CachyOS layer: pacman, zsh, ghostty, fastfetch, neovim, openbot
home/hosts/{desktop,laptop}.nix   # CachyOS hosts: import the profile (desktop also hermes)
home/hosts/omarchy.nix      # Omarchy host: shared base only, no CachyOS profile
home/modules/pacman/        # declarative pacman + AUR list, synced every switch (CachyOS profile)
home/modules/upstream/      # bun / codegraph / rtk / engram / herdr / omp / dsh / jev-mcp / cf installers
home/modules/manual/        # manual activation hook (no-op; installers live in upstream/)
home/modules/               # shared: env, opencode, codex, omp, dsh, claude, ringle, herdr, nix, skills
                            # CachyOS profile: pacman, shell (zsh), terminal (ghostty), fastfetch, neovim
                            # desktop only: hermes, nas, immich
                            # claude/ = Claude Code + Desktop (upstream installers), ringle MCP, settings
                            # dsh/ = DeepSeek Harness global MCP patch + shared instructions + Chrome webapp
                            # ringle/ = ringle CLI wrapper + 5-min read-only vault pull timer
                            # openbot/ = OpenBot server in Docker (see AGENTS.md)
                            # nas/ = Nextcloud family cloud + tunnel + LAN DNS/TLS (dnsmasq/Caddy) on /mnt/nas (desktop)
                            # nix/ = weekly auto garbage collection (systemd user timer + sudo)
config/                     # raw configs symlinked via xdg.configFile (omp + some opencode files: copied, see modules)
config/agents/RULES.md      # global agent rules shared by Claude Code, omp, opencode, codex, dsh
config/skills/              # committed skills only: local-authored + wired upstream exceptions
config/skills/sources.json  # externalized skill sources (per-project install manifest)
scripts/                    # bootstrap, install-nix, setup-nopasswd-sudo, hm-switch, pacman-sync,
                            # install-manual, load-env, validate, validate-skills, check-secrets,
                            # skills-sync, design-systems-sync, rapl-user-access,
                            # hermes: render-hermes-config, sync-hermes-config.py, sync-hermes-plugins
```

## Package boundary

- **Nix** — declarative config only (dotfiles, symlinks, activation scripts). No nixpkgs CLI packages (policy 2026-09-07). `home.packages` exceptions: `meslo-lgs-nf` (ghostty), `stdenv.cc.cc.lib` (opencode sharp), and the `jev-mcp-keyfile` wrapper script.
- **pacman/CachyOS** — stable CLI (git/curl/jq/ripgrep/fd/fzf/bat/eza/zoxide/nodejs/npm/go/neovim/fastfetch/zsh/p10k), declared in `home/modules/pacman` and installed if missing each switch. GUI/GPU/DE/browsers/gaming also come from pacman (avoids nixGL mismatch) but are installed by hand, not declared. Not used on the Omarchy host, where Omarchy owns packages.
- **AUR (prebuilt)** — `ghostty-nightly-bin` and `ladybird-bin`: the repos ship `ghostty` 1.3.1 while upstream master is ahead (1.4.0 tagged 2026-10-27, no official Linux binaries; `ghostty-git` does not build with zig 0.17), and Ladybird has no repo package at all (only an AUR source build through vcpkg). Same pacman activation installs them via `yay`/`paru` — only when missing, never rebuilt on a switch — after removing the repo trio `ghostty`/`-shell-integration`/`-terminfo`; updates ride `yay -Syu`.
- **Upstream > pacman** — if a tool ships `curl|sh`/`go install`/`npm`/`cargo`, prefer it over `pacman -S` (avoids distro lag). Installers run/update every switch.
- **Dev shells** — `nix develop` pins per-project only (`default`: nodejs_22+go, `node24`); nothing global.

## Secrets

`.env.toml` (gitignored, mode 0600) is loaded by `home/modules/env` into the systemd user environment and sourced by zsh (`config/zsh/extra.zsh`); bash on Omarchy does not source it. Never commit secrets. Enable the tracked pre-commit guard once per clone:

```bash
git config core.hooksPath .githooks
```

`scripts/check-secrets.sh` scans staged index content before commit and every tracked file in `validate.sh` and CI. `bash scripts/check-secrets.sh --history` audits every reachable blob for a one-off history check. If you ever suspect a leak in history, rotate the key first; deleting the commit is not enough.

## Workflow

```bash
git pull && hm dell-xps13     # switch (auto host if omitted)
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
