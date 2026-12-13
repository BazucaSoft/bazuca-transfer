"""Saved servers, their passwords (in the keyring) and their custom icons."""
import base64
import json
import os
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path as FsPath

import gi

gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf  # noqa: E402

from . import resources
from .aio import Observable
from .models import Path, Protocol, ServerConfig

try:
    gi.require_version("Secret", "1")
    from gi.repository import Secret
except (ValueError, ImportError):
    Secret = None


class Keyring:
    """Passwords in the desktop keyring (GNOME Keyring, KWallet…) through the Secret Service, or the Secret portal
    inside Flatpak. Without a keyring they're only kept until the app quits."""

    _memory = {}
    _schema = Secret.Schema.new("com.bazucasoft.Transfer.Password", Secret.SchemaFlags.NONE,
                                {"server": Secret.SchemaAttributeType.STRING}) if Secret else None
    available = Secret is not None

    @classmethod
    def password(cls, server):
        """Blocking (D-Bus): call it off the main thread."""
        if server.id in cls._memory:
            return cls._memory[server.id]
        if cls._schema is None:
            return None
        try:
            return Secret.password_lookup_sync(cls._schema, {"server": server.id}, None)
        except Exception:  # noqa: BLE001 - no keyring service running
            cls.available = False
            return None

    @classmethod
    def save(cls, password, server):
        cls._memory[server.id] = password
        if cls._schema is None:
            return
        try:
            Secret.password_store_sync(cls._schema, {"server": server.id}, Secret.COLLECTION_DEFAULT,
                                       f"Bazuca Transfer — {server.display_name}", password, None)
        except Exception:  # noqa: BLE001
            cls.available = False

    @classmethod
    def delete(cls, server):
        cls._memory.pop(server.id, None)
        if cls._schema is None:
            return
        try:
            Secret.password_clear_sync(cls._schema, {"server": server.id}, None)
        except Exception:  # noqa: BLE001
            pass

    @classmethod
    def where(cls):
        """For the password sheet's footnote."""
        if cls.available:
            return "The password is saved in your keyring."
        return "No keyring is available: the password is kept until you quit."


class ServerIcons:
    """Custom server icons: square PNGs in ~/.local/share/bazuca-transfer/icons."""

    _cache = {}

    @staticmethod
    def directory():
        path = resources.data_dir() / "icons"
        path.mkdir(exist_ok=True)
        return path

    @classmethod
    def path(cls, file):
        if not file:
            return None
        path = cls.directory() / file
        return path if path.exists() else None

    @classmethod
    def pixbuf(cls, file):
        if not file:
            return None
        if file not in cls._cache:
            path = cls.path(file)
            cls._cache[file] = GdkPixbuf.Pixbuf.new_from_file(str(path)) if path else None
        return cls._cache[file]

    @classmethod
    def store(cls, source_path):
        """Crops the image to a centred square, scales it to 256 px and stores it. Returns the new file name."""
        try:
            image = GdkPixbuf.Pixbuf.new_from_file(source_path)
        except Exception:  # noqa: BLE001 - not an image
            return None
        side = min(image.get_width(), image.get_height())
        square = image.new_subpixbuf((image.get_width() - side) // 2, (image.get_height() - side) // 2, side, side)
        scaled = square.scale_simple(256, 256, GdkPixbuf.InterpType.HYPER)
        file = str(uuid.uuid4()).upper() + ".png"
        try:
            scaled.savev(str(cls.directory() / file), "png", [], [])
        except Exception:  # noqa: BLE001
            return None
        return file

    @classmethod
    def remove(cls, file):
        if not file:
            return
        cls._cache.pop(file, None)
        try:
            (cls.directory() / file).unlink()
        except OSError:
            pass


class ServerStore(Observable):
    def __init__(self):
        super().__init__()
        self.servers = []
        demo = resources.dev_env("BT_DEMO_SERVERS")  # demo servers for screenshots, instead of the user's own
        self.path = FsPath(demo) if demo else resources.data_dir() / "servers.json"
        try:
            self.servers = [ServerConfig.from_json(s) for s in json.loads(self.path.read_text())]
        except (OSError, ValueError):
            if not demo:
                self.import_from_filezilla()

    def server(self, server_id):
        return next((s for s in self.servers if s.id == server_id), None)

    def upsert(self, server):
        for i, existing in enumerate(self.servers):
            if existing.id == server.id:
                self.servers[i] = server
                break
        else:
            self.servers.append(server)
        self._persist()

    def remove(self, server):
        self.servers = [s for s in self.servers if s.id != server.id]
        Keyring.delete(server)
        ServerIcons.remove(server.icon_file)
        self._persist()

    def mark_used(self, server_id):
        import time
        for i, server in enumerate(self.servers):
            if server.id == server_id:
                self.servers[i] = server.copy(last_used=time.time())
        self._persist()

    def _persist(self):
        self.changed("servers")
        if resources.dev_env("BT_DEMO_SERVERS"):
            return
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps([s.to_json() for s in self.servers], indent=2, sort_keys=True))
        os.replace(tmp, self.path)

    # MARK: FileZilla import (the Linux counterpart of the Mac app's Cyberduck import)

    @staticmethod
    def filezilla_sites():
        return FsPath(os.path.expanduser("~/.config/filezilla/sitemanager.xml"))

    def import_from_filezilla(self):
        """Adds FileZilla's Site Manager entries (and their saved passwords) not already present. Returns how many."""
        try:
            root = ET.parse(self.filezilla_sites()).getroot()
        except (OSError, ET.ParseError):
            return 0
        added = 0
        for node in root.iter("Server"):
            host = (node.findtext("Host") or "").strip()
            if not host:
                continue
            user = node.findtext("User") or "anonymous"
            if any(s.host == host and s.username == user for s in self.servers):
                continue
            proto = {"1": Protocol.SFTP, "3": Protocol.FTPS, "4": Protocol.FTPES}.get(node.findtext("Protocol") or "0",
                                                                                     Protocol.FTP)
            try:
                port = int(node.findtext("Port") or Protocol.PORTS[proto])
            except ValueError:
                port = Protocol.PORTS[proto]
            name = (node.findtext("Name") or "").strip() or (node.text or "").strip() or host
            key = node.findtext("Keyfile") or None
            server = ServerConfig(nickname=name, proto=proto, host=host, port=port, username=user,
                                  initial_path=self._filezilla_path(node.findtext("RemoteDir") or "", proto),
                                  color_index=len(self.servers), imported_from="FileZilla",
                                  private_key_path=resources.abbreviate(key) if key else None)
            self.servers.append(server)
            password = node.find("Pass")
            if password is not None and password.text and password.get("encoding", "base64") != "crypt":
                text = password.text
                if password.get("encoding") == "base64":
                    try:
                        text = base64.b64decode(text).decode()
                    except ValueError:
                        text = None
                if text:
                    Keyring.save(text, server)
            added += 1
        self.servers.sort(key=lambda s: s.display_name.casefold())
        self._persist()
        return added

    @staticmethod
    def _filezilla_path(remote_dir, proto):
        """FileZilla's "1 0 4 home 3 www" (type, prefix, then length-prefixed segments) → "/home/www"."""
        default = "" if proto == Protocol.SFTP else "/"
        parts = remote_dir.split(" ")
        if len(parts) < 2:
            return default
        try:
            text = " ".join(parts[2:])
            prefix_length = int(parts[1])
            text = text[prefix_length:].lstrip(" ") if prefix_length else text
            segments = []
            while text:
                length_text, _, rest = text.partition(" ")
                length = int(length_text)
                segments.append(rest[:length])
                text = rest[length:].lstrip(" ")
        except ValueError:
            return default
        return Path.normalize("/" + "/".join(segments)) if segments else default
