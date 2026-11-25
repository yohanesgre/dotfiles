{ config, pkgs, ... }:
{
  imports = [ ../profiles/cachyos.nix ];

  # Host-specific overrides for laptop.
  # GUI/GPU stays pacman (mesa/intel/nvidia, browsers, DE) — do not add GUI packages here.
}
