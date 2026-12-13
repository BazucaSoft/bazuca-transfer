"""Things drawn over the window: questions and messages, and a pane that is connecting."""
import time

from gi.repository import GLib, Gtk, Pango

from ..aio import observe_until_destroyed, release_observers
from ..app_model import ALTERNATE, CANCEL, CONFIRM, DialogAnswer
from ..models import Protocol
from . import widgets as W

S = W.S
SIZE = W.SIZE


class DialogOverlay(Gtk.Revealer):
    """Questions and messages (delete?, trust this server?, errors) as an alert card in the middle of the window,
    instead of a separate alert window. One at a time."""

    def __init__(self, app):
        super().__init__()
        self.app = app
        self.set_transition_type(Gtk.RevealerTransitionType.CROSSFADE)
        self.set_transition_duration(200)
        self.set_can_target(False)
        self.shown = None
        self.previous_focus = None
        self.scrim = Gtk.Overlay()
        background = W.box(css=("bz-scrim",))
        background.set_hexpand(True)
        background.set_vexpand(True)
        background.add_controller(Gtk.GestureClick())  # clicks stop here
        self.scrim.set_child(background)
        self.set_child(self.scrim)
        self.card = None
        observe_until_destroyed(self, app, lambda _, names: self.update() if "dialogs" in names or "*" in names
                                else None)

    def update(self):
        dialog = self.app.dialogs[0] if self.app.dialogs else None
        if dialog is self.shown:
            return
        if self.card:
            self.scrim.remove_overlay(self.card)
            self.card = None
        self.shown = dialog
        if dialog is None:
            self.set_reveal_child(False)
            self.set_can_target(False)
            if self.previous_focus is not None and self.previous_focus.get_root() is not None:
                self.previous_focus.grab_focus()
            self.previous_focus = None
            return
        if self.previous_focus is None:
            root = self.get_root()
            self.previous_focus = root.get_focus() if root else None
        self.card, default = self._card(dialog)
        self.scrim.add_overlay(self.card)
        self.set_can_target(True)
        self.set_reveal_child(True)
        GLib.idle_add(lambda: default.grab_focus() and False)

    def _card(self, dialog):
        """.bz-alert: solid surface, title as a question, buttons stacked with the default one on top."""
        if dialog.destructive:
            tint = "danger"
        elif dialog.cancel is None:
            tint = "warning"
        else:
            tint = "info"
        card = W.vbox(spacing=S(3), css=("bz-alert",))
        card.set_size_request(300, -1)
        card.set_halign(Gtk.Align.CENTER)
        card.set_valign(Gtk.Align.CENTER)
        card.set_margin_top(S(5))
        card.set_margin_bottom(S(5))

        icon = W.box(css=("bz-alert-icon", f"bz-tint-{tint}"))
        icon.set_halign(Gtk.Align.CENTER)
        image = W.Icon(dialog.icon, SIZE["iconLg"])
        image.set_hexpand(True)
        icon.append(image)
        card.append(icon)

        texts = W.vbox(spacing=6)
        texts.append(W.label(dialog.title, css=("bz-title2", "bz-text"), xalign=0.5, wrap=True,
                             justify=Gtk.Justification.CENTER))
        if dialog.message:
            texts.append(W.label(dialog.message, css=("bz-callout", "bz-text2"), xalign=0.5, wrap=True,
                                 selectable=True, justify=Gtk.Justification.CENTER))
        card.append(texts)
        for child in (texts.get_first_child(), texts.get_last_child()):
            child.set_max_width_chars(30)

        if dialog.detail:
            detail = W.label(dialog.detail, css=("bz-caption", "bz-mono", "bz-text", "bz-namebox"), xalign=0.5,
                             wrap=True, selectable=True, justify=Gtk.Justification.CENTER)
            card.append(detail)
        if dialog.names:
            names = W.vbox(spacing=S(1), css=("bz-namebox",))
            shown = dialog.names[:8]  # at most 8, so the card stays on screen
            for name in shown:
                row = W.box(spacing=6)
                row.append(W.Icon("file", SIZE["iconSm"], css=("bz-text3",)))
                row.append(W.label(name, css=("bz-callout", "bz-text"), ellipsize=Pango.EllipsizeMode.MIDDLE))
                names.append(row)
            if len(dialog.names) > len(shown):
                names.append(W.label(f"and {len(dialog.names) - len(shown)} more", css=("bz-callout", "bz-text2")))
            card.append(names)

        check = None
        if dialog.checkbox:
            check = Gtk.CheckButton(label=dialog.checkbox)
            card.append(check)

        def answer(choice):
            self.app.answer(dialog, DialogAnswer(choice, bool(check and check.get_active())))

        buttons = W.vbox(spacing=S(2))
        buttons.set_margin_top(6)
        default = W.button(dialog.confirm, "danger-solid" if dialog.destructive else "primary", full=True,
                           on_click=lambda: answer(CONFIRM))
        buttons.append(default)
        if dialog.alternate:
            buttons.append(W.button(dialog.alternate, full=True, on_click=lambda: answer(ALTERNATE)))
        if dialog.cancel:
            buttons.append(W.button(dialog.cancel, full=True, on_click=lambda: answer(CANCEL)))
        card.append(buttons)

        # Return answers, Escape cancels, and the file list's keys don't reach the files behind.
        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)

        def pressed(controller, keyval, keycode, state):
            from gi.repository import Gdk
            if keyval in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
                focus = card.get_root().get_focus() if card.get_root() else None
                if isinstance(focus, Gtk.Button) and focus is not default:
                    return False
                answer(CONFIRM)
                return True
            if keyval == Gdk.KEY_Escape:
                answer(CONFIRM if dialog.cancel is None else CANCEL)
                return True
            return False
        keys.connect("key-pressed", pressed)
        card.add_controller(keys)
        return card, default


class ConnectingOverlay(Gtk.Box):
    """Covers a pane while it connects: which server, how long it has been trying, and a way to give up."""

    def __init__(self, attempt, cancel):
        super().__init__()
        self.attempt = attempt
        self.add_css_class("bz-connecting")
        self.set_hexpand(True)
        self.set_vexpand(True)
        self.add_controller(Gtk.GestureClick())
        server = attempt.server

        card = W.vbox(spacing=S(4), css=("bz-glass", "bz-connecting-card"))
        card.set_halign(Gtk.Align.CENTER)
        card.set_valign(Gtk.Align.CENTER)
        card.set_hexpand(True)
        card.set_size_request(SIZE["toastWidth"], -1)
        card.set_margin_start(S(5))
        card.set_margin_end(S(5))

        rings = Gtk.Overlay()
        rings.set_size_request(110, 96)
        holder = W.box()
        holder.set_size_request(110, 96)
        rings.set_child(holder)
        for delay in ("", "late"):
            ring = W.box(css=("bz-pulse",) + ((delay,) if delay else ()))
            ring.set_halign(Gtk.Align.CENTER)
            ring.set_valign(Gtk.Align.CENTER)
            rings.add_overlay(ring)
        avatar = W.ServerAvatar(server, S(16))
        rings.add_overlay(avatar)
        rings.set_halign(Gtk.Align.CENTER)
        card.append(rings)

        texts = W.vbox(spacing=S(1))
        texts.append(W.label(f"Connecting to {server.display_name}", css=("bz-title3", "bz-text"), xalign=0.5,
                             wrap=True, justify=Gtk.Justification.CENTER))
        port = "" if server.port == Protocol.PORTS[server.proto] else f":{server.port}"
        texts.append(W.label(f"{Protocol.SHORT[server.proto]} · {server.host}{port}", css=("bz-mono", "bz-text2"),
                             xalign=0.5, ellipsize=Pango.EllipsizeMode.MIDDLE))
        card.append(texts)

        status = W.box(spacing=S(2))
        status.set_halign(Gtk.Align.CENTER)
        spinner = Gtk.Spinner()
        spinner.start()
        status.append(spinner)
        self.status = W.label("", css=("bz-caption", "bz-num"))
        status.append(self.status)
        card.append(status)

        stop = W.button("Cancel", on_click=cancel)
        stop.set_halign(Gtk.Align.CENTER)
        card.append(stop)
        self.append(card)

        self._tick()
        self._timer = GLib.timeout_add_seconds(1, self._tick)
        observe_until_destroyed(self, attempt, lambda *_: self._tick())

    def stop(self):
        if self._timer:
            GLib.source_remove(self._timer)
            self._timer = None
        release_observers(self)

    def _tick(self):
        elapsed = int(time.monotonic() - self.attempt.started)
        if self.attempt.phase == self.attempt.CREDENTIALS:
            text = "Reading the password from the keyring…"
        elif elapsed < 3:
            text = "Contacting the server…"
        elif elapsed < 10:
            text = f"Waiting for the server · {elapsed} s"
        else:
            text = f"The server is slow to respond · {elapsed} s"
        self.status.set_label(text)
        for c in ("bz-text2", "bz-warning-text"):
            self.status.remove_css_class(c)
        self.status.add_css_class("bz-warning-text" if elapsed >= 10 else "bz-text2")
        return True
