"""FTP, FTP with explicit TLS (AUTH TLS) and implicit TLS, on Python's ftplib.

One control connection per FTPConnection, kept open between requests, which is what makes browsing fast.
"""
import calendar
import ftplib
import os
import socket
import ssl
import time
from datetime import datetime

from ..aio import CancelledError
from ..models import FileItem, Path, Permissions, Protocol
from .base import AuthenticationError, ConnectionLost, RemoteConnection, RemoteError, DownloadDestination, parents_of

CHUNK = 256 * 1024


class _Logging:
    """Writes the conversation to the connection log (ftplib's putline/getmultiline see every line)."""
    log_line = None

    def putline(self, line):
        if self.log_line:
            self.log_line(">", line)
        super().putline(line)

    def getmultiline(self):
        line = super().getmultiline()
        if self.log_line:
            self.log_line("<", line)
        return line


class _FTP(_Logging, ftplib.FTP):
    pass


class _FTPS(_Logging, ftplib.FTP_TLS):
    implicit = False

    def connect(self, host="", port=0, timeout=-999, source_address=None):
        if not self.implicit:
            return super().connect(host, port, timeout, source_address)
        # Implicit TLS: the whole control connection is TLS from the first byte.
        self.host, self.port = host, port
        if timeout != -999:
            self.timeout = timeout
        sock = socket.create_connection((host, port), self.timeout)
        self.af = sock.family
        self.sock = self.context.wrap_socket(sock, server_hostname=host)
        self.file = self.sock.makefile("r", encoding=self.encoding)
        self.welcome = self.getresp()
        return self.welcome

    def ntransfercmd(self, cmd, rest=None):
        # The data connection resumes the control connection's TLS session: many servers (vsftpd's
        # require_ssl_reuse, FileZilla Server) refuse data connections that don't.
        conn, size = ftplib.FTP.ntransfercmd(self, cmd, rest)
        if self._prot_p:
            conn = self.context.wrap_socket(conn, server_hostname=self.host, session=self.sock.session)
        return conn, size


_LOST = (EOFError, ConnectionResetError, BrokenPipeError, ConnectionAbortedError, ftplib.error_temp)


def _code(error):
    return str(error)[:3]


def describe(error, what=None):
    """A failure as the user reads it."""
    if isinstance(error, (RemoteError, CancelledError)):
        return error
    if isinstance(error, socket.gaierror):
        return RemoteError("Couldn’t find the server. Check the address and your internet connection.")
    if isinstance(error, ConnectionRefusedError):
        return RemoteError("Couldn’t connect to the server. Connection refused.")
    if isinstance(error, (socket.timeout, TimeoutError)):
        return RemoteError("The server took too long to respond.")
    if isinstance(error, ssl.SSLCertVerificationError):
        return RemoteError(f"The server’s certificate isn’t valid: {error.verify_message}. "
                           "Turn off “Verify” in the server’s settings to connect anyway.")
    if isinstance(error, ssl.SSLError):
        return RemoteError(f"The secure connection failed: {error.reason or error}.")
    if isinstance(error, ftplib.error_perm) and _code(error) == "530":
        return AuthenticationError("The server rejected the user name or password.")
    if isinstance(error, _LOST):
        return ConnectionLost("The server closed the connection.")
    if isinstance(error, ftplib.Error):
        return RemoteError(f"{what}:\n{error}" if what else str(error))
    if isinstance(error, OSError):
        return RemoteError(f"{what}: {error.strerror or error}" if what else (error.strerror or str(error)))
    return RemoteError(str(error))


class FTPConnection(RemoteConnection):
    def __init__(self, config, password, label):
        self.ftp = None
        self.supports_mlsd = None
        super().__init__(config, password, label)

    # MARK: Connection

    def _connect(self):
        c = self.config
        self.note("*", f"Connecting to {c.host} port {c.port} ({Protocol.SHORT[c.proto]})")
        if c.proto == Protocol.FTP:
            ftp = _FTP(timeout=30)
        else:
            context = ssl.create_default_context()
            if not c.verify_certificate:
                context.check_hostname = False
                context.verify_mode = ssl.CERT_NONE
            ftp = _FTPS(context=context, timeout=30)
            ftp.implicit = c.proto == Protocol.FTPS
        ftp.log_line = self.note
        try:
            ftp.connect(c.host, c.port, timeout=15)
            ftp.sock.settimeout(30)
            ftp.login(c.username or "anonymous", self.password)
            if c.proto != Protocol.FTP:
                ftp.prot_p()
            try:
                ftp.sendcmd("OPTS UTF8 ON")
            except ftplib.Error:
                pass
        except BaseException as error:
            self._close(ftp)
            raise describe(error) from error
        ftp.set_pasv(True)
        self.ftp = ftp

    @staticmethod
    def _close(ftp):
        try:
            ftp.close()
        except Exception:  # noqa: BLE001
            pass

    def close(self):
        if self.ftp:
            try:
                self.ftp.quit()
            except Exception:  # noqa: BLE001
                self._close(self.ftp)
        self.ftp = None

    def _drop(self):
        if self.ftp:
            self._close(self.ftp)
        self.ftp = None

    def _with_ftp(self, body, what=None):
        """Runs body(ftp), reconnecting once if the connection dropped (servers close idle sessions)."""
        try:
            if self.ftp is None:
                self._connect()
            try:
                return body(self.ftp)
            except _LOST as error:
                if isinstance(error, ftplib.error_temp) and _code(error) != "421":
                    raise
                self.note("*", "Connection lost, reconnecting")
                self._drop()
                self._connect()
                return body(self.ftp)
        except CancelledError:
            self._drop()  # the server is still sending; start over next time
            raise
        except BaseException as error:
            if isinstance(error, (OSError, EOFError, ssl.SSLError)) and not isinstance(error, ftplib.Error):
                self._drop()
            raise describe(error, what) from error

    # MARK: Operations (on the connection's thread)

    def home_directory(self):
        return self.config.initial_path or "/"

    def _read_listing(self, ftp, command, path):
        ftp.cwd(path)
        ftp.voidcmd("TYPE A")
        data = bytearray()
        with ftp.transfercmd(command) as conn:
            while True:
                chunk = conn.recv(CHUNK)
                if not chunk:
                    break
                data.extend(chunk)
            if isinstance(conn, ssl.SSLSocket):
                conn.unwrap()
        ftp.voidresp()
        try:
            return bytes(data).decode("utf-8")
        except UnicodeDecodeError:
            return bytes(data).decode("latin-1")

    def list(self, path):
        def body(ftp):
            if self.supports_mlsd is not False:
                try:
                    text = self._read_listing(ftp, "MLSD", path)
                    self.supports_mlsd = True
                    return ListingParser.parse_mlsd(text, path)
                except ftplib.error_perm as error:
                    if self.supports_mlsd is not None or _code(error) not in ("500", "501", "502"):
                        raise
                    self.supports_mlsd = False
            return ListingParser.parse_list(self._read_listing(ftp, "LIST", path), path)
        return self._with_ftp(body, f"Couldn’t list “{path}”")

    def make_directory(self, path):
        self._with_ftp(lambda ftp: ftp.mkd(path), f"Couldn’t create “{Path.name(path)}”")

    def make_directories(self, paths):
        def body(ftp):
            for path in paths:
                try:
                    ftp.mkd(path)
                except ftplib.error_perm:
                    pass  # it already exists
        self._with_ftp(body)

    def rename(self, source, target):
        self._with_ftp(lambda ftp: ftp.rename(source, target), f"Couldn’t rename “{Path.name(source)}”")

    def delete(self, item):
        def body(ftp):
            if not item.is_dir or item.is_symlink:
                ftp.delete(item.path)
                return
            contents = self.list_recursive(item.path)
            for entry in contents:
                if not entry.is_dir or entry.is_symlink:
                    ftp.delete(entry.path)
            # Deepest folders first.
            for entry in sorted((e for e in contents if e.is_dir and not e.is_symlink), key=lambda e: -len(e.path)):
                ftp.rmd(entry.path)
            ftp.rmd(item.path)
        self._with_ftp(body, f"Couldn’t delete “{item.name}”")

    def chmod(self, path, mode):
        self._with_ftp(lambda ftp: ftp.sendcmd(f"SITE CHMOD {Permissions.octal(mode)} {path}"),
                       f"Couldn’t change permissions of “{Path.name(path)}”")

    def download(self, remote_path, local_path, progress):
        destination = DownloadDestination(local_path)

        def body(ftp):
            destination.file.seek(0)
            destination.file.truncate()
            ftp.voidcmd("TYPE I")
            total = 0
            with ftp.transfercmd("RETR " + remote_path) as conn:
                while True:
                    chunk = conn.recv(CHUNK)
                    if not chunk:
                        break
                    destination.file.write(chunk)
                    total += len(chunk)
                    if not progress(total):
                        raise CancelledError()
                if isinstance(conn, ssl.SSLSocket):
                    conn.unwrap()
            ftp.voidresp()

        try:
            self._with_ftp(body, f"Download of “{Path.name(remote_path)}” failed")
            destination.commit()
        except BaseException:
            destination.discard()
            raise

    def upload(self, local_path, remote_path, progress):
        try:
            source = open(local_path, "rb")
        except OSError:
            raise RemoteError(f"Can’t read {local_path}") from None

        def body(ftp):
            source.seek(0)
            ftp.voidcmd("TYPE I")
            try:
                conn = ftp.transfercmd("STOR " + remote_path)
            except ftplib.error_perm as error:
                if _code(error) not in ("550", "553"):
                    raise
                # The folder isn't there: create the missing ones, a level at a time, then try again.
                for directory in parents_of(remote_path):
                    try:
                        ftp.mkd(directory)
                    except ftplib.error_perm:
                        pass
                conn = ftp.transfercmd("STOR " + remote_path)
            total = 0
            with conn:
                while True:
                    chunk = source.read(CHUNK)
                    if not chunk:
                        break
                    conn.sendall(chunk)
                    total += len(chunk)
                    if not progress(total):
                        raise CancelledError()
                if isinstance(conn, ssl.SSLSocket):
                    conn.unwrap()
            ftp.voidresp()

        with source:
            self._with_ftp(body, f"Upload of “{os.path.basename(local_path)}” failed")


class ListingParser:
    MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    @staticmethod
    def _lines(text):
        return [line for line in text.splitlines() if line]

    @classmethod
    def parse_mlsd(cls, text, directory):
        items = []
        for line in cls._lines(text):
            facts_text, space, name = line.partition(" ")
            if not space or not Path.is_safe_name(name):
                continue
            facts = {}
            for fact in facts_text.split(";"):
                key, eq, value = fact.partition("=")
                if eq:
                    facts[key.lower()] = value
            kind = facts.get("type", "file").lower()
            if kind in ("cdir", "pdir"):
                continue
            mode = facts.get("unix.mode")
            try:
                permissions = int(mode, 8) & 0o777 if mode else None
            except ValueError:
                permissions = None
            modified = None
            if "modify" in facts:
                try:
                    modified = calendar.timegm(time.strptime(facts["modify"][:14], "%Y%m%d%H%M%S"))
                except ValueError:
                    pass
            try:
                size = int(facts.get("size") or facts.get("sizd") or 0)
            except ValueError:
                size = 0
            items.append(FileItem(name=name, path=Path.join(directory, name), is_dir=kind == "dir",
                                  is_symlink=kind.startswith("os.unix=slink") or kind.startswith("os.unix=symlink"),
                                  size=size, modified=modified, permissions=permissions))
        return items

    @classmethod
    def parse_list(cls, text, directory):
        items = []
        for line in cls._lines(text):
            if line.lower().startswith("total"):
                continue
            item = cls._parse_windows(line, directory) if line[0].isdigit() else cls._parse_unix(line, directory)
            if item:
                items.append(item)
        return items

    @staticmethod
    def _tokens(line):
        """(text, start) of each whitespace-separated token."""
        tokens, start = [], None
        for i, c in enumerate(line):
            if c in " \t":
                if start is not None:
                    tokens.append((line[start:i], start))
                    start = None
            elif start is None:
                start = i
        if start is not None:
            tokens.append((line[start:], start))
        return tokens

    @classmethod
    def _parse_unix(cls, line, directory):
        tokens = cls._tokens(line)
        if len(tokens) < 6 or len(tokens[0][0]) < 10:
            return None
        perms = tokens[0][0]
        month_index = next((i for i in range(2, len(tokens)) if tokens[i][0].lower() in cls.MONTHS), None)
        if month_index is None or month_index + 3 >= len(tokens):
            return None
        try:
            size = int(tokens[month_index - 1][0])
        except ValueError:
            size = 0
        month = cls.MONTHS.index(tokens[month_index][0].lower()) + 1
        try:
            day = int(tokens[month_index + 1][0])
        except ValueError:
            day = 1
        time_or_year = tokens[month_index + 2][0]
        name = line[tokens[month_index + 3][1]:]
        is_link = perms.startswith("l")
        if is_link and " -> " in name:
            name = name.split(" -> ", 1)[0]
        if not Path.is_safe_name(name):
            return None
        modified = None
        try:
            if ":" in time_or_year:
                hour, _, minute = time_or_year.partition(":")
                now = datetime.now()
                moment = datetime(now.year, month, day, int(hour), int(minute or 0))
                if moment.timestamp() > now.timestamp() + 86400 * 2:
                    moment = moment.replace(year=now.year - 1)
            else:
                moment = datetime(int(time_or_year), month, day)
            modified = moment.timestamp()
        except ValueError:
            pass
        return FileItem(name=name, path=Path.join(directory, name),
                        is_dir=perms.startswith("d") or (is_link and "." not in name),
                        is_symlink=is_link, size=size, modified=modified, permissions=Permissions.parse(perms))

    @classmethod
    def _parse_windows(cls, line, directory):
        tokens = cls._tokens(line)
        if len(tokens) < 4:
            return None
        name = line[tokens[3][1]:]
        if not Path.is_safe_name(name):
            return None
        is_dir = tokens[2][0].upper() == "<DIR>"
        try:
            modified = datetime.strptime(f"{tokens[0][0]} {tokens[1][0]}", "%m-%d-%y %I:%M%p").timestamp()
        except ValueError:
            modified = None
        try:
            size = 0 if is_dir else int(tokens[2][0])
        except ValueError:
            size = 0
        return FileItem(name=name, path=Path.join(directory, name), is_dir=is_dir, size=size, modified=modified)
