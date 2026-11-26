{ lib, ... }:
{
  # Omarchy (Arch + Hyprland, installed from the Omarchy ISO). Shared base only:
  # home/profiles/cachyos.nix is NOT imported, because Omarchy owns those layers:
  #   - packages and updates: Omarchy repos + `omarchy update` (it redirects
  #     `pacman -Syu` / `yay -Syu`), so no declarative pacman list here
  #   - login shell: zsh via the `omarchy-zsh` package (pacman) + `chsh`, with
  #     Omarchy's starship config. User customizations go at the bottom of
  #     ~/.zshrc. The dotfiles zsh module (OMZ/p10k/CachyOS paths) stays out.
  #   - secrets: home/modules/env only imported .env.toml into the current
  #     systemd user manager, so a reboot lost every key. persistDotEnv now
  #     also writes ~/.config/environment.d/90-dotfiles-env.conf (0600), which
  #     systemd/uwsm read at login for both services and the session.
  #   - ~/.config/nvim (omarchy-nvim LazyVim), ~/.config/fastfetch, terminal
  #     configs: Omarchy's.
  #
  # Still overlapping with Omarchy defaults, deliberately owned by these dotfiles:
  #   - ~/.config/opencode (home/modules/opencode): Omarchy ships its own; the
  #     first switch moves it to *.backup (hm-switch.sh uses `-b backup`).
  #   - Claude Code: Omarchy installs the `claude-code` package, and
  #     home/modules/claude installs the upstream binary in ~/.local/bin.
  #     PATH order decides which `claude` runs.
  #
  # Prerequisites on a fresh Omarchy install (not automated):
  #   - Nix daemon install + flakes (scripts/install-nix.sh)
  #   - passwordless sudo for the weekly nix-gc unit (scripts/setup-nopasswd-sudo.sh)
  #   - zsh: `sudo pacman -S zsh omarchy-zsh && omarchy-setup-zsh`, then chsh
  #   - ~/projects/ringle clone + `bun install` (the vault-pull timer runs it)
  #   - .env.toml in ~/projects/dotfiles (persisted to environment.d at switch)

  # Omarchy owns ~/.zshrc (omarchy-zsh, starship). Keep the dotfiles additions
  # in a fragment and source it from the bottom of ~/.zshrc, so Omarchy defaults
  # stay authoritative and only the missing bits are added: PATH priority
  # (nix/upstream before pacman) and the hm-* shortcuts.
  home.file.".config/dotfiles/shell.zsh".text = ''
    # managed by ~/projects/dotfiles (home/hosts/omarchy.nix)
    typeset -U path PATH
    path=(
      "$HOME/.nix-profile/bin"
      /nix/var/nix/profiles/default/bin
      "$HOME/.bun/bin"
      "$HOME/.local/bin"
      "$HOME/go/bin"
      $path
    )
    export PATH

    alias hm="$HOME/projects/dotfiles/scripts/hm-switch.sh"
    alias hm-remote="$HOME/projects/dotfiles/scripts/hm-switch.sh --remote"
    alias hm-check="nix flake check --no-build"
    alias hm-fmt="nix fmt"
    alias hm-validate="bash $HOME/projects/dotfiles/scripts/validate.sh"
  '';

  # Idempotent: one exact line, appended once after omarchy-setup-zsh wrote
  # ~/.zshrc. `omarchy-setup-zsh` again would overwrite it (it backs up first).
  home.activation.omarchyZshFragment = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    RC="$HOME/.zshrc"
    LINE='[[ -f "$HOME/.config/dotfiles/shell.zsh" ]] && source "$HOME/.config/dotfiles/shell.zsh"'
    if [ -f "$RC" ] && ! grep -qxF "$LINE" "$RC"; then
      $DRY_RUN_CMD printf '\n# dotfiles additions (managed by home-manager)\n%s\n' "$LINE" >> "$RC"
      echo "omarchy: added dotfiles fragment source to ~/.zshrc"
    fi
  '';
}
