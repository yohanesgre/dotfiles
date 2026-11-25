{ config, ... }:
{
  # ringle CLI (2026-11-24): the checkout's cli/main.ts is `#!/usr/bin/env bun`
  # and reads RINGLE_URL + RINGLE_TOKEN from the environment (.env.toml, see
  # home/modules/env). A wrapper rather than a symlink to the checkout: it pins
  # the upstream bun (~/.bun/bin, home/modules/upstream) so `env bun` does not
  # depend on the caller's PATH, and survives the checkout moving by editing
  # one line. Like the other ~/.local/bin entries, repo source of truth stays in
  # ~/projects/ringle.
  home.file.".local/bin/ringle" = {
    executable = true;
    text = ''
      #!/bin/sh
      exec "$HOME/.bun/bin/bun" "$HOME/projects/ringle/cli/main.ts" "$@"
    '';
  };

  # Read-only mirror of the vault for harnesses on this machine (2026-11-25).
  # `ringle pull` fetches ~/Obsidian/ringle through the Worker with the CLI
  # token, so this machine holds no R2 credentials. One way on purpose:
  # ringle treats any R2 change the Worker did not write as the human's
  # (DESIGN.md §7.4, §17), so nothing local is ever uploaded; local edits to
  # pulled files are overwritten on the next pull. Humans edit from the
  # Obsidian app (desktop/mobile) through Remotely Save.
  # Env (RINGLE_URL, RINGLE_TOKEN) comes from the systemd user manager, which
  # home/modules/env fills from .env.toml.
  systemd.user.services.ringle-vault-pull = {
    Unit = {
      Description = "Pull the ringle vault through the Worker (read-only mirror)";
      After = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${config.home.homeDirectory}/.local/bin/ringle pull";
    };
  };

  systemd.user.timers.ringle-vault-pull = {
    Unit = {
      Description = "Pull the ringle vault every 5 minutes";
    };
    Timer = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
      Persistent = true;
      Unit = "ringle-vault-pull.service";
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
