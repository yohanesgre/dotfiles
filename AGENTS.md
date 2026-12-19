# AGENTS.md — dotfiles repo

Repo-level notes for coding agents. OpenCode-specific rules (tool calling,
output compression, delegation, codegraph/jg routing) live in
`config/opencode/AGENTS.md`. Global rules for every harness (Claude Code,
omp, opencode, codex, dsh, pi) live in `config/agents/RULES.md`; edit that file,
not a per-harness copy.

## Hosts and modules

- `home/common.nix` is the platform-neutral base every host imports.
  CachyOS-only modules (pacman, zsh, ghostty, fastfetch, neovim) live in
  `home/profiles/cachyos.nix`, imported by `yohanes@cachyos`.
  `yohanes@omarchy` imports the base only. A module that assumes pacman, zsh
  or a CachyOS path belongs in the profile, not in `common.nix`.
- The home server is built from a separate private repo on top of this one
  (`homeManagerModules` + `lib.mkHome`); its switch is that repo's
  `bin/hs-switch`, and `scripts/hm-switch.sh` refuses on that machine.
- Activation snippets are concatenated into one `set -eu -o pipefail`
  script. Never `exit` inside a snippet (it ends the whole switch); use
  `if/else` and `warn ... (continuing)`. Network installers must never block
  a switch: end with `|| warn` and a final `true`.
- Before committing, build every host:
  `nix build --no-link .#homeConfigurations."yohanes@<host>".activationPackage`
  for `cachyos` and `omarchy`.
- `config/omp/extensions/immich-guard.ts`,
  `config/opencode/plugins/immich-guard.ts` and
  `config/pi/extensions/immich-guard.ts` ship to every host: every shell
  command and file path goes through the `immich-guard` binary, and all allow
  everything where that binary is absent (the Immich module lives in the
  private server repo).

## Package & environment layers

- **pacman = all software.** GUI/GPU apps, CLI tools and toolchains come from
  pacman (AUR for prebuilt exceptions). On the Omarchy host, Omarchy owns
  packages instead.
- **home-manager = config only.** Dotfiles, symlinks, user units and small
  wrapper scripts; never nixpkgs packages. Per-project toolchains are
  optional through `nix develop`.
- **Why no Nix packages for global software:** they conflict with the
  Arch/CachyOS base system, and GUI/GPU apps hit nixGL mismatch. Nix is
  package isolation, not a runtime sandbox.
- **Rule:** declare new packages in `home/modules/pacman`
  (`pacmanPackages`) and mirror the same list in `scripts/pacman-sync.sh`;
  never add them to `home.packages`.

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
- Local-first secret fallback uses `local-first-run` (installed by
  `home/modules/env`, source `local-first.py`, synthetic tests
  `local-first.test.py`): non-empty local secret -> legacy warning without the
  value and no BWS call; empty -> owner-registered `bws-helper run <profile>`;
  failure/unsafe input -> fail closed with no partial child environment. The
  helper daemon stays BWS-only. Do not route MCP stdio or long-running services
  through the one-shot helper; non-secret config stays local and any BWS
  profile command must carry the config it needs.
- `home/modules/env/dotfiles-env.py` (synthetic tests
  `dotfiles-env.test.py`, flake check `dotfiles-env-tests`) materializes the
  three personal API keys `TYPESAFE_API_KEY`, `DEEPSEEK_API_KEY` and
  `OPENCODE_API_KEY` together. The `syncDotEnv` activation runs
  `local-first-run --profile dotfiles-env` against
  `~/projects/dotfiles/.env.toml` then `~/.env.toml`; all three non-empty local
  values win locally (legacy warning, no BWS call), all three empty use the
  owner-registered BWS profile `dotfiles-env`, and mixed local/empty or any
  helper/secret failure fails closed without touching the existing files. The
  reviewed profile command (`dotfiles-env-render-bws`, built in Nix) runs
  home-free under the helper daemon and writes only the transient 0640 spool
  `/run/bitwarden-helper/spool/dotfiles.env`; activation validates it and
  atomically installs `~/.config/typesafe/key` and
  `~/.config/environment.d/90-dotfiles-env.conf` as 0600, then imports every
  key into the systemd user manager (names only in argv; values never in
  argv, logs, or the activation shell). All other local variables and their
  quoting are preserved. `config/zsh/extra.zsh` and `scripts/load-env.sh`
  skip empty managed keys so they cannot overwrite BWS-derived session values.
- Omarchy rollout (run on Omarchy, never configure it from homeserver): the
  helper daemon/config is not shipped by dotfiles. On Arch/Omarchy install the
  bitwarden-helper system bundle with its own `omarchy` credential (the
  existing machine-account access key in
  `/etc/bitwarden-helper/credentials/omarchy`, root:root 0600; never reuse the
  homeserver token), register the same BWS project
  `05fc2cb4-92c2-43a5-8206-b52500bb2c43` in the local helper config with
  profile `dotfiles-env`, `credential = "omarchy"`, and
  `command = ["<readlink -f "$(command -v dotfiles-env-render-bws)">/bin/dotfiles-env-render-bws"]`;
  ensure `/run/bitwarden-helper/spool` is root:yohanes 2770. Keep local
  `.env.toml` values while testing, or empty all three together, then switch
  (`scripts/hm-switch.sh omarchy`) and relogin for `environment.d`; verify the
  0600 key/env files and env names before removing local secrets. Omarchy is
  Arch + Hyprland, not NixOS.
