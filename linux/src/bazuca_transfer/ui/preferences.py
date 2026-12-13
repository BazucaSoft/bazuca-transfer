"""Preferences (General, Appearance, Transfers, Advanced) and About Bazuca Transfer."""
import shutil

from gi.repository import Adw, Gio, Gtk

from .. import desktop, resources, theme
from ..aio import observe_until_destroyed, spawn
from ..pane_model import VIEW_MODES, VIEW_TITLES
from ..settings import Appearance, defaults, settings
from ..updater import Updater
from . import widgets as W
from .sheets import SHEET_WIDTH, Sheet

S = W.S
SIZE = W.SIZE


def _note(text):
    note = W.label(text, css=("bz-caption", "bz-text2"), wrap=True)
    note.set_margin_start(S("05"))
    return note


def _switch(active, on_change):
    switch = Gtk.Switch()
    switch.set_active(active)
    switch.set_valign(Gtk.Align.CENTER)
    switch.connect("notify::active", lambda s, _: on_change(s.get_active()))
    return switch


def _page(*children):
    page = W.vbox(spacing=S(3))
    for side in ("start", "end", "top", "bottom"):
        getattr(page, f"set_margin_{side}")(S(5))
    for child in children:
        page.append(child)
    return page


class AppearanceCard(Gtk.Button):
    """A tiny window drawn with the Pólvora palette it stands for."""

    def __init__(self, appearance, on_click):
        super().__init__()
        self.appearance = appearance
        self.add_css_class("bz-plain")
        content = W.vbox(spacing=S(2))
        self.frame = W.box(css=("bz-appearance-card",))
        self.frame.set_overflow(Gtk.Overflow.HIDDEN)
        area = Gtk.DrawingArea()
        area.set_content_width(130)
        area.set_content_height(80)
        area.set_draw_func(self._draw)
        self.frame.append(area)
        content.append(self.frame)
        self.title = W.label(Appearance.TITLES[appearance], css=("bz-callout",), xalign=0.5)
        content.append(self.title)
        self.set_child(content)
        self.connect("clicked", lambda *_: on_click(appearance))

    def set_selected(self, selected):
        (self.frame.add_css_class if selected else self.frame.remove_css_class)("on")
        for c in ("bz-text", "bz-text2", "bz-semibold"):
            self.title.remove_css_class(c)
        self.title.add_css_class("bz-text" if selected else "bz-text2")
        if selected:
            self.title.add_css_class("bz-semibold")

    @staticmethod
    def _preview(cr, colors, width, height):
        from gi.repository import Gdk

        def fill(name):
            c = Gdk.RGBA()
            c.parse(colors[name])
            cr.set_source_rgba(c.red, c.green, c.blue, c.alpha)

        def rounded(x, y, w, h, r):
            import math
            cr.new_sub_path()
            cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
            cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
            cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
            cr.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
            cr.close_path()

        import math
        bar = S(5)
        fill("bgWindow")
        cr.rectangle(0, 0, width, bar)
        cr.fill()
        fill("fillTrack")
        for i in range(3):
            cr.arc(S(2) + 2.5 + i * 8, bar / 2, 2.5, 0, 2 * math.pi)
            cr.fill()
        fill("bgContent")
        cr.rectangle(0, bar, width, height - bar)
        cr.fill()
        x, y = S(2), bar + S(2)
        fill("text3")
        rounded(x, y, 60, 5, 2.5)
        cr.fill()
        fill("selection")
        rounded(x, y + 9, width - 2 * S(2), 9, 2)
        cr.fill()
        fill("text3")
        rounded(x, y + 22, 48, 5, 2.5)
        cr.fill()
        fill("accent")
        rounded(x, height - S(2) - 9, 30, 9, 2)
        cr.fill()

    def _draw(self, area, cr, width, height):
        if self.appearance == Appearance.AUTOMATIC:
            self._preview(cr, theme.palette("light"), width, height)
            cr.move_to(width, 0)
            cr.line_to(width, height)
            cr.line_to(0, height)
            cr.close_path()
            cr.clip()
            self._preview(cr, theme.palette("dark"), width, height)
        else:
            self._preview(cr, theme.palette(self.appearance), width, height)


class Preferences(Sheet):
    def __init__(self, window):
        super().__init__(SHEET_WIDTH)
        self.set_title("Preferences")
        stack = Adw.ViewStack()
        switcher = Adw.ViewSwitcher(stack=stack, policy=Adw.ViewSwitcherPolicy.WIDE)
        switcher.add_css_class("bz-tabs")
        switcher.set_margin_top(S(4))
        switcher.set_margin_start(S(5))
        switcher.set_margin_end(S(5))
        header = Adw.HeaderBar()
        header.set_title_widget(switcher)
        header.add_css_class("bz-toolbar")
        self.body.append(header)
        stack.add_titled(self._general(), "general", "General").set_icon_name("emblem-system-symbolic")
        stack.add_titled(self._appearance(), "appearance", "Appearance").set_icon_name("applications-graphics-symbolic")
        stack.add_titled(self._transfers(), "transfers", "Transfers").set_icon_name("network-transmit-receive-symbolic")
        stack.add_titled(self._advanced(), "advanced", "Advanced").set_icon_name("preferences-other-symbolic")
        stack.set_visible_child_name(defaults.get("settingsTab", "general"))  # reopens on the tab used last
        stack.connect("notify::visible-child-name", lambda s, _: defaults.set("settingsTab", s.get_visible_child_name()))
        stack.set_vhomogeneous(False)
        self.body.append(stack)

    def _general(self):
        form = W.FormGroup()
        form.row("Windows open with", W.dropdown([("last", "Last Folder"), ("home", "Home"), ("desktop", "Desktop"),
                                                  ("downloads", "Downloads")], defaults.get("leftPaneStart", "last"),
                                                 lambda v: defaults.set("leftPaneStart", v)), W.spacer())
        form.row("and", W.dropdown([("servers", "Servers"), ("quickConnect", "Quick Connect"),
                                    ("local", "This Computer")], defaults.get("rightPaneStart", "servers"),
                                   lambda v: defaults.set("rightPaneStart", v)), W.spacer())
        form.row("Default view", W.dropdown([(m, VIEW_TITLES[m]) for m in VIEW_MODES],
                                            defaults.get("defaultViewMode", "list"),
                                            lambda v: defaults.set("defaultViewMode", v)), W.spacer())
        form.row("Hidden files", W.label("Show hidden files", css=("bz-body", "bz-text")), W.spacer(),
                 _switch(settings.show_hidden, lambda on: setattr(settings, "show_hidden", on)))
        updater = Updater.shared
        updates = W.vbox(spacing=S(1))
        auto = W.box(spacing=S(2))
        auto.append(W.label("Check automatically", css=("bz-body", "bz-text")))
        auto.append(W.spacer())
        auto.append(_switch(updater.checks_automatically, lambda on: setattr(updater, "checks_automatically", on)))
        updates.append(auto)
        now = W.box(spacing=S(2))
        now.append(W.button("Check Now", size="small", on_click=lambda: spawn(updater.check(True))))
        now.append(W.label(resources.version_text(), css=("bz-caption", "bz-text2")))
        updates.append(now)
        updates.set_hexpand(True)
        if updater.enabled:
            form.row("Updates", updates)
        else:
            form.row("Version", W.label(resources.version_text(), css=("bz-body", "bz-text")))
        imports = W.vbox(spacing=S(1))
        message = W.label("", css=("bz-caption", "bz-text2"))
        message.set_visible(False)

        def do_import():
            from ..app_model import server_store
            added = server_store().import_from_filezilla()
            message.set_label("No new sites found." if added == 0 else f"Imported {added} server{'' if added == 1 else 's'}.")
            message.set_visible(True)
        button = W.button("Import Sites", size="small", on_click=do_import)
        button.set_halign(Gtk.Align.START)
        imports.append(button)
        imports.append(message)
        form.row("FileZilla", imports)
        return _page(form)

    def _appearance(self):
        title = W.label("Appearance", css=("bz-title3", "bz-text"))
        cards = W.box(spacing=S(4))
        self.cards = [AppearanceCard(a, lambda a: setattr(settings, "appearance", a)) for a in Appearance.ALL]
        for card in self.cards:
            cards.append(card)

        def update(*_):
            for card in self.cards:
                card.set_selected(card.appearance == settings.appearance)
        observe_until_destroyed(cards, settings, update)
        update()
        return _page(title, cards, _note("Automatic follows the light or dark setting of your desktop."))

    def _transfers(self):
        form = W.FormGroup()
        form.row("Per server", W.label("Simultaneous transfers", css=("bz-body", "bz-text")), W.spacer(),
                 W.dropdown([(n, str(n)) for n in range(1, 7)], defaults.get("transferConnections", 3),
                            lambda v: defaults.set("transferConnections", v)))
        return _page(form, _note("More connections make many small files faster. Some hosts limit how many "
                                 "connections you can open."))

    def _advanced(self):
        form = W.FormGroup()
        form.row("Connection logs", W.button("Show in Files", size="small",
                                             on_click=lambda: desktop.open_folder(str(resources.log_dir()))), W.spacer())

        def empty_cache():
            shutil.rmtree(resources.cache_dir() / "downloads", ignore_errors=True)
            shutil.rmtree(resources.cache_dir() / "drops", ignore_errors=True)
        form.row("Download cache", W.button("Empty", size="small", on_click=empty_cache), W.spacer())
        return _page(form, _note("Logs record the conversation with each server. Passwords are never written."))


class About(Sheet):
    """About Bazuca Transfer: the icon, the name in the display face, the version in pixel type."""

    REPOSITORY = f"https://github.com/{resources.REPOSITORY}"
    LICENSES = [
        ("Bazuca Transfer (MIT)", "LICENSE"),
        ("Paramiko (LGPL 2.1)", "https://github.com/paramiko/paramiko/blob/main/LICENSE"),
        ("Lucide icons (ISC)", "LICENSE-lucide.txt"),
        ("Bricolage Grotesque (OFL)", "BricolageGrotesque-OFL.txt"),
        ("Silkscreen (OFL)", "Silkscreen-OFL.txt"),
    ]

    def __init__(self):
        super().__init__(380)
        self.set_title("About Bazuca Transfer")
        content = W.vbox(spacing=S(3))
        content.set_margin_start(S(8))
        content.set_margin_end(S(8))
        content.set_margin_top(S(10))
        content.set_margin_bottom(S(6))
        icon = Gtk.Image.new_from_file(str(resources.DATA / f"{resources.APP_ID}.svg"))
        icon.set_pixel_size(S(16) + S(8))
        icon.set_margin_bottom(S(1))
        content.append(icon)
        content.append(W.label("Bazuca Transfer", css=("bz-display", "bz-text"), xalign=0.5))
        version = f"Version {resources.VERSION} ({resources.BUILD})" if resources.VERSION else "Development build"
        badge = W.label(version.upper(), css=("bz-pixel", "bz-version-badge"), xalign=0.5)
        badge.set_halign(Gtk.Align.CENTER)
        content.append(badge)
        text = W.label("A two-pane FTP, FTPS and SFTP client for Linux.", css=("bz-body", "bz-text2"), xalign=0.5,
                       wrap=True, justify=Gtk.Justification.CENTER)
        text.set_margin_top(S(1))
        content.append(text)
        buttons = W.box(spacing=S(2))
        buttons.set_halign(Gtk.Align.CENTER)
        buttons.set_margin_top(S(2))
        github = W.button("GitHub", icon="external-link", tooltip=self.REPOSITORY,
                          on_click=lambda: desktop.open_url(self.REPOSITORY))
        buttons.append(github)
        menu = Gio.Menu()
        group = Gio.SimpleActionGroup()
        for index, (title, target) in enumerate(self.LICENSES):
            action = Gio.SimpleAction.new(f"license{index}", None)
            path = resources.LICENSES / target
            if target.startswith("https://"):
                action.connect("activate", lambda *_, t=target: desktop.open_url(t))
            else:
                action.set_enabled(path.exists())
                action.connect("activate", lambda *_, p=path: desktop.open_file(str(p)))
            group.add_action(action)
            menu.append(title, f"about.license{index}")
        self.insert_action_group("about", group)
        licenses = Gtk.MenuButton()
        licenses.add_css_class("bz-btn")
        row = W.box(spacing=6)
        row.append(W.Icon("file-text", SIZE["iconMd"]))
        row.append(Gtk.Label(label="Licenses"))
        licenses.set_child(row)
        licenses.set_menu_model(menu)
        buttons.append(licenses)
        content.append(buttons)
        copyright_ = W.label("© 2026 Francisco Pedroso · Bazuca Soft", css=("bz-caption", "bz-text3"), xalign=0.5)
        copyright_.set_margin_top(S(3))
        content.append(copyright_)
        self.body.remove_css_class("bz-sheet-body")
        self.body.add_css_class("bz-bg-window")
        self.body.append(content)
