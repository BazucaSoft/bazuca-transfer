"""Bazuca Transfer for Linux: the application."""
import os
import sys

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
gi.require_version("Gdk", "4.0")
gi.require_version("PangoCairo", "1.0")

from gi.repository import Adw, Gdk, Gio, GLib, Gtk  # noqa: E402

from . import resources  # noqa: E402

if (Adw.get_major_version(), Adw.get_minor_version()) < (1, 5):
    raise SystemExit("Bazuca Transfer needs libadwaita 1.5 or later (GNOME 46). Install the Flatpak instead.")


class Application(Adw.Application):
    def __init__(self):
        super().__init__(application_id=resources.APP_ID, flags=Gio.ApplicationFlags.DEFAULT_FLAGS
                         if hasattr(Gio.ApplicationFlags, "DEFAULT_FLAGS") else Gio.ApplicationFlags.FLAGS_NONE)
        GLib.set_application_name(resources.APP_NAME)
        GLib.set_prgname(resources.APP_ID)

    def do_startup(self):
        Adw.Application.do_startup(self)
        from . import theme
        from .settings import settings
        from .ui.window import ACCELS
        theme.current()
        settings.apply_appearance()
        icons = Gtk.IconTheme.get_for_display(Gdk.Display.get_default())
        icons.add_search_path(str(resources.DATA))  # the app icon when run from the source tree
        Gtk.Window.set_default_icon_name(resources.APP_ID)

        def add(name, handler):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda *_: handler())
            self.add_action(action)
        add("new-window", self.new_window)
        add("preferences", self.show_preferences)
        add("about", self.show_about)
        add("check-updates", self.check_updates)
        add("import-filezilla", self.import_filezilla)
        add("quit", self.quit)
        self.set_accels_for_action("app.new-window", ["<Ctrl>n"])
        self.set_accels_for_action("app.preferences", ["<Ctrl>comma"])
        self.set_accels_for_action("app.quit", ["<Ctrl>q"])
        for action, accels in ACCELS.items():
            self.set_accels_for_action(action, accels)
        from .app_model import clean_drops
        from .updater import Updater
        clean_drops()
        Updater.shared.check_in_background()

    def do_activate(self):
        self.new_window()

    def new_window(self):
        from .ui.window import BrowserWindow
        window = BrowserWindow(self)
        window.present()
        if resources.VERSION is None and any(k.startswith(("BT_DEBUG_", "BT_SNAPSHOT")) for k in os.environ):
            from . import debug
            debug.run(window)
        return window

    def show_preferences(self):
        from .ui.preferences import Preferences
        Preferences(self.get_active_window()).present(self.get_active_window())

    def show_about(self):
        from .ui.preferences import About
        About().present(self.get_active_window())

    def check_updates(self):
        from .aio import spawn
        from .updater import Updater
        spawn(Updater.shared.check(user_initiated=True))

    def import_filezilla(self):
        from .app_model import server_store
        window = self.get_active_window()
        added = server_store().import_from_filezilla()
        window.app.show_message("Import from FileZilla", "No new sites found." if added == 0 else
                                f"Imported {added} server{'' if added == 1 else 's'}.")

    def do_shutdown(self):
        for window in self.get_windows():
            if hasattr(window, "app"):
                window.app.remember_local_path()
        Adw.Application.do_shutdown(self)


def main():
    from . import theme
    theme.register_fonts()  # before Pango makes its font map, or it won't see them
    return Application().run(sys.argv)
