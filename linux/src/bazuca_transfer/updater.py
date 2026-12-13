"""Updates from the latest GitHub release, like bazuca-kit's Updater on the Mac.

Installed from a Bazuca-Transfer-<arch>.flatpak bundle, the app downloads the release's new one, installs it with
the host's flatpak and starts again. Run as Bazuca-Transfer-<arch>.AppImage, it downloads the new AppImage, puts it
in the old one's place and starts again. Installed from a .deb/.rpm it can't replace itself, so it says there's a new
version and opens the release page (so do the others when a release lacks their file). From Flathub it does
nothing: Flathub updates it. (resources.CHANNEL says which.)
"""
import json
import os
import platform
import subprocess
import time
import urllib.request

from gi.repository import GLib

from . import desktop, resources
from .aio import Observable, in_thread
from .settings import defaults


class Release:
    def __init__(self, version, notes_url, asset_url, asset_size):
        self.version, self.notes_url, self.asset_url, self.asset_size = version, notes_url, asset_url, asset_size


class UpdateError(Exception):
    pass


def is_newer(candidate, current):
    """"1.10" is newer than "1.9"; missing parts count as 0 ("1.3" == "1.3.0")."""
    def parts(text):
        result = []
        for part in text.split("."):
            try:
                result.append(int(part))
            except ValueError:
                result.append(0)
        return result
    a, b = parts(candidate), parts(current)
    length = max(len(a), len(b))
    return a + [0] * (length - len(a)) > b + [0] * (length - len(b))


def asset_name():
    machine = platform.machine().lower()
    arch = "aarch64" if machine in ("aarch64", "arm64") else "x86_64"
    return f"Bazuca-Transfer-{arch}.AppImage" if resources.CHANNEL == "appimage" else f"Bazuca-Transfer-{arch}.flatpak"


def appimage_path():
    """The AppImage this copy runs from (its runtime sets $APPIMAGE), if it can be replaced."""
    path = os.environ.get("APPIMAGE")
    if resources.CHANNEL != "appimage" or not path or not os.path.isfile(path):
        return None
    return path if os.access(os.path.dirname(path), os.W_OK) else None


def parse_release(data, asset):
    """The release's version, and its file named asset if it has one (asset_url None otherwise)."""
    payload = json.loads(data)
    tag = payload["tag_name"]
    version = tag[1:] if tag.startswith("v") else tag
    match = next((a for a in payload.get("assets", []) if a["name"] == asset), None)
    if match is None:
        return Release(version, payload["html_url"], None, 0)
    return Release(version, payload["html_url"], match["browser_download_url"], match["size"])


class Updater(Observable):
    IDLE, CHECKING, UP_TO_DATE, AVAILABLE, DOWNLOADING, INSTALLING, FAILED = (
        "idle", "checking", "upToDate", "available", "downloading", "installing", "failed")
    shared = None

    def __init__(self):
        super().__init__()
        self.state = self.IDLE
        self.release = None
        self.fraction = 0.0
        self.message = None
        self.dismissed = False  # hides the card until something new happens
        self._timer = None
        # Only from the source tree: another releases/latest JSON (file:// works). Never in an installed app,
        # where it would let whoever sets the environment choose what gets installed.
        self.feed_override = resources.dev_env("BZ_UPDATE_FEED")

    @property
    def checks_automatically(self):
        return bool(defaults.get("updatesCheckAutomatically", True))

    @checks_automatically.setter
    def checks_automatically(self, value):
        defaults.set("updatesCheckAutomatically", bool(value))

    @property
    def current_version(self):
        return resources.VERSION or "0"

    @property
    def can_install(self):
        """Only the Flatpak bundle and the AppImage from GitHub replace themselves."""
        return (resources.CHANNEL == "flatpak" and resources.is_flatpak()) or bool(appimage_path())

    @property
    def enabled(self):
        """Whether this copy looks for updates at all (Flathub's are Flathub's business)."""
        return resources.CHANNEL in ("flatpak", "appimage", "package") or bool(self.feed_override)

    def _set(self, state, **values):
        self.state = state
        for name, value in values.items():
            setattr(self, name, value)
        self.changed("state")

    def dismiss(self):
        self.dismissed = True
        self.changed("state")

    # MARK: Checking

    def check_in_background(self):
        """At launch: checks once a day at most, also while the app stays open."""
        self._check_if_due()
        if self._timer is None:
            self._timer = GLib.timeout_add_seconds(3600, lambda: self._check_if_due() or True)

    def _check_if_due(self):
        if not self.enabled or not self.checks_automatically:
            return
        last = defaults.get("updatesLastCheck")
        if isinstance(last, (int, float)) and time.time() - last < 24 * 3600:
            return
        from .aio import spawn
        spawn(self.check(user_initiated=False))

    async def check(self, user_initiated):
        if not self.enabled:
            return
        if self.state in (self.CHECKING, self.DOWNLOADING, self.INSTALLING):
            return
        self.dismissed = not user_initiated
        self._set(self.CHECKING)
        try:
            release = await in_thread(self._fetch_latest)
            defaults.set("updatesLastCheck", time.time())
            if is_newer(release.version, self.current_version):
                self.dismissed = False
                self._set(self.AVAILABLE, release=release)
            else:
                self._set(self.UP_TO_DATE)
        except Exception as error:  # noqa: BLE001
            if user_initiated:
                self._set(self.FAILED, message=f"Couldn’t check for updates: {error}")
            else:
                self._set(self.IDLE)

    def _fetch_latest(self):
        url = self.feed_override or f"https://api.github.com/repos/{resources.REPOSITORY}/releases/latest"
        request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json",
                                                       "User-Agent": "Bazuca-Transfer"})
        with urllib.request.urlopen(request, timeout=20) as response:
            return parse_release(response.read(), asset_name())

    # MARK: Installing

    async def install(self, release):
        if not self.can_install or not release.asset_url:
            desktop.open_url(release.notes_url)
            self.dismiss()
            return
        appimage = appimage_path()
        try:
            # The new AppImage goes next to the old one, so putting it in its place is a rename on the same disk.
            path = appimage + ".new" if appimage else os.path.join(resources.cache_dir(), asset_name())
            self._set(self.DOWNLOADING, release=release, fraction=0.0)
            await in_thread(self._download, release, path)
            self._set(self.INSTALLING, release=release)
            if os.path.getsize(path) != release.asset_size:
                os.remove(path)
                raise UpdateError("The download was incomplete.")
            if appimage:
                os.chmod(path, 0o755)
                os.replace(path, appimage)  # this copy keeps running from the old one, still mounted
                self._restart_appimage(appimage)
                return
            await in_thread(self._flatpak_install, path)
            os.remove(path)
            self._restart()
        except Exception as error:  # noqa: BLE001
            self._set(self.FAILED, message=f"The update didn’t install: {error}")

    def _download(self, release, path):
        request = urllib.request.Request(release.asset_url, headers={"User-Agent": "Bazuca-Transfer"})
        with urllib.request.urlopen(request, timeout=30) as response, open(path, "wb") as out:
            done = 0
            while True:
                chunk = response.read(256 * 1024)
                if not chunk:
                    break
                out.write(chunk)
                done += len(chunk)
                fraction = done / release.asset_size if release.asset_size else 0
                GLib.idle_add(lambda f=fraction: self._set(self.DOWNLOADING, fraction=f) and False)

    @staticmethod
    def _installation():
        """--user or --system: wherever this copy was installed."""
        try:
            with open("/.flatpak-info") as info:
                text = info.read()
            return "--system" if "app-path=/var/lib/flatpak" in text else "--user"
        except OSError:
            return "--user"

    def _flatpak_install(self, path):
        # The sandbox shares ~/.var/app/<id> with the host, so the host's flatpak can read the bundle.
        result = subprocess.run(["flatpak-spawn", "--host", "flatpak", "install", self._installation(),
                                 "--noninteractive", "--reinstall", "--bundle", path],
                                capture_output=True, text=True)
        if result.returncode != 0:
            raise UpdateError((result.stderr or result.stdout).strip().splitlines()[-1] if (result.stderr or
                              result.stdout).strip() else f"flatpak failed ({result.returncode}).")

    @staticmethod
    def _restart_appimage(path):
        """Opens the new AppImage once this one has gone (one instance only, so it waits)."""
        subprocess.Popen(["sh", "-c", 'sleep 2; exec "$0"', path], start_new_session=True)
        from gi.repository import Gio
        Gio.Application.get_default().quit()

    def _restart(self):
        """Opens the new copy once this one has gone."""
        subprocess.Popen(["flatpak-spawn", "--host", "sh", "-c", f"sleep 2; flatpak run {resources.APP_ID}"],
                         start_new_session=True)
        from gi.repository import Gio
        Gio.Application.get_default().quit()


Updater.shared = Updater()
