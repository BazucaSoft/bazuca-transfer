"""Pólvora components for GTK: the counterparts of bazuca-kit's BZButtonStyle, BZSegmented, BZBadge, BZFormRow…"""
import os

from gi.repository import Gdk, GdkPixbuf, Gio, GLib, Graphene, Gtk, Pango

from .. import resources, theme
from ..models import Protocol
from ..store import ServerIcons

S = theme.space
SIZE = theme.SIZE


# MARK: Icons

class Icon(Gtk.Widget):
    """A Lucide icon (ISC licence, linux/data/icons) drawn in the widget's CSS colour, with Pólvora's 1.75 px stroke on
    a 24 grid. Stroke icons can't be GTK symbolic icons (GTK fills their paths), so they're drawn here instead."""

    __gtype_name__ = "BzIcon"
    _sources = {}
    _textures = {}

    def __init__(self, name, size=None, css=()):
        super().__init__()
        self._name = name
        self._size = size or SIZE["iconMd"]
        for c in css:
            self.add_css_class(c)
        self.set_valign(Gtk.Align.CENTER)
        self.set_halign(Gtk.Align.CENTER)
        self.set_can_target(False)

    def set_icon(self, name):
        if name != self._name:
            self._name = name
            self.queue_draw()

    def do_measure(self, orientation, for_size):
        return self._size, self._size, -1, -1

    @classmethod
    def _source(cls, name):
        if name not in cls._sources:
            path = resources.ICONS / f"{name}.svg"
            cls._sources[name] = path.read_text() if path.exists() else None
        return cls._sources[name]

    @classmethod
    def texture(cls, name, size, rgba):
        hex_color = "#%02x%02x%02x" % (round(rgba.red * 255), round(rgba.green * 255), round(rgba.blue * 255))
        key = (name, size, hex_color, round(rgba.alpha, 3))
        if key in cls._textures:
            return cls._textures[key]
        svg = cls._source(name)
        if svg is None:
            return None
        # 1.75 px on the 24 grid stays 1.75 px at 24 and scales with the icon.
        svg = (svg.replace('stroke-width="2"', 'stroke-width="1.75"')
               .replace('width="24"', f'width="{size}"').replace('height="24"', f'height="{size}"')
               .replace("currentColor", hex_color)
               .replace("<svg ", f'<svg opacity="{rgba.alpha:.3f}" ', 1))
        loader = GdkPixbuf.PixbufLoader.new_with_type("svg")
        loader.write(svg.encode())
        loader.close()
        texture = Gdk.Texture.new_for_pixbuf(loader.get_pixbuf())
        cls._textures[key] = texture
        return texture

    def do_snapshot(self, snapshot):
        rgba = self.get_color() if hasattr(self, "get_color") else self.get_style_context().get_color()
        scale = self.get_scale_factor()
        texture = self.texture(self._name, self._size * scale, rgba)
        if texture is None:
            return
        rect = Graphene.Rect().init(0, 0, self._size, self._size)
        snapshot.append_texture(texture, rect)


def label(text="", css=(), xalign=0.0, ellipsize=None, wrap=False, selectable=False, lines=None, justify=None):
    widget = Gtk.Label(label=text, xalign=xalign)
    for c in css:
        widget.add_css_class(c)
    if ellipsize:
        widget.set_ellipsize(ellipsize)
    if wrap:
        widget.set_wrap(True)
        widget.set_wrap_mode(Pango.WrapMode.WORD_CHAR)
    if lines:
        widget.set_lines(lines)
    if selectable:
        widget.set_selectable(True)
    if justify is not None:
        widget.set_justify(justify)
    return widget


def box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0, css=(), children=(), **props):
    widget = Gtk.Box(orientation=orientation, spacing=spacing, **props)
    for c in css:
        widget.add_css_class(c)
    for child in children:
        if child is not None:
            widget.append(child)
    return widget


def vbox(spacing=0, css=(), children=(), **props):
    return box(Gtk.Orientation.VERTICAL, spacing, css, children, **props)


def spacer():
    widget = Gtk.Box()
    widget.set_hexpand(True)
    return widget


def hairline(vertical=False):
    widget = Gtk.Box()
    widget.add_css_class("bz-hairline")
    if vertical:
        widget.set_vexpand(True)
    else:
        widget.set_hexpand(True)
    return widget


def button(text=None, kind="secondary", size=None, icon=None, tooltip=None, on_click=None, full=False):
    """A Pólvora button: kind primary / secondary / ghost / danger / danger-solid; size small / large."""
    widget = Gtk.Button()
    widget.add_css_class("bz-btn")
    if kind != "secondary":
        widget.add_css_class(kind)
    if size:
        widget.add_css_class(size)
    content = box(spacing=6)
    content.set_halign(Gtk.Align.CENTER)
    if icon:
        content.append(Icon(icon, SIZE["iconSm"] if size == "small" else SIZE["iconMd"]))
    if text:
        content.append(Gtk.Label(label=text))
    widget.set_child(content)
    if tooltip:
        widget.set_tooltip_text(tooltip)
    if on_click:
        widget.connect("clicked", lambda *_: on_click())
    if full:
        widget.set_hexpand(True)
    else:
        widget.set_valign(Gtk.Align.CENTER)
    return widget


def set_button_text(widget, text):
    content = widget.get_child()
    child = content.get_last_child()
    if isinstance(child, Gtk.Label):
        child.set_label(text)


def tool_button(icon, tooltip, on_click=None, toggle=False):
    """A borderless toolbar button."""
    widget = Gtk.ToggleButton() if toggle else Gtk.Button()
    widget.add_css_class("bz-tool")
    widget.set_child(Icon(icon))
    widget.set_tooltip_text(tooltip)
    if on_click:
        widget.connect("clicked", lambda *_: on_click())
    return widget


def glass_button(icon, tooltip, on_click=None):
    """A small round Liquid Glass button for pane headers."""
    widget = Gtk.Button()
    widget.add_css_class("bz-glass-button")
    widget.set_child(Icon(icon, SIZE["iconSm"]))
    widget.set_tooltip_text(tooltip)
    widget.set_valign(Gtk.Align.CENTER)
    if on_click:
        widget.connect("clicked", lambda *_: on_click())
    return widget


def menu_button(child, menu_model=None, popover=None, css=(), tooltip=None):
    widget = Gtk.MenuButton()
    widget.set_child(child)
    for c in css:
        widget.add_css_class(c)
    if menu_model is not None:
        widget.set_menu_model(menu_model)
    if popover is not None:
        widget.set_popover(popover)
    if tooltip:
        widget.set_tooltip_text(tooltip)
    widget.set_valign(Gtk.Align.CENTER)
    return widget


class Segmented(Gtk.Box):
    """BZSegmented: a pill of options; the chosen one sits on a raised surface, not amber."""

    def __init__(self, segments, selected, on_change):
        super().__init__(spacing=S("05"))
        self.add_css_class("bz-segmented")
        self.set_valign(Gtk.Align.CENTER)
        self._buttons = {}
        self._on_change = on_change
        self._updating = False
        group = None
        for value, title, icon, tip in segments:
            b = Gtk.ToggleButton()
            content = box(spacing=6)
            content.set_halign(Gtk.Align.CENTER)
            if icon:
                content.append(Icon(icon, SIZE["iconSm"]))
            if title:
                content.append(Gtk.Label(label=title))
            else:
                b.add_css_class("icon")
            b.set_child(content)
            if tip:
                b.set_tooltip_text(tip)
            if group:
                b.set_group(group)
            group = group or b
            b.connect("toggled", self._toggled, value)
            self._buttons[value] = b
            self.append(b)
        self.select(selected)

    def _toggled(self, b, value):
        if b.get_active() and not self._updating:
            self._on_change(value)

    def select(self, value):
        self._updating = True
        if value in self._buttons:
            self._buttons[value].set_active(True)
        self._updating = False


def badge(text, mono=False, accent=False):
    widget = Gtk.Label(label=text)
    widget.add_css_class("bz-badge")
    widget.set_valign(Gtk.Align.CENTER)
    if mono:
        widget.add_css_class("mono")
    if accent:
        widget.add_css_class("accent")
    return widget


def progress_bar(fraction=0.0):
    widget = Gtk.ProgressBar()
    widget.add_css_class("bz-progress")
    widget.set_fraction(fraction)
    widget.set_valign(Gtk.Align.CENTER)
    widget.set_hexpand(True)
    return widget


def icon_tile(icon, tint):
    """BZIconTile: a 28 px rounded tile in a soft tint with the icon in the strong one."""
    tile = box(css=("bz-icon-tile", f"bz-tint-{tint}"))
    tile.set_size_request(SIZE["avatar"], SIZE["avatar"])
    tile.set_valign(Gtk.Align.START)
    tile.set_hexpand(False)
    image = Icon(icon)
    image.set_hexpand(True)
    tile.append(image)
    return tile


def section_title(text):
    return label(text.upper(), css=("bz-section",))


def empty_state(icon, title, message, actions=()):
    """BZEmptyState: an icon, the title in the display face, one sentence and the actions."""
    content = vbox(spacing=S(2))
    content.set_valign(Gtk.Align.CENTER)
    content.set_halign(Gtk.Align.CENTER)
    content.set_margin_start(S(8))
    content.set_margin_end(S(8))
    image = Icon(icon, S(10), css=("bz-empty-icon",))
    image.set_margin_bottom(S(1))
    content.append(image)
    content.append(label(title, css=("bz-display", "bz-text"), xalign=0.5, wrap=True, justify=Gtk.Justification.CENTER))
    content.append(label(message, css=("bz-body", "bz-text2"), xalign=0.5, wrap=True,
                         justify=Gtk.Justification.CENTER))
    if actions:
        row = box(spacing=S(2), children=actions)
        row.set_halign(Gtk.Align.CENTER)
        row.set_margin_top(S(2))
        content.append(row)
    return content


class FormGroup(Gtk.Box):
    """BZFormGroup + BZFormRow: rows of label (120 px) and controls on surface1, hairlines between."""

    def __init__(self):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        self.add_css_class("bz-form-group")
        self.set_overflow(Gtk.Overflow.HIDDEN)
        self._rows = 0

    def row(self, title, *widgets):
        row = box(spacing=S(3), css=("bz-form-row",))
        if self._rows == 0:
            row.add_css_class("first")
        self._rows += 1
        name = label(title, css=("bz-form-label",))
        name.set_size_request(SIZE["formLabelWidth"], -1)
        row.append(name)
        for widget in widgets:
            row.append(widget)
        self.append(row)
        return row


def field(text="", placeholder="", mono=False, password=False, width=None, on_change=None, on_activate=None):
    widget = Gtk.PasswordEntry() if password else Gtk.Entry()
    widget.add_css_class("bz-field")
    if mono:
        widget.add_css_class("mono")
    if password:
        widget.set_property("placeholder-text", placeholder)
        widget.set_show_peek_icon(True)
    else:
        widget.set_placeholder_text(placeholder)
    widget.set_text(text or "")
    widget.set_valign(Gtk.Align.CENTER)
    if width:
        widget.set_size_request(width, -1)
        widget.set_hexpand(False)
        if hasattr(widget, "set_width_chars"):
            widget.set_width_chars(1)  # otherwise GtkEntry asks for room for ~20 characters
            widget.set_max_width_chars(1)
    else:
        widget.set_hexpand(True)
    if on_change:
        widget.connect("changed", lambda w: on_change(w.get_text()))
    if on_activate:
        widget.connect("activate", lambda *_: on_activate())
    return widget


def dropdown(options, selected, on_change):
    """options: [(value, title)]"""
    widget = Gtk.DropDown.new_from_strings([title for _, title in options])
    values = [value for value, _ in options]
    if selected in values:
        widget.set_selected(values.index(selected))
    widget.connect("notify::selected", lambda w, _: on_change(values[w.get_selected()]))
    widget.set_valign(Gtk.Align.CENTER)
    widget.add_css_class("bz-field")
    return widget


def checkbox(title, active, on_change):
    widget = Gtk.CheckButton(label=title)
    widget.set_active(active)
    widget.connect("toggled", lambda w: on_change(w.get_active()))
    return widget


def clamp(child, width):
    """Centres `child` at most `width` wide."""
    holder = box()
    holder.set_hexpand(True)
    child.set_size_request(-1, -1)
    child.set_hexpand(True)
    child.set_halign(Gtk.Align.FILL)
    inner = box(children=[child])
    inner.set_halign(Gtk.Align.CENTER)
    inner.set_size_request(width, -1)
    holder.append(inner)
    inner.set_hexpand(True)
    return holder


# MARK: Avatars and tiles

def tile_radius_class(size):
    """Square tiles round like .bz-avatar: 6 when small, 8 when medium, 12 when large."""
    if size < SIZE["controlSm"]:
        return "r-sm"
    if size < SIZE["avatarLarge"] - S(2):
        return "r-md"
    return "r-lg"


def initials(name):
    words = [w for w in name.replace(".", " ").replace("-", " ").split(" ") if w]
    return "".join(w[0] for w in words[:2]).upper() or "?"


class ServerAvatar(Gtk.Overlay):
    """The server's custom icon, or its initials on its label colour (.bz-avatar)."""

    def __init__(self, server, size):
        super().__init__()
        self.size = size
        self.set_size_request(size, size)
        self.set_valign(Gtk.Align.CENTER)
        self.set_halign(Gtk.Align.CENTER)
        self.set_hexpand(False)  # the centred initials expand inside the tile, not beyond it
        self.tile = box(css=("bz-avatar", tile_radius_class(size)))
        self.tile.set_overflow(Gtk.Overflow.HIDDEN)
        self.tile.set_size_request(size, size)
        self.set_child(self.tile)
        self.update(server)

    def update(self, server):
        for c in list(self.tile.get_css_classes()):
            if c.startswith("bz-label-"):
                self.tile.remove_css_class(c)
        while self.tile.get_first_child():
            self.tile.remove(self.tile.get_first_child())
        path = ServerIcons.path(server.icon_file)
        if path:
            # An image at the avatar's size (a Gtk.Picture would ask for the file's own 256 px).
            image = Gtk.Image.new_from_paintable(Gdk.Texture.new_from_filename(str(path)))
            image.set_pixel_size(self.size)
            image.set_hexpand(True)
            self.tile.append(image)
        else:
            self.tile.add_css_class("bz-label-" + theme.label_color(server.color_index))
            text = Gtk.Label(label=initials(server.display_name))
            text.set_hexpand(True)
            attrs = Pango.AttrList()
            attrs.insert(Pango.attr_size_new_absolute(int(self.size * 0.38 * Pango.SCALE)))
            attrs.insert(Pango.attr_weight_new(Pango.Weight.BOLD))
            text.set_attributes(attrs)
            text.add_css_class("bz-on-accent")
            self.tile.append(text)


class ProtocolIcon(Gtk.Box):
    """A tile in the protocol's label colour with its icon in onAccent."""

    def __init__(self, proto, size):
        super().__init__()
        self.size = size
        self.add_css_class("bz-avatar")
        self.add_css_class(tile_radius_class(size))
        self.add_css_class("bz-on-accent")
        self.set_size_request(size, size)
        self.set_halign(Gtk.Align.CENTER)
        self.set_valign(Gtk.Align.CENTER)
        self.set_hexpand(False)
        self.icon = Icon(Protocol.ICONS[proto], int(size * 0.44))
        self.icon.set_hexpand(True)
        self.append(self.icon)
        self.proto = None
        self.set_proto(proto)

    def set_proto(self, proto):
        if self.proto:
            self.remove_css_class("bz-label-" + Protocol.COLORS[self.proto])
        self.proto = proto
        self.add_css_class("bz-label-" + Protocol.COLORS[proto])
        self.icon.set_icon(Protocol.ICONS[proto])


# MARK: File icons

_folder_icons = {}


def file_gicon(item, local):
    """The theme's icon for a file type; local folders get their own (Downloads, Desktop…)."""
    if item.is_dir:
        if local and item.path not in _folder_icons:
            try:
                info = Gio.File.new_for_path(item.path).query_info("standard::icon", Gio.FileQueryInfoFlags.NONE, None)
                _folder_icons[item.path] = info.get_icon()
            except GLib.Error:
                _folder_icons[item.path] = None
        return (_folder_icons.get(item.path) if local else None) or Gio.ThemedIcon.new_from_names(["folder"])
    content_type, _ = Gio.content_type_guess(item.name, None)
    return Gio.content_type_get_icon(content_type or "application/octet-stream")


class FileIcon(Gtk.Image):
    def __init__(self, size):
        super().__init__()
        self.set_pixel_size(size)

    def show(self, item, local):
        self.set_from_gicon(file_gicon(item, local))


def thumbnail(path, size):
    """A thumbnail for a local file, or None: images are scaled here; other types come from the desktop's
    thumbnail cache when the file manager has made one. Call off the main thread."""
    try:
        info = Gio.File.new_for_path(path).query_info("standard::content-type,thumbnail::path,standard::size",
                                                      Gio.FileQueryInfoFlags.NONE, None)
    except GLib.Error:
        return None
    cached = info.get_attribute_byte_string("thumbnail::path")
    source = cached if cached and os.path.exists(cached) else None
    if source is None:
        content_type = info.get_content_type() or ""
        if not content_type.startswith("image/") or info.get_size() > 60_000_000:
            return None
        source = path
    try:
        return GdkPixbuf.Pixbuf.new_from_file_at_scale(source, size, size, True)
    except GLib.Error:
        return None
