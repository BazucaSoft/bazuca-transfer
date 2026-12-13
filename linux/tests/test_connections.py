"""Every operation against real local servers: FTP, FTP with TLS and SFTP."""
import importlib.util
import os
import shutil
import tempfile
import unittest

from tests import support  # noqa: F401

from bazuca_transfer.aio import CancelledError
from bazuca_transfer.models import Protocol, ServerConfig
from bazuca_transfer.net import AuthenticationError, UnknownHost, make
from bazuca_transfer.net.sftp import KnownHosts

from tests import servers

HAVE_FTP = importlib.util.find_spec("pyftpdlib") is not None and importlib.util.find_spec("OpenSSL") is not None


class ConnectionChecks:
    proto = None

    def setUp(self):
        # Subclasses start their server on self.root first.
        self.local = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.root, "www", "css"))
        with open(os.path.join(self.root, "www", "index.html"), "w") as f:
            f.write("<h1>hello</h1>")
        self.conn = self.connection(servers.PASSWORD)

    def tearDown(self):
        self.conn.close()
        shutil.rmtree(self.root, ignore_errors=True)
        shutil.rmtree(self.local, ignore_errors=True)

    def config(self):
        return ServerConfig(nickname="Test", host="127.0.0.1", port=self.port, username=servers.USER,
                            proto=self.proto, verify_certificate=False,
                            initial_path="" if self.proto == Protocol.SFTP else "/")

    def connection(self, password):
        return make(self.config(), password, "test")

    def test_everything(self):
        conn = self.conn
        self.assertEqual(conn.home_directory(), "/")
        names = {i.name: i for i in conn.list("/www")}
        self.assertEqual(set(names), {"css", "index.html"})
        self.assertTrue(names["css"].is_dir)
        self.assertEqual(names["index.html"].size, 14)

        target = os.path.join(self.local, "index.html")
        seen = []
        conn.download("/www/index.html", target, lambda done: seen.append(done) or True)
        with open(target) as f:
            self.assertEqual(f.read(), "<h1>hello</h1>")
        self.assertEqual(seen[-1], 14)
        self.assertFalse(any(n.endswith(".bazuca-transfer") for n in os.listdir(self.local)))

        upload = os.path.join(self.local, "big file.bin")
        with open(upload, "wb") as f:
            f.write(os.urandom(700_000))
        conn.upload(upload, "/www/new/deeper/big file.bin", lambda done: True)  # creates the missing folders
        with open(os.path.join(self.root, "www", "new", "deeper", "big file.bin"), "rb") as f, open(upload, "rb") as u:
            self.assertEqual(f.read(), u.read())

        with self.assertRaises(CancelledError):
            conn.upload(upload, "/www/cancelled.bin", lambda done: False)
        self.assertEqual(len(conn.list("/www/css")), 0)  # still usable after a cancel

        conn.make_directory("/www/made")
        conn.make_directories(["/www/made", "/www/made/sub"])
        conn.rename("/www/index.html", "/www/home.html")
        self.assertTrue(os.path.exists(os.path.join(self.root, "www", "home.html")))
        conn.chmod("/www/home.html", 0o600)
        if self.proto == Protocol.SFTP:
            self.assertEqual(os.stat(os.path.join(self.root, "www", "home.html")).st_mode & 0o777, 0o600)

        new = next(i for i in conn.list("/www") if i.name == "new")
        conn.delete(new)
        self.assertFalse(os.path.exists(os.path.join(self.root, "www", "new")))

    def test_wrong_password(self):
        conn = self.connection("wrong")
        with self.assertRaises(AuthenticationError):
            conn.list("/")
        conn.close()


@unittest.skipUnless(HAVE_FTP, "pip install pyftpdlib pyopenssl")
class FTPTests(ConnectionChecks, unittest.TestCase):
    proto = Protocol.FTP

    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.server, self.port = servers.start_ftp(self.root)
        ConnectionChecks.setUp(self)

    def tearDown(self):
        ConnectionChecks.tearDown(self)
        self.server.close_all()


@unittest.skipUnless(HAVE_FTP, "pip install pyftpdlib pyopenssl")
class FTPESTests(FTPTests):
    proto = Protocol.FTPES

    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.server, self.port = servers.start_ftp(self.root, tls=True)
        ConnectionChecks.setUp(self)


class SFTPTests(ConnectionChecks, unittest.TestCase):
    proto = Protocol.SFTP

    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.stop, self.port, _ = servers.start_sftp(self.root)
        # First contact: the host key is unknown until the user trusts it.
        conn = make(self.config(), servers.PASSWORD, "first")
        try:
            conn.list("/")
            self.fail("an unknown host key was accepted")
        except UnknownHost as error:
            KnownHosts.trust(error.info)
        conn.close()
        ConnectionChecks.setUp(self)

    def tearDown(self):
        ConnectionChecks.tearDown(self)
        self.stop()


if __name__ == "__main__":
    unittest.main()
