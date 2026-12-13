"""The desktop around the app: opening files and folders, links, the clipboard, the launcher badge."""
from gi.repository import Gdk, Gio, GLib, Gtk

from . import resources


def _window():
    app = Gtk.Application.get_default() if hasattr(Gtk.Application, "get_default") else Gio.Application.get_default()
    return app.get_active_window() if app else None


def open_file(path):
    """Opens a file with its default app (NSWorkspace.open)."""
    file = Gio.File.new_for_path(path)
    if hasattr(Gtk, "FileLauncher"):
        Gtk.FileLauncher.new(file).launch(_window(), None, None, None)
    else:
        Gio.AppInfo.launch_default_for_uri(file.get_uri(), None)


def show_in_files(paths):
    """Shows items in the file manager, selected when it can (Show in Finder)."""
    if not paths:
        return
    if hasattr(Gtk, "FileLauncher"):
        Gtk.FileLauncher.new(Gio.File.new_for_path(paths[0])).open_containing_folder(_window(), None, None, None)
    else:
        open_file(GLib.path_get_dirname(paths[0]))


def open_folder(path):
    open_file(path)


def open_url(url):
    if hasattr(Gtk, "UriLauncher"):
        Gtk.UriLauncher.new(url).launch(_window(), None, None, None)
    else:
        Gio.AppInfo.launch_default_for_uri(url, None)


def copy_text(text):
    Gdk.Display.get_default().get_clipboard().set(text)


def set_badge(count, progress=None):
    """The number of running transfers on the app's launcher icon (Ubuntu Dock, Dash to Dock, KDE Plasma…),
    like the Mac app's Dock badge. Uses the Unity LauncherEntry signal that those docks listen to."""
    app = Gio.Application.get_default()
    connection = app.get_dbus_connection() if app else None
    if connection is None:
        return
    props = {"count": GLib.Variant("x", count), "count-visible": GLib.Variant("b", count > 0),
             "progress": GLib.Variant("d", progress or 0.0), "progress-visible": GLib.Variant("b", progress is not None)}
    try:
        connection.emit_signal(None, "/com/bazucasoft/Transfer/launcher", "com.canonical.Unity.LauncherEntry", "Update",
                               GLib.Variant("(sa{sv})", (f"application://{resources.APP_ID}.desktop", props)))
    except GLib.Error:
        pass
