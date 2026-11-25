{ ... }:
{
  # Omarchy (Arch + Hyprland, installed from the Omarchy ISO). Shared base only:
  # home/profiles/cachyos.nix is NOT imported, because Omarchy owns those layers:
  #   - packages and updates: Omarchy repos + `omarchy update` (it redirects
  #     `pacman -Syu` / `yay -Syu`), so no declarative pacman list here
  #   - login shell: bash; aliases/exports go in ~/.bashrc (Omarchy leaves it
  #     alone on update). No chsh to zsh.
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
  #   - Docker enabled and user in the docker group for openbot.service
  #   - .env.toml in ~/projects/dotfiles (secrets reach the session through the
  #     systemd user environment; bash does not source it)
}
