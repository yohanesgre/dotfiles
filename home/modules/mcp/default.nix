{ lib, ... }:
{
  # Extra MCP servers a host adds on top of the static configs. The omp,
  # opencode and claude modules render these into their own formats, so the
  # shared configs carry no host-specific entries; a host-only server is set
  # from that host's flake instead. A definition is harness-neutral; each
  # module maps it to what its harness reads.
  options.dotfiles.mcp.extraServers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          type = lib.mkOption {
            type = lib.types.enum [
              "stdio"
              "http"
            ];
            default = "stdio";
          };
          command = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Executable for a stdio server.";
          };
          args = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
          };
          env = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            description = "Environment passed to the child process.";
          };
          url = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Endpoint for an http server.";
          };
          headers = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
          };
          timeout = lib.mkOption {
            type = lib.types.nullOr lib.types.ints.positive;
            default = null;
            description = "Tool-call timeout in milliseconds, where the harness supports it.";
          };
          enabled = lib.mkOption {
            type = lib.types.bool;
            default = true;
          };
        };
      }
    );
    default = { };
    description = "Extra MCP servers for omp, opencode and Claude Code.";
  };
}
