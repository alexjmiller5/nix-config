{
  lib,
  username,
  laptop ? false,
  iris ? false,
}:

# The common apps keep the same relative order on both Macs.
map (app: { inherit app; }) (
  lib.optional laptop "/Applications/Spotify.app"
  ++ [
    "/System/Applications/Messages.app"
    "/Applications/WhatsApp.app"
    "/System/Applications/Mail.app"
  ]
  ++ lib.optionals laptop [
    "/Applications/Ghostty.app"
    "/Applications/Visual Studio Code.app"
    "/Applications/Rex.app"
    # ChatGPT installs its Skydive launcher helper under the user's Codex home.
    "/Users/${username}/.codex/skydive/Skydive.app"
  ]
  ++ [ "/Applications/Google Chrome.app" ]
  ++ lib.optional laptop "/Applications/Notion Calendar.app"
  ++ lib.optional iris "/Applications/Nix Apps/Iris.app"
  ++ [
    "/System/Applications/Notes.app"
    "/Applications/1Password.app"
  ]
  ++ lib.optionals laptop [
    "/Applications/Claude.app"
    "/Users/${username}/Applications/Chrome Apps.localized/Google Maps.app"
  ]
  ++ [ "/System/Applications/Utilities/Screen Sharing.app" ]
)
