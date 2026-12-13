"""The right-click menu of files and folders, shared by the list, column and icon views."""
from gi.repository import Gdk, Gio, Gtk

from .. import desktop

# Delete, or Backspace: what MacBook keyboards send for the key labelled "delete" (the Mac app uses ⌘⌫). Ctrl+Backspace
# too. They always ask first.
DELETE_KEYS = (Gdk.KEY_Delete, Gdk.KEY_KP_Delete, Gdk.KEY_BackSpace)


class FileContextMenu:
    """Right-click menu for `items` in `pane` (or for the folder itself when nothing is under the pointer)."""

    def __init__(self, host, app, pane):
        self.host, self.app, self.pane = host, app, pane
        self.items = []
        group = Gio.SimpleActionGroup()
        for name, handler in (("open", self._open), ("send", self._send), ("info", self._info),
                              ("rename", self._rename), ("show", self._show), ("copy-path", self._copy_path),
                              ("delete", self._delete), ("new-folder", lambda: app.create_folder(pane)),
                              ("refresh", pane.reload)):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda *_, h=handler: h())
            group.add_action(action)
        host.insert_action_group("ctx", group)

    def popup(self, widget, x, y, items):
        self.items = list(items)
        menu = Gio.Menu()
        app, pane = self.app, self.pane
        if self.items:
            first = self.items[0]
            top = Gio.Menu()
            top.append("Open" if first.is_dir else "Open with Default App", "ctx.open")
            if app.can_send_between_panes:
                top.append("Download" if pane.remote else "Upload", "ctx.send")
            menu.append_section(None, top)
            middle = Gio.Menu()
            middle.append("Get Info", "ctx.info")
            if len(self.items) == 1:
                middle.append("Rename", "ctx.rename")
            if pane.is_local:
                middle.append("Show in Files", "ctx.show")
            middle.append("Copy Path", "ctx.copy-path")
            menu.append_section(None, middle)
            last = Gio.Menu()
            last.append("Delete" if pane.remote else "Move to Trash", "ctx.delete")
            menu.append_section(None, last)
        else:
            menu.append("New Folder", "ctx.new-folder")
            menu.append("Refresh", "ctx.refresh")
        popover = Gtk.PopoverMenu.new_from_model(menu)
        popover.set_has_arrow(False)
        popover.set_halign(Gtk.Align.START)
        popover.set_parent(self.host)
        point = widget.compute_point(self.host, _point(x, y)) if hasattr(widget, "compute_point") else None
        if point is not None:
            px, py = (point[1].x, point[1].y) if isinstance(point, tuple) else (point.x, point.y)
        else:
            px, py = widget.translate_coordinates(self.host, x, y) or (x, y)
        rect = Gdk.Rectangle()
        rect.x, rect.y, rect.width, rect.height = int(px), int(py), 1, 1
        popover.set_pointing_to(rect)
        popover.connect("closed", lambda p: p.unparent() if p.get_parent() else None)
        popover.popup()

    def _open(self):
        if self.items:
            self.app.open(self.items[0], self.pane)

    def _send(self):
        self.app.send_to_other_pane(self.items, self.pane)

    def _info(self):
        self.app.set_active(self.pane.side)
        self.app.show_inspector = True

    def _rename(self):
        if self.items:
            self.app.set_active(self.pane.side)
            self.pane.set(renaming_path=self.items[0].path)

    def _show(self):
        desktop.show_in_files([i.path for i in self.items])

    def _copy_path(self):
        desktop.copy_text("\n".join(i.path for i in self.items))

    def _delete(self):
        self.app.delete(self.items, self.pane)


def _point(x, y):
    from gi.repository import Graphene
    return Graphene.Point().init(x, y)


def right_click(widget, callback):
    """callback(x, y) on a secondary click (or a long press on touch screens); claims the event."""
    click = Gtk.GestureClick()
    click.set_button(Gdk.BUTTON_SECONDARY)

    def pressed(gesture, n, x, y):
        gesture.set_state(Gtk.EventSequenceState.CLAIMED)
        callback(x, y)
    click.connect("pressed", pressed)
    widget.add_controller(click)
    press = Gtk.GestureLongPress()
    press.set_touch_only(True)
    press.connect("pressed", lambda g, x, y: (g.set_state(Gtk.EventSequenceState.CLAIMED), callback(x, y)))
    widget.add_controller(press)
