"""Pólvora, the Bazuca Soft design system, for GTK 4.

GTK's CSS has no custom properties before 4.16, so the stylesheet (polvora.css next to this file) names the
tokens as $name and gets them filled in here from bazuca-kit's tokens.json, once per palette. Nothing in the
stylesheet or in the widgets is a loose value: a missing token goes into TOKEN_EXTRAS below (and should be
proposed for tokens.json).
"""
import ctypes
import ctypes.util
import json
import string
from pathlib import Path

from gi.repository import Adw, Gdk, Gtk, Pango

from . import resources

_tokens = json.loads((resources.POLVORA / "tokens.json").read_text())

SPACE = {k: v for k, v in _tokens["space"].items()}
RADIUS = _tokens["radius"]
SIZE = dict(_tokens["size"])
# Values the kit keeps in BazucaTokens+Extras.swift / Components.swift rather than tokens.json.
SIZE.update(toastWidth=340, avatar=28, avatarLarge=48, formLabelWidth=120)
LABELS = _tokens["label"]
MOTION = _tokens["motion"]


def space(name):
    return SPACE[str(name)]


# Extra colours per palette: bazuca.css shadows, the kit's `scrim` proposal, and a proposal of our own:
# glass without blur (GTK can't blur what is behind a widget), so the navigation layer stays legible.
TOKEN_EXTRAS = {
    "dark": {
        "scrim": "rgba(0,0,0,0.45)",
        "shadow1": "0 1px 2px rgba(0,0,0,0.35)",
        "shadow2": "0 4px 14px rgba(0,0,0,0.35), 0 1px 3px rgba(0,0,0,0.3)",
        "shadow3": "0 22px 60px rgba(0,0,0,0.55), 0 4px 14px rgba(0,0,0,0.35)",
        "glassSolid": "rgba(31,35,42,0.94)",
        "segmentOn": "#313742",
    },
    "light": {
        "scrim": "rgba(0,0,0,0.2)",
        "shadow1": "0 1px 2px rgba(20,22,30,0.08)",
        "shadow2": "0 4px 14px rgba(20,22,30,0.10), 0 1px 3px rgba(20,22,30,0.08)",
        "shadow3": "0 22px 60px rgba(20,22,30,0.20), 0 4px 14px rgba(20,22,30,0.10)",
        "glassSolid": "rgba(255,255,255,0.94)",
        "segmentOn": "#FFFFFF",
    },
}


def palette(scheme):
    """Colour tokens of the "dark" or "light" palette."""
    colors = dict(_tokens["color"][scheme])
    colors.update(TOKEN_EXTRAS[scheme])
    return colors


def _font_family(stack):
    return stack["web"]


def _variables(scheme):
    values = {}
    for name, value in palette(scheme).items():
        values[name] = value
    for name, value in LABELS.items():
        values["label_" + name] = value
    for name, value in SPACE.items():
        values["s" + name] = f"{value}px"
    for name, value in RADIUS.items():
        values["r_" + name.replace("2xl", "xxl")] = f"{value}px"
    for name, value in SIZE.items():
        values[name] = f"{value}px"
        # GTK's min-height leaves out the border: a 30 px control with a 1 px border is 28 + 2.
        values[name + "_b"] = f"{value - 2}px"
    for name, spec in _tokens["type"].items():
        values[f"t_{name}"] = f"{spec['size']}px"
        values[f"w_{name}"] = str(spec["weight"])
    fonts = _tokens["font"]
    values["font_display"] = _font_family(fonts["display"])
    values["font_mono"] = _font_family(fonts["mono"])
    values["font_pixel"] = _font_family(fonts["pixel"])
    values["fast"] = f"{MOTION['fast']}ms"
    values["base"] = f"{MOTION['base']}ms"
    values["slow"] = f"{MOTION['slow']}ms"
    return values


def _adwaita_colors(p):
    """Adwaita's own widgets (dialogs, popovers, switches…) take the Pólvora palette too."""
    named = {
        "window_bg_color": p["bgWindow"], "window_fg_color": p["text"],
        "view_bg_color": p["bgContent"], "view_fg_color": p["text"],
        "headerbar_bg_color": p["bgWindow"], "headerbar_fg_color": p["text"],
        "headerbar_border_color": p["separator"], "headerbar_backdrop_color": p["bgWindow"],
        "popover_bg_color": p["surface1"], "popover_fg_color": p["text"],
        "dialog_bg_color": p["surface1"], "dialog_fg_color": p["text"],
        "card_bg_color": p["surface1"], "card_fg_color": p["text"],
        "accent_bg_color": p["accent"], "accent_fg_color": p["onAccent"], "accent_color": p["accentText"],
        "destructive_bg_color": p["dangerSolid"], "destructive_fg_color": p["onDanger"],
        "destructive_color": p["danger"], "success_color": p["success"], "warning_color": p["warning"],
        "error_color": p["danger"],
    }
    css = "".join(f"@define-color {k} {v};\n" for k, v in named.items())
    # libadwaita 1.6 moved to CSS variables (and GTK 4.16 understands them); older ones would warn.
    if (Adw.get_major_version(), Adw.get_minor_version()) >= (1, 6):
        css += ":root {\n" + "".join(f"  --{k.replace('_', '-')}: {v};\n" for k, v in named.items()) + "}\n"
    return css


class Theme:
    """Loads the stylesheet for the palette the app shows, and swaps it when light/dark changes."""

    _template = string.Template((Path(__file__).parent / "polvora.css").read_text())

    def __init__(self):
        self.provider = Gtk.CssProvider()
        self.scheme = None
        self.listeners = []
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), self.provider,
                                                  Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        self.style_manager = Adw.StyleManager.get_default()
        self.style_manager.connect("notify::dark", lambda *_: self.apply())
        self.apply()

    @property
    def colors(self):
        return palette(self.scheme)

    def apply(self):
        scheme = "dark" if self.style_manager.get_dark() else "light"
        if scheme == self.scheme:
            return
        self.scheme = scheme
        css = _adwaita_colors(palette(scheme)) + self._template.substitute(_variables(scheme))
        if hasattr(self.provider, "load_from_string"):
            self.provider.load_from_string(css)
        else:
            self.provider.load_from_data(css, -1)
        for listener in list(self.listeners):
            listener()


_theme = None


def current():
    global _theme
    if _theme is None:
        _theme = Theme()
    return _theme


def color(name):
    """A Pólvora colour of the current palette as Gdk.RGBA (for drawing)."""
    value = current().colors.get(name) or LABELS.get(name)
    rgba = Gdk.RGBA()
    rgba.parse(value)
    return rgba


def label_color(index):
    """Server avatar colours: Pólvora labels in the order the Mac app gives them (colorIndex keeps its colour)."""
    order = ["blue", "coral", "teal", "violet", "amber", "green", "graphite", "pink"]
    return order[abs(index) % len(order)]


SERVER_LABELS = ["blue", "coral", "teal", "violet", "amber", "green", "graphite", "pink"]


def register_fonts():
    """Bricolage Grotesque (display) and Silkscreen (pixel) from bazuca-kit, for this process only. Call it before
    anything draws text: Pango reads fontconfig's list when it first needs it."""
    folder = resources.POLVORA / "Fonts"
    if not any(folder.glob("*.ttf")):
        return
    name = ctypes.util.find_library("fontconfig") or "libfontconfig.so.1"
    try:
        fc = ctypes.CDLL(name)
        fc.FcConfigAppFontAddDir.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
        fc.FcConfigAppFontAddDir(None, str(folder).encode())
    except (OSError, AttributeError):
        pass


def font(token, family=None):
    """A Pango.FontDescription for a type token (for drawn text such as avatar initials)."""
    spec = _tokens["type"][token]
    desc = Pango.FontDescription()
    if family:
        desc.set_family(family)
    desc.set_absolute_size(spec["size"] * Pango.SCALE)
    desc.set_weight(spec["weight"])
    return desc
