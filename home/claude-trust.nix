{ pkgs }:

# Shell that seeds one Claude home's .claude.json (a shell expression for its
# path) with home-dir trust and the built-in computer-use MCP. Claude Code
# never persists either on its own; the rest of the file stays app-owned.
claudeJson: ''
  claudeJson=${claudeJson}
  [ -s "$claudeJson" ] || echo '{}' > "$claudeJson"
  want='.projects[$d].hasTrustDialogAccepted = true
    | .projects[$d].enabledMcpServers = ((.projects[$d].enabledMcpServers // []) as $e | $e + (["computer-use"] - $e))'
  if [ "$(${pkgs.jq}/bin/jq -c --arg d "$HOME" "$want" "$claudeJson")" != "$(${pkgs.jq}/bin/jq -c . "$claudeJson")" ]; then
    ${pkgs.jq}/bin/jq --arg d "$HOME" "$want" "$claudeJson" \
      > "$claudeJson.tmp" && mv "$claudeJson.tmp" "$claudeJson" && chmod 600 "$claudeJson"
  fi
''
