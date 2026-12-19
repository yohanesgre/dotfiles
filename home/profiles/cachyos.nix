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

  # --- Flutter / Android toolchain -----------------------------------------
  # Same split as home/hosts/omarchy.nix, wired here so every CachyOS host
  # gets it without touching the shared base. host modules without the SDK
  # stay safe: config/toolchain/flutter-android.sh only prepends dirs that
  # exist.
  #
  # No PATH here: systemd ignores PATH in environment.d. Values, not $HOME,
  # because environment.d has no shell.
  xdg.configFile."environment.d/90-android-flutter.conf".text = ''
    # Android SDK + Flutter toolchain (user-space install). Read by
    # config/toolchain/flutter-android.sh, which every consumer sources.
    JAVA_HOME=/usr/lib/jvm/java-17-openjdk
    ANDROID_HOME=/home/yohanes/Android/Sdk
    ANDROID_SDK_ROOT=/home/yohanes/Android/Sdk
    GRADLE_USER_HOME=/home/yohanes/.gradle
    ANDROID_AVD_HOME=/home/yohanes/.android/avd
  '';

  # Managed copy, not a repo-clone path: the homeserver has two dotfiles
  # checkouts and only one is guaranteed present at shell startup.
  xdg.configFile."toolchain/flutter-android.sh".source = ../../config/toolchain/flutter-android.sh;

  # Home Manager generates ~/.zshenv on CachyOS (programs.zsh); source the
  # managed copy there so login, interactive and script zsh all see the env.
  programs.zsh.envExtra = ''
    # managed by ~/projects/dotfiles (home/profiles/cachyos.nix)
    [ -r "$HOME/.config/toolchain/flutter-android.sh" ] &&
      . "$HOME/.config/toolchain/flutter-android.sh"
  '';
}
