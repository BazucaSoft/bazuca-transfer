"""Miller columns: each selected folder opens a new column to the right."""
from gi.repository import Gdk, Gio, GLib, GObject, Gtk, Pango

from ..aio import in_thread, observe_until_destroyed, release_observers, spawn
from ..models import Format, Path
from . import dnd
from . import widgets as W
from .context_menu import DELETE_KEYS, FileContextMenu, right_click
from .file_list import diff_splice
from .rename import RenameEntry

S = W.S
SIZE = W.SIZE
WIDTH_RANGE = (120, 900)


class ItemObject(GObject.Object):
    def __init__(self, item):
        super().__init__()
        self.item = item


class ColumnRow(Gtk.Box):
    def __init__(self, view):
        super().__init__(spacing=S(2))
        self.view = view
        self.obj = None
        self.icon = W.FileIcon(SIZE["iconMd"])
        self.append(self.icon)
        self.name = W.label("", ellipsize=Pango.EllipsizeMode.MIDDLE)
        self.name.set_hexpand(True)
        self.append(self.name)
        self.spinner = Gtk.Spinner()
        self.append(self.spinner)
        self.chevron = W.Icon("chevron-right", SIZE["iconSm"], css=("bz-chevron",))
        self.append(self.chevron)
        self.editor = None
        pane, app = view.pane, view.app
        dnd.drag_source(self, app, pane, self._drag_items)
        dnd.drop_target(self, app, pane, lambda: self.obj.item.path if self.obj and self.obj.item.is_dir else None,
                        on_hover=lambda on: (self.add_css_class if on else self.remove_css_class)("bz-drop-row"))
        right_click(self, lambda x, y: view.context_menu_at(self, x, y, self.obj))

    def _drag_items(self):
        if not self.obj:
            return []
        column = self.view.column
        if self.obj.item.path in column.selection:
            return [i for i in column.items if i.path in column.selection]
        return [self.obj.item]

    def refresh(self):
        item, pane = self.obj.item, self.view.pane
        self.icon.show(item, pane.is_local)
        self.name.set_label(item.name)
        for c in ("bz-text", "bz-text2"):
            self.name.remove_css_class(c)
        self.name.add_css_class("bz-text2" if item.is_hidden else "bz-text")
        busy = item.path in pane.busy_paths
        self.spinner.set_visible(busy)
        self.spinner.set_spinning(busy)
        self.chevron.set_visible(item.is_dir and not busy)
        is_open = item.is_dir and any(c.path == item.path for c in pane.columns)
        (self.chevron.add_css_class if is_open or item.path in self.view.column.selection
         else self.chevron.remove_css_class)("open")
        self.set_opacity(0.45 if busy else 1)
        renaming = pane.renaming_path == item.path
        if renaming and self.editor is None:
            def commit(text, item=item):
                pane.set(renaming_path=None)
                self.view.app.rename(item, text, pane)
            self.editor = RenameEntry(item.name, item.is_dir, commit, lambda: pane.set(renaming_path=None),
                                      self.view.list)
            self.insert_child_after(self.editor, self.name)
            self.name.set_visible(False)
        elif not renaming and self.editor is not None:
            self.remove(self.editor)
            self.editor = None
            self.name.set_visible(True)


class ColumnView(Gtk.Box):
    """One Miller column, with the divider strip (and its resize grip) on its right."""

    def __init__(self, browser, column):
        super().__init__()
        self.browser, self.app, self.pane, self.column = browser, browser.app, browser.pane, column
        self.add_css_class("bz-column")
        self.store = Gio.ListStore(item_type=ItemObject)
        self.selection = Gtk.MultiSelection(model=self.store)
        factory = Gtk.SignalListItemFactory()
        factory.connect("setup", lambda f, li: li.set_child(ColumnRow(self)))
        factory.connect("bind", self._bind)
        factory.connect("unbind", self._unbind)
        self.list = Gtk.ListView(model=self.selection, factory=factory)
        self.rows = set()
        self._syncing = False
        self.list.connect("activate", self._activate)
        self.selection.connect("selection-changed", self._selection_changed)
        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key)
        self.list.add_controller(keys)
        focus = Gtk.EventControllerFocus()
        focus.connect("enter", lambda *_: (self.app.set_active(self.pane.side), self.pane.activate(self.column)))
        self.list.add_controller(focus)
        right_click(self.list, lambda x, y: self.context_menu_at(self.list, x, y, None))
        click = Gtk.GestureClick()
        click.connect("released", self._clicked_empty)
        self.list.add_controller(click)

        scroller = Gtk.ScrolledWindow()
        scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroller.set_child(self.list)
        scroller.set_hexpand(True)
        self.overlay = Gtk.Overlay()
        self.overlay.set_child(scroller)
        self.note = W.label("", css=("bz-caption", "bz-text2"), xalign=0.5, wrap=True, justify=Gtk.Justification.CENTER)
        self.note.set_valign(Gtk.Align.CENTER)
        self.note.set_halign(Gtk.Align.CENTER)
        self.note.set_margin_start(S(4))
        self.note.set_margin_end(S(4))
        self.note.set_can_target(False)
        self.overlay.add_overlay(self.note)
        self.spinner = Gtk.Spinner()
        self.spinner.set_halign(Gtk.Align.CENTER)
        self.spinner.set_valign(Gtk.Align.CENTER)
        self.spinner.set_can_target(False)
        self.overlay.add_overlay(self.spinner)
        self.append(self.overlay)
        self.append(self._divider())
        dnd.drop_target(self, self.app, self.pane, lambda: self.column.path)

        self.set_size_request(int(column.width), -1)
        observe_until_destroyed(self, column, lambda *_: self.reload())
        self.reload()

    def _divider(self):
        """Finder-style column separator: a soft strip with a grip at the bottom to drag the column wider."""
        strip = W.vbox(css=("bz-column-divider",))
        strip.set_vexpand(True)
        filler = W.box()
        filler.set_vexpand(True)
        strip.append(filler)
        grip = W.box(spacing=S("05"), css=("bz-column-grip",))
        grip.set_halign(Gtk.Align.CENTER)
        for _ in range(2):
            line = W.box(css=("line",))
            line.set_valign(Gtk.Align.CENTER)
            grip.append(line)
        grip.set_size_request(13, SIZE["controlSm"])
        grip.set_cursor(Gdk.Cursor.new_from_name("col-resize"))
        grip.set_tooltip_text("Drag to resize · Alt-drag to resize all columns · Double-click to fit")
        drag = Gtk.GestureDrag()
        drag.connect("drag-begin", self._drag_begin)
        drag.connect("drag-update", self._drag_update)
        drag.connect("drag-end", self._drag_end)
        grip.add_controller(drag)
        double = Gtk.GestureClick()
        double.connect("pressed", self._grip_pressed)
        grip.add_controller(double)
        strip.append(grip)
        return strip

    # MARK: Model → view

    def reload(self):
        items = self.pane.visible(self.column.items)
        diff_splice(self.store, [ItemObject(i) for i in items], lambda o: o.item)
        self.apply_selection()
        for row in list(self.rows):
            if row.obj is not None:
                row.refresh()
        loading = self.column.is_loading and not self.column.items
        self.spinner.set_visible(loading)
        self.spinner.set_spinning(loading)
        if self.column.error:
            self.note.set_label(self.column.error)
            self.note.set_visible(True)
        elif not self.column.is_loading and not items:
            self.note.set_label("Empty")
            self.note.set_visible(True)
        else:
            self.note.set_visible(False)
        self.set_size_request(int(self.column.width), -1)

    def apply_selection(self):
        n = self.store.get_n_items()
        wanted = Gtk.Bitset.new_empty()
        for i in range(n):
            if self.store.get_item(i).item.path in self.column.selection:
                wanted.add(i)
        self._syncing = True
        self.selection.set_selection(wanted, Gtk.Bitset.new_range(0, n))
        self._syncing = False

    def focus_list(self):
        self.list.grab_focus()

    # MARK: View → model

    def _bind(self, factory, list_item):
        row = list_item.get_child()
        row.obj = list_item.get_item()
        row.refresh()
        self.rows.add(row)

    def _unbind(self, factory, list_item):
        row = list_item.get_child()
        row.obj = None
        self.rows.discard(row)

    def _selection_changed(self, model, position, count):
        if self._syncing:
            return
        bits = self.selection.get_selection()
        paths = {self.store.get_item(i).item.path for i in range(self.store.get_n_items()) if bits.contains(i)}
        self.app.set_active(self.pane.side)
        if paths != self.column.selection:
            self.pane.select_in_column(self.column, paths)

    def _activate(self, view, position):
        # Folders are already open in the next column; double-click opens files.
        obj = self.store.get_item(position)
        if obj and not obj.item.is_dir:
            self.app.open(obj.item, self.pane)

    def _clicked_empty(self, gesture, n, x, y):
        picked = self.list.pick(x, y, Gtk.PickFlags.DEFAULT)
        while picked is not None and picked is not self.list:
            if isinstance(picked, ColumnRow) or picked.get_css_name() == "row":
                return
            picked = picked.get_parent()
        # Click on empty space: deselect, keep this column active.
        self.pane.clear_selection(self.column)

    def _selected(self):
        return [i for i in self.pane.visible(self.column.items) if i.path in self.column.selection]

    def _key(self, controller, keyval, keycode, state):
        if self.pane.renaming_path is not None:
            return False
        ctrl = state & Gdk.ModifierType.CONTROL_MASK
        if keyval == Gdk.KEY_Right:
            following = self.pane.move_right(self.column)
            if following:
                GLib.idle_add(lambda: self.browser.focus_column(following) and False)
            return True
        if keyval == Gdk.KEY_Left:
            previous = self.pane.move_left(self.column)
            if previous:
                GLib.idle_add(lambda: self.browser.focus_column(previous) and False)
            return True
        if keyval == Gdk.KEY_F2:
            selected = self._selected()
            if len(selected) == 1:
                self.pane.activate(self.column)
                self.pane.set(renaming_path=selected[0].path)
            return True
        if keyval in DELETE_KEYS:
            self.app.delete(self._selected(), self.pane)
            return True
        if keyval == Gdk.KEY_Down and ctrl:
            selected = self._selected()
            if selected:
                self.app.open(selected[0], self.pane)
            return True
        return False

    def context_menu_at(self, widget, x, y, obj):
        self.app.set_active(self.pane.side)
        if obj is None:
            self.browser.menu.popup(widget, x, y, [])
            return
        if obj.item.path not in self.column.selection:
            self.pane.select_in_column(self.column, {obj.item.path})
        self.browser.menu.popup(widget, x, y, self._selected())

    # MARK: Resizing

    def _drag_begin(self, gesture, x, y):
        gesture.set_state(Gtk.EventSequenceState.CLAIMED)
        self._start_width = self.column.width

    def _all(self, gesture):
        return bool(gesture.get_current_event_state() & Gdk.ModifierType.ALT_MASK)

    def _drag_update(self, gesture, dx, dy):
        width = max(WIDTH_RANGE[0], min(WIDTH_RANGE[1], self._start_width + dx))
        columns = self.pane.columns if self._all(gesture) else [self.column]
        for column in columns:
            column.width = width
            column.changed("width")

    def _drag_end(self, gesture, dx, dy):
        # Alt-drag also sets the width of columns opened later.
        if self._all(gesture):
            self.pane.column_width = self.column.width

    def _grip_pressed(self, gesture, n, x, y):
        if n != 2:
            return
        columns = self.pane.columns if self._all(gesture) else [self.column]
        for column in columns:
            column.width = self.browser.fitting_width(column)
            column.changed("width")


class PreviewColumn(Gtk.Box):
    """The selected file: a big icon or thumbnail, its details, Open and Download/Upload."""

    def __init__(self, app, pane, item):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=S(3))
        self.set_size_request(260, -1)
        self.set_valign(Gtk.Align.CENTER)
        self.set_margin_start(S(4))
        self.set_margin_end(S(4))
        local = pane.is_local
        self.picture = Gtk.Picture()
        self.picture.set_size_request(180, 180)
        self.picture.set_halign(Gtk.Align.CENTER)
        self.picture.set_can_shrink(True)
        icon = W.FileIcon(128)
        icon.show(item, local)
        self.icon = icon
        self.append(icon)
        self.append(self.picture)
        self.picture.set_visible(False)
        texts = W.vbox(spacing=S(1))
        name = W.label(item.name, css=("bz-title3", "bz-text"), xalign=0.5, ellipsize=Pango.EllipsizeMode.MIDDLE)
        name.set_max_width_chars(26)
        texts.append(name)
        texts.append(W.label(f"{item.kind_description} · {Format.size(item.size)}", css=("bz-callout", "bz-text2",
                                                                                        "bz-num"), xalign=0.5))
        self.append(texts)
        grid = Gtk.Grid(column_spacing=S(2), row_spacing=6)
        grid.set_halign(Gtk.Align.CENTER)
        grid.attach(W.label("Modified", css=("bz-callout", "bz-text2"), xalign=1.0), 0, 0, 1, 1)
        grid.attach(W.label(Format.date(item.modified), css=("bz-callout", "bz-text", "bz-num")), 1, 0, 1, 1)
        grid.attach(W.label("Where", css=("bz-callout", "bz-text2"), xalign=1.0), 0, 1, 1, 1)
        where = W.label(Path.parent(item.path), css=("bz-mono", "bz-text"), ellipsize=Pango.EllipsizeMode.MIDDLE)
        where.set_max_width_chars(24)
        grid.attach(where, 1, 1, 1, 1)
        self.append(grid)
        buttons = W.box(spacing=S(2))
        buttons.set_halign(Gtk.Align.CENTER)
        buttons.append(W.button("Open", on_click=lambda: app.open(item, pane)))
        if app.can_send_between_panes:
            buttons.append(W.button("Download" if pane.remote else "Upload", "primary",
                                    on_click=lambda: app.send_to_other_pane([item], pane)))
        self.append(buttons)
        if local:
            async def load():
                pixbuf = await in_thread(W.thumbnail, item.path, 360)
                if pixbuf is not None:
                    self.picture.set_paintable(Gdk.Texture.new_for_pixbuf(pixbuf))
                    self.picture.set_visible(True)
                    self.icon.set_visible(False)
            spawn(load())


class ColumnBrowser(Gtk.ScrolledWindow):
    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.NEVER)
        self.strip = W.box()
        self.strip.set_vexpand(True)
        self.set_child(self.strip)
        self.views = {}
        self.preview = None
        self.preview_item = None
        self.menu = FileContextMenu(self, app, pane)
        observe_until_destroyed(self, pane, self._changed)
        self.rebuild()

    def _changed(self, pane, names):
        if names & {"columns", "preview", "path", "source", "*", "items", "busy", "renaming_path", "selection"}:
            self.rebuild()

    def rebuild(self):
        wanted = [c.id for c in self.pane.columns]
        for column_id in list(self.views):
            if column_id not in wanted:
                view = self.views.pop(column_id)
                release_observers(view)
                self.strip.remove(view)
        previous = None
        added = False
        for column in self.pane.columns:
            view = self.views.get(column.id)
            if view is None:
                view = ColumnView(self, column)
                self.views[column.id] = view
                self.strip.insert_child_after(view, previous)
                added = True
            else:
                view.reload()
            previous = view
        if self.pane.preview_item != self.preview_item:
            if self.preview:
                self.strip.remove(self.preview)
                self.preview = None
            self.preview_item = self.pane.preview_item
            if self.preview_item:
                self.preview = PreviewColumn(self.app, self.pane, self.preview_item)
                self.strip.append(self.preview)
                added = True
        if added:
            GLib.idle_add(self._scroll_to_end)

    def _scroll_to_end(self):
        adjustment = self.get_hadjustment()
        adjustment.set_value(adjustment.get_upper() - adjustment.get_page_size())
        return False

    def focus_column(self, column):
        view = self.views.get(column.id)
        if view:
            view.focus_list()

    def focus_view(self):
        column = next((c for c in self.pane.columns if c.id == self.pane.active_column_id), None)
        if column:
            self.focus_column(column)

    def fitting_width(self, column):
        """Wide enough for the longest visible name."""
        layout = self.create_pango_layout("")
        longest = 0
        for item in self.pane.visible(column.items):
            layout.set_text(item.name, -1)
            longest = max(longest, layout.get_pixel_size()[0])
        parts = S(2) * 4 + SIZE["iconMd"] + S(2) * 2 + S(1) + S(3) + 13 + S(1) + S(2)
        return max(WIDTH_RANGE[0], min(WIDTH_RANGE[1], longest + parts))
