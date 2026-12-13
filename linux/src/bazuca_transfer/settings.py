"""Preferences in ~/.config/bazuca-transfer/settings.json, under the same keys as the Mac app's UserDefaults."""
import json
import os

from gi.repository import Adw

from . import resources
from .aio import Observable


class Defaults:
    """A small UserDefaults: get/set by key, written to disk at once."""

    def __init__(self):
        self.path = resources.config_dir() / "settings.json"
        try:
            self.values = json.loads(self.path.read_text())
        except (OSError, ValueError):
            self.values = {}

    def get(self, key, default=None):
        return self.values.get(key, default)

    def set(self, key, value):
        if self.values.get(key) == value:
            return
        if value is None:
            self.values.pop(key, None)
        else:
            self.values[key] = value
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.values, indent=2, sort_keys=True))
        os.replace(tmp, self.path)


defaults = Defaults()


class Appearance:
    """Light or dark Pólvora palette, or whichever the system uses."""
    AUTOMATIC, LIGHT, DARK = "auto", "light", "dark"
    ALL = [AUTOMATIC, LIGHT, DARK]
    TITLES = {AUTOMATIC: "Automatic", LIGHT: "Light", DARK: "Dark"}


class AppSettings(Observable):
    """Preferences shared live by every window."""

    def __init__(self):
        super().__init__()

    @property
    def show_hidden(self):
        return bool(defaults.get("showHidden", False))

    @show_hidden.setter
    def show_hidden(self, value):
        defaults.set("showHidden", bool(value))
        self.changed("show_hidden")

    @property
    def appearance(self):
        value = defaults.get("theme", Appearance.AUTOMATIC)
        return value if value in Appearance.ALL else Appearance.AUTOMATIC

    @appearance.setter
    def appearance(self, value):
        defaults.set("theme", value)
        self.apply_appearance()
        self.changed("appearance")

    def apply_appearance(self):
        scheme = {Appearance.LIGHT: Adw.ColorScheme.FORCE_LIGHT,
                  Appearance.DARK: Adw.ColorScheme.FORCE_DARK}.get(self.appearance, Adw.ColorScheme.DEFAULT)
        Adw.StyleManager.get_default().set_color_scheme(scheme)

    @property
    def servers_layout(self):
        return defaults.get("serversLayout", "grid")

    @servers_layout.setter
    def servers_layout(self, value):
        defaults.set("serversLayout", value)
        self.changed("servers_layout")


settings = AppSettings()
