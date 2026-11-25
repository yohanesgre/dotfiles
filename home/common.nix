{ config, pkgs, ... }:
{
  # Personalize: change username/homeDirectory to your own
  home.username = "yohanes";
  home.homeDirectory = "/home/yohanes";
  home.stateVersion = "24.11";

  programs.home-manager.enable = true;

  imports = [
    ./modules/packages.nix
    ./modules/pacman
    ./modules/upstream
    ./modules/manual
    ./modules/shell/zsh.nix
    ./modules/terminal/ghostty.nix
    ./modules/fastfetch
    ./modules/env
    ./modules/opencode
    ./modules/codex
    ./modules/omp
    ./modules/claude
    ./modules/ringle
    ./modules/openbot
    ./modules/herdr
    ./modules/neovim
    ./modules/nix
    ./modules/gloss
    ./modules/skills
  ];
}
