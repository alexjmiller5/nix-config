import sys
from configparser import ConfigParser
from pathlib import Path


browser = Path(sys.argv[1]).resolve()
managed_preferences = Path(sys.argv[2])
profiles = ConfigParser(interpolation=None)
if not profiles.read(browser / "profiles.ini"):
    sys.exit(0)

defaults = [
    profiles[name]
    for name in profiles
    if name.startswith("Profile") and profiles[name].get("Default") == "1"
]
if len(defaults) != 1 or defaults[0].get("IsRelative") != "1":
    sys.exit("Tor Browser must have one relative default profile in profiles.ini")

profile = (browser / defaults[0]["Path"]).resolve()
if not profile.is_relative_to(browser) or profile == browser or not profile.is_dir():
    sys.exit("Tor Browser's default profile is not a directory inside its Browser folder")

preferences = profile / "user.js"
try:
    preferences.symlink_to(managed_preferences)
except FileExistsError:
    if not preferences.is_symlink() or preferences.readlink() != managed_preferences:
        sys.exit("Tor Browser already has a user.js. Preserve it before enabling Nix management.")
