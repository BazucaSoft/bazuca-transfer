"""One browser window: two panes plus the optional inspector."""
from gi.repository import Adw, Gio, GLib, Gtk

from ..aio import observe_until_destroyed, release_observers
from ..app_model import LAYOUT_BOTH, LAYOUT_ICONS, LAYOUT_LEFT, LAYOUT_RIGHT, LAYOUT_TITLES, LAYOUTS, LEFT, RIGHT, AppModel
from ..pane_model import COLUMNS, ICONS, LIST
from ..settings import settings
from . import widgets as W
from .activity import ActivityButton, ActivityHUD
from .inspector import Inspector
from .overlays import DialogOverlay
from .pane import PaneView
from .sheets import NameSheet, PasswordSheet, ServerEditor

S = W.S
SIZE = W.SIZE


def main_menu():
    """The window's menu: what the Mac app has in its menu bar."""
    menu = Gio.Menu()
    file = Gio.Menu()
    file.append("New Window", "app.new-window")
    file.append("New Server…", "win.new-server")
    file.append("New Folder", "win.new-folder")
    file.append("Import FileZilla Sites", "app.import-filezilla")
    menu.append_section(None, file)
    view = Gio.Menu()
    for mode, title in ((LIST, "as List"), (COLUMNS, "as Columns"), (ICONS, "as Icons")):
        view.append(title, f"win.view::{mode}")
    view.append("Show Hidden Files", "win.hidden")
    panes = Gio.Menu()
    for layout in LAYOUTS:
        panes.append(LAYOUT_TITLES[layout], f"win.layout::{layout}")
    view.append_section(None, panes)
    extras = Gio.Menu()
    extras.append("Show Inspector", "win.inspector")
    extras.append("Show Activity", "win.activity")
    view.append_section(None, extras)
    go = Gio.Menu()
    for title, action in (("Back", "win.back"), ("Forward", "win.forward"), ("Enclosing Folder", "win.up"),
                          ("Home", "win.home"), ("Go to Folder…", "win.go-to-folder"), ("Refresh", "win.refresh"),
                          ("Switch Pane", "win.switch-pane"), ("Disconnect", "win.disconnect")):
        go.append(title, action)
    submenus = Gio.Menu()
    submenus.append_submenu("View", view)
    submenus.append_submenu("Go", go)
    menu.append_section(None, submenus)
    app = Gio.Menu()
    app.append("Preferences", "app.preferences")
    from ..updater import Updater
    if Updater.shared.enabled:
        app.append("Check for Updates…", "app.check-updates")
    app.append("About Bazuca Transfer", "app.about")
    menu.append_section(None, app)
    return menu


ACCELS = {
    "win.new-server": ["<Ctrl><Alt>n"], "win.new-folder": ["<Ctrl><Shift>n"], "win.open": ["<Ctrl>o"],
    "win.view::list": ["<Ctrl>1"], "win.view::columns": ["<Ctrl>2"], "win.view::icons": ["<Ctrl>3"],
    "win.layout::left": ["<Ctrl><Alt>1"], "win.layout::both": ["<Ctrl><Alt>2"], "win.layout::right": ["<Ctrl><Alt>3"],
    "win.hidden": ["<Ctrl>h", "<Ctrl><Shift>period"], "win.inspector": ["<Ctrl><Alt>i"],
    "win.activity": ["<Ctrl><Alt>a"], "win.back": ["<Alt>Left", "<Ctrl>bracketleft"],
    "win.forward": ["<Alt>Right", "<Ctrl>bracketright"], "win.up": ["<Alt>Up", "<Ctrl>Up"],
    "win.home": ["<Alt>Home", "<Ctrl><Shift>h"], "win.go-to-folder": ["<Ctrl>l", "<Ctrl><Shift>g"],
    "win.refresh": ["<Ctrl>r", "F5"], "win.switch-pane": ["<Ctrl>Tab"], "win.disconnect": ["<Ctrl>e"],
    "win.search": ["<Ctrl>f"], "win.close": ["<Ctrl>w"],
}


class BrowserWindow(Adw.ApplicationWindow):
    def __init__(self, application):
        super().__init__(application=application)
        self.app = AppModel()
        self.add_css_class("bz-window")
        self.set_default_size(1280, 780)
        # Below Pólvora's 720 × 480 on purpose: small enough to tile to a quarter of a laptop screen.
        self.set_size_request(600, 400)
        self.sheets = {}

        header = Adw.HeaderBar()
        header.add_css_class("bz-toolbar")
        self.title = Adw.WindowTitle()
        header.set_title_widget(self.title)
        menu = Gtk.MenuButton()
        menu.add_css_class("bz-tool")
        menu.set_child(W.Icon("menu", SIZE["iconMd"]))
        menu.set_menu_model(main_menu())
        menu.set_tooltip_text("Main Menu")
        menu.set_primary(True)
        header.pack_end(menu)
        self.search = Gtk.SearchEntry()
        self.search.add_css_class("bz-search")
        self.search.set_size_request(180, -1)
        self.search.set_valign(Gtk.Align.CENTER)
        self.search.connect("search-changed", self._search_changed)
        self.search.connect("stop-search", lambda e: (e.set_text(""), self._focus_active()))
        header.pack_end(self.search)
        # Like the Mac toolbar: the actions in one glass capsule, the layout picker in another.
        tools = W.box(css=("bz-toolbar-group",))
        tools.set_valign(Gtk.Align.CENTER)
        self.send = W.tool_button("circle-arrow-up", "Upload Selection",
                                  lambda: self.app.send_to_other_pane(self.app.active_pane.selected_items,
                                                                      self.app.active_pane))
        tools.append(self.send)
        tools.append(ActivityButton(self.app))
        self.inspector_button = W.tool_button("info", "Show Inspector", toggle=True)
        self.inspector_button.connect("toggled", lambda b: setattr(self.app, "show_inspector", b.get_active()))
        tools.append(self.inspector_button)
        header.pack_end(tools)
        self.layout = W.Segmented([(layout, None, LAYOUT_ICONS[layout], "Show one pane or both") for layout in LAYOUTS],
                                  self.app.layout, lambda value: setattr(self.app, "layout", value))
        layout_group = W.box(css=("bz-toolbar-group",), children=[self.layout])
        layout_group.set_valign(Gtk.Align.CENTER)
        header.pack_end(layout_group)

        self.left = PaneView(self.app, self.app.left)
        self.right = PaneView(self.app, self.app.right)
        self.paned = Gtk.Paned(orientation=Gtk.Orientation.HORIZONTAL)
        self.paned.add_css_class("bz-split")
        self.paned.set_start_child(self.left)
        self.paned.set_end_child(self.right)
        self.paned.set_shrink_start_child(False)
        self.paned.set_shrink_end_child(False)
        self.left.set_size_request(280, -1)
        self.right.set_size_request(280, -1)
        self.paned.set_hexpand(True)
        self.paned.set_position(self.get_default_size()[0] // 2)  # the two panes start the same width

        self.inspector_revealer = Gtk.Revealer(transition_type=Gtk.RevealerTransitionType.SLIDE_LEFT)
        self.inspector_revealer.set_child(Inspector(self.app))
        # Hidden for real once it has slid away: a closed revealer can still take room when its child changes.
        self.inspector_revealer.connect("notify::child-revealed", lambda r, _: r.set_visible(r.get_reveal_child()))
        main = W.box(children=[self.paned, self.inspector_revealer])
        overlay = Gtk.Overlay()
        overlay.set_child(main)
        overlay.add_overlay(ActivityHUD(self.app))
        overlay.add_overlay(DialogOverlay(self.app))

        content = Adw.ToolbarView()
        content.add_top_bar(header)
        content.set_content(overlay)
        self.set_content(content)

        self._install_actions()
        observe_until_destroyed(self, self.app, self._changed)
        observe_until_destroyed(self, settings, lambda *_: self.hidden.set_state(GLib.Variant("b", settings.show_hidden)))
        self.connect("close-request", self._closing)
        self.connect("notify::is-active", lambda *_: self.app.remember_local_path())
        self._changed(self.app, {"*"})

    # MARK: Actions

    def _install_actions(self):
        app = self.app

        def add(name, handler, parameter=None):
            action = Gio.SimpleAction.new(name, GLib.VariantType.new(parameter) if parameter else None)
            action.connect("activate", lambda a, p: handler(p.unpack() if p is not None else None))
            self.add_action(action)
            return action

        add("new-server", lambda _: app.new_server())
        add("new-folder", lambda _: app.create_folder(app.active_pane))

        def open_selection(_):
            items = app.active_pane.selected_items
            if items:
                app.open(items[0], app.active_pane)
        add("open", open_selection)

        def set_view(mode):
            app.active_pane.view_mode = mode
        view = Gio.SimpleAction.new_stateful("view", GLib.VariantType.new("s"), GLib.Variant("s", app.active_pane.view_mode))
        view.connect("activate", lambda a, p: set_view(p.unpack()))
        self.add_action(view)
        self.view_action = view
        layout = Gio.SimpleAction.new_stateful("layout", GLib.VariantType.new("s"), GLib.Variant("s", app.layout))
        layout.connect("activate", lambda a, p: setattr(app, "layout", p.unpack()))
        self.add_action(layout)
        self.layout_action = layout
        self.hidden = Gio.SimpleAction.new_stateful("hidden", None, GLib.Variant("b", settings.show_hidden))
        self.hidden.connect("activate", lambda *_: setattr(settings, "show_hidden", not settings.show_hidden))
        self.add_action(self.hidden)
        self.inspector_action = Gio.SimpleAction.new_stateful("inspector", None, GLib.Variant("b", app.show_inspector))
        self.inspector_action.connect("activate", lambda *_: setattr(app, "show_inspector", not app.show_inspector))
        self.add_action(self.inspector_action)
        add("activity", lambda _: app.set(show_activity=True))
        add("back", lambda _: app.active_pane.go_back())
        add("forward", lambda _: app.active_pane.go_forward())
        add("up", lambda _: app.active_pane.go_up())
        add("home", lambda _: app.active_pane.is_local and app.active_pane.navigate(app.local.home_path))
        add("go-to-folder", lambda _: app.active_pane.source and app.set(go_to_folder=app.active_side))
        add("refresh", lambda _: app.active_pane.reload())

        def switch(_):
            if app.layout == LAYOUT_BOTH:
                app.set_active(RIGHT if app.active_side == LEFT else LEFT)
                self._focus_active()
        add("switch-pane", switch)
        add("disconnect", lambda _: app.disconnect(app.active_pane))
        add("search", lambda _: self.search.grab_focus())
        add("close", lambda _: self.close())

    def _focus_active(self):
        (self.left if self.app.active_side == LEFT else self.right).focus_content()

    # MARK: Model → window

    def _changed(self, app, names):
        title = app.window_title
        self.title.set_title(title)
        self.set_title(title)
        self.layout.select(app.layout)
        self.layout_action.set_state(GLib.Variant("s", app.layout))
        self.left.set_visible(app.layout != LAYOUT_RIGHT)
        self.right.set_visible(app.layout != LAYOUT_LEFT)
        pane = app.active_pane
        self.view_action.set_state(GLib.Variant("s", pane.view_mode))
        self.inspector_action.set_state(GLib.Variant("b", app.show_inspector))
        if self.inspector_button.get_active() != app.show_inspector:
            self.inspector_button.set_active(app.show_inspector)
        if app.show_inspector:
            self.inspector_revealer.set_visible(True)
        elif not self.inspector_revealer.get_child_revealed():
            self.inspector_revealer.set_visible(False)
        self.inspector_revealer.set_reveal_child(app.show_inspector)
        self.send.set_visible(app.can_send_between_panes)
        downloading = pane.remote is not None
        self.send.get_child().set_icon("circle-arrow-down" if downloading else "circle-arrow-up")
        self.send.set_tooltip_text("Download Selection" if downloading else "Upload Selection")
        self.send.set_sensitive(bool(pane.selected_items))
        self.search.set_placeholder_text("Remote" if pane.remote else "Local")
        if self.search.get_text() != pane.filter and not self.search.has_focus():
            self.search.set_text(pane.filter)
        self._present_sheets()

    def _search_changed(self, entry):
        pane = self.app.active_pane
        if pane.filter != entry.get_text():
            pane.set(filter=entry.get_text())
            pane.changed("items")

    def _present_sheets(self):
        app = self.app
        self._sheet("editor", app.editing_server, lambda s: ServerEditor(app, s))
        self._sheet("password", app.password_request, lambda r: PasswordSheet(app, r))
        side = app.go_to_folder

        def go_to(side):
            pane = app.pane(side)
            return NameSheet("Go to Folder", "Go", pane.path, pane.navigate, lambda: app.set(go_to_folder=None))
        self._sheet("goto", side, go_to)

    def _sheet(self, key, request, make):
        shown = self.sheets.get(key)
        if request is None:
            self.sheets.pop(key, None)
            return
        if shown and shown[0] is request:
            return
        sheet = make(request)
        self.sheets[key] = (request, sheet)
        sheet.present(self)

    def _closing(self, *_):
        release_observers(self)  # the shared models (transfers, servers, settings) stop calling this window
        self.app.close()
        return False
