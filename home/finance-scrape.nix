# finance-scrape CLI. Its config holds Personal-vault item ids, so it lives in
# the private nix-secrets clone and is linked in here.
{ config, ... }:
{
  programs.finance-scrape.enable = true;
  xdg.configFile."finance-scrape/config.toml".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.config/nix-secrets/finance-scrape/config.toml";
}
