{ config, pkgs, ... }:

# spotify-player (TUI + scripting CLI, binary: spotify_player) via the native
# HM module - package + ~/.config/spotify-player/app.toml in one place.
# On both machines: the laptop for the TUI, the mini for CLI/API scripting
# (headless is fine - the CLI never opens an audio device).
# Option docs: https://github.com/aome510/spotify-player/blob/master/docs/config.md
#
# Built from upstream master (nixpkgs' release lacks the custom-client
# fallback): the Web API uses the owner's own dev app ("AI Agent Spotify OAuth
# Client" item, redirect URI http://127.0.0.1:8989/login registered in the
# Spotify developer dashboard), passed as `-o client_id=`; requests that app
# can't serve (4xx, or the ncspot_only_get_endpoints list) fall back to the
# binary's default ncspot client. ncspot alone is Spotify-throttled for hours
# at a time (429 on every call), a fresh dev app alone loses fields that
# newer apps don't get - master's fallback is what makes either usable.
#
# The binary on PATH is an op-authed wrapper (same family as op-wrappers.nix;
# the raw package stays out of home.packages so PATH order can't bypass it).
# spotify_player's whole auth state is a few cache files, all account-bound
# (not machine-bound): credentials.json (librespot reusable credentials,
# written only when the app connects a session - TUI, never `authenticate`)
# and one <client_id>_token.json per Web API client (OAuth token + refresh
# token, rewritten on each ~hourly refresh). The wrapper keeps them in the
# "AI Agent Spotify Player Credentials" item (field `credential` =
# credentials.json, field `token` = JSON map of token filename → content),
# hands them to the binary via a per-invocation mktemp cache folder (-C)
# removed on exit - nothing credential-shaped persists, every machine is
# authed the moment the item is - and writes back whatever the run changed
# (a token refresh, a login) as an item template on stdin, never argv, so
# `spotify_player authenticate` / a TUI login through the wrapper IS the
# bootstrap. Body in spotify-player.sh, test in tests/spotify-player.sh; the
# item ids come from opAuth.items.spotify-player (field `credential`, field
# `token`) and opAuth.items.spotify-oauth-client (field `client_id`). The
# persistent cache dir bought nothing here (cover_img_length = 0,
# audio_cache = false). Caller-set -C/--cache-folder bypasses the round-trip.
# ponytail: -d (daemon) forks and would lose the tmp cache when the parent
# exits; no daemon is declared today - give it a persistent -C if one ever is.
let
  spotify-player = pkgs.spotify-player.overrideAttrs (
    old:
    let
      src = pkgs.fetchFromGitHub {
        owner = "aome510";
        repo = "spotify-player";
        rev = "37a3d8629b4afc864a878412d9c0b9b0bd509a5f";
        hash = "sha256-GfvqNgQmlIohsTkmuxoDQMg0Tz9/tnGb7n0D9liI1ZM=";
      };
    in
    {
      version = "0.24.1-unstable-2026-09-08";
      inherit src;
      cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
        inherit src;
        hash = "sha256-N93J3Z7AAnDSjJBoaKU73rcDZX44Q+BDGiTBuWefwl8=";
      };
    }
  );
  wrapped = pkgs.writeShellApplication {
    name = "spotify_player";
    runtimeInputs = [
      config.opAuth.package
      pkgs.jq
      pkgs.coreutils
    ];
    text = ''
      for a in "$@"; do
        case "$a" in
          -C | --cache-folder | --cache-folder=*) exec ${spotify-player}/bin/spotify_player "$@" ;;
        esac
      done
      ${builtins.readFile ./agent-detect.sh}
      ${builtins.readFile ./agent-op-env.sh}
      spotify_player_bin=${spotify-player}/bin/spotify_player
      op_vault_id=${config.opAuth.vaultId}
      spotify_item_id=${config.opAuth.items.spotify-player}
      spotify_client_item_id=${config.opAuth.items.spotify-oauth-client}
      ${builtins.readFile ./spotify-player.sh}
    '';
  };
in
{
  imports = [ ./op-connect.nix ];
  programs.spotify-player = {
    enable = true;
    package = wrapped;

    settings = {
      theme = "dracula";
      client_port = 8080;
      playback_format = ''
        {status} {track} • {artists} {liked}
        {album} • {genres}
        {metadata}'';
      playback_metadata_fields = [
        "repeat"
        "shuffle"
        "volume"
        "device"
      ];
      notify_timeout_in_secs = 0;
      tracks_playback_limit = 50;
      app_refresh_duration_in_ms = 32;
      playback_refresh_duration_in_ms = 0;
      page_size_in_rows = 20;
      play_icon = "▶";
      pause_icon = "▌▌";
      liked_icon = "♥";
      explicit_icon = "(E)";
      border_type = "Plain";
      progress_bar_type = "Rectangle";
      progress_bar_position = "Bottom";
      genre_num = 2;
      cover_img_length = 0;
      cover_img_width = 5;
      enable_media_control = false;
      enable_streaming = "Always";
      enable_audio_visualization = false;
      enable_notify = true;
      enable_cover_image_cache = true;
      notify_streaming_only = false;
      seek_duration_secs = 5;
      sort_artist_albums_by_type = false;
      volume_scroll_step = 5;
      enable_mouse_scroll_volume = true;
      custom_queue = true;
      enable_relative_line_number = false;
      pause_on_startup = false;

      notify_format = {
        summary = "{track} • {artists}";
        body = "{album}";
      };

      layout = {
        playback_window_position = "Top";
        playback_window_height = 6;
        library = {
          playlist_percent = 40;
          album_percent = 40;
        };
      };

      device = {
        name = "spotify-player";
        device_type = "speaker";
        volume = 70;
        bitrate = 320;
        audio_cache = false;
        normalization = false;
        autoplay = false;
      };
    };
  };
}
