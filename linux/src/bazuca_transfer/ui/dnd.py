"""Drag and drop between panes, into folders, and with the file manager.

Each drag carries the app's own payload (which server, which items) so a drop inside the app knows what it got.
Files on this computer also go as a file list, so the file manager copies them. A server's files go as a file
list that is only made when the file manager asks for it at the drop: they are downloaded then, into the app's
cache, and the file manager copies them from there (the Mac app does the same with file promises).
"""
import json

from gi.repository import Gdk, Gio, GLib, Gtk

from ..aio import Future, spawn
from ..models import FileItem
from . import widgets

MIME = "application/x-bazuca-transfer-items"
URI_LIST = "text/uri-list"


def payload(server_id, items):
    data = {"serverID": server_id, "items": [{"name": i.name, "path": i.path, "isDirectory": i.is_dir,
                                              "size": i.size} for i in items]}
    return json.dumps(data).encode()


def parse_payload(data):
    content = json.loads(data.decode())
    items = [FileItem(name=i["name"], path=i["path"], is_dir=i["isDirectory"], size=i.get("size", 0))
             for i in content.get("items", [])]
    return content.get("serverID"), items


class RemoteFiles(Gdk.ContentProvider):
    """A server's items as a file list, downloaded only when a drop target asks for them.

    GTK asks with get_value(), which has to answer then and there: it keeps the app running (and the download
    going) until the files are here. GTK turns the list into text/uri-list for the file manager. (Writing
    text/uri-list from an async vfunc instead doesn't work from Python: the completion GTK passes in arrives broken.)"""

    def __init__(self, app, server_id, items):
        super().__init__()
        self.app, self.server_id, self.items = app, server_id, items
        self._files = None
        self._downloads = None  # GTK may ask again while the files are still coming: one download each

    def do_ref_formats(self):
        return Gdk.ContentFormats.new_for_gtype(Gdk.FileList)

    def do_get_value(self):
        if self._files is None:
            if self._downloads is None:
                self._downloads = [self.app.download_for_drop(item, self.server_id) for item in self.items]
            futures = self._downloads
            context = GLib.MainContext.default()
            while not all(f.done() for f in futures):
                context.iteration(True)
            try:
                paths = [f.result() for f in futures]
            except Exception as error:  # noqa: BLE001 - failed or stopped: the drop gets nothing
                self._downloads = None
                raise GLib.Error.new_literal(Gio.io_error_quark(), str(error), Gio.IOErrorEnum.FAILED) from None
            self._files = Gdk.FileList.new_from_list([Gio.File.new_for_path(p) for p in paths])
        return True, self._files


def content_for(app, pane, items):
    """What a drag of `items` from `pane` carries."""
    server_id = pane.remote.config.id if pane.remote else None
    providers = [Gdk.ContentProvider.new_for_bytes(MIME, GLib.Bytes.new(payload(server_id, items)))]
    if server_id is None:
        files = Gdk.FileList.new_from_list([Gio.File.new_for_path(i.path) for i in items])
        providers.append(Gdk.ContentProvider.new_for_value(files))
    else:
        providers.append(RemoteFiles(app, server_id, items))
    return Gdk.ContentProvider.new_union(providers)


def drag_source(widget, app, pane, get_items):
    """Starts dragging get_items() (the selection, or this row's item) from `widget`."""
    source = Gtk.DragSource()
    source.set_actions(Gdk.DragAction.COPY)

    def prepare(src, x, y):
        items = get_items()
        if not items:
            return None
        src._items = items
        return content_for(app, pane, items)

    def begin(src, drag):
        items = getattr(src, "_items", [])
        if items:
            gicon = widgets.file_gicon(items[0], pane.is_local)
            theme = Gtk.IconTheme.get_for_display(widget.get_display())
            paintable = theme.lookup_by_gicon(gicon, 32, widget.get_scale_factor(), Gtk.TextDirection.NONE, 0)
            src.set_icon(paintable, 16, 16)

    source.connect("prepare", prepare)
    source.connect("drag-begin", begin)
    widget.add_controller(source)
    return source


def _read_all(stream):
    """All the bytes of an input stream, read without blocking the main loop."""
    future, chunks = Future(), []

    def got(s, result):
        try:
            data = s.read_bytes_finish(result)
        except GLib.Error as error:
            future.set_exception(RuntimeError(error.message))
            return
        if data.get_size() == 0:
            future.set_result(b"".join(chunks))
        else:
            chunks.append(data.get_data())
            s.read_bytes_async(65536, GLib.PRIORITY_DEFAULT, None, got)
    stream.read_bytes_async(65536, GLib.PRIORITY_DEFAULT, None, got)
    return future


def read_drop(drop):
    """Future of ("local"|"remote"|"files", server_id, items or paths)."""
    future = Future()
    formats = drop.get_formats()
    if formats.contain_mime_type(MIME):
        def got_stream(d, result):
            try:
                stream, _ = d.read_finish(result)
            except GLib.Error as error:
                future.set_exception(RuntimeError(error.message))
                return

            async def parse():
                try:
                    server_id, items = parse_payload(await _read_all(stream))
                    future.set_result(("remote" if server_id else "local", server_id, items))
                except Exception as error:  # noqa: BLE001
                    future.set_exception(error)
            spawn(parse())
        drop.read_async([MIME], GLib.PRIORITY_DEFAULT, None, got_stream)
    else:
        def got_files(d, result):
            try:
                value = d.read_value_finish(result)
                files = value.get_files() if hasattr(value, "get_files") else list(value)
                paths = [f.get_path() for f in files if f.get_path()]
                future.set_result(("files", None, paths))
            except (GLib.Error, TypeError) as error:
                future.set_exception(RuntimeError(str(error)))
        drop.read_value_async(Gdk.FileList, GLib.PRIORITY_DEFAULT, None, got_files)
    return future


def perform(content, pane, directory, app):
    """Applies a drop onto `directory` of `pane`."""
    kind, server_id, things = content
    if kind == "files":
        if pane.remote:
            app.upload(things, pane, directory)
        elif pane.is_local:
            app.copy_local(things, directory, pane)
    elif kind == "local":
        if pane.remote:
            app.upload([i.path for i in things], pane, directory)
        elif pane.is_local:
            app.move(things, directory, pane)
    else:
        if pane.remote and pane.remote.config.id == server_id:
            app.move(things, directory, pane)
        elif pane.is_local:
            session = app.session_for(server_id)
            if session:
                app.download_asking(things, session, directory)


def drop_target(widget, app, pane, directory, on_hover=None):
    """Makes `widget` accept drops into directory() (a function, so recycled rows can change folder).
    on_hover(bool) shows and hides the highlight."""
    target = Gtk.DropTargetAsync.new(Gdk.ContentFormats.new([MIME, URI_LIST]), Gdk.DragAction.COPY)

    def accept(t, drop):
        return pane.source is not None and directory() is not None

    def enter(t, drop, x, y):
        if on_hover:
            on_hover(True)
        return Gdk.DragAction.COPY

    def leave(t, drop):
        if on_hover:
            on_hover(False)

    def dropped(t, drop, x, y):
        if on_hover:
            on_hover(False)
        folder = directory()
        if pane.source is None or folder is None:
            return False

        async def go():
            try:
                content = await read_drop(drop)
            except Exception:  # noqa: BLE001
                drop.finish(0)
                return
            drop.finish(Gdk.DragAction.COPY)
            perform(content, pane, folder, app)
        spawn(go())
        return True

    target.connect("accept", accept)
    target.connect("drag-enter", enter)
    target.connect("drag-motion", lambda t, d, x, y: Gdk.DragAction.COPY)
    target.connect("drag-leave", leave)
    target.connect("drop", dropped)
    widget.add_controller(target)
    return target
