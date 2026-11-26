{ ... }:
{
  # CachyOS-only layer (desktop, laptop). These modules own the OS package
  # list, the login shell and desktop dotfiles. On Omarchy the distro owns all
  # of them (its own repos and `omarchy update`, bash, LazyVim, its terminal
  # and fastfetch configs), so home/hosts/omarchy.nix does not import this.
  imports = [
    ../modules/pacman
    ../modules/shell/zsh.nix
    ../modules/terminal/ghostty.nix
    ../modules/fastfetch
    ../modules/neovim
    # Self-hosted OpenBot server (Docker). Desktop/laptop only: Omarchy has no
    # Docker enabled and the container is not wanted on the laptop.
    ../modules/openbot
  ];
}
