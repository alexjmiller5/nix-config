{ config, lib, ... }:

# Where the agent-config working clone lives. Every module that links into
# it or writes plugin directories under it reads this one option.
{
  options.agentConfig.path = lib.mkOption {
    type = lib.types.str;
    default = "${config.home.homeDirectory}/.config/agent-config";
    defaultText = lib.literalExpression ''"''${config.home.homeDirectory}/.config/agent-config"'';
    description = "Absolute path of the agent-config checkout (under the home directory).";
  };
}
