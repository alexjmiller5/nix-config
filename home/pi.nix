{
  config,
  lib,
  pkgs,
  pi,
  pi-calm,
  pi-web-access,
  pi-fast-mode,
  ...
}:
let
  cfg = config.programs.pi-coding-agent;
  agentConfig = config.agentConfig.path;
  link = config.lib.file.mkOutOfStoreSymlink;
  web = pkgs.callPackage ../pkgs/pi-web-access.nix { source = pi-web-access; };
in
{
  imports = [
    ../modules/manual-steps.nix
    ./agent-config.nix
  ];

  config = lib.mkMerge [
    {
      programs.pi-coding-agent = {
        enable = lib.mkDefault true;
        package = lib.mkDefault pi.packages.${pkgs.stdenv.hostPlatform.system}.default;
      };
    }
    (lib.mkIf cfg.enable {
      home.packages = [
        (pkgs.writeShellScriptBin "task-continue" ''
          test "$#" -eq 1
        exec "$HOME/.config/axon/pi-continuation-receiver" "$1"
        '')
      ];
      home.activation.piContinuationReceiver = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        mkdir -p "$HOME/.config/axon"
        receiver=$(mktemp "$HOME/.config/axon/.pi-continuation-receiver.XXXXXX")
        chmod 700 "$receiver"
        cat > "$receiver" <<'EOF'
        #!/bin/sh
        set -eu
        prompt=$(cat "$HOME/.config/axon/continuation-prompt.md")
        exec rex --autostart=false run -s Default -c "$HOME" --label Continue --focus=false --keep-open --shell=none --json -- nanogpt exec pi --provider nano --model deepseek/deepseek-v4.1-flash-1214-abliterated --tui-mode regular --append-system-prompt "$HOME/.config/agent-config/pi/kimi/AGENTS.md" "$prompt $1"
        EOF
        mv "$receiver" "$HOME/.config/axon/pi-continuation-receiver"
      '';
      home.file = {
        "${cfg.configDir}/AGENTS.md".source = link "${agentConfig}/AGENTS.md";
        # Pi discovers the shared ~/.agents/skills natively. Its own skills
        # directory is reserved for compatibility summaries from other modules.
        # Pi persists model and extension preferences here. The companion repo
        # owns the writable configuration, as it does for the other agents.
        "${cfg.configDir}/settings.json".source = link "${agentConfig}/pi/settings.json";
        "${cfg.configDir}/mcp.json" =
          lib.mkIf (config.programs.mcp.enable && config.programs.mcp.servers != { })
            {
              source = config.xdg.configFile."mcp/mcp.json".source;
            };
        "${cfg.configDir}/extensions/agent-config.ts".source = link "${agentConfig}/pi/agent-config.ts";
        "${cfg.configDir}/extensions/compaction.ts".source = link "${agentConfig}/pi/compaction.ts";
        "${cfg.configDir}/extensions/axon.ts".source = config.programs.axon-tabs.piExtension;
        "${cfg.configDir}/extensions/vagus.ts".source = config.services.vagus.piExtension;
        "${cfg.configDir}/extensions/calm".source = "${pi-calm}/home/.pi/agent/extensions/calm";
        "${cfg.configDir}/extensions/web-access".source = web;
        "${cfg.configDir}/extensions/codex-fast-mode.ts".source =
          "${pi-fast-mode}/packages/codex-fast-mode/index.ts";
        "${cfg.configDir}/themes/rose-pine-moon.json".source =
          "${pi-calm}/home/.pi/agent/themes/rose-pine-moon.json";
        # Custom provider: NanoGPT (OpenAI-compatible). Additive to Pi's
        # built-in catalog; only used when launched with `--provider nano`.
        # The key is supplied at launch via `nanogpt exec` (NANOGPT_API_KEY),
        # never stored here. See home/nanogpt.nix and the delegate-pi skill.
        "${cfg.configDir}/models.json".text = builtins.toJSON {
          providers.nano = {
            baseUrl = "https://api.nano-gpt.com/api/v1";
            api = "openai-completions";
            apiKey = "$NANOGPT_API_KEY";
            models = [
              {
                id = "deepseek/deepseek-v4.1-flash-1214-abliterated";
                # Far below the real 1M: every call resends the context against the weekly
                # allowance. With the 40960 reserve in pi/settings.json, compaction starts at 120k.
                contextWindow = 160960;
                # Also caps compaction summaries, reasoning included: too low and they fail as incomplete.
                maxTokens = 32768;
                input = [
                  "text"
                  "image"
                ];
                # NanoGPT offers reasoning on or off for this model, no effort levels.
                reasoning = true;
                thinkingLevelMap = {
                  off = null;
                  minimal = null;
                  low = null;
                  medium = null;
                };
                compat.supportsDeveloperRole = false;
              }
            ];
          };
        };
      };

      # Use Moshi's idempotent adapter.
      home.activation.piIntegrations = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
          export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
        ''}
        if command -v moshi-hook >/dev/null; then
          run moshi-hook install --target pi
        fi
      '';

      manual.steps.pi-login = {
        title = "Pi provider login";
        owner = "pi";
        desktop = false;
        body = ''
          Start `pi` in Rex and run `/login`, then choose the provider and
          complete its browser authorization. Pi owns its credential store under
          `~/.pi/agent`; do not copy another agent's OAuth session. Repeat on each
          replacement machine. `/model` chooses the model after enrollment.

          `/calm` toggles tool-output visibility and persists the choice locally.
          `/codex-fast on` enables the optional priority tier for supported Codex models;
          it can consume quota faster. The theme is Rosé Pine Moon. Shared skills,
          MCP servers, Superpowers, Ponytail and Moshi load automatically.
        '';
        verify = "pi auth check --provider openai-codex --json >/dev/null";
        redo = "on a replacement machine or after revoking the provider session";
      };
    })
  ];
}
