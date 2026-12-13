"""One browser window: two panes, its questions and messages, and everything the panes do."""
import os
import shutil
import uuid

from gi.repository import Gio, GLib

from . import desktop, resources
from .aio import Future, Observable, in_thread, sleep, spawn
from .models import Path, Protocol
from .net import AuthenticationError, ConnectionLog, UnknownHost
from .net.sftp import KnownHosts
from .pane_model import COLUMNS, QUICK_CONNECT, ConnectAttempt, PaneModel
from .settings import defaults
from .sources import LocalSource, RemoteSession
from .store import Keyring, ServerStore
from .transfers import TransferManager, TransferTask, download_job, upload_job

LEFT, RIGHT = "left", "right"
LAYOUT_LEFT, LAYOUT_BOTH, LAYOUT_RIGHT = "left", "both", "right"
LAYOUTS = [LAYOUT_LEFT, LAYOUT_BOTH, LAYOUT_RIGHT]
LAYOUT_TITLES = {LAYOUT_LEFT: "Left Pane Only", LAYOUT_BOTH: "Both Panes", LAYOUT_RIGHT: "Right Pane Only"}
LAYOUT_ICONS = {LAYOUT_LEFT: "panel-left", LAYOUT_BOTH: "columns-2", LAYOUT_RIGHT: "panel-right"}

_store = None


def server_store():
    global _store
    if _store is None:
        _store = ServerStore()
    return _store


class AppDialog:
    """A question or message drawn inside the window (instead of a separate alert window)."""

    def __init__(self, icon, title, message="", detail=None, names=(), confirm="OK", cancel="Cancel",
                 alternate=None, checkbox=None, destructive=False):
        self.id = str(uuid.uuid4())
        self.icon, self.title, self.message, self.detail = icon, title, message, detail
        self.names = list(names)  # listed in a box (e.g. the items that would be replaced)
        self.confirm, self.cancel, self.alternate = confirm, cancel, alternate  # cancel None: a message
        self.checkbox = checkbox  # e.g. "Do the same for the other 3"
        self.destructive = destructive
        self.future = Future()


CONFIRM, ALTERNATE, CANCEL = "confirm", "alternate", "cancel"


class DialogAnswer:
    def __init__(self, choice, checked=False):
        self.choice, self.checked = choice, checked


class FileOperation(Observable):
    """A file operation that isn't a transfer (delete, move, …)."""

    def __init__(self, verb, icon, names, done_text, announces=True):
        super().__init__()
        self.id = str(uuid.uuid4())
        self.verb, self.icon, self.names, self.done_text, self.announces = verb, icon, names, done_text, announces
        self.completed = 0
        self.finished = False

    @property
    def title(self):
        if len(self.names) == 1:
            return f"{self.verb} “{self.names[0]}”…"
        return f"{self.verb} {min(self.completed + 1, len(self.names))} of {len(self.names)} items…"

    @property
    def fraction(self):
        return self.completed / len(self.names) if len(self.names) > 1 else 0.0

    def step(self):
        self.completed += 1
        self.changed("completed")


class Toast:
    def __init__(self, icon, text):
        self.id = str(uuid.uuid4())
        self.icon, self.text = icon, text


class PasswordRequest:
    def __init__(self, server, side, hint=None):
        self.server, self.side, self.hint = server, side, hint


# What happens to an item that is replaced.
TRANSFER = "transfer"           # overwritten; a folder is merged (same names replaced, the rest kept)
TRASH = "trash"                 # on this computer: the old one goes to the Trash
REMOTE_DELETE = "remoteDelete"  # on the server: the old one is deleted


def clean_drops(older_than=24 * 3600):
    """Files dragged from a server to the file manager are downloaded into the cache first; the file manager has
    copied them long since."""
    import time
    drops = os.path.join(resources.cache_dir(), "drops")
    try:
        folders = os.listdir(drops)
    except OSError:
        return
    for name in folders:
        path = os.path.join(drops, name)
        try:
            if time.time() - os.path.getmtime(path) > older_than:
                shutil.rmtree(path, ignore_errors=True)
        except OSError:
            pass


def names_in(directory):
    try:
        return set(os.listdir(directory))
    except OSError:
        return set()


class AppModel(Observable):
    def __init__(self):
        super().__init__()
        self.store = server_store()
        self.transfers = TransferManager.shared
        self.local = LocalSource()
        self.left = PaneModel(LEFT)
        self.right = PaneModel(RIGHT)
        self.active_side = LEFT
        layout = defaults.get("paneLayout", LAYOUT_BOTH)
        self._layout = layout if layout in LAYOUTS else LAYOUT_BOTH
        self.show_activity = False
        self._show_inspector = bool(defaults.get("showInspector", False))
        self.dialogs = []
        self.password_request = None
        self.editing_server = None
        self.go_to_folder = None  # the side whose Go to Folder sheet is open
        self.operations = []
        self.toast = None
        self._finished_batch = []

        home = self.local.home_path
        start = {"home": home, "desktop": resources.xdg_folder(GLib.UserDirectory.DIRECTORY_DESKTOP, "Desktop"),
                 "downloads": resources.xdg_folder(GLib.UserDirectory.DIRECTORY_DOWNLOAD, "Downloads")
                 }.get(defaults.get("leftPaneStart", "last"))
        if start is None:
            last = defaults.get("lastLocalPath")
            start = last if last and os.path.isdir(last) else None
        self.left.set_source(self.local, start)
        right = defaults.get("rightPaneStart", "servers")
        if right == "local":
            self.right.set_source(self.local)
        elif right == QUICK_CONNECT:
            self.right.browser_tab = QUICK_CONNECT
        self._stop_listening = self.transfers.add_listener(self._transfer_finished)
        for pane in (self.left, self.right):
            pane.observe(self._pane_changed)

    def close(self):
        """The window closed: its connections go too."""
        self._stop_listening()
        self.remember_local_path()
        for pane in (self.left, self.right):
            if pane.remote:
                self.disconnect(pane)

    def _pane_changed(self, pane, names):
        if names & {"selection"} and pane.side != self.active_side and pane.selection:
            self.active_side = pane.side
            self.changed("active_side")
        self.changed("pane")

    # MARK: Properties

    @property
    def layout(self):
        return self._layout

    @layout.setter
    def layout(self, value):
        self._layout = value
        defaults.set("paneLayout", value)
        if value == LAYOUT_LEFT:
            self.active_side = LEFT
        if value == LAYOUT_RIGHT:
            self.active_side = RIGHT
        self.changed("layout", "active_side")

    @property
    def show_inspector(self):
        return self._show_inspector

    @show_inspector.setter
    def show_inspector(self, value):
        self._show_inspector = bool(value)
        defaults.set("showInspector", bool(value))
        self.changed("inspector")

    def set_active(self, side):
        if self.active_side != side:
            self.active_side = side
            self.changed("active_side")

    def set(self, **values):
        for name, value in values.items():
            setattr(self, name, value)
        self.changed(*values)

    @property
    def window_title(self):
        """Shown in the title bar, like Transmit."""
        pane = self.active_pane
        if pane.connecting:
            return f"Connecting to {pane.connecting.server.display_name}…"
        if pane.remote:
            return pane.remote.title
        if pane.is_servers:
            return "Servers" if pane.browser_tab != QUICK_CONNECT else "Quick Connect"
        return self.local.title if pane.path == "/" else Path.name(pane.path)

    def pane(self, side):
        return self.left if side == LEFT else self.right

    @property
    def active_pane(self):
        return self.pane(self.active_side)

    def other(self, pane):
        return self.right if pane.side == LEFT else self.left

    def new_server(self):
        from .models import ServerConfig
        self.set(editing_server=ServerConfig(color_index=len(self.store.servers)))

    # MARK: Connections

    def connect(self, server, pane, password=None):
        self.set_active(pane.side)
        attempt = ConnectAttempt(server)
        pane.set(connecting=attempt)
        self.changed("title")
        spawn(self._connect(server, pane, password, attempt))

    async def _connect(self, server, pane, password, attempt):
        def is_current():  # false once the attempt was cancelled or replaced by another one
            return pane.connecting is attempt

        pw = password
        if pw is None:
            pw = await in_thread(Keyring.password, server)
        if not is_current():
            return
        # SFTP can log in with SSH keys, so a missing password isn't fatal.
        if pw is None and server.proto == Protocol.SFTP:
            pw = ""
        if pw is None:
            pane.set(connecting=None)
            self.set(password_request=PasswordRequest(server, pane.side))
            return
        attempt.set_phase(ConnectAttempt.CONNECTING)
        session = RemoteSession(server, pw)
        try:
            await session.connect()
        except UnknownHost as error:
            session.close()
            if not is_current():
                return
            pane.set(connecting=None)
            if await self._confirm_host_key(error.info, server):
                KnownHosts.trust(error.info)
                self.connect(server, pane, pw)
            return
        except AuthenticationError:
            session.close()
            if not is_current():
                return
            pane.set(connecting=None)
            hint = "The server rejected the login. Check the user name and password." if pw else None
            self.set(password_request=PasswordRequest(server, pane.side, hint))
            return
        except Exception as error:  # noqa: BLE001
            session.close()
            if not is_current():
                return
            pane.set(connecting=None)
            log = resources.abbreviate(str(ConnectionLog(server.host).path))
            self.show_message(f"Couldn’t connect to {server.display_name}", f"{error}\n\nLog: {log}")
            return
        if not is_current():
            session.close()
            return
        if password:
            in_thread(Keyring.save, password, server)
        self.store.mark_used(server.id)
        pane.set(connecting=None)
        pane.set_source(session)
        self.changed("title", "pane")

    def cancel_connect(self, pane):
        """Stops waiting for a connection; a late result is ignored."""
        pane.set(connecting=None)
        self.changed("title")

    async def _confirm_host_key(self, info, server):
        """First connection to an SSH server: show its fingerprint, like `ssh` does."""
        return await self.ask(AppDialog(
            "key-round", f"Trust “{server.host}”?",
            f"This is the first time you connect to this server. Make sure its {info.type} key fingerprint "
            "matches the one your host gave you:", detail=info.fingerprint, confirm="Trust and Connect"))

    def quick_connect(self, server, password, save, pane):
        """Quick Connect: connect without saving, or save to Servers first."""
        if save:
            self.store.upsert(server)
            if password:
                in_thread(Keyring.save, password, server)
        self.connect(server, pane, password or None)

    def disconnect(self, pane):
        session = pane.remote
        if session:
            self.transfers.forget(session.config.id)
            if not any(p.remote is session for p in (self.left, self.right) if p is not pane):
                session.close()
        pane.set_source(None)
        self.changed("title", "pane")

    def show_local(self, pane):
        if pane.remote:
            self.disconnect(pane)
        pane.set_source(self.local)
        self.changed("title", "pane")

    def show_browser(self, pane, tab):
        if pane.remote:
            self.disconnect(pane)
        elif not pane.is_servers:
            pane.set_source(None)
        pane.set(browser_tab=tab)
        self.changed("title", "pane")

    # MARK: Transfers

    def upload(self, paths, pane, directory=None):
        """Asks first about names that are already in `directory` on the server."""
        session = pane.remote
        if not session:
            return
        target = directory or pane.path

        async def go():
            try:
                existing = {i.name for i in await session.list(target, force=True)}
            except Exception:  # noqa: BLE001
                existing = set()
            answer = await self.ask_replacing(paths, os.path.basename, os.path.isdir, existing, target, TRANSFER)
            if answer is None:
                return
            for path in answer[0]:
                task = TransferTask(os.path.basename(path), TransferTask.UPLOAD, session.config, target,
                                    upload_job(path, target))
                self.transfers.enqueue(task, session)
        spawn(go())

    def download_asking(self, items, session, local_dir):
        """A download the user asked for (a drop, Download): asks first about names already in `local_dir`."""
        async def go():
            answer = await self.ask_replacing(items, lambda i: i.name, lambda i: i.is_dir, names_in(local_dir),
                                              local_dir, TRANSFER)
            if answer is not None:
                self.download(answer[0], session, local_dir)
        spawn(go())

    def download(self, items, session, local_dir, on_success=None, on_finish=None):
        for item in items:
            task = TransferTask(item.name, TransferTask.DOWNLOAD, session.config, local_dir,
                                download_job(item, local_dir))
            task.on_success, task.on_finish = on_success, on_finish
            self.transfers.enqueue(task, session)

    def session_for(self, server_id):
        return next((p.remote for p in (self.left, self.right) if p.remote and p.remote.config.id == server_id), None)

    def download_for_drop(self, item, server_id):
        """A server's file or folder dropped on the file manager: downloaded into a new temporary folder (shown in
        Activity like any download). The Future fails if the download fails or is stopped."""
        future = Future()
        session = self.session_for(server_id)
        if session is None:
            future.set_exception(RuntimeError("Not connected to the server any more."))
            return future
        directory = os.path.join(resources.cache_dir(), "drops", str(uuid.uuid4()))
        os.makedirs(directory, exist_ok=True)

        def finished(state):
            if state == TransferTask.DONE:
                future.set_result(os.path.join(directory, item.name))
            else:
                future.set_exception(RuntimeError("The download didn’t finish."))
        self.download([item], session, directory, on_finish=finished)
        return future

    def send_to_other_pane(self, items, pane):
        target = self.other(pane)
        if pane.remote and target.is_local:
            self.download_asking(items, pane.remote, target.path)
        elif pane.is_local and target.remote:
            self.upload([i.path for i in items], target)

    @property
    def can_send_between_panes(self):
        return bool((self.left.remote and self.right.is_local) or (self.right.remote and self.left.is_local))

    def open_remote(self, item, session):
        directory = self.cache_directory(session, Path.parent(item.path))
        self.download([item], session, directory, on_success=lambda: desktop.open_file(os.path.join(directory, item.name)))

    @staticmethod
    def cache_directory(session, path):
        directory = os.path.join(resources.cache_dir(), "downloads", session.config.host, path.lstrip("/"))
        os.makedirs(directory, exist_ok=True)
        return directory

    def _transfer_finished(self, task):
        for pane in (self.left, self.right):
            if task.direction == TransferTask.UPLOAD and pane.remote and pane.remote.config.id == task.server_id:
                pane.refresh(task.destination)
            elif task.direction == TransferTask.DOWNLOAD and pane.is_local:
                pane.refresh(task.destination)
        if task.state == TransferTask.FAILED:
            self.show_message(f"Transfer failed: {task.name}", task.error or "")
        if task.state == TransferTask.DONE:
            self._finished_batch.append(task)
        if self.transfers.active_count or not self._finished_batch:
            return
        batch, self._finished_batch = self._finished_batch, []
        uploads = all(t.direction == TransferTask.UPLOAD for t in batch)
        downloads = all(t.direction == TransferTask.DOWNLOAD for t in batch)
        verb = "Uploaded" if uploads else "Downloaded" if downloads else "Transferred"
        what = f"“{batch[0].name}”" if len(batch) == 1 else f"{len(batch)} items"
        self.show_toast(Toast("circle-arrow-up" if uploads else "circle-arrow-down", f"{verb} {what}"))

    def show_toast(self, toast):
        self.set(toast=toast)

        async def hide():
            await sleep(5)
            if self.toast is toast:
                self.set(toast=None)
        spawn(hide())

    # MARK: File operations

    def open(self, item, pane):
        if pane.open(item):
            return
        if pane.remote:
            self.open_remote(item, pane.remote)
        else:
            desktop.open_file(item.path)

    def delete(self, items, pane):
        source = pane.source
        if not source or not items:
            return
        # Delete again while the question is showing doesn't ask twice.
        if any(d.cancel is not None for d in self.dialogs):
            return
        names = f"“{items[0].name}”" if len(items) == 1 else f"{len(items)} items"

        async def go():
            confirmed = await self.ask(AppDialog(
                "trash-2", f"Delete {names} from the server?" if source.is_remote else f"Move {names} to the Trash?",
                "You can’t undo this action." if source.is_remote else "",
                confirm="Delete" if source.is_remote else "Move to Trash", destructive=True))
            if confirmed:
                self._perform_delete(items, names, pane, source)
        spawn(go())

    def _perform_delete(self, items, names, pane, source):
        operation = FileOperation("Deleting" if source.is_remote else "Moving to Trash", "trash-2",
                                  [i.name for i in items],
                                  f"Deleted {names}" if source.is_remote else f"Moved {names} to the Trash")

        async def work():
            for item in items:  # one at a time so the HUD can count them down
                await source.delete([item])
                operation.step()
        self._run(pane, {Path.parent(i.path) for i in items}, work, busy={i.path for i in items}, operation=operation)

    def begin_rename(self, pane):
        """F2 on a single selected item starts editing its name in place."""
        items = pane.selected_items
        if len(items) == 1 and pane.source:
            pane.set(renaming_path=items[0].path)

    def rename(self, item, new_name, pane):
        source = pane.source
        if not source or not new_name or new_name == item.name:
            return
        if "/" in new_name:
            self.show_message(f"Can’t rename “{item.name}”", "Names can’t contain “/”.")
            return
        new_path = Path.join(Path.parent(item.path), new_name)
        operation = FileOperation("Renaming", "pencil", [item.name], f"Renamed to “{new_name}”", announces=False)
        # Show the new name right away; put the old one back if the server refuses.
        panes = [p for p in (self.left, self.right) if p.source is source]
        for p in panes:
            p.renamed(item.path, new_path)

        async def work():
            try:
                await source.rename(item, new_name)
            except Exception:
                for p in panes:
                    p.renamed(new_path, item.path)
                raise
        self._run(pane, {Path.parent(item.path)}, work, busy={new_path}, operation=operation)

    def create_folder(self, pane):
        """Creates "untitled folder" right away and lets the user name it in place, like the file manager."""
        source = pane.source
        if not source:
            return
        directory = pane.path
        taken = {i.name for i in pane.listing(directory)}
        name, number = "untitled folder", 2
        while name in taken:
            name, number = f"untitled folder {number}", number + 1
        path = Path.join(directory, name)
        operation = FileOperation("Creating", "folder-plus", [name], f"Created “{name}”", announces=False)

        def done():
            if pane.view_mode != COLUMNS:
                pane.select([path])
            pane.set(renaming_path=path)
        self._run(pane, {directory}, lambda: source.make_directory(path), operation=operation, on_success=done)

    def move(self, items, directory, pane):
        """Asks first about names that are already in `directory`; the ones replaced there are deleted (on this
        computer: to the Trash) before the move."""
        source = pane.source
        if not source:
            return
        candidates = [i for i in items if Path.parent(i.path) != directory and i.path != directory]
        if not candidates:
            return

        async def go():
            try:
                there = await source.list(directory, force=True)
            except Exception:  # noqa: BLE001
                there = []
            answer = await self.ask_replacing(candidates, lambda i: i.name, lambda i: i.is_dir,
                                              {i.name for i in there}, directory,
                                              REMOTE_DELETE if source.is_remote else TRASH)
            if not answer or not answer[0]:
                return
            moving, replacing = answer
            replaced_names = {i.name for i in replacing}
            replaced = [i for i in there if i.name in replaced_names]
            names = f"“{moving[0].name}”" if len(moving) == 1 else f"{len(moving)} items"
            operation = FileOperation("Moving", "folder", [i.name for i in moving],
                                      f"Moved {names} to “{Path.name(directory)}”")

            async def work():
                if replaced:
                    await source.delete(replaced)
                await source.move(moving, directory)
            self._run(pane, {Path.parent(i.path) for i in moving} | {directory}, work,
                      busy={i.path for i in moving}, operation=operation)
        spawn(go())

    def chmod(self, items, mode, pane):
        source = pane.source
        if not source or not items:
            return
        operation = FileOperation("Changing permissions of", "lock", [i.name for i in items], "Permissions changed",
                                  announces=False)
        self._run(pane, {Path.parent(i.path) for i in items}, lambda: source.chmod(items, mode), operation=operation)

    def copy_local(self, paths, directory, pane):
        """Asks first about names that are already in `directory`; the ones replaced there go to the Trash."""
        candidates = [p for p in paths if Path.parent(p) != directory]
        if not candidates:
            return

        async def go():
            answer = await self.ask_replacing(candidates, os.path.basename, os.path.isdir, names_in(directory),
                                              directory, TRASH)
            if not answer or not answer[0]:
                return
            copying, replacing = answer
            names = f"“{os.path.basename(copying[0])}”" if len(copying) == 1 else f"{len(copying)} items"
            operation = FileOperation("Copying", "copy", [os.path.basename(p) for p in copying],
                                      f"Copied {names} to “{Path.name(directory)}”")

            def work():
                for path in replacing:
                    Gio.File.new_for_path(os.path.join(directory, os.path.basename(path))).trash(None)
                for path in copying:
                    target = os.path.join(directory, os.path.basename(path))
                    if os.path.isdir(path) and not os.path.islink(path):
                        shutil.copytree(path, target, symlinks=True)
                    else:
                        shutil.copy2(path, target, follow_symlinks=False)
            self._run(pane, {directory}, lambda: in_thread(work), operation=operation)
        spawn(go())

    # MARK: Replacing

    async def ask_replacing(self, items, name, is_folder, existing, directory, how):
        """Before copying or moving `items` into `directory`: asks about each one whose name is already there, one at
        a time (Stop / Skip / Replace). With more than one, the first question lists them all, and a checkbox does
        the same for the rest. Returns (items to go ahead with, those of them that replace something), or None
        when stopped."""
        clashes = [i for i in items if name(i) in existing]
        if not clashes:
            return list(items), []
        skipped, replacing, same_for_rest = set(), [], None
        for index, item in enumerate(clashes):
            choice = same_for_rest
            if choice is None:
                folder = is_folder(item)
                rest = len(clashes) - index - 1
                if how == TRANSFER:
                    what = ("Files with the same names inside it are replaced; the other files there are kept."
                            if folder else "Replace it with the one you’re copying?")
                elif how == TRASH:
                    what = "The one there goes to the Trash."
                else:
                    what = "The one there is deleted from the server. You can’t undo this."
                dialog = AppDialog("copy", f"{'A folder' if folder else 'An item'} named “{name(item)}” already "
                                   f"exists in “{Path.name(directory)}”",
                                   (f"{index + 1} of {len(clashes)}. " if len(clashes) > 1 else "") + what,
                                   confirm="Replace", cancel="Stop", destructive=True)
                # The first question also says which ones will be asked about.
                if index == 0 and len(clashes) > 1:
                    dialog.message += f"\n\nAll {len(clashes)} that are already there:"
                    dialog.names = [name(c) for c in clashes]
                if len(items) > 1:
                    dialog.alternate = "Skip"
                if rest > 0:
                    dialog.checkbox = f"Do the same for the other {rest}"
                answer = await self.choose(dialog)
                choice = answer.choice
                if answer.checked and answer.choice != CANCEL:
                    same_for_rest = answer.choice
            if choice == CANCEL:
                return None
            if choice == ALTERNATE:
                skipped.add(name(item))
            else:
                replacing.append(item)
        return [i for i in items if name(i) not in skipped], replacing

    def _run(self, pane, directories, work, busy=frozenset(), operation=None, on_success=None):
        source = pane.source
        panes = [p for p in (self.left, self.right) if p is pane or (p.source is not None and p.source is source)]
        for p in panes:
            p.busy_paths |= set(busy)
            p.changed("busy")
        if operation:
            self._track(operation)

        async def go():
            succeeded = True
            try:
                await work()
            except Exception as error:  # noqa: BLE001
                succeeded = False
                self.show_message("Something went wrong", str(error))
            for p in panes:
                p.busy_paths -= set(busy)
                p.changed("busy")
            if succeeded and on_success:
                on_success()
            if operation:
                operation.finished = True
                if operation in self.operations:
                    self.operations.remove(operation)
                    self.changed("operations")
                if succeeded and operation.announces:
                    self.show_toast(Toast("circle-check", operation.done_text))
            for p in panes:
                for directory in directories:
                    p.refresh(directory)
        spawn(go())

    def _track(self, operation):
        """Shows an operation in the HUD unless it finishes almost immediately."""
        async def go():
            await sleep(0.25)
            if not operation.finished:
                self.operations.append(operation)
                self.changed("operations")
        spawn(go())

    # MARK: Updates

    async def install_update(self, release):
        """Running transfers would be cut off when the app restarts, so ask first."""
        from .updater import Updater
        running = [t for t in self.transfers.tasks if t.is_active]
        if running and Updater.shared.can_install:
            stop = await self.ask(AppDialog(
                "circle-arrow-down", f"Stop {len(running)} transfer{'' if len(running) == 1 else 's'} and update?",
                f"Bazuca Transfer closes and reopens to install version {release.version}.",
                confirm="Stop and Update", cancel="Not Now", destructive=True))
            if not stop:
                return
            for task in running:
                task.cancel()
        await Updater.shared.install(release)

    # MARK: Dialogs

    async def ask(self, dialog):
        """Shows a question in the window and waits for the answer (True = confirm)."""
        return (await self.choose(dialog)).choice == CONFIRM

    def choose(self, dialog):
        """Shows a question in the window; the Future gives the DialogAnswer."""
        self.dialogs.append(dialog)
        self.changed("dialogs")
        return dialog.future

    def show_message(self, title, message):
        """A message with just an OK button. The same message isn't queued twice."""
        if any(d.title == title and d.message == message for d in self.dialogs):
            return
        self.dialogs.append(AppDialog("triangle-alert", title, message, confirm="OK", cancel=None))
        self.changed("dialogs")

    def answer(self, dialog, answer):
        if dialog not in self.dialogs:
            return
        self.dialogs.remove(dialog)
        self.changed("dialogs")
        dialog.future.set_result(answer)

    def remember_local_path(self):
        for pane in (self.left, self.right):
            if pane.is_local:
                defaults.set("lastLocalPath", pane.path)
