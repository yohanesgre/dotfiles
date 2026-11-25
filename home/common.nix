{ config, pkgs, ... }:
{
  # Personalize: change username/homeDirectory to your own
  home.username = "yohanes";
  home.homeDirectory = "/home/yohanes";
  home.stateVersion = "24.11";

  programs.home-manager.enable = true;

  # Platform-neutral base shared by every host. Distro-specific layers live in
  # home/profiles (CachyOS: pacman, zsh, ghostty, fastfetch, neovim).
  imports = [
    ./modules/packages.nix
    ./modules/upstream
    ./modules/manual
    ./modules/env
    ./modules/opencode
    ./modules/codex
    ./modules/omp
    ./modules/claude
    ./modules/ringle
    ./modules/openbot
    ./modules/herdr
    ./modules/nix
    ./modules/skills
  ];
}
