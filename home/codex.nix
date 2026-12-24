{
  claude-plugin-ponytail,
  config,
  pkgs,
  ...
}:

# Codex CLI with its own native ChatGPT subscription enrollment.
#
# Deliberately NOT set here:
#   - skills: Codex reads ~/.agents/skills natively, and agent-config-links.nix
#     already links the whole tree there. Setting programs.codex.skills would
#     duplicate it into a second, store-owned copy.
#   - context (~/.codex/AGENTS.md): an out-of-store symlink from
#     agent-config-links.nix instead, so edits to agent-config land without a
#     rebuild - same rule as Claude Code's CLAUDE.md. Leaving `context` at its
#     "" default makes the module skip writing that file at all, so there is
#     no collision with the symlink.
let
  hooksDir = "${config.home.homeDirectory}/.codex/hooks";
in
{
  programs.codex = {
    enable = true;
    package = pkgs.callPackage ../pkgs/codex-native.nix { };

    # Shared servers come from mcp.nix's native plugin. Direct integration
    # would rewrite the writable config that Codex uses for runtime state.
    enableMcpIntegration = false;

    # Install the same portable plugin bundles Claude loads from the shared
    # skills tree. Their skills remain shared through ~/.agents/skills; native
    # Codex installation additionally activates plugin lifecycle hooks.
    plugins = [
      claude-plugin-ponytail
    ];

    # settings deliberately EMPTY so home-manager writes no ~/.codex/config.toml.
    # Codex must be able to write that file: it persists hook trust and project
    # trust there, and a read-only store copy makes both fail with
    # `config/batchWrite failed ... failed to persist config.toml`. The file is
    # instead an out-of-store symlink into agent-config (see
    # agent-config-links.nix) - the same arrangement .claude/settings.json
    # already uses for a config its app writes to.
    #
    # The declarative settings, plugin enablement, MCP servers, and persisted
    # trust state live in that seeded file.
    settings = { };

    # AGENTS.md's deny-list, as closely as Codex's hook API allows. The script
    # is reached through the ~/.codex/hooks symlink so it stays editable in
    # agent-config without a rebuild.
    hooks.PreToolUse = [
      {
        # Codex names its shell tool differently across versions and between
        # exec and TUI ("^Bash$" from the docs example matches nothing here and
        # silently disables the guard - verified). Alternation covers every
        # name the 0.149 binary ships. The one that actually fires is `exec`:
        # 0.149 runs shell through Code Mode, where the model writes JS calling
        # tools.exec_command, so the command text is nested inside the JS -
        # which the guard still sees, because it scans every string leaf.
        # apply_patch is deliberately excluded:
        # it carries file CONTENT, which can legitimately contain a string like
        # "rm -rf /" and would false-positive.
        matcher = "^(exec|local_shell|exec_command|shell_command|shell|bash)$";
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/guard.sh";
            timeout = 10;
            statusMessage = "Checking command against deny-list";
          }
        ];
      }
      {
        matcher = "^(exec|local_shell|exec_command|shell_command|shell|bash)$";
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/op-item-conventions.sh";
            timeout = 10;
            statusMessage = "Loading 1Password conventions";
          }
        ];
      }
      {
        matcher = "^request_user_input$";
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
            async = true;
          }
        ];
      }
    ];

    hooks.PostToolUse = [
      {
        matcher = "^request_user_input$";
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
            async = true;
          }
        ];
      }
      {
        # Codex can replace only MCP output; for the rest the hook tells the agent to report the secret it just saw.
        # Last in the list: Codex keys hook trust by position.
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/secret-scrub.py codex";
            timeout = 10;
            statusMessage = "Checking the result for secrets";
          }
        ];
      }
    ];

    hooks.SessionStart = [
      {
        hooks = [
          {
            type = "command";
            command = "agent-wake-rex-session-start codex";
            timeout = 5;
          }
        ];
      }
      {
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
            async = true;
          }
        ];
      }
      {
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/machine-context.py";
            timeout = 10;
            statusMessage = "Loading this machine's capability sheet";
          }
        ];
      }
    ];

    hooks.PermissionRequest = [
      {
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
          }
        ];
      }
    ];

    hooks.SessionEnd = [
      {
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
          }
        ];
      }
    ];

    hooks.Stop = [
      {
        hooks = [
          {
            type = "command";
            command = "agent-wake rex-hook codex stop";
            timeout = 15;
          }
        ];
      }
      {
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
            async = true;
          }
        ];
      }
    ];

    hooks.UserPromptSubmit = [
      {
        hooks = [
          {
            type = "command";
            command = "agent-wake rex-hook codex start";
            timeout = 15;
          }
        ];
      }
      {
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/moshi-hook.sh";
            async = true;
          }
        ];
      }
      {
        # Blocks a prompt that holds a recognizable secret before upload.
        # Last in the list: Codex keys hook trust by position.
        hooks = [
          {
            type = "command";
            command = "${hooksDir}/secret-scrub.py codex";
            timeout = 10;
            statusMessage = "Checking the message for secrets";
          }
        ];
      }
    ];
  };

  # Human steps nix cannot do (rendered into MANUAL-<host>.md; verified by manual-check).
  manual.steps.codex-login = {
    title = "Sign into Codex";
    owner = "codex";
    body = ''
      `codex login` (the ChatGPT-subscription seat), run in the kind of session
      Codex will use: on a headless Mac, `codex login --device-auth` in an agent
      pane over ssh. `cli_auth_credentials_store = "auto"` stores it in the login
      Keychain where the session can reach it, else in Codex's own 0600
      `~/.codex/auth.json` (ssh-descended sessions see the Keychain as locked).
      Neither the operator token nor a Nix rebuild recreates it, and it is never
      copied into 1Password (the 1password skill says why).
    '';
    verify = "codex login status";
  };
}
