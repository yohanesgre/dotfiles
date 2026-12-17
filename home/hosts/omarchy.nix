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
  # (nix/upstream before pacman), the hm-* shortcuts, and the pieces CachyOS
  # gets from home/modules/shell/zsh.nix but omarchy-zsh does not ship
  # (zsh-autosuggestions, HIST_FCNTL_LOCK, the `zed` alias).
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

    # Flutter / Android: NOT here. ~/.zshenv handles it for every zsh (login,
    # interactive, scripts) from one repo file — see the toolchain block below.
    # A GUI app probing `$SHELL -lc 'command -v flutter'` never reads this.

    alias hm="$HOME/projects/dotfiles/scripts/hm-switch.sh"
    alias hm-remote="$HOME/projects/dotfiles/scripts/hm-switch.sh --remote"
    alias hm-check="nix flake check --no-build"
    alias hm-fmt="nix fmt"
    alias hm-validate="bash $HOME/projects/dotfiles/scripts/validate.sh"

    # --- parity with the CachyOS host (home/modules/shell/zsh.nix) ---
    # Arch's `zed` package ships the CLI as `zeditor` (config/zsh/extra.zsh
    # makes the same alias on CachyOS).
    command -v zeditor >/dev/null 2>&1 && alias zed='zeditor'

    # omarchy-zsh turns on SHARE_HISTORY without HIST_FCNTL_LOCK, so two
    # terminals appending at once can corrupt ~/.zsh_history. home-manager's
    # zsh module sets the lock on CachyOS; nothing here does.
    setopt HIST_FCNTL_LOCK

    # nix/home-manager Tab completion. Home Manager on CachyOS puts
    # $NIX_PROFILES/*/share/zsh/site-functions on fpath before compinit; here
    # omarchy-zsh runs compinit in `zoptions` before this fragment is sourced,
    # so fpath alone never reaches it. Wiring the two functions directly costs
    # ~0.2 ms and avoids re-running compinit (which would rewrite
    # ~/.zcompdump on every shell).
    typeset -U fpath
    for _nixdir in ''${(z)NIX_PROFILES}; do
      fpath+=(
        "$_nixdir/share/zsh/site-functions"
        "$_nixdir/share/zsh/$ZSH_VERSION/functions"
        "$_nixdir/share/zsh/vendor-completions"
      )
    done
    unset _nixdir
    autoload -Uz _nix _home-manager 2>/dev/null
    (( $+functions[_nix] )) && compdef _nix nix
    (( $+functions[_home-manager] )) && compdef _home-manager home-manager

    # zsh-autosuggestions (pacman: zsh-autosuggestions, installed by the
    # omarchyZshAutosuggestions activation below). Sourced after the
    # zsh-syntax-highlighting that omarchy-zsh's zoptions loads last: both
    # re-wrap the ZLE widgets on each precmd, so they coexist (grey suggestion,
    # syntax colors intact) — the same order home-manager uses on CachyOS.
    for _zas in \
      /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh \
      /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh; do
      if [[ -r $_zas ]]; then
        source $_zas
        ZSH_AUTOSUGGEST_STRATEGY=(history)
        ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'
        break
      fi
    done
    unset _zas
  '';

  # tsvpn: toggle Tailscale exit node (default: homeserver). Repo source of
  # truth stays in scripts/tsvpn.sh; ~/.local/bin is on PATH (fragment above).
  home.file.".local/bin/tsvpn" = {
    executable = true;
    text = ''
      #!/bin/sh
      exec bash "$HOME/projects/dotfiles/scripts/tsvpn.sh" "$@"
    '';
  };

  # --- Flutter / Android toolchain -----------------------------------------
  # One repo file holds the values (config/toolchain/flutter-android.sh) and
  # three consumers source it. The split is not cosmetic — each one covers a
  # path the others cannot:
  #   .zshenv       every zsh: login (GUI apps probe `$SHELL -lc`), interactive,
  #                 and scripts. ~/.zshrc is NOT read by login shells.
  #   uwsm/env.d    PATH for GUI apps. They inherit the compositor env, and
  #                 systemd ignores PATH from environment.d, so this is the only
  #                 route into the Hyprland session (uwsm's prepare-env.sh
  #                 sources it).
  #   environment.d non-PATH values for systemd user services, and the source
  #                 the other two read, so a path is edited once.
  # .zshenv is unowned on this host: home/modules/shell/zsh.nix (which would
  # generate one) is CachyOS-only, /etc/zsh/zshenv is empty, and Omarchy only
  # ships ~/.zshrc. On CachyOS use programs.zsh.envExtra instead — Home Manager
  # generates ~/.zshenv there and two writers would collide.
  home.file.".zshenv".text = ''
    # managed by ~/projects/dotfiles (home/hosts/omarchy.nix)
    [ -r "$HOME/projects/dotfiles/config/toolchain/flutter-android.sh" ] &&
      . "$HOME/projects/dotfiles/config/toolchain/flutter-android.sh"
  '';

  xdg.configFile."uwsm/env.d/50-flutter-android.sh".text = ''
    # managed by ~/projects/dotfiles (home/hosts/omarchy.nix)
    # uwsm runs `sh -n` and skips a fragment that fails; keep this POSIX.
    [ -r "$HOME/projects/dotfiles/config/toolchain/flutter-android.sh" ] &&
      . "$HOME/projects/dotfiles/config/toolchain/flutter-android.sh"
  '';

  # No PATH here: systemd ignores PATH in environment.d (verified twice — an
  # unrelated var from the same file lands, PATH does not). The two consumers
  # above prepend it. Values, not $HOME, because environment.d has no shell.
  xdg.configFile."environment.d/90-android-flutter.conf".text = ''
    # Android SDK + Flutter toolchain (user-space install). Read by
    # config/toolchain/flutter-android.sh, which every consumer sources.
    JAVA_HOME=/home/yohanes/.local/opt/jdk-21
    ANDROID_HOME=/home/yohanes/Android/Sdk
    ANDROID_SDK_ROOT=/home/yohanes/Android/Sdk
    ANDROID_AVD_HOME=/home/yohanes/.config/.android/avd
    CHROME_EXECUTABLE=/usr/bin/google-chrome-stable
  '';

  # zsh-autosuggestions is not an omarchy-zsh dependency, so nothing sources
  # it on a fresh Omarchy install. Idempotent; a failure warns instead of
  # aborting the shared `set -eu` activation script. sudo -n first (no prompt
  # possible inside an activation), then pkexec for the GUI password dialog.
  home.activation.omarchyZshAutosuggestions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if command -v pacman >/dev/null 2>&1 && ! pacman -Qq zsh-autosuggestions >/dev/null 2>&1; then
      echo "omarchy: installing zsh-autosuggestions"
      if sudo -n pacman -S --needed --noconfirm zsh-autosuggestions 2>&1; then
        echo "  ✓ installed via sudo -n"
      elif command -v pkexec >/dev/null 2>&1 && pkexec pacman -S --needed --noconfirm zsh-autosuggestions 2>&1; then
        echo "  ✓ installed via pkexec"
      else
        echo "omarchy: zsh-autosuggestions install failed — run: sudo pacman -S zsh-autosuggestions" >&2
      fi
    fi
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
