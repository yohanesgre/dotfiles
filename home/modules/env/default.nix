{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Local-first resolver shared by homeserver and dotfiles consumers:
  #   non-empty local env/TOML secret (legacy warning) -> bws-helper profile -> fail closed.
  localFirstRun = pkgs.writeShellScriptBin "local-first-run" ''
    exec ${pkgs.python3}/bin/python3 -I ${./local-first.py} "$@"
  '';

  # Materializer for the three personal API keys (TYPESAFE_API_KEY,
  # DEEPSEEK_API_KEY, OPENCODE_API_KEY). All commands are fixed Nix store paths;
  # no secret is ever placed in the store. The BWS `dotfiles-env` profile
  # command runs home-free (helper daemon ProtectHome=yes) and writes only the
  # transient 0640 spool file; activation validates and installs it into home.
  dotfilesEnvPy = ./dotfiles-env.py;
  dotfilesEnvRender = pkgs.writeShellScriptBin "dotfiles-env-render" ''
    exec ${pkgs.python3}/bin/python3 -I ${dotfilesEnvPy} render "$@"
  '';
  dotfilesEnvInstall = pkgs.writeShellScriptBin "dotfiles-env-install" ''
    exec ${pkgs.python3}/bin/python3 -I ${dotfilesEnvPy} install "$@"
  '';
  dotfilesEnvImport = pkgs.writeShellScriptBin "dotfiles-env-import" ''
    exec ${pkgs.python3}/bin/python3 -I ${dotfilesEnvPy} import --systemctl ${pkgs.systemd}/bin/systemctl "$@"
  '';
  dotfilesEnvRenderBws = pkgs.writeShellScriptBin "dotfiles-env-render-bws" ''
    exec ${dotfilesEnvRender}/bin/dotfiles-env-render --group-readable /run/bitwarden-helper/spool/dotfiles.env
  '';
in
{
  home.packages = [ localFirstRun dotfilesEnvRenderBws ];

  # One resolution/materialization pass for the three personal API keys
  # (TYPESAFE_API_KEY, DEEPSEEK_API_KEY, OPENCODE_API_KEY), shared with the
  # homeserver BWS profile `dotfiles-env`. Local-first semantics match
  # local-first-run: all three non-empty local .env.toml values win with a
  # legacy warning (BWS not called), all three empty fetch BWS, and a mixed
  # local/missing set or any helper/secret failure fails closed without
  # touching the existing key file or environment.d conf. Non-secret values
  # and all other .env.toml variables are preserved with the same quoting.
  # The activation shell never holds the secrets: resolution runs in a
  # subshell, the renderer writes a temp/spool file, install/import read it,
  # and the temp/spool files are removed on every path. Never echo values.
  # Home Manager dry-run (DRY_RUN set or non-empty DRY_RUN_CMD) skips this
  # entire step before any helper call, write, or systemctl import.
  home.activation.syncDotEnv = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [ -n "''${DRY_RUN_CMD:-}" ] || [ "''${DRY_RUN+x}" = x ]; then
          echo "env: dry-run; skipping dotfiles secret resolution, install and systemctl import"
        else
          _lfr=${localFirstRun}/bin/local-first-run
          _render=${dotfilesEnvRender}/bin/dotfiles-env-render
          _install=${dotfilesEnvInstall}/bin/dotfiles-env-install
          _import=${dotfilesEnvImport}/bin/dotfiles-env-import
          _helper=${config.home.profileDirectory}/bin/bws-helper
          _spool=/run/bitwarden-helper/spool/dotfiles.env
          _rc=0
          (
            set -eu
            _tmp=""
            trap '${pkgs.coreutils}/bin/rm -f "$_tmp" "$_spool" 2>/dev/null || true' EXIT

            _config=""
            for _base in "$HOME/projects/dotfiles" "$HOME"; do
              if [ -f "$_base/.env.toml" ]; then
                _config="$_base/.env.toml"
                break
              fi
            done

            if [ -n "$_config" ]; then
              echo "env: loading $_config → systemd user env (TOML)"
            fi

            # Only .env.toml decides local-vs-BWS for these three keys; never let
            # stale inherited values win after the local keys are emptied.
            unset TYPESAFE_API_KEY DEEPSEEK_API_KEY OPENCODE_API_KEY

            _tmp=$(${pkgs.coreutils}/bin/mktemp)
            ${pkgs.coreutils}/bin/rm -f "$_spool"

            if [ ! -x "$_helper" ]; then
              _found=$(command -v bws-helper 2>/dev/null || true)
              if [ -n "$_found" ]; then _helper="$_found"; fi
            fi

            _resolve_rc=0
            "$_lfr" \
              --profile dotfiles-env \
              --config "$HOME/projects/dotfiles/.env.toml" \
              --config "$HOME/.env.toml" \
              --secret TYPESAFE_API_KEY@typesafe.api_key@TYPESAFE_API_KEY \
              --secret DEEPSEEK_API_KEY@deepseek.api_key@DEEPSEEK_API_KEY \
              --secret OPENCODE_API_KEY@opencode.api_key@OPENCODE_API_KEY \
              --helper "$_helper" \
              -- "$_render" "$_tmp" || _resolve_rc=$?
            if [ "$_resolve_rc" -ne 0 ]; then
              echo "env: secret resolution failed (rc=$_resolve_rc); keeping existing ~/.config/typesafe/key and environment.d/90-dotfiles-env.conf. Check .env.toml and BWS profile dotfiles-env (TYPESAFE_API_KEY, DEEPSEEK_API_KEY, OPENCODE_API_KEY)." >&2
              exit 1
            fi
            if [ ! -s "$_tmp" ]; then
              if [ -s "$_spool" ]; then
                ${pkgs.coreutils}/bin/install -m 600 "$_spool" "$_tmp"
              else
                echo "env: secret resolver succeeded but produced no rendered file; keeping existing files." >&2
                exit 1
              fi
            fi
            ${pkgs.coreutils}/bin/rm -f "$_spool"

            if [ -n "$_config" ]; then
              "$_install" --config "$_config" "$_tmp" "$HOME/.config/typesafe/key" "$HOME/.config/environment.d/90-dotfiles-env.conf" || exit 1
              "$_import" --config "$_config" "$_tmp" || exit 2
            else
              "$_install" "$_tmp" "$HOME/.config/typesafe/key" "$HOME/.config/environment.d/90-dotfiles-env.conf" || exit 1
              "$_import" "$_tmp" || exit 2
            fi
          ) || _rc=$?
          if [ "$_rc" -eq 2 ]; then
            echo "env: dotfiles key/environment.d files updated, but systemctl --user import-environment failed; current systemd user environment may be stale until relogin (continuing)" >&2
          elif [ "$_rc" -ne 0 ]; then
            echo "env: dotfiles secret sync failed (rc=$_rc); existing files untouched (continuing)" >&2
          fi
          unset _lfr _render _install _import _helper _spool _rc
        fi
  '';

}
