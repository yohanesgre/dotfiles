{
  lib,
  ...
}:
{
  # Vicinae launcher (AUR `vicinae-bin`, installed by home/modules/pacman).
  # The package ships /usr/share/applications/vicinae.desktop but no
  # `X-KDE-GlobalAccel-CommandShortcut`, so KGlobalAccel never offers it as a
  # launch shortcut. This local copy shadows the packaged file and adds the
  # flag plus `X-KDE-Shortcuts=Meta+Space`: with no entry in
  # ~/.config/kglobalshortcutsrc, kglobalacceld registers `_launch` with that
  # default, giving Super+Space on a fresh switch. Rebinding in the KCM wins
  # afterwards (the KCM writes the user's value to kglobalshortcutsrc).
  #
  # Exec is `vicinae toggle`, not the package's `vicinae server --replace`:
  # the server is a user service (enabled below), so the key must only toggle
  # the window.
  xdg.dataFile."applications/vicinae.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Vicinae
    GenericName=Launcher
    Comment=A focused launcher for your desktop
    Exec=vicinae toggle
    Icon=vicinae
    Terminal=false
    NoDisplay=false
    Actions=open;close;toggle
    StartupWMClass=vicinae
    StartupNotify=false
    X-KDE-GlobalAccel-CommandShortcut=true
    X-KDE-Shortcuts=Meta+Space

    [Desktop Action open]
    Name=Open Vicinae Window
    Exec=vicinae open

    [Desktop Action close]
    Name=Close Vicinae Window
    Exec=vicinae close

    [Desktop Action toggle]
    Name=Toggle Vicinae Window
    Exec=vicinae toggle
  '';

  # Enables the packaged unit (/usr/lib/systemd/user/vicinae.service) instead
  # of declaring our own: the package's ExecStart and upgrade hook
  # (`vicinae server --replace`) stay authoritative. Runs after pacmanSync, so
  # the unit exists on a first switch; never blocks the switch.
  home.activation.vicinaeService = lib.hm.dag.entryAfter [ "pacmanSync" ] ''
    warn() { echo "vicinaeService: $*" >&2; }
    if ! command -v vicinae >/dev/null 2>&1; then
      warn "vicinae not installed — skipping service enable (install: yay -S vicinae-bin)"
    elif [ ! -f /usr/lib/systemd/user/vicinae.service ]; then
      warn "vicinae.service missing — skipping"
    elif ! systemctl --user is-enabled --quiet vicinae.service 2>/dev/null; then
      systemctl --user enable --now vicinae.service 2>&1 \
        || warn "enabling vicinae.service failed — run: systemctl --user enable --now vicinae"
    elif ! systemctl --user is-active --quiet vicinae.service 2>/dev/null; then
      systemctl --user start vicinae.service 2>&1 || warn "starting vicinae.service failed"
    fi
    true
  '';
}
