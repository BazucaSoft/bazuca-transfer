"""What FTP and SFTP connections have in common."""
import os
import queue
import threading
import time

from .. import resources
from ..aio import CancelledError, Future, complete_later
from ..models import Path


class RemoteError(Exception):
    """A failure with a message for the user."""


class AuthenticationError(RemoteError):
    """The server refused the credentials (so we should ask again)."""


class ConnectionLost(RemoteError):
    """The connection dropped; the operation can be retried once on a new one."""


class HostKeyInfo:
    def __init__(self, host, port, key_type, fingerprint):
        self.host, self.port, self.type, self.fingerprint = host, port, key_type, fingerprint


class UnknownHost(RemoteError):
    def __init__(self, info):
        self.info = info
        super().__init__(f"The authenticity of {info.host} can’t be established. "
                         f"{info.type} key fingerprint {info.fingerprint}.")


class HostKeyChanged(RemoteError):
    def __init__(self, info):
        self.info = info
        super().__init__(f"The host key for {info.host} has CHANGED (now {info.type} {info.fingerprint}). This could "
                         "mean someone is intercepting the connection. If the server was reinstalled, remove its old "
                         "entry from ~/.ssh/known_hosts.")


class ConnectionLog:
    """Protocol conversation log in ~/.local/state/bazuca-transfer/logs/<host>.log. Passwords are never written."""

    _lock = threading.Lock()

    def __init__(self, host):
        self.path = resources.log_dir() / f"{host}.log"
        try:
            # Keep the log small: start over once it passes 1 MB.
            if not self.path.exists() or self.path.stat().st_size > 1_000_000:
                self.path.write_text("")
        except OSError:
            pass

    def write(self, prefix, text, label):
        stamp = time.strftime("%H:%M:%S") + f".{int(time.time() * 1000) % 1000:03d}"
        lines = []
        for line in str(text).splitlines():
            if line.upper().startswith("PASS "):
                line = "PASS ********"
            lines.append(f"{stamp} [{label}] {prefix} {line}\n")
        with self._lock:
            try:
                with open(self.path, "a", encoding="utf-8", errors="replace") as log:
                    log.writelines(lines)
            except OSError:
                pass


class DownloadDestination:
    """Writes a download to a hidden temporary file next to the destination; moves it into place once complete."""

    def __init__(self, final):
        self.final = final
        directory, name = os.path.split(final)
        self.temp = os.path.join(directory, f".{name}.bazuca-transfer")
        try:
            self.file = open(self.temp, "wb")
        except OSError:
            raise RemoteError(f"Can’t write to {directory}") from None

    def commit(self):
        self.file.close()
        if os.path.isdir(self.final) and not os.path.islink(self.final):
            raise RemoteError(f"A folder named “{os.path.basename(self.final)}” is in the way.")
        os.replace(self.temp, self.final)

    def discard(self):
        try:
            self.file.close()
            os.remove(self.temp)
        except OSError:
            pass


class RemoteConnection:
    """One connection to a server. Implementations are blocking and not thread safe; everything goes through run(),
    which does the work on the connection's own thread so the socket is reused."""

    def __init__(self, config, password, label):
        self.config = config
        self.password = password
        self.label = label
        self.log = ConnectionLog(config.host)
        self._jobs = queue.Queue()
        self._thread = threading.Thread(target=self._worker, name=f"{config.host}.{label}", daemon=True)
        self._thread.start()

    def _worker(self):
        while True:
            future, work = self._jobs.get()
            if work is None:
                self.close()
                return
            complete_later(future, lambda: work(self))

    def run(self, work):
        """work(connection) on the connection's thread; returns a Future."""
        future = Future()
        self._jobs.put((future, work))
        return future

    def shutdown(self):
        self._jobs.put((Future(), None))

    def note(self, prefix, text):
        self.log.write(prefix, text, self.label)

    # Implemented by FTPConnection and SFTPConnection (all blocking):
    def home_directory(self): raise NotImplementedError
    def list(self, path): raise NotImplementedError
    def make_directory(self, path): raise NotImplementedError
    def make_directories(self, paths): raise NotImplementedError  # best effort: existing folders are fine
    def rename(self, source, target): raise NotImplementedError
    def delete(self, item): raise NotImplementedError
    def chmod(self, path, mode): raise NotImplementedError
    def download(self, remote_path, local_path, progress): raise NotImplementedError
    def upload(self, local_path, remote_path, progress): raise NotImplementedError
    def close(self): pass

    def list_recursive(self, path):
        """Every item below `path`, parents before their contents."""
        result = []
        for item in self.list(path):
            result.append(item)
            if item.is_dir and not item.is_symlink:
                result.extend(self.list_recursive(item.path))
        return result


def check_progress(progress, total):
    if not progress(total):
        raise CancelledError()


def make(config, password, label):
    from ..models import Protocol
    if config.proto == Protocol.SFTP:
        from .sftp import SFTPConnection
        return SFTPConnection(config, password, label)
    from .ftp import FTPConnection
    return FTPConnection(config, password, label)


def parents_of(remote_path):
    """The folders to create (shallowest first) for `remote_path` to have a place."""
    return Path.chain(Path.parent(remote_path))[1:]
