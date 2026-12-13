"""The transfer queue: uploads and downloads, a few connections per server, shown in Activity."""
import os
import threading
import time
import uuid

from gi.repository import GLib

from .aio import CancelledError, Observable
from .models import Path
from .net.base import RemoteError, parents_of
from .settings import defaults


class TransferTask(Observable):
    UPLOAD, DOWNLOAD = "upload", "download"
    QUEUED, RUNNING, DONE, CANCELLED, FAILED = "queued", "running", "done", "cancelled", "failed"

    def __init__(self, name, direction, server, destination, job):
        super().__init__()
        self.id = str(uuid.uuid4())
        self.name = name
        self.direction = direction
        self.server_id = server.id
        self.server_name = server.display_name
        self.destination = destination
        self.state = self.QUEUED
        self.error = None
        self.total_bytes = 0
        self.done_bytes = 0
        self.file_count = 0
        self.files_done = 0
        self.current_file = ""
        self.started_at = None
        self.finished_at = None
        self.job = job
        self.reporter = TransferReporter(self)
        self.on_success = None
        self.on_finish = None  # called once it ends however it ends (done, failed, cancelled)

    @property
    def fraction(self):
        if self.total_bytes <= 0:
            return 1.0 if self.state == self.DONE else 0.0
        return min(1.0, self.done_bytes / self.total_bytes)

    @property
    def bytes_per_second(self):
        if not self.started_at:
            return 0
        elapsed = (self.finished_at or time.monotonic()) - self.started_at
        return self.done_bytes / elapsed if elapsed > 0.2 else 0

    @property
    def is_active(self):
        return self.state in (self.QUEUED, self.RUNNING)

    def set_state(self, state, error=None):
        self.state, self.error = state, error
        self.changed("state")

    def cancel(self):
        self.reporter.cancel()
        if self.state == self.QUEUED:
            self.set_state(self.CANCELLED)
            if self.on_finish:
                self.on_finish(self.state)
            TransferManager.shared.task_finished(self)


class TransferReporter:
    """Thread-safe bridge from a transfer running on a connection's thread to its TransferTask. UI updates are
    throttled."""

    def __init__(self, task):
        self._lock = threading.Lock()
        self._cancelled = False
        self._finished_bytes = 0
        self._current_bytes = 0
        self._total = 0
        self._files = 0
        self._files_done = 0
        self._current_name = ""
        self._last_push = 0.0
        self.task = task

    @property
    def is_cancelled(self):
        with self._lock:
            return self._cancelled

    def cancel(self):
        with self._lock:
            self._cancelled = True

    def begin(self, total_bytes, file_count):
        with self._lock:
            self._total, self._files = total_bytes, file_count
        self._push(True)

    def start_file(self, name):
        if self.is_cancelled:
            raise CancelledError()
        with self._lock:
            self._current_name, self._current_bytes = name, 0
        self._push(True)

    def file_progress(self, done):
        """Progress callback for the current file; returns False to cancel."""
        with self._lock:
            self._current_bytes = done
        self._push(False)
        return not self.is_cancelled

    def finish_file(self, size):
        with self._lock:
            self._finished_bytes += size
            self._current_bytes = 0
            self._files_done += 1
        self._push(False)

    def _push(self, force):
        with self._lock:
            now = time.monotonic()
            if not force and now - self._last_push <= 0.08:
                return
            self._last_push = now
            snapshot = (self._finished_bytes + self._current_bytes, self._total, self._files_done, self._files,
                        self._current_name)

        def apply():
            task = self.task
            task.done_bytes, task.total_bytes, task.files_done, task.file_count, task.current_file = snapshot
            task.changed("progress")
            TransferManager.shared.changed("progress")
            return False
        GLib.idle_add(apply)


class TransferManager(Observable):
    """Shared by every window so all transfers show in one Activity list."""

    shared = None

    def __init__(self):
        super().__init__()
        self.tasks = []
        self._pools = {}
        self._busy = set()
        self._sessions = {}
        self._listeners = []

    @property
    def max_connections_per_server(self):
        value = defaults.get("transferConnections", 3)
        return value if isinstance(value, int) and value > 0 else 3

    def add_listener(self, handler):
        """Calls handler(task) whenever a transfer finishes. Returns a function that removes it."""
        self._listeners.append(handler)
        return lambda: self._listeners.remove(handler) if handler in self._listeners else None

    @property
    def current(self):
        return next((t for t in reversed(self.tasks) if t.state == TransferTask.RUNNING), None)

    @property
    def active_count(self):
        return sum(1 for t in self.tasks if t.is_active)

    @property
    def overall_fraction(self):
        active = [t for t in self.tasks if t.is_active]
        total = sum(t.total_bytes for t in active)
        return sum(t.done_bytes for t in active) / total if total > 0 else 0.0

    def enqueue(self, task, session):
        self._sessions[session.config.id] = session
        self.tasks.insert(0, task)
        self.changed("tasks")
        self._pump()

    def clear_finished(self):
        self.tasks = [t for t in self.tasks if t.is_active]
        self.changed("tasks")

    def remove(self, task):
        task.cancel()
        self.tasks = [t for t in self.tasks if t is not task]
        self.changed("tasks")

    def forget(self, server_id):
        """Drops idle pooled connections for a server (on disconnect)."""
        pool = self._pools.get(server_id, [])
        keep = [c for c in pool if id(c) in self._busy]
        for conn in pool:
            if conn not in keep:
                conn.shutdown()
        self._pools[server_id] = keep

    def _pump(self):
        for task in reversed(list(self.tasks)):
            if task.state != TransferTask.QUEUED:
                continue
            session = self._sessions.get(task.server_id)
            conn = self._idle_connection(session) if session else None
            if conn:
                self._start(task, conn)

    def _idle_connection(self, session):
        pool = self._pools.setdefault(session.config.id, [])
        for conn in pool:
            if id(conn) not in self._busy:
                return conn
        if len(pool) >= self.max_connections_per_server:
            return None
        conn = session.make_transfer_connection(len(pool))
        pool.append(conn)
        return conn

    def _start(self, task, conn):
        self._busy.add(id(conn))
        task.started_at = time.monotonic()
        task.set_state(TransferTask.RUNNING)
        self.changed("tasks")
        job, reporter = task.job, task.reporter
        future = conn.run(lambda c: job(c, reporter))

        def finished(future):
            try:
                future.result()
                task.done_bytes = max(task.done_bytes, task.total_bytes)
                task.set_state(TransferTask.DONE)
            except CancelledError:
                task.set_state(TransferTask.CANCELLED)
            except Exception as error:  # noqa: BLE001
                task.set_state(TransferTask.FAILED, str(error))
            task.finished_at = time.monotonic()
            self._busy.discard(id(conn))
            if task.state == TransferTask.DONE and task.on_success:
                task.on_success()
            if task.on_finish:
                task.on_finish(task.state)
            self.task_finished(task)
            self._pump()
        future.add_done_callback(finished)

    def task_finished(self, task):
        self.changed("tasks")
        for listener in list(self._listeners):
            listener(task)


TransferManager.shared = TransferManager()


# MARK: Jobs (run on a connection's thread)

def upload_job(local_path, remote_dir):
    def job(conn, reporter):
        remote_root = Path.join(remote_dir, os.path.basename(local_path))
        if not os.path.exists(local_path):
            raise RemoteError(f"The file no longer exists: {local_path}")
        if not os.path.isdir(local_path):
            size = os.path.getsize(local_path)
            reporter.begin(size, 1)
            reporter.start_file(os.path.basename(local_path))
            conn.upload(local_path, remote_root, reporter.file_progress)
            reporter.finish_file(size)
            return
        dirs, files = [remote_root], []
        for root, subdirs, names in os.walk(local_path):
            rel = os.path.relpath(root, local_path)
            remote = remote_root if rel == "." else Path.join(remote_root, rel)
            dirs.extend(Path.join(remote, d) for d in sorted(subdirs))
            for name in sorted(names):
                full = os.path.join(root, name)
                if name == ".DS_Store" or not os.path.isfile(full):
                    continue
                files.append((full, Path.join(remote, name), os.path.getsize(full)))
        reporter.begin(sum(f[2] for f in files), len(files))
        # Parents first; existing folders are ignored.
        conn.make_directories(parents_of(remote_root) + dirs)
        for full, remote, size in files:
            reporter.start_file(os.path.basename(full))
            conn.upload(full, remote, reporter.file_progress)
            reporter.finish_file(size)
    return job


def download_job(item, local_dir):
    def job(conn, reporter):
        if not Path.is_safe_name(item.name):
            raise RemoteError(f"The server sent an unsafe name: {item.name}")
        dest = os.path.join(local_dir, item.name)
        if not item.is_dir:
            reporter.begin(item.size, 1)
            reporter.start_file(item.name)
            conn.download(item.path, dest, reporter.file_progress)
            reporter.finish_file(item.size)
            return
        reporter.start_file(f"Listing {item.name}…")
        contents = conn.list_recursive(item.path)
        os.makedirs(dest, exist_ok=True)
        files = [e for e in contents if not e.is_dir]
        reporter.begin(sum(f.size for f in files), len(files))
        inside = os.path.realpath(dest) + os.sep
        for entry in contents:
            target = os.path.join(dest, entry.path[len(item.path) + 1:])
            # Listings are checked for "..", but never write outside the folder being downloaded, whatever the server says.
            if not os.path.realpath(target).startswith(inside):
                raise RemoteError(f"The server sent an unsafe name: {entry.path}")
            if entry.is_dir:
                os.makedirs(target, exist_ok=True)
            else:
                reporter.start_file(entry.name)
                conn.download(entry.path, target, reporter.file_progress)
                reporter.finish_file(entry.size)
    return job
