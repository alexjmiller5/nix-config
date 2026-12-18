{
  config,
  lib,
  ...
}:

# People Sync on both Macs: the app's own home module installs the CLI wrapped
# with the facts only this operator knows. Credentials are injected per run
# from operator.env (ID-based op refs); no secret value is evaluated by Nix,
# and the login credential commands stay unset (sites are signed into by hand
# in the shared Chrome).
# Each host supplies its independently enrolled communication credential reference;
# every other command keeps the existing file-scoped SOMA_HUB_TOKEN.
{
  options.peopleSyncOperator = {
    hubUrlReference = lib.mkOption {
      type = lib.types.str;
      description = "ID-based op:// reference to the hub URL.";
    };
    hubTokenReference = lib.mkOption {
      type = lib.types.str;
      description = "ID-based op:// reference to the file-scoped hub credential.";
    };
    commTokenReference = lib.mkOption {
      type = lib.types.str;
      description = "Reference to this host's independently enrolled communication credential.";
    };
  };

  config = {
    programs.people-sync = {
      enable = true;
      # The mini's shared agent Chrome over the chrome-control ssh forward;
      # home/mac-mini.nix overrides this with the local port.
      endpoint = lib.mkDefault "127.0.0.1:9223";
    };

    xdg.configFile."people-sync/operator.env".text = lib.mkDefault ''
      SOMA_HUB_URL=${config.peopleSyncOperator.hubUrlReference}
      SOMA_HUB_TOKEN=${config.peopleSyncOperator.hubTokenReference}
      SOMA_COMM_HUB_TOKEN=${config.peopleSyncOperator.commTokenReference}
    '';
  };
}
