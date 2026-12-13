"""`async def` code on the GLib main loop, the way the Mac app uses Swift's Task and await.

A coroutine is started with spawn() and runs on the main thread. It can await a Future: work done on another
thread (in_thread, or a connection's own thread), a timer (sleep), or an answer the user gives (a dialog).
Futures always complete on the main thread, so the code after an await can touch the models and the widgets.
"""
import sys
import threading
import traceback

from gi.repository import GLib


class CancelledError(Exception):
    """Stopped by the user (a transfer, a drop)."""

    def __str__(self):
        return "Cancelled"


class Future:
    def __init__(self):
        self._done = False
        self._result = None
        self._error = None
        self._callbacks = []

    def done(self):
        return self._done

    def set_result(self, value):
        if self._done:
            return
        self._done, self._result = True, value
        self._run_callbacks()

    def set_exception(self, error):
        if self._done:
            return
        self._done, self._error = True, error
        self._run_callbacks()

    def result(self):
        if self._error is not None:
            raise self._error
        return self._result

    def add_done_callback(self, callback):
        if self._done:
            GLib.idle_add(lambda: callback(self) and False)
        else:
            self._callbacks.append(callback)

    def _run_callbacks(self):
        callbacks, self._callbacks = self._callbacks, []
        for callback in callbacks:
            callback(self)

    def __await__(self):
        if not self._done:
            yield self
        return self.result()


def complete_later(future, fn):
    """Runs fn() (on this thread) and completes `future` with its outcome on the main thread."""
    try:
        value = fn()
    except BaseException as error:  # noqa: BLE001 - handed over to whoever awaits
        # Bound now: Python clears `error` when the except block ends.
        GLib.idle_add(lambda e=error: future.set_exception(e) and False)
    else:
        GLib.idle_add(lambda: future.set_result(value) and False)


def in_thread(fn, *args):
    """Runs fn(*args) on a new thread; await the result on the main thread."""
    future = Future()
    threading.Thread(target=complete_later, args=(future, lambda: fn(*args)), daemon=True).start()
    return future


def sleep(seconds):
    future = Future()
    GLib.timeout_add(int(seconds * 1000), lambda: future.set_result(None) and False)
    return future


class Task(Future):
    def __init__(self, coro):
        super().__init__()
        self._coro = coro
        self._step(None, None)

    def _step(self, value, error):
        try:
            awaited = self._coro.throw(error) if error is not None else self._coro.send(value)
        except StopIteration as stop:
            self.set_result(stop.value)
            return
        except BaseException as failure:  # noqa: BLE001
            if not self._callbacks:
                traceback.print_exception(type(failure), failure, failure.__traceback__, file=sys.stderr)
            self.set_exception(failure)
            return
        awaited.add_done_callback(self._wake)

    def _wake(self, future):
        try:
            value = future.result()
        except BaseException as error:  # noqa: BLE001
            self._step(None, error)
        else:
            self._step(value, None)


def spawn(coro):
    """Starts a coroutine right away (up to its first await) and returns its Task."""
    return Task(coro)


class Observable:
    """Change notification for the models, in place of SwiftUI's @Observable.

    changed() notes which property changed; observers are called once on the next main-loop turn with the set
    of everything that changed since, so a burst of changes redraws once.
    """

    def __init__(self):
        self._observers = []
        self._pending = set()
        self._scheduled = False

    def observe(self, callback):
        """callback(model, changed_names). Returns a function that stops observing."""
        self._observers.append(callback)
        return lambda: self._observers.remove(callback) if callback in self._observers else None

    def changed(self, *names):
        self._pending.update(names or ("*",))
        if not self._scheduled:
            self._scheduled = True
            GLib.idle_add(self._flush)

    def _flush(self):
        self._scheduled = False
        names, self._pending = self._pending, set()
        for callback in list(self._observers):
            callback(self, names)
        return False


_observers = []  # (widget, stop) for every widget observing a model


def observe_until_destroyed(widget, model, callback):
    """Observes `model` for as long as `widget` is in use. GTK keeps a widget alive while Python holds it (and the
    observer does), so a widget that is taken away must say so: release_observers()."""
    stop = model.observe(callback)
    entry = (widget, stop)
    _observers.append(entry)

    def release(*_):
        stop()
        if entry in _observers:
            _observers.remove(entry)
    widget.connect("destroy", release)
    return release


def release_observers(widget):
    """Stops what `widget` and the widgets inside it observe: it is being replaced or removed, or its window closed."""
    for entry in list(_observers):
        observer, stop = entry
        if observer is widget or observer.is_ancestor(widget):
            stop()
            _observers.remove(entry)
