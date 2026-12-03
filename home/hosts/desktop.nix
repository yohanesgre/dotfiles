{ ... }:
{
  imports = [
    ../profiles/cachyos.nix
    ../modules/hermes
    ../modules/nas
    ../modules/immich
    ../modules/local-llm
  ];

  # Family NAS on the 1 TB HDD (sda1, btrfs @data at /mnt/nas): Nextcloud for
  # documents and Immich for photos/videos, published as nas.yohanesgre.com
  # and photos.yohanesgre.com through a Cloudflare Tunnel (no Access; the app's
  # own auth is the guard). Host state outside home-manager: the /etc/fstab
  # entry and ~/.cloudflared/<tunnel-id>.json credentials.
  services.nas.enable = true;
  services.immich.enable = true;

  # Server-only extensions that leave with the homeserver split: the Immich
  # MCP server for the three agent harnesses, and the skill that routes to it.
  dotfiles.mcp.extraServers.immich-private = {
    command = "immich-ask-mcp";
    timeout = 300000;
  };
  dotfiles.skills.extra = [ ../../config/skills/immich-ops ];

  # Host-specific overrides for desktop.
  # GUI/GPU stays pacman (nvidia/mesa, browsers, steam, DE) — do not add GUI packages here.

  # Suspend is disabled system-wide, outside home-manager:
  #   /etc/systemd/sleep.conf.d/no-suspend.conf
  #     AllowSuspend / AllowHibernation / AllowHybridSleep / AllowSuspendThenHibernate = no
  #   /etc/systemd/logind.conf.d/no-suspend.conf
  #     suspend/hibernate keys, lid switches, and idle action ignored
  #   suspend.target, sleep.target, hibernate.target, hybrid-sleep.target and
  #   suspend-then-hibernate.target are masked
  # KDE keeps AutoSuspendAction=0 in ~/.config/powerdevilrc.
  # The previous systemd *user* no-suspend inhibitor was removed: logind rejects
  # block inhibitors from user@.service (no session), so it never started.
}
