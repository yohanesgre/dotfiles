{ ... }:
{
  # CachyOS-only layer (the cachyos host). These modules own the OS package
  # list, the login shell and desktop dotfiles. On Omarchy the distro owns all
  # of them (its own repos and `omarchy update`, zsh via omarchy-zsh, LazyVim,
  # its terminal and fastfetch configs), so home/hosts/omarchy.nix does not
  # import this.
  imports = [
    ../modules/pacman
    ../modules/launcher
    ../modules/shell/zsh.nix
    ../modules/terminal/ghostty.nix
    ../modules/fastfetch
    ../modules/neovim
  ];
}
