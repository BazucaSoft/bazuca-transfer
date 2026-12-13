"""Sheets: the server editor, the password request and Go to Folder."""
from gi.repository import Adw, Gdk, Gio, GLib, Gtk, Pango

from ..aio import in_thread
from ..models import Protocol, ServerConfig
from ..store import Keyring, ServerIcons
from . import widgets as W
from .servers import KeyFileField, choose_file

S = W.S
SIZE = W.SIZE
SHEET_WIDTH = 520  # from Pólvora's 480–560 range


class Sheet(Adw.Dialog):
    def __init__(self, width=SHEET_WIDTH):
        super().__init__()
        self.add_css_class("bz-sheet")
        self.set_content_width(width)
        self.set_follows_content_size(True) if hasattr(self, "set_follows_content_size") else None
        self.body = W.vbox(css=("bz-sheet-body",))
        self.set_child(self.body)

    def footer(self, *buttons):
        """.bz-sheet-footer: buttons on the window background, under a hairline."""
        row = W.box(spacing=S(2), css=("bz-sheet-footer",))
        for button in buttons:
            row.append(button)
        self.body.append(row)
        return row


class ProtocolTile(Gtk.Button):
    def __init__(self, proto, on_click):
        super().__init__()
        self.add_css_class("bz-protocol-tile")
        content = W.vbox(spacing=6)
        content.set_valign(Gtk.Align.CENTER)
        content.append(W.ProtocolIcon(proto, S(8)))
        self.text = W.label(Protocol.LABELS[proto], css=("bz-caption",), xalign=0.5, wrap=True, lines=2,
                            justify=Gtk.Justification.CENTER)
        content.append(self.text)
        self.set_child(content)
        self.set_hexpand(True)
        self.connect("clicked", lambda *_: on_click(proto))

    def set_selected(self, selected):
        (self.add_css_class if selected else self.remove_css_class)("selected")


class ServerEditor(Sheet):
    def __init__(self, app, server):
        super().__init__()
        self.app = app
        self.server = server
        self.password = ""
        self.original_icon = server.icon_file  # swapped icons are only deleted on Save
        self.is_new = app.store.server(server.id) is None
        self.saved = False

        head = W.box(spacing=S(3))
        head.set_margin_start(S(5))
        head.set_margin_end(S(5))
        head.set_margin_top(S(5))
        head.set_margin_bottom(S(4))
        self.avatar = W.ServerAvatar(server, SIZE["avatarLarge"])
        picker = Gtk.MenuButton()
        picker.add_css_class("bz-plain")
        picker.set_child(self.avatar)
        picker.set_tooltip_text("Click to choose an image, or drop one here")
        picker.set_create_popup_func(lambda b: b.set_menu_model(self._avatar_menu()))
        picker.set_menu_model(self._avatar_menu())
        drop = Gtk.DropTarget.new(Gdk.FileList, Gdk.DragAction.COPY)
        drop.connect("drop", self._dropped_image)
        picker.add_controller(drop)
        group = Gio.SimpleActionGroup()
        choose = Gio.SimpleAction.new("choose-image", None)
        choose.connect("activate", lambda *_: choose_file(self.get_root(), f"Choose an image for “{self.server.display_name}”",
                                                          on_chosen=self._use_image, image=True))
        group.add_action(choose)
        initials = Gio.SimpleAction.new("initials", None)
        initials.connect("activate", lambda *_: self._edit(icon_file=None))
        group.add_action(initials)
        self.insert_action_group("editor", group)
        head.append(picker)
        titles = W.vbox(spacing=S("05"))
        titles.set_valign(Gtk.Align.CENTER)
        titles.set_hexpand(True)
        self.title = W.label("", css=("bz-title2", "bz-text"), ellipsize=Pango.EllipsizeMode.END)
        self.subtitle = W.label("", ellipsize=Pango.EllipsizeMode.MIDDLE)
        titles.append(self.title)
        titles.append(self.subtitle)
        head.append(titles)
        swatches = W.box(spacing=6)
        self.swatches = []
        from .. import theme
        for index, name in enumerate(theme.SERVER_LABELS):
            b = Gtk.Button()
            b.add_css_class("bz-swatch")
            ring = W.box(css=("bz-swatch-ring",))
            dot = W.box(css=("bz-swatch-dot", f"bz-label-{name}"))
            ring.append(dot)
            ring.set_valign(Gtk.Align.CENTER)
            b.set_child(ring)
            b.set_tooltip_text(name.capitalize())
            b.connect("clicked", lambda *_, i=index: self._edit(color_index=i))
            self.swatches.append(ring)
            swatches.append(b)
        head.append(swatches)
        self.body.append(head)

        middle = W.vbox(spacing=S(4))
        middle.set_margin_start(S(5))
        middle.set_margin_end(S(5))
        middle.set_margin_bottom(S(5))
        tiles = W.box(spacing=S(2))
        tiles.set_homogeneous(True)
        self.tiles = {}
        for proto in Protocol.ALL:
            tile = ProtocolTile(proto, self._set_proto)
            self.tiles[proto] = tile
            tiles.append(tile)
        middle.append(tiles)

        form = W.FormGroup()
        form.row("Name", W.field(server.nickname, "My Website", on_change=lambda t: self._edit(nickname=t),
                                 on_activate=lambda: self._save(False)))
        self.port = W.field(str(server.port), mono=True, width=S(16), on_change=self._set_port)
        self.port.set_tooltip_text("Port")
        form.row("Address", W.field(server.host, "ftp.example.com", mono=True, on_change=lambda t: self._edit(host=t),
                                    on_activate=lambda: self._save(False)), self.port)
        form.row("User Name", W.field(server.username, on_change=lambda t: self._edit(username=t),
                                      on_activate=lambda: self._save(False)))
        self.pw = W.field(password=True, on_change=lambda t: setattr(self, "password", t),
                          on_activate=lambda: self._save(False))
        form.row("Password", self.pw)
        self.key_row = form.row("Key", KeyFileField(server.private_key_path, lambda p: self._edit(private_key_path=p)))
        self.path = W.field(server.initial_path, mono=True, on_change=lambda t: self._edit(initial_path=t),
                            on_activate=lambda: self._save(False))
        form.row("Remote Path", self.path)
        verify = Gtk.Switch()
        verify.set_active(server.verify_certificate)
        verify.set_valign(Gtk.Align.CENTER)
        verify.connect("notify::active", lambda s, _: self._edit(verify_certificate=s.get_active()))
        self.cert_row = form.row("Certificate", W.label("Verify", css=("bz-body", "bz-text")), verify, W.spacer())
        middle.append(form)
        self.body.append(middle)

        buttons = []
        if not self.is_new:
            buttons.append(W.button("Delete", "danger", on_click=self._delete))
        buttons.append(W.spacer())
        buttons.append(W.button("Cancel", on_click=self.close))
        self.save_connect = W.button("Save & Connect", on_click=lambda: self._save(True))
        self.save_button = W.button("Save", "primary", on_click=lambda: self._save(False))
        buttons += [self.save_connect, self.save_button]
        self.footer(*buttons)
        self.set_default_widget(self.save_button) if hasattr(self, "set_default_widget") else None
        self.connect("closed", self._closed)
        self._update()

    def _avatar_menu(self):
        menu = Gio.Menu()
        menu.append("Choose Image…", "editor.choose-image")
        if self.server.icon_file:
            menu.append("Use Initials", "editor.initials")
        return menu

    def _dropped_image(self, target, value, x, y):
        files = value.get_files() if hasattr(value, "get_files") else []
        if files and files[0].get_path():
            self._use_image(files[0].get_path())
            return True
        return False

    def _use_image(self, path):
        file = ServerIcons.store(path)
        if file:
            if self.server.icon_file and self.server.icon_file != self.original_icon:
                ServerIcons.remove(self.server.icon_file)
            self._edit(icon_file=file)

    def _edit(self, **changes):
        self.server = self.server.copy(**changes)
        self._update()

    def _set_port(self, text):
        try:
            self.server = self.server.copy(port=int(text))
        except ValueError:
            pass

    def _set_proto(self, proto):
        if self.server.port == Protocol.PORTS[self.server.proto]:
            self.port.set_text(str(Protocol.PORTS[proto]))
        self._edit(proto=proto)

    def _update(self):
        server = self.server
        self.avatar.update(server)
        self.title.set_label("New Server" if self.is_new else server.display_name)
        self.subtitle.set_label(server.host or "Choose a protocol and enter the details.")
        for c in ("bz-mono", "bz-callout"):
            self.subtitle.remove_css_class(c)
        self.subtitle.add_css_class("bz-mono" if server.host else "bz-callout")
        self.subtitle.add_css_class("bz-text2")
        for index, ring in enumerate(self.swatches):
            (ring.add_css_class if index == server.color_index % len(self.swatches) else ring.remove_css_class)("on")
        for proto, tile in self.tiles.items():
            tile.set_selected(proto == server.proto)
        sftp = server.proto == Protocol.SFTP
        self.pw.set_property("placeholder-text", ("Optional with SSH keys" if sftp else "") if self.is_new else "Unchanged")
        self.pw.set_tooltip_text("Password, or the passphrase of the private key" if sftp else None)
        self.path.set_placeholder_text("Home folder" if sftp else "/")
        self.key_row.set_visible(sftp)
        self.cert_row.set_visible(server.proto in (Protocol.FTPES, Protocol.FTPS))
        valid = bool(server.host.strip())
        self.save_button.set_sensitive(valid)
        self.save_connect.set_sensitive(valid)

    def _save(self, connect):
        server = self.server
        if not server.host.strip():
            return
        host = server.host.strip()
        server = server.copy(host=host, initial_path=ServerConfig.normalized_start_path(server.initial_path, server.proto),
                             nickname=server.nickname or host, username=server.username or "anonymous")
        if self.original_icon != server.icon_file:
            ServerIcons.remove(self.original_icon)
        self.app.store.upsert(server)
        if self.password:
            Keyring._memory[server.id] = self.password
            in_thread(Keyring.save, self.password, server)
        self.saved = True
        self.close()
        if connect:
            target = self.app.right if self.app.right.is_servers else self.app.active_pane
            self.app.connect(server, target)

    def _delete(self):
        self.saved = True
        self.app.store.remove(self.server)
        self.close()

    def _closed(self, *_):
        if not self.saved and self.server.icon_file != self.original_icon:
            ServerIcons.remove(self.server.icon_file)
        self.app.set(editing_server=None)


class PasswordSheet(Sheet):
    def __init__(self, app, request):
        super().__init__(480)
        self.app, self.request = app, request
        content = W.vbox(spacing=S(4))
        content.set_margin_start(S(6))
        content.set_margin_end(S(6))
        content.set_margin_top(S(6))
        content.set_margin_bottom(S(6))
        content.append(W.ServerAvatar(request.server, SIZE["avatarLarge"]))
        titles = W.vbox(spacing=S(1))
        titles.append(W.label(f"Log in to {request.server.display_name}", css=("bz-title2", "bz-text"), xalign=0.5,
                              wrap=True, justify=Gtk.Justification.CENTER))
        titles.append(W.label(request.server.host, css=("bz-mono", "bz-text2"), xalign=0.5))
        content.append(titles)
        if request.hint:
            hint = W.box(spacing=6, css=("bz-warning-text",))
            hint.set_halign(Gtk.Align.CENTER)
            hint.append(W.Icon("triangle-alert", SIZE["iconSm"]))
            hint.append(W.label(request.hint, css=("bz-callout",), wrap=True))
            content.append(hint)
        fields = W.vbox(spacing=S(2))
        fields.set_size_request(300, -1)
        fields.set_halign(Gtk.Align.CENTER)
        self.user = W.field(request.server.username, "User Name")
        self.pw = W.field(password=True, placeholder="Password", on_change=lambda t: self._update(),
                          on_activate=self._connect)
        fields.append(self.user)
        fields.append(self.pw)
        fields.append(W.label(Keyring.where(), css=("bz-caption", "bz-text3")))
        content.append(fields)
        self.body.append(content)
        self.connect_button = W.button("Connect", "primary", on_click=self._connect)
        self.footer(W.spacer(), W.button("Cancel", on_click=self.close), self.connect_button)
        self.connect("closed", lambda *_: app.set(password_request=None))
        GLib.idle_add(lambda: self.pw.grab_focus() and False)
        self._update()

    def _update(self):
        self.connect_button.set_sensitive(bool(self.pw.get_text()))

    def _connect(self):
        password = self.pw.get_text()
        if not password:
            return
        server = self.request.server
        user = self.user.get_text().strip()
        if user and user != server.username:
            server = server.copy(username=user)
            if self.app.store.server(server.id):
                self.app.store.upsert(server)
        self.close()
        self.app.connect(server, self.app.pane(self.request.side), password)


class NameSheet(Sheet):
    def __init__(self, title, action, name, on_commit, on_close):
        super().__init__(480)
        self.on_commit = on_commit
        content = W.vbox(spacing=S(3))
        for side in ("start", "end", "top", "bottom"):
            getattr(content, f"set_margin_{side}")(S(5))
        content.append(W.label(title, css=("bz-title2", "bz-text")))
        self.entry = W.field(name, "Name", mono=True, on_change=lambda t: self._update(), on_activate=self._commit)
        content.append(self.entry)
        self.body.append(content)
        self.action = W.button(action, "primary", on_click=self._commit)
        self.footer(W.spacer(), W.button("Cancel", on_click=self.close), self.action)
        self.connect("closed", lambda *_: on_close())
        GLib.idle_add(lambda: self.entry.grab_focus() and False)
        self._update()

    def _update(self):
        self.action.set_sensitive(bool(self.entry.get_text().strip()))

    def _commit(self):
        text = self.entry.get_text().strip()
        if not text:
            return
        self.close()
        self.on_commit(text)
