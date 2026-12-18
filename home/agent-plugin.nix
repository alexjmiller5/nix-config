{ pkgs }:

# One plugin directory that both Claude and Codex load from the shared skills
# dir as <name>@skills-dir: the same manifest under each agent's plugin dir,
# plus the plugin's own entries (linkFarm items).
{
  name ? manifest.name,
  manifest,
  entries ? [ ],
}:
let
  json = pkgs.formats.json { };
in
(pkgs.linkFarm name (
  entries
  ++ [
    {
      name = ".claude-plugin/plugin.json";
      path = json.generate "claude-${manifest.name}-plugin.json" manifest;
    }
    {
      name = ".codex-plugin/plugin.json";
      path = json.generate "codex-${manifest.name}-plugin.json" manifest;
    }
  ]
))
// {
  inherit (manifest) version;
}
