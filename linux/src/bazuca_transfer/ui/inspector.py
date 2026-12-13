"""Right-hand inspector for the active pane's selection: info and permissions."""
from gi.repository import Gtk, Pango

from ..aio import observe_until_destroyed, spawn
from ..models import Format, Path, Permissions
from . import widgets as W

S = W.S
SIZE = W.SIZE


class Inspector(Gtk.ScrolledWindow):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.add_css_class("bz-inspector")
        self.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.set_size_request(280, -1)
        self.shown = None
        self.token = None
        observe_until_destroyed(self, app, lambda *_: self.update())
        for pane in (app.left, app.right):
            observe_until_destroyed(self, pane, lambda *_: self.update())
        self.update()

    def update(self):
        pane = self.app.active_pane
        items = [] if pane.is_servers else pane.selected_items
        key = (pane.side, tuple(items))
        if key == self.shown:
            return
        self.shown = key
        content = W.vbox(spacing=S(4))
        for side in ("start", "end", "top", "bottom"):
            getattr(content, f"set_margin_{side}")(S(4))
        if not items:
            content.set_valign(Gtk.Align.CENTER)
            content.set_vexpand(True)
            content.append(W.Icon("file", S(8), css=("bz-text3",)))
            content.append(W.label("No selection", css=("bz-title3", "bz-text"), xalign=0.5))
            content.append(W.label("Select a file or folder to see its details.", css=("bz-callout", "bz-text2"),
                                   xalign=0.5, wrap=True, justify=Gtk.Justification.CENTER))
        else:
            content.append(self._summary(items, pane.is_local))
            content.append(W.hairline())
            content.append(self._permissions(items, pane))
        self.set_child(content)

    def _summary(self, items, local):
        first = items[0]
        box = W.vbox(spacing=S(3))
        if len(items) == 1:
            icon = W.FileIcon(S(16) + S(2))
            icon.show(first, local)
            box.append(icon)
            box.append(W.label(first.name, css=("bz-headline", "bz-text"), xalign=0.5, wrap=True, lines=3,
                               ellipsize=Pango.EllipsizeMode.MIDDLE, justify=Gtk.Justification.CENTER))
        else:
            box.append(W.Icon("files", S(10), css=("bz-text2",)))
            box.append(W.label(f"{len(items)} Items", css=("bz-headline", "bz-text"), xalign=0.5))
        grid = Gtk.Grid(column_spacing=S(2), row_spacing=6)
        grid.set_halign(Gtk.Align.CENTER)
        rows = []
        if len(items) == 1:
            rows.append(("Kind", first.kind_description, False))
            if not first.is_dir:
                rows.append(("Size", f"{Format.size(first.size)} ({Format.grouped(first.size)} bytes)", False))
            rows.append(("Modified", Format.date(first.modified), False))
            rows.append(("Where", Path.parent(first.path), True))
        else:
            rows.append(("Size", Format.size(sum(i.size for i in items if not i.is_dir)), False))
            rows.append(("Where", Path.parent(first.path), True))
        for index, (name, value, mono) in enumerate(rows):
            grid.attach(W.label(name, css=("bz-callout", "bz-text2"), xalign=1.0), 0, index, 1, 1)
            text = W.label(value, css=("bz-mono" if mono else "bz-callout", "bz-text", "bz-num"), selectable=True,
                           ellipsize=Pango.EllipsizeMode.MIDDLE)
            text.set_max_width_chars(24)
            text.set_tooltip_text(value)
            grid.attach(text, 1, index, 1, 1)
        box.append(grid)
        return box

    def _permissions(self, items, pane):
        """Read / Write / Execute grid, octal field and Apply (SITE CHMOD on FTP, chmod on SFTP and here)."""
        box = W.vbox(spacing=S(3))
        box.append(W.section_title("Permissions"))
        body = W.vbox(spacing=S(3))
        box.append(body)
        token = object()
        self.token = token

        async def load():
            value = await pane.source.permissions(items[0]) if pane.source else None
            if self.token is token:
                self._fill_permissions(body, items, pane, value)
        spawn(load())
        return box

    def _fill_permissions(self, body, items, pane, mode):
        if mode is None:
            body.append(W.label("This server doesn’t report permissions." if pane.remote else "Loading…",
                                css=("bz-caption", "bz-text3")))
            return
        state = {"mode": mode, "original": mode}
        classes = ["User", "Group", "World"]
        rights = ["Read", "Write", "Execute"]
        grid = Gtk.Grid(column_spacing=S(3), row_spacing=S(1))
        grid.set_halign(Gtk.Align.CENTER)
        checks = {}
        for what, right in enumerate(rights):
            grid.attach(W.label(right, css=("bz-caption", "bz-text2"), xalign=0.5), what + 1, 0, 1, 1)
        octal = W.field(Permissions.octal(mode), mono=True, width=S(16))
        apply = W.button("Apply", "primary")

        def refresh():
            for bit, check in checks.items():
                check.handler_block_by_func(toggled)
                check.set_active(bool(state["mode"] & bit))
                check.handler_unblock_by_func(toggled)
            octal.set_text(Permissions.octal(state["mode"]))
            apply.set_sensitive(not (state["mode"] == state["original"] and len(items) == 1))

        def toggled(check, bit):
            state["mode"] ^= bit
            refresh()

        for who, name in enumerate(classes):
            grid.attach(W.label(name, css=("bz-callout", "bz-text2"), xalign=1.0), 0, who + 1, 1, 1)
            for what in range(3):
                bit = 1 << (8 - (who * 3 + what))
                check = Gtk.CheckButton()
                check.set_halign(Gtk.Align.CENTER)
                check.set_tooltip_text(f"{rights[what]} for {name.lower()}")
                check.connect("toggled", toggled, bit)
                checks[bit] = check
                grid.attach(check, what + 1, who + 1, 1, 1)
        body.append(grid)

        def octal_entered():
            try:
                value = int(octal.get_text(), 8)
            except ValueError:
                return
            if 0 <= value <= 0o777:
                state["mode"] = value
                refresh()
        octal.connect("activate", lambda *_: octal_entered())

        def applied():
            self.app.chmod(items, state["mode"], pane)
            state["original"] = state["mode"]
            refresh()
        apply.connect("clicked", lambda *_: applied())
        row = W.box(spacing=S(2))
        row.append(W.label("Octal", css=("bz-callout", "bz-text2")))
        row.append(octal)
        row.append(W.spacer())
        row.append(apply)
        body.append(row)
        refresh()
