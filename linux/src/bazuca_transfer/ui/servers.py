"""The Servers pane: saved servers as cards or a list, and Quick Connect."""
import os
import uuid

from gi.repository import Gdk, Gio, GLib, Gtk, Pango

from .. import resources
from ..aio import observe_until_destroyed
from ..models import Format, Protocol, ServerConfig
from ..settings import settings
from . import widgets as W
from .context_menu import right_click

S = W.S
SIZE = W.SIZE


def choose_file(parent, title, folder=None, on_chosen=None, image=False):
    """A file chooser (the portal's inside Flatpak)."""
    if hasattr(Gtk, "FileDialog"):
        dialog = Gtk.FileDialog(title=title, modal=True)
        if folder and os.path.isdir(folder):
            dialog.set_initial_folder(Gio.File.new_for_path(folder))
        if image:
            images = Gtk.FileFilter(name="Images")
            images.add_mime_type("image/*")
            filters = Gio.ListStore(item_type=Gtk.FileFilter)
            filters.append(images)
            dialog.set_filters(filters)

        def done(d, result):
            try:
                file = d.open_finish(result)
            except GLib.Error:
                return
            if file and file.get_path():
                on_chosen(file.get_path())
        dialog.open(parent, None, done)
        return
    chooser = Gtk.FileChooserNative(title=title, transient_for=parent, action=Gtk.FileChooserAction.OPEN)
    if folder and os.path.isdir(folder):
        chooser.set_current_folder(Gio.File.new_for_path(folder))

    def response(c, code):
        if code == Gtk.ResponseType.ACCEPT and c.get_file():
            on_chosen(c.get_file().get_path())
    chooser.connect("response", response)
    chooser.show()
    parent._chooser = chooser


class KeyFileField(Gtk.Box):
    """Shows a chosen private key file, with Choose… / clear."""

    def __init__(self, path, on_change):
        super().__init__(spacing=S(2))
        self.set_hexpand(True)
        self.on_change = on_change
        self.icon = W.Icon("key-round", SIZE["iconMd"])
        self.append(self.icon)
        self.text = W.label("", ellipsize=Pango.EllipsizeMode.MIDDLE)
        self.text.set_hexpand(True)
        self.append(self.text)
        self.clear = Gtk.Button()
        self.clear.add_css_class("bz-close")
        self.clear.set_child(W.Icon("circle-x", SIZE["iconMd"]))
        self.clear.set_tooltip_text("Use ssh-agent and ~/.ssh keys")
        self.clear.connect("clicked", lambda *_: self.set_path(None))
        self.append(self.clear)
        self.append(W.button("Choose…", size="small", on_click=self._choose))
        self.set_path(path, notify=False)

    def set_path(self, path, notify=True):
        self.path = path
        self.text.set_label(path or "ssh-agent and ~/.ssh keys")
        for c in ("bz-text", "bz-text3", "bz-mono", "bz-body"):
            self.text.remove_css_class(c)
        self.text.add_css_class("bz-text" if path else "bz-text3")
        self.text.add_css_class("bz-mono" if path else "bz-body")
        for c in ("bz-success-text", "bz-text3"):
            self.icon.remove_css_class(c)
        self.icon.add_css_class("bz-success-text" if path else "bz-text3")
        self.clear.set_visible(path is not None)
        if notify:
            self.on_change(path)

    def _choose(self):
        choose_file(self.get_root(), "Choose a private key", os.path.expanduser("~/.ssh"),
                    lambda p: self.set_path(resources.abbreviate(p)))


class ServerCard(Gtk.Box):
    """.bz-card with the server's avatar, name, host and protocol."""

    def __init__(self, server, selected, connecting):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=S(2))
        self.server = server
        self.add_css_class("bz-card")
        if selected:
            self.add_css_class("selected")
        self.set_size_request(150, -1)
        avatar = Gtk.Overlay()
        avatar.set_child(W.ServerAvatar(server, SIZE["avatarLarge"]))
        if connecting:
            scrim = W.box(css=("bz-scrim", "bz-avatar", W.tile_radius_class(SIZE["avatarLarge"])))
            avatar.add_overlay(scrim)
            spinner = Gtk.Spinner()
            spinner.start()
            spinner.set_halign(Gtk.Align.CENTER)
            spinner.set_valign(Gtk.Align.CENTER)
            avatar.add_overlay(spinner)
        avatar.set_halign(Gtk.Align.CENTER)
        self.append(avatar)
        texts = W.vbox(spacing=S("05"))
        name = W.label(server.display_name, css=("bz-headline", "bz-text"), xalign=0.5, ellipsize=Pango.EllipsizeMode.END)
        host = W.label(server.host, css=("bz-caption", "bz-mono", "bz-text3"), xalign=0.5,
                       ellipsize=Pango.EllipsizeMode.MIDDLE)
        for text in (name, host):
            text.set_max_width_chars(20)  # at most 200 wide; longer names and hosts are cut
            texts.append(text)
        self.append(texts)
        tag = W.badge(Protocol.SHORT[server.proto], mono=True)
        tag.set_halign(Gtk.Align.CENTER)
        self.append(tag)
        self.set_tooltip_text("Double-click to connect")


class ServerRow(Gtk.Box):
    """BZListRow: avatar, name, user@host, when it was last used, protocol."""

    def __init__(self, server, selected, connecting):
        super().__init__(spacing=S(3))
        self.server = server
        self.add_css_class("bz-list-row")
        if selected:
            self.add_css_class("selected")
        avatar = Gtk.Overlay()
        avatar.set_child(W.ServerAvatar(server, SIZE["avatar"]))
        if connecting:
            spinner = Gtk.Spinner()
            spinner.start()
            avatar.add_overlay(spinner)
        self.append(avatar)
        texts = W.vbox(spacing=S("05"))
        texts.set_valign(Gtk.Align.CENTER)
        texts.set_hexpand(True)
        texts.append(W.label(server.display_name, css=("bz-headline", "bz-text"), ellipsize=Pango.EllipsizeMode.END))
        texts.append(W.label(f"{server.username}@{server.host}", css=("bz-caption", "bz-mono", "bz-text2"),
                             ellipsize=Pango.EllipsizeMode.MIDDLE))
        self.append(texts)
        if server.last_used:
            self.append(W.label(Format.relative(server.last_used), css=("bz-caption", "bz-text3")))
        tag = W.badge(Protocol.SHORT[server.proto], mono=True)
        holder = W.box(children=[tag])
        holder.set_size_request(S(12) + S(1), -1)
        holder.set_halign(Gtk.Align.END)
        tag.set_halign(Gtk.Align.END)
        tag.set_hexpand(True)
        self.append(holder)
        self.set_tooltip_text("Double-click to connect")


class ServersView(Gtk.Stack):
    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.selected = None
        self.menu_server = None
        group = Gio.SimpleActionGroup()
        for name, handler in (("connect", lambda s: app.connect(s, pane)),
                              ("connect-other", lambda s: app.connect(s, app.other(pane))),
                              ("edit", lambda s: app.set(editing_server=s)),
                              ("duplicate", self._duplicate),
                              ("delete", lambda s: app.store.remove(s))):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda *_, h=handler: self.menu_server and h(self.menu_server))
            group.add_action(action)
        self.insert_action_group("srv", group)

        self.flow = Gtk.FlowBox()
        self.flow.add_css_class("bz-server-grid")
        self.flow.set_selection_mode(Gtk.SelectionMode.NONE)
        self.flow.set_homogeneous(True)
        self.flow.set_column_spacing(S(3))
        self.flow.set_row_spacing(S(3))
        self.flow.set_max_children_per_line(12)
        self.flow.set_valign(Gtk.Align.START)
        self.flow.set_halign(Gtk.Align.START)  # cards at their own width (150–200, like the Mac), not stretched
        grid_scroller = Gtk.ScrolledWindow()
        grid_scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        grid_scroller.set_child(self.flow)
        self.add_named(grid_scroller, "grid")

        self.listbox = Gtk.ListBox()
        self.listbox.add_css_class("bz-server-list")
        self.listbox.set_selection_mode(Gtk.SelectionMode.NONE)
        self.listbox.set_valign(Gtk.Align.START)
        list_scroller = Gtk.ScrolledWindow()
        list_scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        list_scroller.set_child(self.listbox)
        self.add_named(list_scroller, "list")

        self.add_named(W.empty_state(
            "globe", "No servers yet", "Add a server, or import your FileZilla sites.",
            [W.button("Import from FileZilla", on_click=self._import),
             W.button("New Server…", "primary", on_click=app.new_server)]), "empty")

        observe_until_destroyed(self, app.store, lambda *_: self.rebuild())
        observe_until_destroyed(self, settings, lambda _, names: self.rebuild() if "servers_layout" in names else None)
        observe_until_destroyed(self, pane, lambda _, names: self.rebuild()
                                if names & {"server_query", "connecting", "*"} else None)
        self.rebuild()

    def _import(self):
        added = self.app.store.import_from_filezilla()
        if added == 0:
            self.app.show_message("Import from FileZilla", "No new sites found.")

    def _duplicate(self, server):
        self.app.store.upsert(server.copy(id=str(uuid.uuid4()).upper(), nickname=server.nickname + " Copy",
                                          icon_file=None))

    @property
    def servers(self):
        query = self.pane.server_query.casefold()
        servers = self.app.store.servers
        if not query:
            return servers
        return [s for s in servers if query in s.display_name.casefold() or query in s.host.casefold()]

    def rebuild(self):
        if not self.app.store.servers:
            self.set_visible_child_name("empty")
            return
        connecting = self.pane.connecting.server.id if self.pane.connecting else None
        grid = settings.servers_layout != "list"
        container = self.flow if grid else self.listbox
        for child in list(self._children(container)):
            container.remove(child)
        self.widgets = {}
        for server in self.servers:
            widget = (ServerCard if grid else ServerRow)(server, server.id == self.selected, server.id == connecting)
            self._interactive(widget, server)
            self.widgets[server.id] = widget
            container.append(widget)
        self.set_visible_child_name("grid" if grid else "list")

    def _select(self, server_id):
        self.selected = server_id
        for sid, widget in getattr(self, "widgets", {}).items():
            (widget.add_css_class if sid == server_id else widget.remove_css_class)("selected")

    @staticmethod
    def _children(widget):
        child = widget.get_first_child()
        while child:
            yield child
            child = child.get_next_sibling()

    def _interactive(self, widget, server):
        click = Gtk.GestureClick()

        def pressed(gesture, n, x, y):
            self.app.set_active(self.pane.side)
            if n >= 2:
                self.app.connect(server, self.pane)
            else:
                self._select(server.id)
        click.connect("pressed", pressed)
        widget.add_controller(click)
        right_click(widget, lambda x, y: self._menu(widget, x, y, server))

    def _menu(self, widget, x, y, server):
        self.menu_server = server
        menu = Gio.Menu()
        top = Gio.Menu()
        top.append("Connect", "srv.connect")
        top.append("Connect in Other Pane", "srv.connect-other")
        menu.append_section(None, top)
        middle = Gio.Menu()
        middle.append("Edit…", "srv.edit")
        middle.append("Duplicate", "srv.duplicate")
        menu.append_section(None, middle)
        last = Gio.Menu()
        last.append("Delete", "srv.delete")
        menu.append_section(None, last)
        popover = Gtk.PopoverMenu.new_from_model(menu)
        popover.set_has_arrow(False)
        popover.set_parent(widget)
        rect = Gdk.Rectangle()
        rect.x, rect.y, rect.width, rect.height = int(x), int(y), 1, 1
        popover.set_pointing_to(rect)
        popover.connect("closed", lambda p: GLib.idle_add(lambda: p.unparent() if p.get_parent() else None))
        popover.popup()


class ServersBar(Gtk.Stack):
    """The Servers pane's second header row (where file panes have the path bar): count, filter and grid/list.
    Quick Connect shows a short hint instead."""

    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.set_size_request(-1, SIZE["tabbarHeight"])
        row = W.box(spacing=S(2))
        row.set_margin_start(S(4))
        row.set_margin_end(S(3))
        row.set_margin_bottom(6)
        self.count = W.section_title("")
        row.append(self.count)
        row.append(W.spacer())
        search = Gtk.SearchEntry()
        search.add_css_class("bz-search")
        search.set_placeholder_text("Filter")
        search.set_size_request(160, -1)
        search.set_valign(Gtk.Align.CENTER)
        search.connect("search-changed", lambda e: pane.set(server_query=e.get_text()))
        row.append(search)
        self.layout = W.Segmented([("grid", None, "layout-grid", "Icons"), ("list", None, "list", "List")],
                                  settings.servers_layout, lambda v: setattr(settings, "servers_layout", v))
        row.append(self.layout)
        self.add_named(row, "servers")
        hint = W.label("Connect once, or add the server to your list", css=("bz-callout", "bz-text2"), xalign=0.5)
        hint.set_margin_bottom(6)
        self.add_named(hint, "quick")
        observe_until_destroyed(self, app.store, lambda *_: self.update())
        observe_until_destroyed(self, pane, lambda *_: self.update())
        observe_until_destroyed(self, settings, lambda *_: self.layout.select(settings.servers_layout))
        self.update()

    def update(self):
        count = len(self.app.store.servers)
        self.count.set_label(f"{count} SERVER{'' if count == 1 else 'S'}")
        self.set_visible_child_name("servers" if self.pane.browser_tab != "quickConnect" else "quick")


class QuickConnectView(Gtk.ScrolledWindow):
    def __init__(self, app, pane):
        super().__init__()
        self.app, self.pane = app, pane
        self.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.server = ServerConfig(initial_path="")
        self.password = ""
        content = W.vbox()
        content.set_margin_start(S(8))
        content.set_margin_end(S(8))
        content.set_margin_bottom(S(8))
        head = W.vbox(spacing=S(3))
        head.set_margin_top(S(10))
        head.set_margin_bottom(S(6))
        self.proto_icon = W.ProtocolIcon(Protocol.FTP, S(16))
        head.append(self.proto_icon)
        self.title = W.label("", css=("bz-title1", "bz-text"), xalign=0.5)
        head.append(self.title)
        content.append(head)

        form = W.FormGroup()
        self.proto = W.dropdown([(p, Protocol.LABELS[p]) for p in Protocol.ALL], Protocol.FTP, self._set_proto)
        form.row("Protocol", self.proto, W.spacer())
        self.host = W.field(placeholder="ftp.example.com", mono=True, on_change=lambda t: self._edit(host=t),
                            on_activate=lambda: self._connect(False))
        self.port = W.field("21", mono=True, width=S(16), on_change=self._set_port)
        form.row("Address", self.host, W.label("Port", css=("bz-callout", "bz-text2")), self.port)
        form.row("User Name", W.field(on_change=lambda t: self._edit(username=t), on_activate=lambda: self._connect(False)))
        self.pw = W.field(password=True, on_change=lambda t: setattr(self, "password", t),
                          on_activate=lambda: self._connect(False))
        form.row("Password", self.pw)
        self.key_row = form.row("Key", KeyFileField(None, lambda p: self._edit(private_key_path=p)))
        self.path = W.field(placeholder="/", mono=True, on_change=lambda t: self._edit(initial_path=t),
                            on_activate=lambda: self._connect(False))
        form.row("Remote Path", self.path)
        content.append(form)

        buttons = W.box(spacing=S(2))
        buttons.set_margin_top(S(6))
        buttons.set_halign(Gtk.Align.END)
        self.add_button = W.button("Add to Servers", size="large", on_click=lambda: self._connect(True))
        self.connect_button = W.button("Connect", "primary", size="large", on_click=lambda: self._connect(False))
        buttons.append(self.add_button)
        buttons.append(self.connect_button)
        content.append(buttons)
        self.set_child(W.clamp(content, 480))
        self._update()

    def _edit(self, **changes):
        self.server = self.server.copy(**changes)
        self._update()

    def _set_port(self, text):
        try:
            self.server = self.server.copy(port=int(text))
        except ValueError:
            pass

    def _set_proto(self, proto):
        old = self.server.proto
        if self.server.port == Protocol.PORTS[old]:
            self.port.set_text(str(Protocol.PORTS[proto]))
        self.server = self.server.copy(proto=proto, port=int(self.port.get_text() or Protocol.PORTS[proto]))
        self._update()

    def _update(self):
        proto = self.server.proto
        self.proto_icon.set_proto(proto)
        self.title.set_label(f"Connect via {Protocol.SHORT[proto]}")
        self.pw.set_property("placeholder-text", "Optional with SSH keys" if proto == Protocol.SFTP else "")
        self.path.set_placeholder_text("Home folder" if proto == Protocol.SFTP else "/")
        self.key_row.set_visible(proto == Protocol.SFTP)
        valid = bool(self.server.host.strip())
        self.add_button.set_sensitive(valid)
        self.connect_button.set_sensitive(valid)

    def _connect(self, save):
        if not self.server.host.strip():
            return
        host = self.server.host.strip()
        config = self.server.copy(id=str(uuid.uuid4()).upper(), host=host,
                                  initial_path=ServerConfig.normalized_start_path(self.server.initial_path,
                                                                                  self.server.proto),
                                  nickname=self.server.nickname or host,
                                  username=self.server.username or "anonymous",
                                  color_index=len(self.app.store.servers))
        self.app.quick_connect(config, self.password, save, self.pane)
