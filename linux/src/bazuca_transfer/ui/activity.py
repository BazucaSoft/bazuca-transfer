"""Activity: the popover listing transfers, the toolbar button, and the cards floating at the bottom of the window."""
import math

from gi.repository import Gio, GLib, Gtk, Pango

from .. import desktop, theme
from ..aio import observe_until_destroyed, release_observers, spawn
from ..models import FileItem, Format, Path
from ..resources import log_dir
from ..transfers import TransferTask
from ..updater import Updater
from . import widgets as W

S = W.S
SIZE = W.SIZE


def _rgba(cr, name):
    c = theme.color(name)
    cr.set_source_rgba(c.red, c.green, c.blue, c.alpha)


class Ring(Gtk.DrawingArea):
    """Circular progress (the toolbar button, the transfer card)."""

    def __init__(self, size, width):
        super().__init__()
        self.fraction = 0.0
        self.line = width
        self.set_content_width(size)
        self.set_content_height(size)
        self.set_draw_func(self._draw)
        self.set_valign(Gtk.Align.CENTER)

    def set_fraction(self, fraction):
        self.fraction = fraction
        self.queue_draw()

    def _draw(self, area, cr, width, height):
        radius = min(width, height) / 2 - self.line / 2
        cx, cy = width / 2, height / 2
        cr.set_line_width(self.line)
        _rgba(cr, "fillTrack")
        cr.arc(cx, cy, radius, 0, 2 * math.pi)
        cr.stroke()
        _rgba(cr, "accent")
        cr.set_line_cap(1)  # round
        start = -math.pi / 2
        cr.arc(cx, cy, radius, start, start + 2 * math.pi * max(0.03, min(1.0, self.fraction)))
        cr.stroke()


def _headline(task):
    target = f"“{Path.name(task.destination)}”"
    if task.state == TransferTask.DONE:
        verb = "Uploaded" if task.direction == TransferTask.UPLOAD else "Downloaded"
    else:
        verb = "Uploading" if task.direction == TransferTask.UPLOAD else "Downloading"
    if task.file_count > 1:
        shown = task.file_count if task.state == TransferTask.DONE else min(task.files_done + 1, task.file_count)
        return f"{verb} {shown} of {task.file_count} to {target}"
    return f"{verb} {task.name}"


def _detail(task):
    if task.state == TransferTask.QUEUED:
        return "Waiting…"
    if task.state == TransferTask.RUNNING:
        text = f"{Format.size(task.done_bytes)} of {Format.size(task.total_bytes)}"
        speed = task.bytes_per_second
        if speed > 0:
            remaining = (task.total_bytes - task.done_bytes) / speed
            text += f" — {Format.duration(remaining)} — {Format.size(int(speed))}/s"
        if task.file_count > 1:
            text += "\n" + task.current_file
        return text
    if task.state == TransferTask.DONE:
        seconds = (task.finished_at or 0) - (task.started_at or 0)
        return f"{Format.size(task.total_bytes)} in {Format.duration(seconds)} — {task.server_name}"
    if task.state == TransferTask.CANCELLED:
        return "Stopped"
    return task.error or "Failed"


class ActivityRow(Gtk.Box):
    TINTS = {TransferTask.DONE: "success", TransferTask.FAILED: "danger", TransferTask.CANCELLED: "neutral"}
    BADGES = {TransferTask.DONE: "check", TransferTask.FAILED: "triangle-alert", TransferTask.CANCELLED: "x"}

    def __init__(self, app, task):
        super().__init__(spacing=S(3), css_classes=["bz-activity-row"])
        self.app, self.task = app, task
        icon = Gtk.Overlay()
        file_icon = W.FileIcon(SIZE["avatar"] + S("05"))
        file_icon.show(FileItem(task.name, "/" + task.name, False), False)
        icon.set_child(file_icon)
        self.badge = W.box(css=("bz-alert-icon",))
        self.badge.set_size_request(SIZE["iconMd"], SIZE["iconMd"])
        self.badge.set_halign(Gtk.Align.END)
        self.badge.set_valign(Gtk.Align.END)
        self.badge_icon = W.Icon("arrow-up", 10)
        self.badge_icon.set_hexpand(True)
        self.badge.append(self.badge_icon)
        icon.add_overlay(self.badge)
        icon.set_valign(Gtk.Align.START)
        self.append(icon)
        texts = W.vbox(spacing=S(1))
        texts.set_hexpand(True)
        self.title = W.label("", css=("bz-headline", "bz-text"), ellipsize=Pango.EllipsizeMode.MIDDLE)
        self.bar = W.progress_bar()
        self.detail = W.label("", css=("bz-caption", "bz-num"), wrap=True, lines=2, ellipsize=Pango.EllipsizeMode.END)
        texts.append(self.title)
        texts.append(self.bar)
        texts.append(self.detail)
        self.append(texts)
        self.button = Gtk.Button()
        self.button.add_css_class("bz-close")
        self.button_icon = W.Icon("circle-x", SIZE["iconMd"])
        self.button.set_child(self.button_icon)
        self.button.set_valign(Gtk.Align.START)
        self.button.connect("clicked", lambda *_: task.cancel() if task.is_active else app.transfers.remove(task))
        self.append(self.button)
        self.update()

    def update(self):
        task = self.task
        self.title.set_label(_headline(task))
        self.bar.set_visible(task.is_active)
        self.bar.set_fraction(task.fraction)
        self.detail.set_label(_detail(task))
        for c in ("bz-text2", "bz-danger-text"):
            self.detail.remove_css_class(c)
        self.detail.add_css_class("bz-danger-text" if task.state == TransferTask.FAILED else "bz-text2")
        tint = self.TINTS.get(task.state, "accent")
        for c in list(self.badge.get_css_classes()):
            if c.startswith("bz-tint-"):
                self.badge.remove_css_class(c)
        self.badge.add_css_class(f"bz-tint-{tint}")
        self.badge_icon.set_icon(self.BADGES.get(task.state, "arrow-up" if task.direction == TransferTask.UPLOAD
                                                 else "arrow-down"))
        self.button_icon.set_icon("circle-x" if task.is_active else "circle-minus")
        self.button.set_tooltip_text("Stop" if task.is_active else "Remove")


class ActivityPopover(Gtk.Popover):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.add_css_class("bz-activity")
        content = W.vbox()
        content.set_size_request(420, -1)
        head = W.box(spacing=S(2))
        for side in ("start", "end"):
            getattr(head, f"set_margin_{side}")(S(4))
        head.set_margin_top(S(3))
        head.set_margin_bottom(S(3))
        head.append(W.Icon("arrow-up-down", SIZE["iconMd"], css=("bz-text2",)))
        head.append(W.label("Activity", css=("bz-title3", "bz-text")))
        head.append(W.spacer())
        menu = Gio.Menu()
        menu.append("Clear Finished", "activity.clear")
        menu.append("Show Connection Logs", "activity.logs")
        group = Gio.SimpleActionGroup()
        for name, handler in (("clear", app.transfers.clear_finished), ("logs", lambda: desktop.open_folder(str(log_dir())))):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda *_, h=handler: h())
            group.add_action(action)
        self.insert_action_group("activity", group)
        gear = Gtk.MenuButton()
        gear.add_css_class("bz-tool")
        gear.set_child(W.Icon("settings", SIZE["iconMd"]))
        gear.set_menu_model(menu)
        head.append(gear)
        self.clear = W.button("Clear", size="small", on_click=app.transfers.clear_finished)
        self.clear.set_valign(Gtk.Align.CENTER)
        head.append(self.clear)
        content.append(head)
        content.append(W.hairline())
        self.stack = Gtk.Stack()
        empty = W.vbox(spacing=S(2))
        empty.set_margin_top(S(10))
        empty.set_margin_bottom(S(10))
        empty.append(W.Icon("inbox", S(8), css=("bz-text3",)))
        empty.append(W.label("No activity", css=("bz-headline", "bz-text2"), xalign=0.5))
        empty.append(W.label("Drag files from the file manager onto a server to upload them.",
                             css=("bz-caption", "bz-text3"), xalign=0.5))
        self.stack.add_named(empty, "empty")
        self.list = W.vbox()
        scroller = Gtk.ScrolledWindow()
        scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroller.set_propagate_natural_height(True)
        scroller.set_max_content_height(380)
        scroller.set_child(self.list)
        self.stack.add_named(scroller, "list")
        content.append(self.stack)
        self.set_child(content)
        self.rows = {}
        observe_until_destroyed(self, app.transfers, lambda _, names: self.update("tasks" in names))
        self.connect("closed", lambda *_: app.set(show_activity=False))
        self.update(True)

    def update(self, structure):
        tasks = self.app.transfers.tasks
        self.clear.set_sensitive(any(not t.is_active for t in tasks))
        self.stack.set_visible_child_name("list" if tasks else "empty")
        if structure:
            while self.list.get_first_child():
                self.list.remove(self.list.get_first_child())
            self.rows = {}
            for task in tasks:
                row = ActivityRow(self.app, task)
                self.rows[task.id] = row
                self.list.append(row)
                separator = W.hairline()
                separator.set_margin_start(S(12) + 6)
                self.list.append(separator)
        else:
            for task in tasks:
                if task.id in self.rows:
                    self.rows[task.id].update()


class ActivityButton(Gtk.MenuButton):
    """Toolbar button: arrows, or a progress ring while transfers run."""

    def __init__(self, app):
        super().__init__()
        self.app = app
        self.add_css_class("bz-tool")
        self.set_tooltip_text("Activity")
        self.stack = Gtk.Stack()
        self.stack.add_named(W.Icon("arrow-up-down", SIZE["iconMd"]), "idle")
        self.ring = Ring(SIZE["iconMd"], 2.2)
        self.stack.add_named(self.ring, "busy")
        self.set_child(self.stack)
        self.set_popover(ActivityPopover(app))
        observe_until_destroyed(self, app.transfers, lambda *_: self.update())
        observe_until_destroyed(self, app, lambda _, names: self.set_active(app.show_activity)
                                if "show_activity" in names else None)
        self.update()

    def update(self):
        transfers = self.app.transfers
        self.stack.set_visible_child_name("busy" if transfers.active_count else "idle")
        self.ring.set_fraction(transfers.overall_fraction)


class TransferCard(Gtk.Box):
    def __init__(self, app):
        super().__init__(spacing=S(3), css_classes=["bz-glass", "bz-hud-card"])
        self.app = app
        self.set_size_request(420, -1)
        ring = Gtk.Overlay()
        self.ring = Ring(SIZE["avatar"] + S("05"), 3)
        ring.set_child(self.ring)
        self.arrow = W.Icon("arrow-up", SIZE["iconSm"], css=("bz-accent-text",))
        ring.add_overlay(self.arrow)
        self.append(ring)
        texts = W.vbox(spacing=S("05"))
        texts.set_hexpand(True)
        top = W.box(spacing=6)
        self.title = W.label("", css=("bz-headline", "bz-text"), ellipsize=Pango.EllipsizeMode.MIDDLE)
        self.title.set_hexpand(True)
        self.percent = W.label("", css=("bz-callout", "bz-semibold", "bz-accent-text", "bz-num"))
        top.append(self.title)
        top.append(self.percent)
        texts.append(top)
        self.detail = W.label("", css=("bz-caption", "bz-text2", "bz-num"), ellipsize=Pango.EllipsizeMode.END)
        texts.append(self.detail)
        self.append(texts)
        self.others = W.badge("")
        self.append(self.others)
        stop = Gtk.Button()
        stop.add_css_class("bz-hud-close")
        stop.set_child(W.Icon("x", 12))
        stop.set_tooltip_text("Stop")
        stop.set_valign(Gtk.Align.CENTER)
        stop.connect("clicked", lambda *_: self.task and self.task.cancel())
        self.append(stop)
        self.task = None
        self.set_tooltip_text("Click to show all activity")
        click = Gtk.GestureClick()
        click.connect("released", lambda *_: app.set(show_activity=True))
        self.add_controller(click)

    def update(self, task, others, overall):
        self.task = task
        upload = task.direction == TransferTask.UPLOAD
        self.ring.set_fraction(overall)
        self.arrow.set_icon("arrow-up" if upload else "arrow-down")
        name = task.current_file if task.file_count > 1 and task.current_file else task.name
        verb = "Uploading" if upload else "Downloading"
        if task.file_count > 1:
            title = f"{verb} {min(task.files_done + 1, task.file_count)} of {task.file_count} · {name}"
        else:
            title = f"{verb} {name}"
        self.title.set_label(title)
        self.percent.set_label(f"{round(overall * 100)}%")
        parts = [f"{Format.size(task.done_bytes)} of {Format.size(task.total_bytes)}"]
        speed = task.bytes_per_second
        if speed > 0:
            parts.append(f"{Format.size(int(speed))}/s")
            remaining = (task.total_bytes - task.done_bytes) / speed
            if remaining >= 1:
                parts.append(f"{Format.duration(remaining)} left")
        parts.append(f"to {task.server_name}" if upload else f"from {task.server_name}")
        self.detail.set_label(" · ".join(parts))
        self.others.set_visible(others > 0)
        self.others.set_label(f"+{others}")
        self.others.set_tooltip_text(f"{others} more in the queue")


class OperationCard(Gtk.Box):
    def __init__(self, operation):
        super().__init__(spacing=S(3), css_classes=["bz-glass", "bz-hud-card"])
        self.operation = operation
        self.set_size_request(420, -1)
        destructive = operation.icon == "trash-2"
        self.append(W.icon_tile(operation.icon, "danger" if destructive else "accent"))
        texts = W.vbox(spacing=6)
        texts.set_hexpand(True)
        texts.set_valign(Gtk.Align.CENTER)
        self.title = W.label("", css=("bz-headline", "bz-text"), ellipsize=Pango.EllipsizeMode.MIDDLE)
        texts.append(self.title)
        self.bar = W.progress_bar()
        self.bar.set_visible(len(operation.names) > 1)
        texts.append(self.bar)
        self.append(texts)
        if len(operation.names) <= 1:
            spinner = Gtk.Spinner()
            spinner.start()
            self.append(spinner)
        observe_until_destroyed(self, operation, lambda *_: self.update())
        self.update()

    def update(self):
        self.title.set_label(self.operation.title)
        self.bar.set_fraction(self.operation.fraction)


def toast_card(toast):
    """BZToast: a success tile and the text, in glass."""
    card = W.box(spacing=S(3), css=("bz-glass", "bz-hud-card"))
    card.set_size_request(SIZE["toastWidth"], -1)
    card.append(W.icon_tile(toast.icon, "success"))
    text = W.label(toast.text, css=("bz-headline", "bz-text"), ellipsize=Pango.EllipsizeMode.MIDDLE)
    text.set_valign(Gtk.Align.CENTER)
    card.append(text)
    return card


class UpdateCard(Gtk.Box):
    """The updater's toast: new version, download progress, up to date, or what went wrong."""

    def __init__(self, app):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=S(3), css_classes=["bz-glass", "bz-hud-card"])
        self.app = app
        self.updater = Updater.shared
        self.set_size_request(SIZE["toastWidth"], -1)
        self.shown_state = None
        observe_until_destroyed(self, self.updater, lambda *_: self.update())
        self.update()

    def _row(self, icon, tint, title, detail=None, spinner=False, closable=False):
        row = W.box(spacing=S(3))
        row.append(W.icon_tile(icon, tint))
        texts = W.vbox(spacing=S("05"))
        texts.set_hexpand(True)
        texts.set_valign(Gtk.Align.CENTER)
        texts.append(W.label(title, css=("bz-headline", "bz-text"), wrap=True))
        if detail:
            texts.append(W.label(detail, css=("bz-caption", "bz-text2", "bz-num"), wrap=True, selectable=True))
        row.append(texts)
        if spinner:
            s = Gtk.Spinner()
            s.start()
            row.append(s)
        if closable:
            close = Gtk.Button()
            close.add_css_class("bz-close")
            close.set_child(W.Icon("x", 12))
            close.set_tooltip_text("Close")
            close.set_valign(Gtk.Align.START)
            close.connect("clicked", lambda *_: self.updater.dismiss())
            row.append(close)
        return row

    def update(self):
        u = self.updater
        while self.get_first_child():
            self.remove(self.get_first_child())
        name = "Bazuca Transfer"
        self.set_visible(not u.dismissed and u.state != Updater.IDLE)
        if u.state == Updater.CHECKING:
            self.append(self._row("refresh-cw", "info", "Checking for updates…", spinner=True))
        elif u.state == Updater.UP_TO_DATE:
            from ..resources import version_text
            self.append(self._row("check", "success", f"{name} is up to date", version_text(), closable=True))
            if self.shown_state != u.state:
                # Like a toast: "up to date" goes away by itself, errors stay.
                GLib.timeout_add_seconds(5, lambda: u.state == Updater.UP_TO_DATE and u.dismiss() and False)
        elif u.state == Updater.AVAILABLE:
            from ..resources import version_text
            release = u.release
            replaces = u.can_install and release.asset_url  # otherwise the release page has it
            self.append(self._row("arrow-down", "accent", f"{name} {release.version} is available",
                                  f"You have: {version_text()}." + ("" if replaces else
                                                                     " Get the new package from the release page.")))
            buttons = W.box(spacing=S(2))
            buttons.append(W.button("What’s New", "ghost", "small", on_click=lambda: desktop.open_url(release.notes_url)))
            buttons.append(W.spacer())
            buttons.append(W.button("Later", size="small", on_click=u.dismiss))
            buttons.append(W.button("Update" if replaces else "Download", "primary", "small",
                                    on_click=lambda: spawn(self.app.install_update(release))))
            self.append(buttons)
        elif u.state == Updater.DOWNLOADING:
            self.append(self._row("arrow-down", "accent", f"Downloading {name} {u.release.version}…",
                                  f"{round(u.fraction * 100)}%"))
            self.append(W.progress_bar(u.fraction))
        elif u.state == Updater.INSTALLING:
            self.append(self._row("package", "accent", f"Installing {name} {u.release.version}…",
                                  "It will reopen by itself.", spinner=True))
        elif u.state == Updater.FAILED:
            self.append(self._row("triangle-alert", "danger", "Update failed", u.message, closable=True))
        self.shown_state = u.state


class ActivityHUD(Gtk.Box):
    """Floating glass cards at the bottom of the window: the update card, running deletes and moves, the running
    transfer, and a short confirmation when they finish."""

    def __init__(self, app):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=S(2))
        self.app = app
        self.set_halign(Gtk.Align.END)
        self.set_valign(Gtk.Align.END)
        self.set_margin_bottom(SIZE["statusbarHeight"] + S(3))
        self.set_margin_end(S(4))
        self.append(UpdateCard(app))
        self.operations = W.vbox(spacing=S(2))
        self.append(self.operations)
        self.transfer = TransferCard(app)
        self.transfer_revealer = Gtk.Revealer(transition_type=Gtk.RevealerTransitionType.SLIDE_UP)
        self.transfer_revealer.set_child(self.transfer)
        self.append(self.transfer_revealer)
        self.toast_revealer = Gtk.Revealer(transition_type=Gtk.RevealerTransitionType.SLIDE_UP)
        self.append(self.toast_revealer)
        self.shown_operations = []
        self.shown_toast = None
        observe_until_destroyed(self, app, lambda _, names: self.update() if names & {"operations", "toast", "*"} else None)
        observe_until_destroyed(self, app.transfers, lambda *_: self.update())
        self.update()

    def update(self):
        if self.shown_operations != self.app.operations:
            while self.operations.get_first_child():
                card = self.operations.get_first_child()
                release_observers(card)
                self.operations.remove(card)
            for operation in self.app.operations:
                self.operations.append(OperationCard(operation))
            self.shown_operations = list(self.app.operations)
        transfers = self.app.transfers
        current = transfers.current
        if current:
            self.transfer.update(current, transfers.active_count - 1, transfers.overall_fraction)
        self.transfer_revealer.set_reveal_child(current is not None)
        if self.app.toast is not self.shown_toast:
            self.shown_toast = self.app.toast
            if self.app.toast:
                self.toast_revealer.set_child(toast_card(self.app.toast))
            self.toast_revealer.set_reveal_child(self.app.toast is not None)
        count = transfers.active_count
        desktop.set_badge(count, transfers.overall_fraction if count else None)
