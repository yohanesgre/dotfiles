{ lib, ... }:
{
  # Codex's global instructions file. Codex has no `@` import syntax, so the
  # file IS the shared rules (config/agents/RULES.md). No ringle wiring for
  # codex yet: no MCP entry and no GLOBAL.md.
  home.file.".codex/AGENTS.md".source = ../../../config/agents/RULES.md;

  home.activation.codexMcpServers = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    set -u
    # codex is not a dotfiles install: the host decides where it lands (upstream
    # installer -> ~/.local/bin; Omarchy ships it as a mise tool). The activation
    # PATH is nix-store-only, so check the known install roots before PATH —
    # otherwise this step silently skips MCP registration on Omarchy.
    CODEX_BIN=""
    for _cand in \
      "$HOME/.local/bin/codex" \
      "$HOME/.local/share/mise/installs/codex/latest/bin/codex" \
      "$HOME/.local/share/mise/shims/codex"; do
      if [ -x "$_cand" ]; then
        CODEX_BIN="$_cand"
        break
      fi
    done
    unset _cand
    [ -n "$CODEX_BIN" ] || CODEX_BIN="$(command -v codex 2>/dev/null || true)"
    # No `exit`: activation snippets share one script, so exiting would end
    # the whole switch, not just this step.
    if [ -z "$CODEX_BIN" ] || [ ! -x "$CODEX_BIN" ]; then
      echo "codex: binary missing; skipping MCP registration" >&2
    else
      ensure_mcp() {
        name="$1"
        shift
        if "$CODEX_BIN" mcp get "$name" >/dev/null 2>&1; then
          return 0
        fi
        "$CODEX_BIN" mcp add "$name" "$@" || echo "codex: could not register MCP server $name" >&2
      }

      # browser-use removed 2026-10-11 (user request) — drop the stale registration
      # so codex stops launching the retired MCP server.
      if "$CODEX_BIN" mcp get browser-use >/dev/null 2>&1; then
        "$CODEX_BIN" mcp remove browser-use >/dev/null 2>&1 || true
      fi
      ensure_mcp codegraph --env CODEGRAPH_TELEMETRY=0 --env CODEGRAPH_DAEMON_IDLE_TIMEOUT_MS=1800000 -- "$HOME/.bun/bin/codegraph" serve --mcp
      # jev-mcp: the key lives in ~/.config/typesafe/key, but @jkudish/jev-mcp reads
      # only TYPESAFE_API_KEY from the environment, so the command is the
      # `jev-mcp-keyfile` wrapper (home/modules/opencode). Migrate a stale direct
      # ~/.bun/bin/jev-mcp entry once, then ensure_mcp is idempotent.
      if "$CODEX_BIN" mcp get jev-mcp 2>/dev/null | grep -q 'bin/jev-mcp$'; then
        "$CODEX_BIN" mcp remove jev-mcp >/dev/null 2>&1 || true
      fi
      ensure_mcp jev-mcp -- "$HOME/.nix-profile/bin/jev-mcp-keyfile"
    fi
  '';
}
