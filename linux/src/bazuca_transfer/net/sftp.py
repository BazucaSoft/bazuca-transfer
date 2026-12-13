"""SFTP over paramiko."""
import base64
import errno
import hashlib
import os
import socket
import stat
import threading

import paramiko

from .. import resources
from ..aio import CancelledError
from ..models import FileItem, Path, Permissions
from .base import (AuthenticationError, ConnectionLost, DownloadDestination, HostKeyChanged, HostKeyInfo,
                   RemoteConnection, RemoteError, UnknownHost, parents_of)

CHUNK = 256 * 1024


class KnownHosts:
    """Our own known_hosts (OpenSSH format); ~/.ssh/known_hosts is also honoured."""

    _trusted = set()  # fingerprints the user accepted this session; written on the next connect
    _lock = threading.Lock()

    @staticmethod
    def own():
        return resources.data_dir() / "known_hosts"

    @staticmethod
    def ssh():
        return os.path.expanduser("~/.ssh/known_hosts")

    @classmethod
    def trust(cls, info):
        with cls._lock:
            cls._trusted.add(f"{info.host}:{info.port} {info.fingerprint}")

    @classmethod
    def is_trusted(cls, info):
        with cls._lock:
            return f"{info.host}:{info.port} {info.fingerprint}" in cls._trusted


def _key_type(name):
    if name == "ssh-ed25519":
        return "ED25519"
    if name.startswith("ecdsa"):
        return "ECDSA"
    if name.startswith("ssh-rsa") or name.startswith("rsa"):
        return "RSA"
    if name == "ssh-dss":
        return "DSA"
    return "Unknown"


_LOST = (EOFError, ConnectionResetError, BrokenPipeError, ConnectionAbortedError, socket.timeout, TimeoutError)


def _is_lost(error):
    if isinstance(error, _LOST):
        return True
    if isinstance(error, paramiko.SSHException) and not isinstance(error, paramiko.AuthenticationException):
        return True
    return isinstance(error, OSError) and str(error) in ("Socket is closed", "Server connection dropped: ")


def _reason(error):
    code = getattr(error, "errno", None)
    if isinstance(error, FileNotFoundError) or code == errno.ENOENT:
        return "No such file or folder"
    if isinstance(error, PermissionError) or code == errno.EACCES:
        return "Permission denied"
    if isinstance(error, FileExistsError) or code == errno.EEXIST:
        return "It already exists"
    if code == errno.ENOSPC:
        return "The disk is full"
    return getattr(error, "strerror", None) or str(error) or "Server error"


class SFTPConnection(RemoteConnection):
    def __init__(self, config, password, label):
        self.transport = None
        self.sftp = None
        super().__init__(config, password, label)

    # MARK: Connection

    def _connect(self):
        c = self.config
        self.note("*", f"Connecting to {c.host} port {c.port} (SFTP)")
        try:
            sock = socket.create_connection((c.host, c.port), timeout=15)
        except socket.gaierror:
            raise RemoteError("Couldn’t find the server. Check the address and your internet connection.") from None
        except ConnectionRefusedError:
            raise RemoteError("Couldn’t connect to the server. Connection refused.") from None
        except (socket.timeout, TimeoutError):
            raise RemoteError("The server took too long to respond.") from None
        except OSError as error:
            raise RemoteError(f"Couldn’t connect to the server. {error.strerror or error}") from None
        transport = paramiko.Transport(sock)
        transport.banner_timeout = 30
        self.transport = transport
        self._prefer_known_key_types(transport)
        try:
            transport.start_client(timeout=30)
        except (paramiko.SSHException, EOFError, OSError) as error:
            self._drop()
            raise RemoteError(f"SSH handshake failed: {error}") from None
        self._verify_host_key(transport)
        self._authenticate(transport)
        try:
            self.sftp = paramiko.SFTPClient.from_transport(transport)
            self.sftp.get_channel().settimeout(30)
        except (paramiko.SSHException, EOFError, OSError) as error:
            self._drop()
            raise RemoteError(f"The server doesn’t offer SFTP: {error}") from None
        self.note("*", "SFTP session ready")

    def _known_keys(self):
        """{key type: [keys]} already trusted for this server, from ~/.ssh/known_hosts and our own."""
        c = self.config
        lookup = c.host if c.port == 22 else f"[{c.host}]:{c.port}"
        found = {}
        for file in (KnownHosts.ssh(), str(KnownHosts.own())):
            if not os.path.exists(file):
                continue
            keys = paramiko.HostKeys()
            try:
                keys.load(file)
            except (OSError, paramiko.SSHException, ValueError):
                continue
            entry = keys.lookup(lookup)
            if entry:
                for key_type in entry.keys():
                    found.setdefault(key_type, []).append(entry[key_type])
        return found

    def _prefer_known_key_types(self, transport):
        """Like OpenSSH: ask for a key type already trusted for this server, so a server with several keys (ECDSA and
        ED25519) isn't taken for an unknown one."""
        known = list(self._known_keys())
        if not known:
            return
        options = transport.get_security_options()
        preferred = [t for t in options.key_types if t in known]
        if preferred:
            options.key_types = tuple(preferred + [t for t in options.key_types if t not in preferred])

    def _verify_host_key(self, transport):
        c = self.config
        key = transport.get_remote_server_key()
        digest = base64.b64encode(hashlib.sha256(key.asbytes()).digest()).decode().rstrip("=")
        info = HostKeyInfo(c.host, c.port, _key_type(key.get_name()), "SHA256:" + digest)
        self.note("*", f"Host key {info.type} {info.fingerprint}")
        known = self._known_keys().get(key.get_name(), [])
        if any(k.asbytes() == key.asbytes() for k in known):
            return
        changed = bool(known)
        if changed:
            self._drop()
            raise HostKeyChanged(info)
        if KnownHosts.is_trusted(info):
            lookup = c.host if c.port == 22 else f"[{c.host}]:{c.port}"
            with open(KnownHosts.own(), "a") as own:
                own.write(f"{lookup} {key.get_name()} {key.get_base64()}\n")
            return
        self._drop()
        raise UnknownHost(info)

    def _load_key(self, path, passphrase):
        path = os.path.expanduser(path)
        if hasattr(paramiko.PKey, "from_path"):
            return paramiko.PKey.from_path(path, passphrase)
        for kind in (paramiko.Ed25519Key, paramiko.ECDSAKey, paramiko.RSAKey):
            try:
                return kind.from_private_key_file(path, password=passphrase)
            except paramiko.SSHException:
                continue
        raise paramiko.SSHException("Unsupported key")

    def _try_key(self, transport, user, key):
        try:
            transport.auth_publickey(user, key)
            return transport.is_authenticated()
        except paramiko.AuthenticationException:
            return False

    def _authenticate(self, transport):
        user = self.config.username
        password = self.password
        try:
            transport.auth_none(user)
            if transport.is_authenticated():
                return
            methods = ["publickey", "password", "keyboard-interactive"]
        except paramiko.BadAuthenticationType as error:
            methods = list(error.allowed_types)
        except paramiko.SSHException:
            methods = ["publickey", "password", "keyboard-interactive"]
        self.note("*", "Server accepts: " + ",".join(methods))

        try:
            if "publickey" in methods:
                passphrase = password or None
                key_path = self.config.private_key_path
                if key_path:
                    try:
                        if self._try_key(transport, user, self._load_key(key_path, passphrase)):
                            self.note("*", f"Authenticated with key {key_path}")
                            return
                        self.note("!", f"Key {key_path} was rejected")
                    except (paramiko.SSHException, OSError, ValueError) as error:
                        self.note("!", f"Key {key_path} couldn’t be read: {error}")
                else:
                    try:
                        for key in paramiko.Agent().get_keys():
                            if self._try_key(transport, user, key):
                                self.note("*", "Authenticated with ssh-agent")
                                return
                    except paramiko.SSHException:
                        pass
                    for name in ("id_ed25519", "id_ecdsa", "id_rsa"):
                        path = os.path.expanduser(f"~/.ssh/{name}")
                        if not os.path.exists(path):
                            continue
                        try:
                            if self._try_key(transport, user, self._load_key(path, passphrase)):
                                self.note("*", f"Authenticated with ~/.ssh/{name}")
                                return
                        except (paramiko.SSHException, OSError, ValueError):
                            continue
            if password:
                if "password" in methods:
                    try:
                        transport.auth_password(user, password)
                        if transport.is_authenticated():
                            self.note("*", "Authenticated with password")
                            return
                    except paramiko.AuthenticationException:
                        pass
                if "keyboard-interactive" in methods:
                    try:
                        transport.auth_interactive(user, lambda title, text, prompts: [password] * len(prompts))
                        if transport.is_authenticated():
                            self.note("*", "Authenticated with password (keyboard-interactive)")
                            return
                    except paramiko.AuthenticationException:
                        pass
        except (paramiko.SSHException, EOFError, OSError) as error:
            self._drop()
            raise RemoteError(f"The server closed the connection while logging in: {error}") from None
        self.note("!", "Authentication failed")
        self._drop()
        raise AuthenticationError("The server didn’t accept any of your SSH keys. Enter a password or choose a key."
                                  if not password else "The server rejected the user name, password or key.")

    def _drop(self):
        for thing in (self.sftp, self.transport):
            try:
                if thing:
                    thing.close()
            except Exception:  # noqa: BLE001
                pass
        self.sftp = None
        self.transport = None

    def close(self):
        self._drop()

    def _open(self):
        self._connect()

    def _with_sftp(self, body, what=None):
        """Runs body(sftp) with a live session, reconnecting once if the connection dropped."""
        try:
            if self.sftp is None:
                self._open()
            try:
                return body(self.sftp)
            except Exception as error:  # noqa: BLE001
                if not _is_lost(error):
                    raise
                self.note("*", "Connection lost, reconnecting")
                self._drop()
                self._open()
                return body(self.sftp)
        except (RemoteError, CancelledError):
            raise
        except Exception as error:  # noqa: BLE001
            if _is_lost(error):
                self._drop()
                raise ConnectionLost(f"{what}: the connection was lost." if what else "The connection was lost.") from None
            raise RemoteError(f"{what}: {_reason(error)}." if what else _reason(error)) from None

    # MARK: Operations

    def home_directory(self):
        return self._with_sftp(lambda sftp: Path.normalize(sftp.normalize(".")), "Couldn’t find your home folder")

    def list(self, path):
        self.note(">", f"LIST {path}")

        def body(sftp):
            items = []
            for attrs in sftp.listdir_attr(path):
                name = attrs.filename
                if not Path.is_safe_name(name):
                    continue
                full = Path.join(path, name)
                mode = attrs.st_mode
                is_link = mode is not None and stat.S_ISLNK(mode)
                is_dir = mode is not None and stat.S_ISDIR(mode)
                if is_link:
                    try:
                        is_dir = stat.S_ISDIR(sftp.stat(full).st_mode)
                    except OSError:
                        is_dir = False
                items.append(FileItem(name=name, path=full, is_dir=is_dir, is_symlink=is_link,
                                      size=attrs.st_size or 0, modified=attrs.st_mtime,
                                      permissions=mode & 0o777 if mode is not None else None))
            return items
        return self._with_sftp(body, f"Couldn’t list “{path}”")

    def make_directory(self, path):
        self.note(">", f"MKDIR {path}")
        self._with_sftp(lambda sftp: sftp.mkdir(path, 0o755), f"Couldn’t create “{Path.name(path)}”")

    def make_directories(self, paths):
        def body(sftp):
            for path in paths:
                try:
                    sftp.mkdir(path, 0o755)
                except OSError:
                    pass
        self._with_sftp(body)

    def rename(self, source, target):
        self.note(">", f"RENAME {source} -> {target}")

        def body(sftp):
            try:
                sftp.posix_rename(source, target)  # replaces an existing target, like the Mac app's OVERWRITE flag
            except (OSError, paramiko.SSHException):
                sftp.rename(source, target)
        self._with_sftp(body, f"Couldn’t rename “{Path.name(source)}”")

    def delete(self, item):
        if item.is_dir and not item.is_symlink:
            for child in self.list(item.path):
                self.delete(child)
            self.note(">", f"RMDIR {item.path}")
            self._with_sftp(lambda sftp: sftp.rmdir(item.path), f"Couldn’t delete “{item.name}”")
        else:
            self.note(">", f"DELETE {item.path}")
            self._with_sftp(lambda sftp: sftp.remove(item.path), f"Couldn’t delete “{item.name}”")

    def chmod(self, path, mode):
        self.note(">", f"CHMOD {Permissions.octal(mode)} {path}")
        self._with_sftp(lambda sftp: sftp.chmod(path, mode), f"Couldn’t change permissions of “{Path.name(path)}”")

    def download(self, remote_path, local_path, progress):
        self.note(">", f"GET {remote_path}")
        destination = DownloadDestination(local_path)

        def body(sftp):
            destination.file.seek(0)
            destination.file.truncate()
            total = 0
            with sftp.open(remote_path, "rb") as remote:
                remote.prefetch()
                while True:
                    chunk = remote.read(CHUNK)
                    if not chunk:
                        break
                    destination.file.write(chunk)
                    total += len(chunk)
                    if not progress(total):
                        raise CancelledError()

        try:
            self._with_sftp(body, f"Download of “{Path.name(remote_path)}” failed")
            destination.commit()
        except BaseException:
            destination.discard()
            raise

    def upload(self, local_path, remote_path, progress):
        self.note(">", f"PUT {remote_path}")
        try:
            source = open(local_path, "rb")
        except OSError:
            raise RemoteError(f"Can’t read {local_path}") from None

        def body(sftp):
            source.seek(0)
            try:
                remote = sftp.open(remote_path, "wb")
            except FileNotFoundError:
                # Parent folder missing: create the chain, then retry.
                for directory in parents_of(remote_path):
                    try:
                        sftp.mkdir(directory, 0o755)
                    except OSError:
                        pass
                remote = sftp.open(remote_path, "wb")
            with remote:
                remote.set_pipelined(True)
                total = 0
                while True:
                    chunk = source.read(CHUNK)
                    if not chunk:
                        break
                    remote.write(chunk)
                    total += len(chunk)
                    if not progress(total):
                        raise CancelledError()

        with source:
            self._with_sftp(body, f"Upload of “{os.path.basename(local_path)}” failed")
