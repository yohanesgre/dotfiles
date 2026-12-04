# Flutter / Android toolchain environment — single source of truth.
#
# Consumed by three places, all of which must agree:
#
#   1. ~/.zshenv  (home/hosts/omarchy.nix)
#      zsh reads it for EVERY invocation: interactive, login and scripts.
#      `zsh -lc` matters because GUI apps (Elevarm Flutter Manager) probe for
#      flutter with `$SHELL -lc 'command -v flutter'`, and a login shell never
#      reads ~/.zshrc.
#   2. ~/.config/uwsm/env.d/50-flutter-android.sh
#      PATH for apps started by the Hyprland session. They inherit the
#      compositor environment, and systemd ignores PATH in environment.d, so
#      this is the only path into the GUI session (uwsm sources it from
#      /usr/lib/uwsm/prepare-env.sh).
#   3. ~/.config/environment.d/90-android-flutter.conf
#      Non-PATH variables for systemd user services. It is also the file the
#      two consumers above get their values from, so a path is edited in one
#      place only.
#
# POSIX sh ONLY: uwsm runs `sh -n` on every env fragment and silently skips one
# that fails, and .zshenv is sourced by scripts too. No bashisms, no `typeset`,
# no output.
#
# The toolchain itself is NOT installed here: it is a user-space, mutable
# install (sdkmanager/avdmanager must write; SDK + AVDs are ~14 GB), which
# nixpkgs' read-only androidenv cannot host. See docs/ for the one-time setup.

_conf="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/90-android-flutter.conf"
if [ -r "$_conf" ]; then
  set -a
  . "$_conf"
  set +a
fi
unset _conf

# PATH order: fvm itself, the fvm global SDK (flutter/dart), the JDK, then the
# SDK tools (adb, avdmanager, sdkmanager), then the emulator. An entry is only
# prepended when the directory exists and is not already present, so
# re-sourcing is a no-op and a half-installed toolchain never injects a dead
# path. FVM_HOME is honoured for a non-default fvm install; its default is the
# same ~/fvm this machine uses.
_prefix=""
for _dir in \
  "${FVM_HOME:-$HOME/fvm}/bin" \
  "${FVM_HOME:-$HOME/fvm}/default/bin" \
  "${JAVA_HOME:+$JAVA_HOME/bin}" \
  "${ANDROID_HOME:+$ANDROID_HOME/cmdline-tools/latest/bin}" \
  "${ANDROID_HOME:+$ANDROID_HOME/platform-tools}" \
  "${ANDROID_HOME:+$ANDROID_HOME/emulator}"; do
  [ -n "$_dir" ] || continue
  [ -d "$_dir" ] || continue
  case ":$PATH:" in
    *":$_dir:"*) continue ;;
  esac
  _prefix="${_prefix:+$_prefix:}$_dir"
done
if [ -n "$_prefix" ]; then
  PATH="$_prefix:$PATH"
  export PATH
fi
unset _prefix _dir
