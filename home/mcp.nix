# One registry, served through a native plugin shared by Claude and Codex.
# Codex's writable config keeps its own MCP servers and runtime trust state.
{
  config,
  lib,
  pkgs,
  mcp-nixos,
  ...
}:
let
  rea = pkgs.callPackage ../pkgs/rea.nix { };
  json = pkgs.formats.json { };
  manifest = {
    name = "mcp";
    version = "1.0.0";
    description = "Shared declarative MCP servers";
    mcpServers = "./.mcp.json";
  };
  plugin = import ./agent-plugin.nix { inherit pkgs; } {
    inherit manifest;
    entries = [
      {
        name = ".mcp.json";
        path =
          if config.programs.mcp.servers == { } then
            json.generate "mcp.json" { mcpServers = { }; }
          else
            config.xdg.configFile."mcp/mcp.json".source;
      }
    ];
  };
in
{
  imports = [ ./agent-config.nix ];

  programs.mcp = {
    enable = true;
    servers.nixos = {
      command = lib.getExe mcp-nixos.packages.${pkgs.stdenv.hostPlatform.system}.default;
    };
    servers.rea = {
      command = lib.getExe rea;
      args = [ "mcp" ];
    };
  };
  programs.codex.plugins = lib.mkIf config.programs.codex.enable [ plugin ];
  home.file."${config.agentConfig.path}/skills/mcp".source = plugin;
}
