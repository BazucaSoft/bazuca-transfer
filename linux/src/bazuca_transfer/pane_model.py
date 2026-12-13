"""One pane: what it shows (this computer, the servers, or a server), where, and how."""
import re
import uuid

from .aio import Observable, spawn
from .models import Format, Path
from .settings import defaults, settings

LIST, COLUMNS, ICONS = "list", "columns", "icons"
VIEW_MODES = [LIST, COLUMNS, ICONS]
VIEW_TITLES = {LIST: "List", COLUMNS: "Columns", ICONS: "Icons"}
VIEW_ICONS = {LIST: "list", COLUMNS: "columns-3", ICONS: "layout-grid"}

SERVERS, QUICK_CONNECT = "servers", "quickConnect"


def natural_key(name):
    """Finder-like order: case-insensitive, numbers by value ("file 2" before "file 10")."""
    return [int(part) if part.isdigit() else part for part in re.split(r"(\d+)", name.casefold())]


class Row:
    """A row in the list view: an item plus its outline depth."""
    __slots__ = ("item", "depth")

    def __init__(self, item, depth=0):
        self.item, self.depth = item, depth


class Column(Observable):
    def __init__(self, path, selection=(), width=230):
        super().__init__()
        self.id = str(uuid.uuid4())
        self.path = path  # changes only when this folder (or one above it) is renamed
        self.items = []
        self.selection = set(selection)
        self.anchor = None  # last plainly clicked row, for shift-click ranges
        self.is_loading = False
        self.error = None
        self.width = width


class ConnectAttempt(Observable):
    """A connection being opened in a pane, shown as an overlay until it succeeds, fails or is cancelled."""
    CREDENTIALS, CONNECTING = "credentials", "connecting"

    def __init__(self, server):
        super().__init__()
        import time
        self.id = str(uuid.uuid4())
        self.server = server
        self.started = time.monotonic()
        self.phase = self.CREDENTIALS

    def set_phase(self, phase):
        self.phase = phase
        self.changed("phase")


class PaneModel(Observable):
    def __init__(self, side):
        super().__init__()
        self.side = side
        self.source = None  # None shows the servers
        fallback = defaults.get("defaultViewMode", LIST)
        mode = defaults.get(f"viewMode.{side}", fallback)
        self._view_mode = mode if mode in VIEW_MODES else LIST
        self.path = "/"
        self.items = []
        self.selection = set()
        self.columns = []
        self.active_column_id = None
        self.preview_item = None
        self.is_loading = False
        self.error = None
        self.filter = ""
        self.sort_key, self.sort_ascending = "name", True
        self.browser_tab = SERVERS
        self.server_query = ""
        self.expanded = set()
        self.children = {}
        self.back, self.forward = [], []
        self.connecting = None
        self.renaming_path = None  # item whose name is being edited inline
        self.busy_paths = set()  # items with an operation in flight, drawn dimmed
        saved = defaults.get("columnWidth", 0)
        self._column_width = saved if isinstance(saved, (int, float)) and saved > 0 else 230
        self._load_token = None
        settings.observe(lambda *_: self.changed("items"))

    # MARK: Properties that notify

    @property
    def view_mode(self):
        return self._view_mode

    @view_mode.setter
    def view_mode(self, mode):
        if mode == self._view_mode:
            return
        self._view_mode = mode
        defaults.set(f"viewMode.{self.side}", mode)
        self.changed("view_mode")
        self.navigate(self.path, record=False)

    @property
    def column_width(self):
        return self._column_width

    @column_width.setter
    def column_width(self, value):
        self._column_width = value
        defaults.set("columnWidth", value)

    @property
    def show_hidden(self):
        return settings.show_hidden

    @show_hidden.setter
    def show_hidden(self, value):
        settings.show_hidden = value

    def set(self, **values):
        """Sets plain attributes and notifies about them."""
        for name, value in values.items():
            setattr(self, name, value)
        self.changed(*values)

    @property
    def remote(self):
        from .sources import RemoteSession
        return self.source if isinstance(self.source, RemoteSession) else None

    @property
    def is_local(self):
        from .sources import LocalSource
        return isinstance(self.source, LocalSource)

    @property
    def is_servers(self):
        return self.source is None

    def set_source(self, source, path=None):
        self.source = source
        self.back, self.forward = [], []
        self.items, self.columns, self.selection, self.preview_item, self.error = [], [], set(), None, None
        self.expanded, self.children, self.renaming_path, self.busy_paths = set(), {}, None, set()
        self.changed("source", "items", "columns", "selection")
        if source:
            self.navigate(path or source.home_path, record=False)

    # MARK: Derived

    def visible(self, items):
        rows = list(items)
        if not self.show_hidden:
            rows = [i for i in rows if not i.is_hidden]
        if self.filter:
            needle = self.filter.casefold()
            rows = [i for i in rows if needle in i.name.casefold()]
        if self.sort_key == "size":
            rows.sort(key=lambda i: -1 if i.is_dir else i.size, reverse=not self.sort_ascending)
        elif self.sort_key == "date":
            rows.sort(key=lambda i: i.modified or 0, reverse=not self.sort_ascending)
        else:
            rows.sort(key=lambda i: natural_key(i.name), reverse=not self.sort_ascending)
        # Folders first, like Transmit.
        return [i for i in rows if i.is_dir] + [i for i in rows if not i.is_dir]

    @property
    def visible_items(self):
        return self.visible(self.items)

    def outline_rows(self):
        """Flattened outline for the list view."""
        rows = []

        def add(items, depth):
            for item in self.visible(items):
                rows.append(Row(item, depth))
                if item.is_dir and item.path in self.expanded and item.path in self.children:
                    add(self.children[item.path], depth + 1)
        add(self.items, 0)
        return rows

    def toggle_expanded(self, item):
        if not item.is_dir:
            return
        if item.path in self.expanded:
            self.expanded = {p for p in self.expanded if p != item.path and not p.startswith(item.path + "/")}
        else:
            self.expanded.add(item.path)
            self._load_children(item.path, force=False)
        self.changed("items")

    def _load_children(self, directory, force):
        if not self.source:
            return
        source = self.source
        cached = source.cached(directory)
        if cached is not None:
            self.children[directory] = cached

        async def load():
            try:
                fresh = await source.list(directory, force=force)
            except Exception:  # noqa: BLE001
                return
            if source is self.source:
                self.children[directory] = fresh
                self.changed("items")
        spawn(load())

    def _list_pool(self):
        pool = list(self.items)
        for kids in self.children.values():
            pool.extend(kids)
        return pool

    @property
    def selected_items(self):
        """Items the user is acting on in the current view mode."""
        if self.view_mode != COLUMNS:
            seen, result = set(), []
            for item in self._list_pool():
                if item.path in self.selection and item.path not in seen:
                    seen.add(item.path)
                    result.append(item)
            return result
        column = next((c for c in self.columns if c.id == self.active_column_id), None)
        if column is None:
            column = next((c for c in reversed(self.columns) if c.selection), None)
        if column is None:
            return []
        return [i for i in column.items if i.path in column.selection]

    def listing(self, directory):
        """What the pane currently knows to be inside `directory`."""
        if self.view_mode == COLUMNS:
            column = next((c for c in reversed(self.columns) if c.path == directory), None)
            return column.items if column else []
        return self.items if directory == self.path else self.children.get(directory, [])

    def items_for(self, paths):
        pool = [i for c in self.columns for i in c.items] if self.view_mode == COLUMNS else self._list_pool()
        seen, result = set(), []
        for item in pool:
            if item.path in paths and item.path not in seen:
                seen.add(item.path)
                result.append(item)
        return result

    @property
    def status_text(self):
        if self.view_mode == COLUMNS:
            count = len(self.visible(self.columns[-1].items)) if self.columns else 0
        else:
            count = len(self.visible_items)
        selected = self.selected_items
        text = "1 item" if count == 1 else f"{count} items"
        if selected:
            size = sum(i.size for i in selected if not i.is_dir)
            text += f", {len(selected)} selected"
            if size > 0:
                text += f" ({Format.size(size)})"
        return text

    def select(self, paths):
        self.selection = set(paths)
        self.changed("selection")

    # MARK: Navigation

    def navigate(self, new_path, record=True):
        if not self.source:
            return
        target = Path.normalize(new_path)
        if record and target != self.path:
            self.back.append(self.path)
            self.forward = []
        self.path = target
        self.selection = set()
        self.preview_item = None
        self.renaming_path = None
        self.error = None
        self.expanded, self.children = set(), {}
        self.changed("path", "selection", "items", "error")
        if self.view_mode == COLUMNS:
            self._rebuild_columns()
        else:
            self._load_list(force=False)

    def go_back(self):
        if self.back:
            self.forward.append(self.path)
            self.navigate(self.back.pop(), record=False)

    def go_forward(self):
        if self.forward:
            self.back.append(self.path)
            self.navigate(self.forward.pop(), record=False)

    def go_up(self):
        if self.path == "/":
            return
        child = self.path
        self.navigate(Path.parent(self.path))
        if self.view_mode != COLUMNS:
            self.select([child])

    def open(self, item):
        if not item.is_dir:
            return False
        self.navigate(item.path)
        return True

    def reload(self):
        if not self.source:
            return
        if self.view_mode == COLUMNS:
            for column in self.columns:
                self.source.invalidate(column.path)
                self._load_column(column, force=True)
        else:
            self.source.invalidate(self.path)
            self._load_list(force=True)
            for directory in list(self.expanded):
                self.source.invalidate(directory)
                self._load_children(directory, force=True)

    def refresh(self, directory):
        """Refreshes any visible listing of `directory` (after uploads, deletes, …)."""
        if not self.source:
            return
        self.source.invalidate(directory)
        if self.view_mode != COLUMNS and directory == self.path:
            self._load_list(force=True)
        if self.view_mode == LIST and directory in self.expanded:
            self._load_children(directory, force=True)
        for column in self.columns:
            if column.path == directory:
                self._load_column(column, force=True)

    def _load_list(self, force):
        source = self.source
        token = object()
        self._load_token = token
        target = self.path
        cached = source.cached(target)
        # A refresh (force) keeps showing the current items until the new listing arrives.
        if cached is not None:
            self.items = cached
        else:
            if not force:
                self.items = []
            self.is_loading = True
        self.changed("items", "loading")

        async def load():
            try:
                fresh = await source.list(target, force=force)
                if self._load_token is not token:
                    return
                self.items = fresh
                paths = {i.path for i in fresh}
                self.selection = {p for p in self.selection if p in paths}
                self.changed("items", "selection")
            except Exception as error:  # noqa: BLE001
                if self._load_token is not token:
                    return
                self.error = str(error)
                self.changed("error")
            if self._load_token is token:
                self.is_loading = False
                self.changed("loading")
        spawn(load())

    # MARK: Columns

    def _column_root(self, target):
        if self.source and not self.source.is_remote and target.startswith(self.source.home_path):
            return self.source.home_path
        return "/"

    def _rebuild_columns(self):
        root = self._column_root(self.path)
        chain = [d for d in Path.chain(self.path) if len(d) >= len(root)]
        self.columns = []
        for index, directory in enumerate(chain):
            following = chain[index + 1] if index + 1 < len(chain) else None
            self.columns.append(Column(directory, [following] if following else [], self.column_width))
        self.active_column_id = self.columns[-1].id if self.columns else None
        self.changed("columns")
        for column in self.columns:
            self._load_column(column, force=False)

    def _load_column(self, column, force):
        source = self.source
        cached = source.cached(column.path)
        if cached is not None:
            column.items = cached
        else:
            column.is_loading = True
        column.changed("items")
        self.changed("loading")

        async def load():
            try:
                fresh = await source.list(column.path, force=force)
                column.items = fresh
                column.error = None
                self._drop_missing_selection(column)
            except Exception as error:  # noqa: BLE001
                column.error = str(error)
            column.is_loading = False
            column.changed("items")
            self.changed("loading", "selection")
        spawn(load())

    def column_selection_changed(self, column):
        if column not in self.columns:
            return
        index = self.columns.index(column)
        self.active_column_id = column.id
        if index + 1 < len(self.columns):
            del self.columns[index + 1:]
        self.preview_item = None
        self.path = column.path
        selected = [i for i in column.items if i.path in column.selection]
        if len(selected) == 1:
            item = selected[0]
            if item.is_dir:
                following = Column(item.path, width=self.column_width)
                self.columns.append(following)
                self.path = item.path
                self._load_column(following, force=False)
            else:
                self.preview_item = item
        column.changed("selection")
        self.changed("columns", "path", "selection", "preview")

    def _drop_missing_selection(self, column):
        """After a delete (here or elsewhere): forget selected items that are gone, so a deleted folder's column
        doesn't stay open."""
        existing = {i.path for i in column.items}
        if column.selection <= existing:
            return
        column.selection &= existing
        if column.anchor and column.anchor not in existing:
            column.anchor = None
        if column in self.columns:
            self.column_selection_changed(column)

    def renamed(self, old, new):
        """Shows a rename right away, before the server confirms it, so nothing blinks: the item, its open column,
        the selection and the path all move to the new name. Renaming back (new → old) undoes it."""
        def move(p):
            moved = Path.replacing_prefix(old, new, p)
            return moved if moved is not None else p

        def move_items(items):
            return [i.renamed(old, new) for i in items]

        self.items = move_items(self.items)
        self.children = {move(k): move_items(v) for k, v in self.children.items()}
        self.expanded = {move(p) for p in self.expanded}
        self.selection = {move(p) for p in self.selection}
        self.busy_paths = {move(p) for p in self.busy_paths}
        if self.renaming_path:
            self.renaming_path = move(self.renaming_path)
        for column in self.columns:
            column.path = move(column.path)
            column.items = move_items(column.items)
            column.selection = {move(p) for p in column.selection}
            column.anchor = move(column.anchor) if column.anchor else None
            column.changed("items")
        if self.preview_item:
            self.preview_item = self.preview_item.renamed(old, new)
        self.path = move(self.path)
        self.back = [move(p) for p in self.back]
        self.forward = [move(p) for p in self.forward]
        self.changed("items", "selection", "path", "columns", "busy", "renaming_path")

    def activate(self, column):
        self.active_column_id = column.id
        self.changed("selection")

    def select_in_column(self, column, paths):
        """The column's list changed its selection (click, shift/ctrl-click, arrows)."""
        column.selection = set(paths)
        self.column_selection_changed(column)

    def move_right(self, column):
        """Keyboard: move focus into the selected folder's column."""
        if column not in self.columns:
            return None
        index = self.columns.index(column)
        if index + 1 >= len(self.columns):
            return None
        following = self.columns[index + 1]
        if not following.selection:
            first = next(iter(self.visible(following.items)), None)
            if first:
                following.selection = {first.path}
                self.column_selection_changed(following)
        self.active_column_id = following.id
        self.changed("selection")
        return following

    def move_left(self, column):
        if column not in self.columns:
            return None
        index = self.columns.index(column)
        if index == 0:
            return None
        previous = self.columns[index - 1]
        self.column_selection_changed(previous)
        return previous

    def clear_selection(self, column):
        if not column.selection:
            self.activate(column)
            return
        column.selection = set()
        self.column_selection_changed(column)
