"""Servers, files, paths and the way sizes and dates are written."""
import math
import posixpath
import time
import uuid
from dataclasses import dataclass, field, replace
from datetime import datetime, timedelta

from gi.repository import Gio

# Swift's JSONEncoder writes dates as seconds since 2001-01-01, so servers.json moves between Mac and Linux.
_APPLE_EPOCH = 978307200.0


class Protocol:
    FTP = "ftp"
    FTPES = "ftpes"  # explicit TLS (AUTH TLS)
    FTPS = "ftps"    # implicit TLS on port 990
    SFTP = "sftp"
    ALL = [FTP, FTPES, FTPS, SFTP]

    LABELS = {FTP: "FTP", FTPES: "FTP with TLS/SSL", FTPS: "FTP with Implicit SSL", SFTP: "SFTP"}
    SHORT = {FTP: "FTP", FTPES: "FTPES", FTPS: "FTPS", SFTP: "SFTP"}
    PORTS = {FTP: 21, FTPES: 21, FTPS: 990, SFTP: 22}
    ICONS = {FTP: "arrow-up-down", FTPES: "shield-check", FTPS: "shield-check", SFTP: "square-terminal"}
    # A tile in the protocol's label colour: graphite for plain FTP, blue for TLS, green for SSH.
    COLORS = {FTP: "graphite", FTPES: "blue", FTPS: "blue", SFTP: "green"}


@dataclass
class ServerConfig:
    nickname: str = ""
    host: str = ""
    username: str = ""
    proto: str = Protocol.FTP
    port: int = 21
    initial_path: str = "/"
    verify_certificate: bool = True
    color_index: int = 0
    imported_from: str = None
    last_used: float = None  # Unix time
    private_key_path: str = None  # SFTP: key to log in with (otherwise ssh-agent / ~/.ssh keys)
    icon_file: str = None  # custom icon in the app's icons folder
    id: str = field(default_factory=lambda: str(uuid.uuid4()).upper())

    @property
    def display_name(self):
        return self.nickname or self.host

    def copy(self, **changes):
        return replace(self, **changes)

    @staticmethod
    def normalized_start_path(path, proto):
        """Empty means "home folder" for SFTP and "/" for FTP."""
        trimmed = path.strip()
        if not trimmed or trimmed == "~":
            return "" if proto == Protocol.SFTP else "/"
        return Path.normalize(trimmed)

    def to_json(self):
        data = {"id": self.id, "nickname": self.nickname, "proto": self.proto, "host": self.host,
                "port": self.port, "username": self.username, "initialPath": self.initial_path,
                "verifyCertificate": self.verify_certificate, "colorIndex": self.color_index}
        if self.imported_from is not None:
            data["importedFrom"] = self.imported_from
        if self.last_used is not None:
            data["lastUsed"] = self.last_used - _APPLE_EPOCH
        if self.private_key_path is not None:
            data["privateKeyPath"] = self.private_key_path
        if self.icon_file is not None:
            data["iconFile"] = self.icon_file
        return data

    @classmethod
    def from_json(cls, data):
        proto = data.get("proto", Protocol.FTP)
        last = data.get("lastUsed")
        return cls(id=str(data.get("id") or uuid.uuid4()).upper(), nickname=data.get("nickname", ""),
                   proto=proto if proto in Protocol.ALL else Protocol.FTP, host=data.get("host", ""),
                   port=int(data.get("port", Protocol.PORTS.get(proto, 21))), username=data.get("username", ""),
                   initial_path=data.get("initialPath", "/"), verify_certificate=data.get("verifyCertificate", True),
                   color_index=int(data.get("colorIndex", 0)), imported_from=data.get("importedFrom"),
                   last_used=last + _APPLE_EPOCH if isinstance(last, (int, float)) else None,
                   private_key_path=data.get("privateKeyPath"), icon_file=data.get("iconFile"))


@dataclass(frozen=True)
class FileItem:
    name: str
    path: str
    is_dir: bool
    is_symlink: bool = False
    size: int = 0
    modified: float = None  # Unix time
    permissions: int = None  # POSIX bits (0o755) when the listing has them

    @property
    def id(self):
        return self.path

    @property
    def is_hidden(self):
        return self.name.startswith(".")

    @property
    def kind_description(self):
        if self.is_dir:
            return "Folder"
        if "." not in self.name.lstrip("."):
            return "Document"
        content_type, _ = Gio.content_type_guess(self.name, None)
        description = Gio.content_type_get_description(content_type) if content_type else None
        if not description or content_type == "application/octet-stream":
            return self.name.rsplit(".", 1)[1].upper()
        return description[:1].upper() + description[1:]

    def renamed(self, old, new):
        """The same item after `old` (itself or a folder above it) was renamed to `new`."""
        new_path = Path.replacing_prefix(old, new, self.path)
        if new_path is None:
            return self
        return replace(self, name=Path.name(new_path), path=new_path)


class Path:
    @staticmethod
    def join(directory, name):
        return directory + name if directory.endswith("/") else directory + "/" + name

    @staticmethod
    def parent(path):
        parent = posixpath.dirname(path.rstrip("/")) if path != "/" else "/"
        return parent or "/"

    @staticmethod
    def name(path):
        return "/" if path == "/" else posixpath.basename(path.rstrip("/"))

    @staticmethod
    def chain(path):
        """"/a/b/c" → ["/", "/a", "/a/b", "/a/b/c"]"""
        result, current = ["/"], ""
        for part in [p for p in path.split("/") if p]:
            current += "/" + part
            result.append(current)
        return result

    @staticmethod
    def replacing_prefix(old, new, path):
        """`path` with its `old` prefix swapped for `new`, or None if it isn't inside `old`."""
        if path == old:
            return new
        if not path.startswith(old + "/"):
            return None
        return new + path[len(old):]

    @staticmethod
    def normalize(path):
        trimmed = path.strip()
        if not trimmed:
            return "/"
        p = trimmed if trimmed.startswith("/") else "/" + trimmed
        while len(p) > 1 and p.endswith("/"):
            p = p[:-1]
        return p

    @staticmethod
    def is_safe_name(name):
        """A name a server may give an item: not empty, ".", "..", and without "/" (or a NUL). A server that
        answers "../../.bashrc" must not make a download land outside the folder chosen for it."""
        return bool(name) and name not in (".", "..") and "/" not in name and "\0" not in name

    @staticmethod
    def extension(name):
        base = name.lstrip(".")
        return base.rsplit(".", 1)[1] if "." in base else ""


class Permissions:
    @staticmethod
    def parse(text):
        """"drwxr-xr-x" → 0o755"""
        chars = text[1:]
        if len(chars) < 9:
            return None
        value = 0
        for c in chars[:9]:
            value = (value << 1) | (0 if c in "-ST" else 1)
        return value

    @staticmethod
    def octal(value):
        return format(value, "o").rjust(3, "0")


class Format:
    @staticmethod
    def size(value):
        """Like macOS's file byte counts: decimal units, "Zero KB", "999 bytes", "2 KB", "1.5 MB", "1.23 GB"."""
        if value == 0:
            return "Zero KB"
        if abs(value) < 1000:
            return "1 byte" if value == 1 else f"{value} bytes"
        units = [("KB", 0), ("MB", 1), ("GB", 2), ("TB", 2), ("PB", 2)]
        number = float(value)
        for unit, decimals in units:
            number /= 1000
            if abs(number) < 999.5 or unit == "PB":
                text = f"{number:.{decimals}f}" if decimals else f"{round(number):d}"
                if "." in text:
                    text = text.rstrip("0").rstrip(".")
                return f"{text} {unit}"
        return f"{value} bytes"

    @staticmethod
    def duration(seconds):
        if not math.isfinite(seconds) or seconds < 1:
            return "a second"
        for unit, length in (("hour", 3600), ("minute", 60), ("second", 1)):
            if seconds >= length:
                n = int(seconds // length)
                return f"{n} {unit}" + ("" if n == 1 else "s")
        return "a second"

    @staticmethod
    def _time(moment):
        return moment.strftime("%I:%M %p").lstrip("0")

    @staticmethod
    def date(timestamp):
        if timestamp is None:
            return "—"
        moment = datetime.fromtimestamp(timestamp)
        today = datetime.now().date()
        if moment.date() == today:
            return "Today, " + Format._time(moment)
        if moment.date() == today - timedelta(days=1):
            return "Yesterday, " + Format._time(moment)
        return f"{moment.month}/{moment.day}/{moment.strftime('%y')}, " + Format._time(moment)

    @staticmethod
    def relative(timestamp):
        """"2 hours ago", "yesterday", "3 weeks ago"."""
        delta = time.time() - timestamp
        if delta < 60:
            return "now"
        for unit, length in (("year", 31536000), ("month", 2592000), ("week", 604800), ("day", 86400),
                             ("hour", 3600), ("minute", 60)):
            if delta >= length:
                n = int(delta // length)
                if unit == "day" and n == 1:
                    return "yesterday"
                if n == 1:
                    return f"last {unit}" if unit in ("week", "month", "year") else f"1 {unit} ago"
                return f"{n} {unit}s ago"
        return "now"

    @staticmethod
    def grouped(value):
        return f"{value:,}"
