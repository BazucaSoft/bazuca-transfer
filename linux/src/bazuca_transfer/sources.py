"""Something a pane can browse: this computer or a remote server."""
import errno
import os
import shutil
import time

from gi.repository import Gio, GLib

from . import net, resources
from .aio import in_thread, spawn
from .models import FileItem, Path


def computer_name():
    """The name the system gives this computer ("Ana's laptop"), or "This Computer"."""
    try:
        with open("/etc/machine-info") as info:
            for line in info:
                if line.startswith("PRETTY_HOSTNAME="):
                    name = line.split("=", 1)[1].strip().strip('"')
                    if name:
                        return name
    except OSError:
        pass
    return "This Computer"


class LocalError(Exception):
    pass


def _oserror(error, what):
    return LocalError(f"{what}: {error.strerror or error}." if what else (error.strerror or str(error)))


class LocalSource:
    is_remote = False

    def __init__(self):
        self.title = computer_name()
        self.home_path = resources.home()

    def cached(self, path):
        return None

    def invalidate(self, path):
        pass

    @staticmethod
    def _scan(path):
        items = []
        with os.scandir(path) as entries:
            for entry in entries:
                try:
                    is_link = entry.is_symlink()
                    # Follow links so linked folders open like folders.
                    is_dir = entry.is_dir(follow_symlinks=True)
                    info = entry.stat(follow_symlinks=False)
                    size = info.st_size if not is_dir else 0
                    if is_link and not is_dir:
                        try:
                            size = entry.stat(follow_symlinks=True).st_size
                        except OSError:
                            pass
                except OSError:
                    continue
                items.append(FileItem(name=entry.name, path=entry.path if path != "/" else "/" + entry.name,
                                      is_dir=is_dir, is_symlink=is_link, size=size, modified=info.st_mtime))
        return items

    async def list(self, path, force=False):
        try:
            return await in_thread(self._scan, path)
        except OSError as error:
            raise _oserror(error, None) from None

    async def make_directory(self, path):
        try:
            os.mkdir(path)
        except OSError as error:
            raise _oserror(error, f"Couldn’t create “{Path.name(path)}”") from None

    async def delete(self, items):
        def trash():
            for item in items:
                Gio.File.new_for_path(item.path).trash(None)
        try:
            await in_thread(trash)
        except GLib.Error as error:
            raise LocalError(f"Couldn’t move to the Trash: {error.message}") from None

    async def rename(self, item, new_name):
        target = Path.join(Path.parent(item.path), new_name)
        if os.path.lexists(target):
            raise LocalError(f"“{item.name}” couldn’t be renamed: an item named “{new_name}” already exists.")
        try:
            os.rename(item.path, target)
        except OSError as error:
            raise _oserror(error, f"Couldn’t rename “{item.name}”") from None

    async def move(self, items, directory):
        def work():
            for item in items:
                if Path.parent(item.path) == directory:
                    continue
                target = Path.join(directory, item.name)
                if os.path.lexists(target):
                    raise LocalError(f"“{item.name}” couldn’t be moved: an item with the same name already exists.")
                try:
                    os.rename(item.path, target)
                except OSError as error:
                    if error.errno != errno.EXDEV:
                        raise _oserror(error, f"Couldn’t move “{item.name}”") from None
                    shutil.move(item.path, target)  # another disk: copy, then delete
        await in_thread(work)

    async def chmod(self, items, mode):
        try:
            for item in items:
                os.chmod(item.path, mode)
        except OSError as error:
            raise _oserror(error, "Couldn’t change permissions") from None

    async def permissions(self, item):
        try:
            return os.stat(item.path).st_mode & 0o777
        except OSError:
            return None


class RemoteSession:
    """A connected server. Browsing uses one dedicated connection so it stays responsive while transfers run on
    their own connections."""

    is_remote = True

    def __init__(self, config, password):
        self.config = config
        self.password = password
        self.browser = net.make(config, password, "browse")
        # Resolved on connect (SFTP servers start in the user's home folder).
        self.home_path = config.initial_path or "/"
        self._cache = {}
        self._inflight = {}

    @property
    def title(self):
        return self.config.display_name

    async def connect(self):
        """Opens the connection, finds the start folder and lists it."""
        if not self.config.initial_path:
            self.home_path = await self.browser.run(lambda c: c.home_directory())
        await self.list(self.home_path, force=True)

    def make_transfer_connection(self, index):
        return net.make(self.config, self.password, f"transfer{index}")

    def close(self):
        self.browser.shutdown()

    def cached(self, path):
        hit = self._cache.get(path)
        return hit[0] if hit else None

    def invalidate(self, path):
        self._cache.pop(path, None)

    async def _fetch(self, path):
        try:
            items = await self.browser.run(lambda c: c.list(path))
            self._cache[path] = (items, time.monotonic())
            return items
        finally:
            self._inflight.pop(path, None)

    async def list(self, path, force=False):
        hit = self._cache.get(path)
        if not force and hit and time.monotonic() - hit[1] < 120:
            return hit[0]
        if path not in self._inflight:
            self._inflight[path] = spawn(self._fetch(path))
        return await self._inflight[path]

    async def make_directory(self, path):
        await self.browser.run(lambda c: c.make_directory(path))
        self.invalidate(Path.parent(path))

    async def delete(self, items):
        for item in items:
            await self.browser.run(lambda c, item=item: c.delete(item))
            self.invalidate(Path.parent(item.path))
            self.invalidate(item.path)

    async def rename(self, item, new_name):
        target = Path.join(Path.parent(item.path), new_name)
        await self.browser.run(lambda c: c.rename(item.path, target))
        self.invalidate(Path.parent(item.path))

    async def move(self, items, directory):
        for item in items:
            if Path.parent(item.path) == directory or item.path == directory:
                continue
            target = Path.join(directory, item.name)
            await self.browser.run(lambda c, item=item, target=target: c.rename(item.path, target))
            self.invalidate(Path.parent(item.path))
        self.invalidate(directory)

    async def chmod(self, items, mode):
        for item in items:
            await self.browser.run(lambda c, item=item: c.chmod(item.path, mode))
            self.invalidate(Path.parent(item.path))

    async def permissions(self, item):
        return item.permissions
