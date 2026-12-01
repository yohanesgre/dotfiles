{
  config,
  lib,
  pkgs,
  ...
}:
{
  home.activation.loadDotEnv = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        _py=${pkgs.python3}/bin/python3
        if ! [ -x "$_py" ]; then _py=python3; fi

        # helper: load TOML and export vars + return keys
        _load_toml() {
          _toml_file="$1"
          [ -f "$_toml_file" ] || return 1
          echo "env: loading $_toml_file → systemd user env (TOML)"
          _out=$("$_py" - "$_toml_file" 2>/dev/null <<'PY'
    import sys, tomllib, shlex, pathlib
    p = pathlib.Path(sys.argv[1])
    try:
        data = tomllib.load(open(p, "rb"))
    except Exception as e:
        print(f"toml parse error {p}: {e}", file=sys.stderr)
        sys.exit(1)
    def emit(k, v):
        # Gateway credentials are per-profile (.env under HERMES_HOME). Exporting them from the
        # shared .env.toml makes the "default" profile claim yohanes's bot token and collide.
        if k.startswith(("DISCORD_BOT_TOKEN", "DISCORD_ALLOWED_USERS", "OWNER_DISCORD_USER_ID", "IMMICH_API_KEY")):
            return
        if isinstance(v, dict):
            for sk, sv in v.items():
                emit(f"{k}_{sk}", sv)
            return
        if isinstance(v, bool):
            v = str(v).lower()
        elif v is None:
            v = ""
        else:
            v = str(v)
        print(f"export {k}={shlex.quote(v)}")
    for k, v in data.items():
        emit(k, v)
    PY
    ) || return 1
          _keys=$("$_py" - "$_toml_file" 2>/dev/null <<'PY' | xargs 2>/dev/null || true
    import sys, tomllib, pathlib
    p = pathlib.Path(sys.argv[1])
    try:
        data = tomllib.load(open(p, "rb"))
    except Exception:
        sys.exit(1)
    def keys(k, v):
        if k.startswith(("DISCORD_BOT_TOKEN", "DISCORD_ALLOWED_USERS", "OWNER_DISCORD_USER_ID", "IMMICH_API_KEY")):
            return
        if isinstance(v, dict):
            for sk, sv in v.items():
                yield from keys(f"{k}_{sk}", sv)
        else:
            yield k
    for k, v in data.items():
        for kk in keys(k, v):
            print(kk)
    PY
    )
          # Export only inside a subshell: the activation shell must not keep
          # the secrets, or later steps (bun install --trust, npx skills, other
          # @latest installers) would run third-party code with every key in env.
          if [ -n "$_keys" ]; then
            ( eval "$_out"
              ${pkgs.systemd}/bin/systemctl --user import-environment $_keys 2>/dev/null ) || true
          fi
          return 0
        }

        # Canonical locations: TOML only
        for _base in "$HOME/projects/dotfiles" "$HOME"; do
          if [ -f "$_base/.env.toml" ]; then
            _load_toml "$_base/.env.toml"
          fi
        done

        # Heal a previously imported copy: the user-manager env is inherited by every service,
        # so a leaked DISCORD_BOT_TOKEN makes 'default' claim a profile's bot and collide.
        # IMMICH_API_KEY is file-only (~/.config/immich/api.key, home/modules/immich).
        _leaked=$(${pkgs.systemd}/bin/systemctl --user show-environment 2>/dev/null \
          | sed -n 's/^\(DISCORD_BOT_TOKEN[^=]*\|DISCORD_ALLOWED_USERS[^=]*\|OWNER_DISCORD_USER_ID[^=]*\|IMMICH_API_KEY\)=.*/\1/p')
        if [ -n "$_leaked" ]; then
          ${pkgs.systemd}/bin/systemctl --user unset-environment $_leaked 2>/dev/null || true
        fi
        unset _leaked

        # Hermes per-profile .env.toml NOT loaded globally — each gateway reads its
        # own profile's .env.toml via hermes_cli/env_loader (HERMES_HOME). Loading them
        # here would collide DISCORD_BOT_TOKEN (yola overwrites yohanes).

        unset _py _out _keys _toml_file _base
        unset -f _load_toml 2>/dev/null || true
  '';

  # @jkudish/jev-mcp reads its key ONLY from the environment (TYPESAFE_API_KEY,
  # falling back to JEV_API_KEY) — it has no key-file support. This file is the
  # single source of truth the `jev-mcp-keyfile` wrapper (home/modules/opencode)
  # reads to export TYPESAFE_API_KEY into the MCP child, so no client depends on
  # the daemonized service env: an empty TYPESAFE_API_KEY there is not nullish
  # and would win over the file, poisoning every judgment with an auth error.
  # Never echoed to the log.
  home.activation.writeTypeSafeKey = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        _py=${pkgs.python3}/bin/python3
        if ! [ -x "$_py" ]; then _py=python3; fi

        _toml=""
        for _base in "$HOME/projects/dotfiles" "$HOME"; do
          if [ -f "$_base/.env.toml" ]; then _toml="$_base/.env.toml"; break; fi
        done

        if [ -n "$_toml" ]; then
          _key=$("$_py" - "$_toml" 2>/dev/null <<'PY'
    import sys, tomllib
    try:
        data = tomllib.load(open(sys.argv[1], "rb"))
    except Exception:
        sys.exit(0)
    print(data.get("TYPESAFE_API_KEY", ""))
    PY
    )
          if [ -n "$_key" ]; then
            _tmp=$(mktemp)
            printf '%s\n' "$_key" > "$_tmp"
            if ! cmp -s "$_tmp" "$HOME/.config/typesafe/key" 2>/dev/null; then
              $DRY_RUN_CMD mkdir -p "$HOME/.config/typesafe"
              $DRY_RUN_CMD install -m 600 "$_tmp" "$HOME/.config/typesafe/key"
              echo "env: wrote jev key file ~/.config/typesafe/key (0600)"
            fi
            rm -f "$_tmp"
          else
            echo "env: TYPESAFE_API_KEY empty in $_toml — key file untouched" >&2
          fi
        fi
        unset _py _toml _key _tmp _base
  '';

  # Persist the same keys into systemd's environment.d so they survive a reboot.
  # The systemd user manager only reads environment.d at startup (and uwsm hands
  # the result to the compositor), so this applies on the next login; the
  # import-environment above still covers the current session. A real 0600 file,
  # never home.file: the Nix store is world-readable.
  home.activation.persistDotEnv = lib.hm.dag.entryAfter [ "writeBoundary" "loadDotEnv" ] ''
        _py=${pkgs.python3}/bin/python3
        _envdir="$HOME/.config/environment.d"
        _envfile="$_envdir/90-dotfiles-env.conf"
        _toml=""
        for _base in "$HOME/projects/dotfiles" "$HOME"; do
          if [ -f "$_base/.env.toml" ]; then _toml="$_base/.env.toml"; break; fi
        done

        if [ -n "$_toml" ]; then
          $DRY_RUN_CMD mkdir -p "$_envdir"
          "$_py" - "$_toml" "$_envfile" <<'PY'
    import os, sys, tomllib

    src, dst = sys.argv[1], sys.argv[2]
    data = tomllib.load(open(src, "rb"))
    lines = []

    def quote(v):
        return '"' + str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'

    def emit(k, v):
        # Per-profile gateway credentials never belong in the shared session env
        # (same filter as loadDotEnv).
        if k.startswith(("DISCORD_BOT_TOKEN", "DISCORD_ALLOWED_USERS", "OWNER_DISCORD_USER_ID", "IMMICH_API_KEY")):
            return
        if isinstance(v, dict):
            for sk, sv in v.items():
                emit(f"{k}_{sk}", sv)
            return
        if isinstance(v, bool):
            v = str(v).lower()
        elif v is None:
            v = ""
        lines.append(f"{k}={quote(v)}")

    for k, v in data.items():
        emit(k, v)

    tmp = dst + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write("\n".join(lines) + ("\n" if lines else ""))
    os.chmod(tmp, 0o600)
    os.replace(tmp, dst)
    PY
          echo "env: wrote environment.d/90-dotfiles-env.conf (0600)"
        else
          $DRY_RUN_CMD rm -f "$_envfile"
          echo "env: no .env.toml, removed environment.d/90-dotfiles-env.conf"
        fi

        unset _py _envdir _envfile _toml _base
  '';

}
