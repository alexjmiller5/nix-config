# Needs home-manager's nix-darwin module: the native-messaging manifests are
# home files of `user`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.chatgpt-chrome;
  chrome = config.services.agent-chrome or { enable = false; };
  extensionId = "hehggadaopoacecdllhhajmbjkdcmajg";
  hostName = "com.openai.codexextension";
  manifestPath = "NativeMessagingHosts/${hostName}.json";
  manifest = pkgs.writeText "${hostName}.json" (
    builtins.toJSON {
      name = hostName;
      description = "ChatGPT browser native messaging host";
      path = cfg.nativeHostPath;
      type = "stdio";
      # OpenAI's production host manifest lists its Chrome and Edge store IDs.
      allowed_origins = [
        "chrome-extension://${extensionId}/"
        "chrome-extension://odlomjlbamekndcpllcnffbgeohgkmjh/"
      ];
    }
  );
in
{
  imports = [ ./chrome-policy.nix ];

  options.services.chatgpt-chrome = {
    enable = lib.mkEnableOption "the official ChatGPT extension and native host registration for Chrome";
    user = lib.mkOption {
      type = lib.types.str;
      description = "Login user whose Chrome gets the extension and native host.";
    };
    nativeHostPath = lib.mkOption {
      type = lib.types.str;
      default = "/Applications/ChatGPT.app/Contents/Resources/plugins/openai-bundled/plugins/chrome/extension-host/macos/arm64/ChatGPT for Chrome";
      description = "Absolute path to the native messaging executable bundled with the ChatGPT desktop app.";
    };
  };

  config = lib.mkIf cfg.enable {
    chrome.policy = {
      enable = true;
      user = lib.mkDefault cfg.user;
      settings.ExtensionSettings.${extensionId} = {
        installation_mode = "normal_installed";
        update_url = "https://clients2.google.com/service/update2/crx";
      };
    };

    home-manager.users.${cfg.user}.home.file = {
      # The ChatGPT app rewrites this manifest at launch; a second backup of
      # its copy would collide with the first and fail the activation.
      "Library/Application Support/Google/Chrome/${manifestPath}" = {
        source = manifest;
        force = true;
      };
    }
    // lib.optionalAttrs chrome.enable {
      "chatgpt-agent-chrome-native-host" = {
        force = true;
        target = "${chrome.dataDir}/${manifestPath}";
        source = manifest;
      };
    };
  };
}
