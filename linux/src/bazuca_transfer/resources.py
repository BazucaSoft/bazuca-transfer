"""Where the app's files are: its own data (icons, Pólvora) and the user's (servers, settings, logs).

Installed, the package lives in <prefix>/lib/bazuca-transfer and its data in <prefix>/share/com.bazucasoft.Transfer
(not share/bazuca-transfer: in ~/.local that is the user's own data folder, see data_dir()).
From the source tree (`make run`), the data is staged in linux/build/share/com.bazucasoft.Transfer by `make data`.
"""
import os
from pathlib import Path

from gi.repository import GLib

APP_ID = "com.bazucasoft.Transfer"
APP_NAME = "Bazuca Transfer"
REPOSITORY = "BazucaSoft/bazuca-transfer"

_package = Path(__file__).resolve().parent

try:
    from . import _version  # written by `make install`
except ImportError:
    _version = None
VERSION = getattr(_version, "VERSION", None)
BUILD = getattr(_version, "BUILD", None)
# How this copy was installed, which decides how it updates (see updater.py):
#   flatpak  the bundle from the GitHub releases: installs new ones itself
#   appimage the AppImage from the GitHub releases: puts the new one in its place
#   flathub  Flathub updates it: no checks of its own
#   package  .deb, .rpm or `make install`: says there is a new version and opens the release page
#   source   run from the source tree
CHANNEL = getattr(_version, "CHANNEL", "package") if _version else "source"


def dev_env(name):
    """A development setting from the environment (debug hooks, demo data for screenshots), only when running
    from the source tree, like the Mac app's #if DEBUG. Installed copies ignore them."""
    return os.environ.get(name) if VERSION is None else None


def _find_data():
    candidates = [dev_env("BT_DATA_DIR"),
                  _package.parents[2] / "share" / APP_ID,  # <prefix>/lib/bazuca-transfer/bazuca_transfer
                  _package.parents[1] / "build" / "share" / APP_ID]  # linux/src/bazuca_transfer
    for candidate in candidates:
        if candidate and (Path(candidate) / "polvora" / "tokens.json").exists():
            return Path(candidate)
    raise SystemExit("Bazuca Transfer: data files not found (run `make data` in linux/ first).")


DATA = _find_data()
ICONS = DATA / "icons"
POLVORA = DATA / "polvora"
LICENSES = DATA / "licenses"


def version_text():
    """"Version 1.3", or what a run from the source tree is (like the Mac app's swift run builds)."""
    return f"Version {VERSION}" if VERSION else "Development build"


def is_flatpak():
    return os.path.exists("/.flatpak-info")


def _dir(base, *parts):
    path = Path(base, *parts)
    path.mkdir(parents=True, exist_ok=True)
    return path


def data_dir():
    """servers.json, known_hosts and the custom server icons (the Mac app's Application Support folder)."""
    return _dir(GLib.get_user_data_dir(), "bazuca-transfer")


def config_dir():
    return _dir(GLib.get_user_config_dir(), "bazuca-transfer")


def cache_dir():
    return _dir(GLib.get_user_cache_dir(), "bazuca-transfer")


def log_dir():
    """Protocol logs, one per server (the Mac app's ~/Library/Logs/Bazuca Transfer)."""
    state = GLib.get_user_state_dir() if hasattr(GLib, "get_user_state_dir") else os.path.expanduser("~/.local/state")
    return _dir(state, "bazuca-transfer", "logs")


def home():
    """The home folder as the panes show it. BT_DEMO_HOME stands in a demo folder for screenshots."""
    return dev_env("BT_DEMO_HOME") or os.path.expanduser("~")


def user_name():
    return dev_env("BT_DEMO_USER") or GLib.get_user_name()


def xdg_folder(kind, fallback):
    """Downloads, Desktop, Documents in the user's language, like the file manager shows them."""
    if dev_env("BT_DEMO_HOME"):
        return os.path.join(home(), fallback)
    path = GLib.get_user_special_dir(kind)
    return path or os.path.join(home(), fallback)


def abbreviate(path):
    """/home/me/x → ~/x"""
    h = os.path.expanduser("~")
    return "~" + path[len(h):] if path == h or path.startswith(h + "/") else path
