"""In-place name editing, like the file manager's."""
from gi.repository import Gdk, GLib, Gtk

from ..models import Path


def base_name_length(name):
    """"photo.final.jpg" → length of "photo.final"; names starting with a dot are kept whole."""
    ext = Path.extension(name)
    if not ext or len(name) <= len(ext) + 1:
        return len(name)
    return len(name) - len(ext) - 1


class RenameEntry(Gtk.Entry):
    """Takes focus when it appears, selects the name without its extension, commits on Return or when focus moves
    away, cancels on Escape, and then hands focus back to the view it came from."""

    def __init__(self, name, is_dir, on_commit, on_cancel, return_focus, center=False):
        super().__init__()
        self.add_css_class("bz-rename")
        self.set_text(name)
        self.set_hexpand(True)
        if center:
            self.set_alignment(0.5)
        self.original = name
        self.is_dir = is_dir
        self.on_commit, self.on_cancel, self.return_focus = on_commit, on_cancel, return_focus
        self.done = False
        self.connect("activate", lambda *_: self.finish(True, True))
        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self._key)
        self.add_controller(keys)
        focus = Gtk.EventControllerFocus()
        focus.connect("leave", lambda *_: GLib.idle_add(self._left))
        self.add_controller(focus)
        self.connect("map", lambda *_: GLib.idle_add(self._begin))

    def _begin(self):
        if self.done:
            return False
        self.grab_focus()
        self.select_region(0, len(self.original) if self.is_dir else base_name_length(self.original))
        return False

    def _key(self, controller, keyval, keycode, state):
        if keyval == Gdk.KEY_Escape:
            self.finish(False, True)
            return True
        if keyval == Gdk.KEY_Tab:
            self.finish(True, True)
            return True
        return False

    def _left(self):
        # Clicked elsewhere: the file manager keeps the new name.
        if not self.done and not self.has_focus() and self.get_root() is not None:
            root_focus = self.get_root().get_focus()
            if root_focus is None or not root_focus.is_ancestor(self):
                self.finish(True, False)
        return False

    def finish(self, commit, restore_focus):
        if self.done:
            return
        self.done = True
        text = self.get_text().strip()
        if restore_focus and self.return_focus is not None:
            self.return_focus.grab_focus()
        if commit and text and text != self.original:
            GLib.idle_add(lambda: self.on_commit(text) and False)
        else:
            GLib.idle_add(lambda: self.on_cancel() and False)
