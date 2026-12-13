"""Icon view: large icons, with thumbnails for local files."""
from gi.repository import Gdk, Gio, Gtk, Pango

from ..aio import in_thread, observe_until_destroyed, spawn
from . import dnd
from . import widgets as W
from .columns import ItemObject
from .context_menu import DELETE_KEYS, FileContextMenu, right_click
from .file_list import diff_splice
from .rename import RenameEntry

S = W.S
SIZE = W.SIZE
_thumbnails = {}


class IconTile(Gtk.Box):
    def __init__(self, view):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.view = view
        self.obj = None
        self.set_size_request(112, -1)
        self.set_margin_top(S(1))
        frame = W.box(css=("bz-tile-icon",))
        frame.set_size_request(76, 68)
        frame.set_halign(Gtk.Align.CENTER)
        self.icon = W.FileIcon(S(16))
        self.icon.set_hexpand(True)
        frame.append(self.icon)
        self.picture = Gtk.Picture()
        self.picture.set_can_shrink(True)
        self.picture.set_hexpand(True)
        self.picture.set_visible(False)
        frame.append(self.picture)
        self.overlay = Gtk.Overlay()
        self.overlay.set_child(frame)
        self.spinner = Gtk.Spinner()
        self.spinner.set_halign(Gtk.Align.CENTER)
        self.spinner.set_valign(Gtk.Align.CENTER)
        self.overlay.add_overlay(self.spinner)
        self.append(self.overlay)
        self.name = W.label("", css=("bz-tile-name",), xalign=0.5, wrap=True, lines=2,
                            ellipsize=Pango.EllipsizeMode.MIDDLE, justify=Gtk.Justification.CENTER)
        self.name.set_halign(Gtk.Align.CENTER)
        self.name.set_max_width_chars(14)
        self.append(self.name)
        self.editor = None
        pane, app = view.pane, view.app
        dnd.drag_source(self, app, pane, lambda: (pane.selected_items if self.obj and self.obj.item.path in
                                                  pane.selection else [self.obj.item] if self.obj else []))
        dnd.drop_target(self, app, pane, lambda: self.obj.item.path if self.obj and self.obj.item.is_dir else None,
                        on_hover=lambda on: (frame.add_css_class if on else frame.remove_css_class)("bz-drop-row"))
        right_click(self, lambda x, y: view.context_menu_at(self, x, y, self.obj))

    def refresh(self):
        item, pane = self.obj.item, self.view.pane
        self.icon.show(item, pane.is_local)
        self.name.set_label(item.name)
        busy = item.path in pane.busy_paths
        self.spinner.set_visible(busy)
        self.spinner.set_spinning(busy)
        self.set_opacity(0.5 if busy else 1)
        self._thumbnail(item, pane.is_local)
        renaming = pane.renaming_path == item.path
        if renaming and self.editor is None:
            def commit(text, item=item):
                pane.set(renaming_path=None)
                self.view.app.rename(item, text, pane)
            self.editor = RenameEntry(item.name, item.is_dir, commit, lambda: pane.set(renaming_path=None),
                                      self.view.grid, center=True)
            self.editor.set_size_request(120, -1)
            self.append(self.editor)
            self.name.set_visible(False)
        elif not renaming and self.editor is not None:
            self.remove(self.editor)
            self.editor = None
            self.name.set_visible(True)

    def _thumbnail(self, item, local):
        key = (item.path, item.modified)
        texture = _thumbnails.get(key)
        self.picture.set_visible(texture is not None)
        self.icon.set_visible(texture is None)
        if texture is not None:
            self.picture.set_paintable(texture)
            return
        if not local or item.is_dir or key in _thumbnails:
            return
        _thumbnails[key] = None

        async def load():
            pixbuf = await in_thread(W.thumbnail, item.path, 128)
            if pixbuf is None:
                return
            _thumbnails[key] = Gdk.Texture.new_for_pixbuf(pixbuf)
            if self.obj is not None and self.obj.item.path == item.path:
                self.refresh()
        spawn(load())


class IconGridView(Gtk.Overlay):
    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.store = Gio.ListStore(item_type=ItemObject)
        self.selection = Gtk.MultiSelection(model=self.store)
        factory = Gtk.SignalListItemFactory()
        factory.connect("setup", lambda f, li: li.set_child(IconTile(self)))
        factory.connect("bind", self._bind)
        factory.connect("unbind", self._unbind)
        self.grid = Gtk.GridView(model=self.selection, factory=factory)
        self.grid.add_css_class("bz-icons")
        self.grid.set_max_columns(32)
        self.grid.connect("activate", lambda g, pos: self.app.open(self.store.get_item(pos).item, self.pane))
        self.selection.connect("selection-changed", self._selection_changed)
        self.tiles = set()
        self._syncing = False
        self.menu = FileContextMenu(self, app, pane)
        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key)
        self.grid.add_controller(keys)
        right_click(self.grid, lambda x, y: self.context_menu_at(self.grid, x, y, None))
        scroller = Gtk.ScrolledWindow()
        scroller.set_child(self.grid)
        scroller.set_vexpand(True)
        self.set_child(scroller)
        self.placeholder = W.label("", css=("bz-body", "bz-text3"), xalign=0.5)
        self.placeholder.set_halign(Gtk.Align.CENTER)
        self.placeholder.set_valign(Gtk.Align.CENTER)
        self.placeholder.set_can_target(False)
        self.add_overlay(self.placeholder)
        self.spinner = Gtk.Spinner()
        self.spinner.set_halign(Gtk.Align.CENTER)
        self.spinner.set_valign(Gtk.Align.CENTER)
        self.spinner.set_can_target(False)
        self.add_overlay(self.spinner)
        observe_until_destroyed(self, pane, self._changed)
        self.reload()

    def _changed(self, pane, names):
        if names & {"items", "source", "path", "*", "loading", "error", "busy", "renaming_path", "selection"}:
            self.reload()

    def reload(self):
        items = self.pane.visible_items
        diff_splice(self.store, [ItemObject(i) for i in items], lambda o: o.item)
        n = self.store.get_n_items()
        wanted = Gtk.Bitset.new_empty()
        for i in range(n):
            if self.store.get_item(i).item.path in self.pane.selection:
                wanted.add(i)
        self._syncing = True
        self.selection.set_selection(wanted, Gtk.Bitset.new_range(0, n))
        self._syncing = False
        for tile in list(self.tiles):
            if tile.obj is not None:
                tile.refresh()
        loading = self.pane.is_loading and not self.pane.items
        self.spinner.set_visible(loading)
        self.spinner.set_spinning(loading)
        self.placeholder.set_visible(not self.pane.is_loading and not items and self.pane.error is None
                                     and self.pane.source is not None)
        self.placeholder.set_label("Empty Folder" if not self.pane.filter else "No Matches")

    def _bind(self, factory, list_item):
        tile = list_item.get_child()
        tile.obj = list_item.get_item()
        tile.refresh()
        self.tiles.add(tile)

    def _unbind(self, factory, list_item):
        tile = list_item.get_child()
        tile.obj = None
        self.tiles.discard(tile)

    def _selection_changed(self, model, position, count):
        if self._syncing:
            return
        bits = self.selection.get_selection()
        paths = {self.store.get_item(i).item.path for i in range(self.store.get_n_items()) if bits.contains(i)}
        self.app.set_active(self.pane.side)
        if paths != self.pane.selection:
            self.pane.select(paths)

    def _key(self, controller, keyval, keycode, state):
        if self.pane.renaming_path is not None:
            return False
        selected = self.pane.selected_items
        if keyval == Gdk.KEY_F2:
            self.app.begin_rename(self.pane)
            return True
        if keyval in DELETE_KEYS:
            self.app.delete(selected, self.pane)
            return True
        if keyval == Gdk.KEY_Down and state & Gdk.ModifierType.CONTROL_MASK and selected:
            self.app.open(selected[0], self.pane)
            return True
        return False

    def context_menu_at(self, widget, x, y, obj):
        self.app.set_active(self.pane.side)
        if obj is None:
            self.menu.popup(widget, x, y, [])
            return
        if obj.item.path not in self.pane.selection:
            self.pane.select([obj.item.path])
        self.menu.popup(widget, x, y, self.pane.selected_items)

    def focus_view(self):
        self.grid.grab_focus()
