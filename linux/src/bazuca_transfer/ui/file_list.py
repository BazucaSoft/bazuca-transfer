"""List view with inline folder expansion (disclosure triangles)."""
from gi.repository import Gdk, Gio, GObject, Gtk, Pango

from ..aio import observe_until_destroyed
from ..models import Format
from . import dnd
from . import widgets as W
from .context_menu import DELETE_KEYS, FileContextMenu, right_click
from .rename import RenameEntry

S = W.S
SIZE = W.SIZE


class RowObject(GObject.Object):
    def __init__(self, row):
        super().__init__()
        self.item = row.item
        self.depth = row.depth


def diff_splice(store, objects, key):
    """Updates a Gio.ListStore to `objects` by replacing only the part that changed, so the list keeps its scroll
    position and the selection widgets don't all rebuild."""
    old = [key(store.get_item(i)) for i in range(store.get_n_items())]
    new = [key(o) for o in objects]
    if old == new:
        return False
    start = 0
    while start < len(old) and start < len(new) and old[start] == new[start]:
        start += 1
    end_old, end_new = len(old), len(new)
    while end_old > start and end_new > start and old[end_old - 1] == new[end_new - 1]:
        end_old -= 1
        end_new -= 1
    store.splice(start, end_old - start, objects[start:end_new])
    return True


class Cell(Gtk.Box):
    """Base of the list's cells: knows its row, handles drags, drops and the right click."""

    def __init__(self, view):
        super().__init__(spacing=6)
        self.view = view
        self.obj = None
        pane, app = view.pane, view.app
        dnd.drag_source(self, app, pane, self._drag_items)
        dnd.drop_target(self, app, pane, lambda: self.obj.item.path if self.obj and self.obj.item.is_dir else None,
                        on_hover=self._hover)
        right_click(self, lambda x, y: view.context_menu_at(self, x, y, self.obj))

    def _drag_items(self):
        if not self.obj:
            return []
        pane = self.view.pane
        return pane.selected_items if self.obj.item.path in pane.selection else [self.obj.item]

    def _hover(self, on):
        name_cell = self if isinstance(self, NameCell) else None
        if name_cell:
            (self.add_css_class if on else self.remove_css_class)("bz-drop-row")

    def bind(self, obj):
        self.obj = obj
        self.refresh()

    def refresh(self):
        pass


class NameCell(Cell):
    def __init__(self, view):
        super().__init__(view)
        self.indent = W.box()
        self.append(self.indent)
        self.disclosure = Gtk.Button()
        self.disclosure.add_css_class("bz-disclosure")
        self.chevron = W.Icon("chevron-right", SIZE["iconSm"])
        self.disclosure.set_child(self.chevron)
        self.disclosure.connect("clicked", lambda *_: self.obj and view.pane.toggle_expanded(self.obj.item))
        self.disclosure.set_focus_on_click(False)
        self.append(self.disclosure)
        self.icon = W.FileIcon(SIZE["iconMd"])
        self.append(self.icon)
        self.name = W.label("", ellipsize=Pango.EllipsizeMode.MIDDLE)
        self.name.set_hexpand(True)
        self.append(self.name)
        self.spinner = Gtk.Spinner()
        self.append(self.spinner)
        self.editor = None

    def refresh(self):
        item, pane = self.obj.item, self.view.pane
        self.indent.set_size_request(self.obj.depth * S(4), -1)
        self.disclosure.set_opacity(1 if item.is_dir else 0)
        self.disclosure.set_can_target(item.is_dir)
        expanded = item.path in pane.expanded
        self.chevron.set_icon("chevron-down" if expanded else "chevron-right")
        self.icon.show(item, pane.is_local)
        self.name.set_label(item.name)
        for c in ("bz-text", "bz-text2"):
            self.name.remove_css_class(c)
        self.name.add_css_class("bz-text2" if item.is_hidden else "bz-text")
        busy = item.path in pane.busy_paths
        self.spinner.set_visible(busy)
        self.spinner.set_spinning(busy)
        self.set_opacity(0.45 if busy else 1)
        renaming = pane.renaming_path == item.path
        if renaming and self.editor is None:
            self.editor = RenameEntry(item.name, item.is_dir, self._commit(item), self._cancel, self.view.view)
            self.insert_child_after(self.editor, self.name)
            self.name.set_visible(False)
        elif not renaming and self.editor is not None:
            self.remove(self.editor)
            self.editor = None
            self.name.set_visible(True)

    def _commit(self, item):
        def commit(text):
            self.view.pane.set(renaming_path=None)
            self.view.app.rename(item, text, self.view.pane)
        return commit

    def _cancel(self):
        self.view.pane.set(renaming_path=None)


class SizeCell(Cell):
    def __init__(self, view):
        super().__init__(view)
        self.text = W.label("", css=("bz-num",), xalign=1.0)
        self.text.set_hexpand(True)
        self.append(self.text)

    def refresh(self):
        item = self.obj.item
        self.text.set_label("•" if item.is_dir else Format.size(item.size))
        for c in ("bz-text2", "bz-text3"):
            self.text.remove_css_class(c)
        self.text.add_css_class("bz-text3" if item.is_dir else "bz-text2")
        self.set_opacity(0.45 if item.path in self.view.pane.busy_paths else 1)


class DateCell(Cell):
    def __init__(self, view):
        super().__init__(view)
        self.text = W.label("", css=("bz-num", "bz-text2"))
        self.append(self.text)

    def refresh(self):
        self.text.set_label(Format.date(self.obj.item.modified))
        self.set_opacity(0.45 if self.obj.item.path in self.view.pane.busy_paths else 1)


class FileListView(Gtk.Overlay):
    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.store = Gio.ListStore(item_type=RowObject)
        self.selection = Gtk.MultiSelection(model=self.store)
        self.view = Gtk.ColumnView(model=self.selection)
        self.view.add_css_class("bz-files")
        self.view.set_reorderable(False)
        self.cells = set()
        self._syncing = False
        self.menu = FileContextMenu(self, app, pane)

        self.columns = {}
        for key, title, cell_class, width in (("name", "Name", NameCell, None), ("size", "Size", SizeCell, 76),
                                              ("date", "Date", DateCell, 150)):
            factory = Gtk.SignalListItemFactory()
            factory.connect("setup", lambda f, li, c=cell_class: li.set_child(c(self)))
            factory.connect("bind", self._bind)
            factory.connect("unbind", self._unbind)
            column = Gtk.ColumnViewColumn(title=title, factory=factory)
            column.set_sorter(Gtk.CustomSorter.new(lambda a, b, _: 0, None))
            column.set_resizable(True)
            if width:
                column.set_fixed_width(width)
            else:
                column.set_expand(True)
            self.view.append_column(column)
            self.columns[key] = column
        self.view.sort_by_column(self.columns[pane.sort_key], Gtk.SortType.ASCENDING if pane.sort_ascending
                                 else Gtk.SortType.DESCENDING)
        self.view.get_sorter().connect("changed", self._sort_changed)
        self.selection.connect("selection-changed", self._selection_changed)
        self.view.connect("activate", self._activate)

        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key)
        self.view.add_controller(keys)
        right_click(self.view, lambda x, y: self.context_menu_at(self.view, x, y, None))

        scroller = Gtk.ScrolledWindow()
        scroller.set_child(self.view)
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
        self.reload_rows()

    # MARK: Model → view

    def _changed(self, pane, names):
        if names & {"items", "source", "path", "*", "loading", "error"}:
            self.reload_rows()
        elif names & {"busy", "renaming_path"}:
            self.refresh_cells()
        if names & {"selection", "items", "*"}:
            self.apply_selection()
        if "renaming_path" in names or "busy" in names:
            self.refresh_cells()

    def reload_rows(self):
        rows = self.pane.outline_rows()
        if diff_splice(self.store, [RowObject(r) for r in rows], lambda o: (o.item, o.depth)):
            self.apply_selection()
        self.refresh_cells()
        loading = self.pane.is_loading and not self.pane.items
        self.spinner.set_visible(loading)
        self.spinner.set_spinning(loading)
        empty = not self.pane.is_loading and not rows and self.pane.error is None and self.pane.source is not None
        self.placeholder.set_visible(empty)
        self.placeholder.set_label("Empty Folder" if not self.pane.filter else "No Matches")

    def refresh_cells(self):
        for cell in list(self.cells):
            if cell.obj is not None:
                cell.refresh()

    def apply_selection(self):
        n = self.store.get_n_items()
        wanted = Gtk.Bitset.new_empty()
        first = None
        for i in range(n):
            if self.store.get_item(i).item.path in self.pane.selection:
                wanted.add(i)
                first = i if first is None else first
        current = self.selection.get_selection()
        if current.equals(wanted) if hasattr(current, "equals") else False:
            return
        self._syncing = True
        self.selection.set_selection(wanted, Gtk.Bitset.new_range(0, n))
        self._syncing = False
        if first is not None and self.pane.renaming_path and hasattr(self.view, "scroll_to"):
            self.view.scroll_to(first, None, Gtk.ListScrollFlags.NONE, None)

    # MARK: View → model

    def _bind(self, factory, list_item):
        cell = list_item.get_child()
        cell.bind(list_item.get_item())
        self.cells.add(cell)

    def _unbind(self, factory, list_item):
        cell = list_item.get_child()
        cell.obj = None
        self.cells.discard(cell)

    def _selection_changed(self, model, position, count):
        if self._syncing:
            return
        bits = self.selection.get_selection()
        paths = set()
        for i in range(self.store.get_n_items()):
            if bits.contains(i):
                paths.add(self.store.get_item(i).item.path)
        self.app.set_active(self.pane.side)
        if paths != self.pane.selection:
            self.pane.select(paths)

    def _sort_changed(self, sorter, change):
        column = sorter.get_primary_sort_column() if hasattr(sorter, "get_primary_sort_column") else None
        if column is None:
            return
        key = next(k for k, c in self.columns.items() if c is column)
        ascending = sorter.get_primary_sort_order() == Gtk.SortType.ASCENDING
        self.pane.sort_key, self.pane.sort_ascending = key, ascending
        self.pane.changed("items")

    def _activate(self, view, position):
        obj = self.store.get_item(position)
        if obj:
            self.app.open(obj.item, self.pane)

    def _key(self, controller, keyval, keycode, state):
        # While a name is being edited, keys belong to the text field.
        if self.pane.renaming_path is not None:
            return False
        ctrl = state & Gdk.ModifierType.CONTROL_MASK
        selected = self.pane.selected_items
        if keyval == Gdk.KEY_F2:
            self.app.begin_rename(self.pane)
            return True
        if keyval in DELETE_KEYS:
            self.app.delete(selected, self.pane)
            return True
        if keyval == Gdk.KEY_Down and ctrl and selected:
            self.app.open(selected[0], self.pane)
            return True
        if keyval == Gdk.KEY_Right and not ctrl:
            for item in selected:
                if item.is_dir and item.path not in self.pane.expanded:
                    self.pane.toggle_expanded(item)
            return True
        if keyval == Gdk.KEY_Left and not ctrl:
            for item in selected:
                if item.path in self.pane.expanded:
                    self.pane.toggle_expanded(item)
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
        self.view.grab_focus()
