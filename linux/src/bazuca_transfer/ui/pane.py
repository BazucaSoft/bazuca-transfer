"""One pane: its two header rows, the files (or the servers), and the status bar."""

from gi.repository import Adw, Gio, GLib, Gtk, Pango

from .. import desktop, resources, theme
from ..aio import observe_until_destroyed, release_observers
from ..app_model import LAYOUT_BOTH
from ..models import Path, Protocol
from ..pane_model import COLUMNS, ICONS, LIST, QUICK_CONNECT, SERVERS, VIEW_ICONS, VIEW_MODES, VIEW_TITLES
from ..settings import settings
from . import dnd
from . import widgets as W
from .columns import ColumnBrowser
from .file_list import FileListView
from .icon_grid import IconGridView
from .overlays import ConnectingOverlay
from .servers import QuickConnectView, ServersBar, ServersView

S = W.S
SIZE = W.SIZE
TOP_HEIGHT = SIZE["controlMd"] + S(3)  # a 30 px control with 6 px above and below


class PaneEdge(Gtk.DrawingArea):
    """The line between a pane's header and its contents. It turns into the accent colour on the active pane and
    into a progress bar while files move to or from it."""

    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.set_content_height(2)
        self.set_hexpand(True)
        self.set_draw_func(self._draw)
        self._sweep = 0.0
        self._tick = None
        observe_until_destroyed(self, app, lambda *_: self.update())
        observe_until_destroyed(self, app.transfers, lambda *_: self.update())
        theme.current().listeners.append(self.queue_draw)

    def _transfers(self):
        result = []
        for task in self.app.transfers.tasks:
            if not task.is_active:
                continue
            if self.pane.remote:
                if self.pane.remote.config.id == task.server_id:
                    result.append(task)
            elif self.pane.is_local:
                result.append(task)
        return result

    def update(self):
        running = self._transfers()
        indeterminate = bool(running) and sum(t.total_bytes for t in running) == 0
        if indeterminate and self._tick is None:
            self._tick = self.add_tick_callback(self._animate)
        elif not indeterminate and self._tick is not None:
            self.remove_tick_callback(self._tick)
            self._tick = None
        self.queue_draw()

    def _animate(self, widget, clock):
        self._sweep = (clock.get_frame_time() / 1_100_000) % 1.0
        self.queue_draw()
        return True

    def _draw(self, area, cr, width, height):
        active = self.app.active_side == self.pane.side and self.app.layout == LAYOUT_BOTH
        line = theme.color("accent" if active else "separator")
        cr.set_source_rgba(line.red, line.green, line.blue, line.alpha)
        cr.rectangle(0, 0, width, 2 if active else 1)
        cr.fill()
        running = self._transfers()
        if not running:
            return
        track, accent = theme.color("fillTrack"), theme.color("accent")
        cr.set_source_rgba(track.red, track.green, track.blue, track.alpha)
        cr.rectangle(0, 0, width, 2)
        cr.fill()
        total = sum(t.total_bytes for t in running)
        cr.set_source_rgba(accent.red, accent.green, accent.blue, accent.alpha)
        if total > 0:
            fraction = sum(t.done_bytes for t in running) / total
            cr.rectangle(0, 0, max(S(1), width * fraction), 2)
        else:
            bar = width * 0.25
            cr.rectangle(-bar + (width + bar) * self._sweep, 0, bar, 2)
        cr.fill()


class FavoritesBar(Gtk.Box):
    """Home · Downloads · Desktop · Documents shortcuts for the local pane, in a glass capsule."""

    def __init__(self, pane):
        super().__init__(spacing=S("05"))
        self.pane = pane
        self.add_css_class("bz-glass-pill")
        self.add_css_class("bz-favorites")
        self.set_valign(Gtk.Align.CENTER)
        home = resources.home()
        self.favorites = [
            (resources.user_name(), "house", home),
            ("Downloads", "circle-arrow-down", resources.xdg_folder(GLib.UserDirectory.DIRECTORY_DOWNLOAD, "Downloads")),
            ("Desktop", "monitor", resources.xdg_folder(GLib.UserDirectory.DIRECTORY_DESKTOP, "Desktop")),
            ("Documents", "file", resources.xdg_folder(GLib.UserDirectory.DIRECTORY_DOCUMENTS, "Documents")),
        ]
        self.buttons = []
        for title, icon, path in self.favorites:
            b = Gtk.Button()
            b.add_css_class("bz-fav")
            content = W.box(spacing=6)
            content.append(W.Icon(icon, SIZE["iconSm"]))
            text = Gtk.Label(label=title)
            content.append(text)
            b.set_child(content)
            b.set_tooltip_text(title)
            b.connect("clicked", lambda *_, p=path: pane.navigate(p))
            self.buttons.append((b, text, path))
            self.append(b)
        self.compact = False
        self.update()

    def set_compact(self, compact):
        """Drops the titles when the pane gets narrow."""
        if compact == self.compact:
            return
        self.compact = compact
        for b, text, _ in self.buttons:
            text.set_visible(not compact)
            (b.add_css_class if compact else b.remove_css_class)("compact")

    def update(self):
        for b, text, path in self.buttons:
            (b.add_css_class if self.pane.path == path else b.remove_css_class)("on")


class PaneTopBar(Gtk.CenterBox):
    def __init__(self, app, pane, view):
        super().__init__()
        self.app, self.pane, self.view = app, pane, view
        self.set_size_request(-1, TOP_HEIGHT)
        self.set_margin_start(S(3))
        self.set_margin_end(S(3))

        switcher = Gtk.MenuButton()
        switcher.add_css_class("bz-glass-button")
        self.switch_icon = W.Icon("laptop", SIZE["iconSm"])
        switcher.set_child(self.switch_icon)
        switcher.set_tooltip_text("Switch location")
        switcher.set_valign(Gtk.Align.CENTER)
        switcher.set_create_popup_func(lambda b: b.set_menu_model(self._location_menu()))
        switcher.set_menu_model(self._location_menu())
        self.set_start_widget(switcher)

        self.center = Gtk.Stack()
        self.center.set_hhomogeneous(False)
        self.tabs = W.Segmented([(SERVERS, "Servers", "globe", None), (QUICK_CONNECT, "Quick Connect", "zap", None)],
                                pane.browser_tab, lambda tab: app.show_browser(pane, tab))
        self.center.add_named(self.tabs, "tabs")
        self.chip = W.box(spacing=S(2), css=("bz-glass-pill", "bz-server-chip"))
        self.chip.set_valign(Gtk.Align.CENTER)
        self.center.add_named(self.chip, "server")
        self.favorites = FavoritesBar(pane)
        self.center.add_named(self.favorites, "favorites")
        self.set_center_widget(self.center)

        self.trailing = Gtk.Stack()
        self.trailing.add_named(W.glass_button("plus", "New Server", app.new_server), "new")
        self.trailing.add_named(W.glass_button("eject", "Disconnect", lambda: app.disconnect(pane)), "eject")
        blank = W.box()
        blank.set_size_request(SIZE["controlMd"], SIZE["controlMd"])
        self.trailing.add_named(blank, "blank")
        self.set_end_widget(self.trailing)
        self.update()

    def _location_menu(self):
        menu = Gio.Menu()
        top = Gio.Menu()
        top.append("This Computer", "pane.local")
        top.append("Servers", "pane.servers")
        top.append("Quick Connect", "pane.quick")
        menu.append_section(None, top)
        if self.app.store.servers:
            servers = Gio.Menu()
            for server in self.app.store.servers:
                servers.append(server.display_name, f"pane.connect::{server.id}")
            menu.append_section(None, servers)
        return menu

    def update(self):
        pane = self.pane
        self.switch_icon.set_icon("laptop" if pane.is_local else "globe")
        if pane.is_servers:
            self.tabs.select(pane.browser_tab)
            self.center.set_visible_child_name("tabs")
            self.trailing.set_visible_child_name("new")
        elif pane.remote:
            self._fill_chip(pane.remote.config)
            self.center.set_visible_child_name("server")
            self.trailing.set_visible_child_name("eject")
        else:
            self.favorites.update()
            self.center.set_visible_child_name("favorites")
            self.trailing.set_visible_child_name("blank")

    def _fill_chip(self, config):
        while self.chip.get_first_child():
            self.chip.remove(self.chip.get_first_child())
        self.chip.append(W.ServerAvatar(config, S(5)))
        self.chip.append(W.label(config.display_name, css=("bz-headline", "bz-text"), ellipsize=Pango.EllipsizeMode.END))
        plain = config.proto == Protocol.FTP
        lock = W.Icon("lock-open" if plain else "lock", SIZE["iconSm"], css=("bz-text3" if plain else "bz-success-text",))
        lock.set_can_target(True)
        lock.set_tooltip_text("Not encrypted (FTP)" if plain else f"Encrypted ({Protocol.SHORT[config.proto]})")
        self.chip.append(lock)


class PathBar(Gtk.Box):
    def __init__(self, app, pane):
        super().__init__(spacing=S(2))
        self.app, self.pane = app, pane
        self.set_size_request(-1, SIZE["tabbarHeight"])
        self.set_margin_start(S(3))
        self.set_margin_end(S(3))
        self.set_margin_bottom(6)

        pill = W.box(css=("bz-glass-pill",))
        pill.set_valign(Gtk.Align.CENTER)
        self.back = Gtk.Button()
        self.back.set_child(W.Icon("chevron-left", SIZE["iconMd"]))
        self.back.set_tooltip_text("Back")
        self.back.connect("clicked", lambda *_: pane.go_back())
        self.forward = Gtk.Button()
        self.forward.set_child(W.Icon("chevron-right", SIZE["iconMd"]))
        self.forward.set_tooltip_text("Forward")
        self.forward.connect("clicked", lambda *_: pane.go_forward())
        divider = W.box(css=("bz-pill-divider",))
        divider.set_valign(Gtk.Align.CENTER)
        pill.append(self.back)
        pill.append(divider)
        pill.append(self.forward)
        self.append(pill)

        root = Gtk.Button()
        root.add_css_class("bz-root")
        self.root_icon = W.Icon("hard-drive", SIZE["iconMd"])
        root.set_child(self.root_icon)
        root.set_tooltip_text("Go to root")
        root.connect("clicked", lambda *_: pane.navigate("/"))
        root.set_valign(Gtk.Align.CENTER)
        self.append(root)

        self.scroller = Gtk.ScrolledWindow()
        self.scroller.set_policy(Gtk.PolicyType.EXTERNAL, Gtk.PolicyType.NEVER)
        self.scroller.set_hexpand(True)
        self.crumbs = W.box(spacing=S("05"))
        self.crumbs.set_valign(Gtk.Align.CENTER)
        self.scroller.set_child(self.crumbs)
        self.append(self.scroller)

        self.view_menu = Gtk.MenuButton()
        self.view_menu.add_css_class("bz-glass-button")
        self.view_menu.add_css_class("wide")
        self.view_icon = W.Icon(VIEW_ICONS[pane.view_mode], SIZE["iconSm"])
        self.view_menu.set_child(self.view_icon)
        self.view_menu.set_tooltip_text("View options")
        self.view_menu.set_valign(Gtk.Align.CENTER)
        self.view_menu.set_create_popup_func(lambda b: b.set_menu_model(self._view_options()))
        self.view_menu.set_menu_model(self._view_options())
        self.append(self.view_menu)
        self.shown_path = None
        self.update()

    def _title(self, directory):
        pane = self.pane
        if directory == "/":
            return pane.remote.config.host if pane.remote else "/"
        if pane.is_local and directory == pane.source.home_path:
            return resources.user_name()
        return Path.name(directory)

    def _crumb_chain(self):
        """Inside the home folder the crumbs start at home, like Transmit."""
        chain = Path.chain(self.pane.path)
        home = self.pane.source.home_path if self.pane.is_local else None
        if home and self.pane.path.startswith(home):
            return [d for d in chain if len(d) >= len(home)]
        return chain

    def _view_options(self):
        menu = Gio.Menu()
        views = Gio.Menu()
        for mode in VIEW_MODES:
            views.append(VIEW_TITLES[mode], f"pane.view::{mode}")
        menu.append_section(None, views)
        hidden = Gio.Menu()
        hidden.append("Show Hidden Files", "pane.hidden")
        menu.append_section(None, hidden)
        actions = Gio.Menu()
        actions.append("New Folder", "pane.new-folder")
        actions.append("Refresh", "pane.refresh")
        if self.pane.is_local:
            actions.append("Show in Files", "pane.show-folder")
        if self.pane.remote:
            actions.append("Copy URL", "pane.copy-url")
        menu.append_section(None, actions)
        return menu

    def update(self):
        pane = self.pane
        if pane.source is None:
            return
        self.back.set_sensitive(bool(pane.back))
        self.forward.set_sensitive(bool(pane.forward))
        self.root_icon.set_icon("server" if pane.remote else "hard-drive")
        self.view_icon.set_icon(VIEW_ICONS[pane.view_mode])
        if pane.path == self.shown_path:
            return
        self.shown_path = pane.path
        while self.crumbs.get_first_child():
            self.crumbs.remove(self.crumbs.get_first_child())
        chain = self._crumb_chain()
        for index, directory in enumerate(chain):
            if index > 0:
                self.crumbs.append(W.Icon("chevron-right", 12, css=("bz-crumb-chevron",)))
            if index == len(chain) - 1:
                self.crumbs.append(self._current_folder_menu(self._title(directory)))
            else:
                crumb = Gtk.Button(label=self._title(directory))
                crumb.add_css_class("bz-crumb")
                crumb.connect("clicked", lambda *_, d=directory: pane.navigate(d))
                dnd.drop_target(crumb, self.app, pane, lambda d=directory: d,
                                on_hover=lambda on, c=crumb: (c.add_css_class if on else c.remove_css_class)("bz-drop-row"))
                self.crumbs.append(crumb)
        GLib.idle_add(self._scroll_to_end)

    def _scroll_to_end(self):
        adjustment = self.scroller.get_hadjustment()
        adjustment.set_value(adjustment.get_upper())
        return False

    def _current_folder_menu(self, title):
        menu = Gio.Menu()
        parents = Gio.Menu()
        for directory in reversed(Path.chain(self.pane.path)[:-1]):
            parents.append(self._title(directory), f"pane.navigate::{directory}")
        menu.append_section(None, parents)
        more = Gio.Menu()
        more.append("Go to Folder…", "pane.go-to-folder")
        more.append("Copy Path", "pane.copy-path")
        menu.append_section(None, more)
        button = Gtk.MenuButton()
        button.add_css_class("bz-crumb")
        content = W.box(spacing=S(1))
        content.append(Gtk.Label(label=title))
        content.append(W.Icon("chevron-down", 12, css=("bz-crumb-chevron",)))
        button.set_child(content)
        button.set_menu_model(menu)
        return button


class PaneStatusBar(Gtk.Box):
    def __init__(self, pane):
        super().__init__(spacing=S(2))
        self.pane = pane
        self.add_css_class("bz-statusbar")
        self.spinner = Gtk.Spinner()
        self.append(self.spinner)
        self.text = W.label("", css=("bz-num",))
        self.append(self.text)
        self.append(W.spacer())
        self.proto = W.box(spacing=S(1))
        self.lock = W.Icon("lock", 12)
        self.proto_text = Gtk.Label()
        self.proto.append(self.lock)
        self.proto.append(self.proto_text)
        self.append(self.proto)

    def update(self):
        pane = self.pane
        loading = pane.is_loading or any(c.is_loading for c in pane.columns)
        self.spinner.set_visible(loading)
        self.spinner.set_spinning(loading)
        self.text.set_label(pane.status_text if pane.source else "")
        self.proto.set_visible(pane.remote is not None)
        if pane.remote:
            proto = pane.remote.config.proto
            self.lock.set_icon("lock-open" if proto == Protocol.FTP else "lock")
            self.proto_text.set_label(Protocol.SHORT[proto])


class PaneView(Gtk.Overlay):
    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.add_css_class("bz-pane")
        self._install_actions()

        column = W.vbox()
        header = W.vbox(css=("bz-pane-header",))
        self.top = PaneTopBar(app, pane, self)
        header.append(self.top)
        self.second = Gtk.Stack()
        self.second.set_vhomogeneous(True)
        self.path_bar = PathBar(app, pane)
        self.second.add_named(self.path_bar, "path")
        self.second.add_named(ServersBar(app, pane), "servers")
        header.append(self.second)
        column.append(header)
        column.append(PaneEdge(app, pane))

        self.content = Gtk.Stack()
        self.content.set_vexpand(True)
        self.content.set_transition_type(Gtk.StackTransitionType.CROSSFADE)
        self.content.set_transition_duration(theme.MOTION["fast"])
        self.content.add_named(ServersView(app, pane), "servers")
        self.content.add_named(QuickConnectView(app, pane), "quick")
        self.files = Gtk.Overlay()
        self.files.add_css_class("bz-bg-content")
        self.content.add_named(self.files, "files")
        column.append(self.content)
        self.status = PaneStatusBar(pane)
        column.append(self.status)
        # The favourites drop their titles when the pane gets narrow.
        breakpoints = Adw.BreakpointBin()
        breakpoints.set_size_request(280, 200)
        breakpoints.set_child(column)
        narrow = Adw.Breakpoint.new(Adw.BreakpointCondition.parse("max-width: 600px"))
        narrow.connect("apply", lambda *_: self.top.favorites.set_compact(True))
        narrow.connect("unapply", lambda *_: self.top.favorites.set_compact(False))
        breakpoints.add_breakpoint(narrow)
        self.set_child(breakpoints)

        self.error = W.box(css=("bz-bg-content",))
        self.error.set_hexpand(True)
        self.error.set_vexpand(True)
        self.error.set_visible(False)
        self.files.add_overlay(self.error)
        self.banner = W.box(css=("bz-drop-banner",))
        self.banner.set_can_target(False)
        self.banner.set_visible(False)
        self.banner_label = W.label("", css=("bz-glass", "bz-drop-label"), xalign=0.5)
        self.banner_label.set_valign(Gtk.Align.END)
        self.banner_label.set_halign(Gtk.Align.CENTER)
        self.banner_label.set_hexpand(True)
        self.banner_label.set_margin_bottom(S(4))
        self.banner.append(self.banner_label)
        self.files.add_overlay(self.banner)
        dnd.drop_target(self.files, app, pane, lambda: pane.path, on_hover=self._show_banner)

        self.view = None
        self.view_mode = None
        self.connecting = None
        self.connecting_attempt = None

        click = Gtk.GestureClick()
        click.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        click.set_button(0)
        click.connect("pressed", lambda *_: app.set_active(pane.side))
        self.add_controller(click)

        observe_until_destroyed(self, pane, self._changed)
        observe_until_destroyed(self, app.store, lambda *_: self.top.update())
        self._changed(pane, {"*"})

    def _install_actions(self):
        app, pane = self.app, self.pane
        group = Gio.SimpleActionGroup()

        def add(name, handler, parameter=None):
            action = Gio.SimpleAction.new(name, GLib.VariantType.new(parameter) if parameter else None)
            action.connect("activate", lambda a, p: handler(p.unpack() if p is not None else None))
            group.add_action(action)

        add("local", lambda _: app.show_local(pane))
        add("servers", lambda _: app.show_browser(pane, SERVERS))
        add("quick", lambda _: app.show_browser(pane, QUICK_CONNECT))
        add("connect", lambda sid: app.store.server(sid) and app.connect(app.store.server(sid), pane), "s")
        add("navigate", lambda d: pane.navigate(d), "s")
        add("go-to-folder", lambda _: app.set(go_to_folder=pane.side))
        add("copy-path", lambda _: desktop.copy_text(pane.path))
        add("new-folder", lambda _: app.create_folder(pane))
        add("refresh", lambda _: pane.reload())
        add("show-folder", lambda _: desktop.open_folder(pane.path))

        def copy_url(_):
            config = pane.remote.config
            scheme = "sftp" if config.proto == Protocol.SFTP else "ftps" if config.proto == Protocol.FTPS else "ftp"
            desktop.copy_text(f"{scheme}://{config.host}{pane.path}")
        add("copy-url", copy_url)

        view = Gio.SimpleAction.new_stateful("view", GLib.VariantType.new("s"), GLib.Variant("s", pane.view_mode))
        view.connect("activate", lambda a, p: setattr(pane, "view_mode", p.unpack()))
        group.add_action(view)
        self.view_action = view
        hidden = Gio.SimpleAction.new_stateful("hidden", None, GLib.Variant("b", settings.show_hidden))
        hidden.connect("activate", lambda a, p: setattr(settings, "show_hidden", not settings.show_hidden))
        group.add_action(hidden)
        self.hidden_action = hidden
        observe_until_destroyed(self, settings, lambda *_: hidden.set_state(GLib.Variant("b", settings.show_hidden)))
        self.insert_action_group("pane", group)

    def _changed(self, pane, names):
        everything = "*" in names
        if everything or names & {"source", "browser_tab", "path", "view_mode", "connecting"}:
            self.top.update()
        if pane.is_servers:
            self.second.set_visible_child_name("servers")
            self.content.set_visible_child_name("quick" if pane.browser_tab == QUICK_CONNECT else "servers")
        else:
            self.second.set_visible_child_name("path")
            self.path_bar.update()
            self._ensure_view()
            self.content.set_visible_child_name("files")
        self.view_action.set_state(GLib.Variant("s", pane.view_mode))
        self.status.set_visible(not pane.is_servers)
        self.status.update()
        if everything or names & {"error", "items", "path", "source"}:
            self._update_error()
        if everything or "connecting" in names:
            self._update_connecting()

    def _ensure_view(self):
        if self.view is not None and self.view_mode == self.pane.view_mode:
            return
        if self.view is not None:
            release_observers(self.view)
            self.files.set_child(None)
            self.view = None
        self.view_mode = self.pane.view_mode
        view_class = {LIST: FileListView, COLUMNS: ColumnBrowser, ICONS: IconGridView}[self.view_mode]
        self.view = view_class(self.app, self.pane)
        self.files.set_child(self.view)

    def _update_error(self):
        error = self.pane.error
        while self.error.get_first_child():
            self.error.remove(self.error.get_first_child())
        self.error.set_visible(bool(error) and not self.pane.is_servers)
        if error:
            state = W.empty_state("triangle-alert", "Couldn’t open folder", error,
                                  [W.button("Try Again", "primary", on_click=self.pane.reload)])
            state.set_hexpand(True)
            self.error.append(state)

    def _update_connecting(self):
        attempt = self.pane.connecting
        if attempt is self.connecting_attempt:
            return
        if self.connecting:
            self.connecting.stop()
            self.remove_overlay(self.connecting)
            self.connecting = None
        self.connecting_attempt = attempt
        if attempt:
            self.connecting = ConnectingOverlay(attempt, lambda: self.app.cancel_connect(self.pane))
            self.add_overlay(self.connecting)

    def _show_banner(self, on):
        if self.pane.source is None:
            return
        name = Path.name(self.pane.path)
        self.banner_label.set_label(f"Upload to “{name}”" if self.pane.remote else f"Drop into “{name}”")
        self.banner.set_visible(on)

    def focus_content(self):
        if self.view is not None and hasattr(self.view, "focus_view"):
            self.view.focus_view()
