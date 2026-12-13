"""Development helpers driven by environment variables (like the Mac app's DebugHooks):
  BT_DEBUG_SERVER=[sftp:]host:port:user:password   connect the right pane (not saved)
  BT_DEBUG_AS=n                                     …shown as demo server n (name, host, icon) for screenshots
  BT_DEBUG_PATH=/some/dir                           navigate the right pane there
  BT_DEBUG_SELECT=a/b                               select in the right pane (columns: one name per column)
  BT_DEBUG_VIEW=list|columns|icons / BT_DEBUG_LAYOUT=left|both|right / BT_DEBUG_SERVERS=grid|list
  BT_DEBUG_RIGHT_LOCAL=1 / BT_DEBUG_QUICK=1 / BT_DEBUG_INSPECTOR=1 / BT_DEBUG_ACTIVE=left|right
  BT_DEBUG_CONNECTING=1 / BT_DEBUG_HUD=1 / BT_DEBUG_DIALOG=1 / BT_DEBUG_RENAME=1 / BT_DEBUG_EXPAND=name
  BT_DEBUG_EDITOR=1 / BT_DEBUG_PASSWORD=1 / BT_DEBUG_PREFERENCES=tab / BT_DEBUG_ABOUT=1
  BT_DEBUG_APPEARANCE=auto|light|dark   BT_DEBUG_SIZE=w,h
  BT_DEMO_HOME=/dir / BT_DEMO_USER=name / BT_DEMO_SERVERS=/servers.json   demo data for screenshots
  BT_SNAPSHOT=/path.png                             write a PNG of the window, then quit
"""
import os

from gi.repository import Gtk

from .aio import sleep, spawn


def snapshot(window, path):
    width, height = window.get_width(), window.get_height()
    paintable = Gtk.WidgetPaintable.new(window)
    snap = Gtk.Snapshot()
    paintable.snapshot(snap, width, height)
    node = snap.to_node()
    texture = window.get_renderer().render_texture(node, None)
    texture.save_to_png(path)


def run(window):
    spawn(_run(window))


async def _run(window):
    env = os.environ
    app = window.app
    if "BT_DEBUG_SIZE" in env:
        w, h = (int(v) for v in env["BT_DEBUG_SIZE"].split(","))
        window.set_default_size(w, h)
    if "BT_DEBUG_APPEARANCE" in env:
        from .settings import settings
        settings.appearance = env["BT_DEBUG_APPEARANCE"]
    if "BT_DEBUG_VIEW" in env:
        app.left.view_mode = env["BT_DEBUG_VIEW"]
        app.right.view_mode = env["BT_DEBUG_VIEW"]
    if "BT_DEBUG_LAYOUT" in env:
        app.layout = env["BT_DEBUG_LAYOUT"]
    if "BT_DEBUG_SERVERS" in env:
        from .settings import settings
        settings.servers_layout = env["BT_DEBUG_SERVERS"]
    if "BT_DEBUG_SERVER" in env:
        from .models import Protocol, ServerConfig
        from .net import UnknownHost
        from .net.sftp import KnownHosts
        from .sources import RemoteSession
        parts = env["BT_DEBUG_SERVER"].split(":")
        sftp = parts[0] == "sftp"
        if sftp:
            parts = parts[1:]
        server = ServerConfig(nickname="Test Server", proto=Protocol.SFTP if sftp else Protocol.FTP, host=parts[0],
                              port=int(parts[1]), username=parts[2], color_index=3, initial_path="" if sftp else "/")
        session = RemoteSession(server, parts[3])
        try:
            await session.connect()
        except UnknownHost as error:
            KnownHosts.trust(error.info)
            await session.connect()
        if "BT_DEBUG_AS" in env and app.store.servers:
            # Only what the pane shows: the connections keep the real address.
            shown = app.store.servers[int(env["BT_DEBUG_AS"])]
            session.config = shown.copy(proto=server.proto, port=server.port)
        app.right.set_source(session, env.get("BT_DEBUG_PATH"))
        app.changed("pane")
        if "BT_DEBUG_QUICK" in env:
            app.show_browser(app.right, "quickConnect")
    elif "BT_DEBUG_QUICK" in env:
        app.show_browser(app.right, "quickConnect")
    if "BT_DEBUG_RIGHT_LOCAL" in env:
        app.right.set_source(app.local, env.get("BT_DEBUG_PATH"))
    app.show_inspector = "BT_DEBUG_INSPECTOR" in env
    if "BT_DEBUG_ACTIVE" in env:
        app.set_active(env["BT_DEBUG_ACTIVE"])
    await sleep(1.2)
    if "BT_DEBUG_EXPAND" in env:
        item = next((i for i in app.right.items if i.name == env["BT_DEBUG_EXPAND"]), None)
        if item:
            app.right.toggle_expanded(item)
            await sleep(0.8)
    for name in [n for n in env.get("BT_DEBUG_SELECT", "").split("/") if n]:
        pane = app.right
        if pane.view_mode == "columns" and pane.columns:
            column = pane.columns[-1]
            item = next((i for i in column.items if i.name == name), None)
            if item:
                pane.select_in_column(column, {item.path})
        else:
            item = next((i for i in pane.items if i.name == name), None)
            if item:
                pane.select([item.path])
        await sleep(0.8)
    if "BT_DEBUG_RENAME" in env and app.right.selected_items:
        app.right.set(renaming_path=app.right.selected_items[0].path)
    if "BT_DEBUG_CONNECTING" in env and app.store.servers:
        from .pane_model import ConnectAttempt
        attempt = ConnectAttempt(app.store.servers[0])
        attempt.phase = ConnectAttempt.CONNECTING
        app.left.set(connecting=attempt)
    if "BT_DEBUG_HUD" in env:
        from .app_model import FileOperation, Toast
        operation = FileOperation("Deleting", "trash-2", ["a", "b", "c", "d"], "")
        operation.completed = 1
        app.operations.append(operation)
        app.changed("operations")
        app.show_toast(Toast("circle-check", "Uploaded 3 items"))
    if "BT_DEBUG_DIALOG" in env:
        from .app_model import AppDialog
        app.choose(AppDialog("copy", "An item named “index.html” already exists in “www”",
                             "1 of 3. Replace it with the one you’re copying?\n\nAll 3 that are already there:",
                             names=["index.html", "style.css", "app.js"], confirm="Replace", cancel="Stop",
                             alternate="Skip", checkbox="Do the same for the other 2", destructive=True))
    if "BT_DEBUG_EDITOR" in env:
        server = app.store.servers[0] if app.store.servers else None
        if server:
            app.set(editing_server=server)
        else:
            app.new_server()
    if "BT_DEBUG_PASSWORD" in env and app.store.servers:
        from .app_model import PasswordRequest
        app.set(password_request=PasswordRequest(app.store.servers[0], "right",
                                                 "The server rejected the login. Check the user name and password."))
    if "BT_DEBUG_PREFERENCES" in env:
        from .settings import defaults
        defaults.set("settingsTab", env["BT_DEBUG_PREFERENCES"])
        window.get_application().show_preferences()
    if "BT_DEBUG_ABOUT" in env:
        window.get_application().show_about()
    await sleep(1.5)
    if "BT_SNAPSHOT" in env:
        for _ in range(50):  # a window just put on screen may not have its renderer yet
            if window.get_mapped() and window.get_renderer() is not None:
                break
            await sleep(0.1)
        snapshot(window, env["BT_SNAPSHOT"])
        window.get_application().quit()
