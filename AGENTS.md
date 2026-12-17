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
