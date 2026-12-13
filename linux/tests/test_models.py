import json
import time
import unittest

from tests import support  # noqa: F401

from bazuca_transfer.models import FileItem, Format, Path, Permissions, Protocol, ServerConfig
from bazuca_transfer.net.ftp import ListingParser
from bazuca_transfer.pane_model import natural_key
from bazuca_transfer.store import ServerStore
from bazuca_transfer.updater import is_newer, parse_release


class ParserTests(unittest.TestCase):
    def test_mlsd(self):
        text = ("type=cdir;modify=20261208143000; .\r\n"
                "type=dir;modify=20261208143000;unix.mode=0755; css\r\n"
                "type=file;size=37000;modify=20261208143000;unix.mode=0644; index file.html\r\n"
                "type=OS.unix=slink:/x;size=4; link\r\n")
        items = ListingParser.parse_mlsd(text, "/www")
        self.assertEqual([i.name for i in items], ["css", "index file.html", "link"])
        self.assertTrue(items[0].is_dir)
        self.assertEqual(items[1].path, "/www/index file.html")
        self.assertEqual(items[1].size, 37000)
        self.assertEqual(items[1].permissions, 0o644)
        self.assertEqual(time.gmtime(items[1].modified)[:5], (2026, 12, 8, 14, 30))
        self.assertTrue(items[2].is_symlink)

    def test_unix_list(self):
        text = ("total 8\n"
                "drwxr-xr-x    2 user group     4096 Dec  8 14:30 my folder\n"
                "-rw-r--r--    1 user group      120 Jan  3  2024 robots.txt\n"
                "lrwxrwxrwx    1 user group        4 Dec  8 14:30 current -> releases/1\n")
        items = ListingParser.parse_list(text, "/")
        self.assertEqual([i.name for i in items], ["my folder", "robots.txt", "current"])
        self.assertTrue(items[0].is_dir)
        self.assertEqual(items[0].permissions, 0o755)
        self.assertEqual(items[1].size, 120)
        self.assertTrue(items[2].is_symlink and items[2].is_dir)

    def test_unsafe_names_are_dropped(self):
        # A server must not be able to point a download outside the chosen folder.
        mlsd = "type=file;size=1; ../../.bashrc\r\ntype=file;size=1; a/b\r\ntype=file;size=1; ok.txt\r\n"
        self.assertEqual([i.name for i in ListingParser.parse_mlsd(mlsd, "/")], ["ok.txt"])
        unix = "-rw-r--r-- 1 u g 1 Dec  8 14:30 ..\n-rw-r--r-- 1 u g 1 Dec  8 14:30 x/../../y\n"
        self.assertEqual(ListingParser.parse_list(unix, "/"), [])
        self.assertFalse(Path.is_safe_name(".."))
        self.assertTrue(Path.is_safe_name("..hidden"))

    def test_windows_list(self):
        items = ListingParser.parse_list("12-08-26  02:30PM       <DIR>          images\n"
                                         "12-08-26  02:30PM                 4000 favicon.ico\n", "/")
        self.assertTrue(items[0].is_dir)
        self.assertEqual(items[1].size, 4000)


class ModelTests(unittest.TestCase):
    def test_paths(self):
        self.assertEqual(Path.chain("/a/b"), ["/", "/a", "/a/b"])
        self.assertEqual(Path.parent("/a/b"), "/a")
        self.assertEqual(Path.parent("/a"), "/")
        self.assertEqual(Path.normalize(" a/b/ "), "/a/b")
        self.assertEqual(Path.replacing_prefix("/a", "/z", "/a/b"), "/z/b")
        self.assertIsNone(Path.replacing_prefix("/a", "/z", "/ab"))
        item = FileItem("b", "/a/b", False)
        self.assertEqual(item.renamed("/a", "/z").path, "/z/b")

    def test_format(self):
        self.assertEqual(Format.size(0), "Zero KB")
        self.assertEqual(Format.size(120), "120 bytes")
        self.assertEqual(Format.size(37000), "37 KB")
        self.assertEqual(Format.size(1_500_000), "1.5 MB")
        self.assertEqual(Format.size(1_234_567_890), "1.23 GB")
        self.assertEqual(Format.duration(0.2), "a second")
        self.assertEqual(Format.duration(125), "2 minutes")
        self.assertEqual(Permissions.parse("-rwxr-x---"), 0o750)
        self.assertEqual(Permissions.octal(0o55), "055")

    def test_natural_order(self):
        names = ["file 10", "File 2", "file 1"]
        self.assertEqual(sorted(names, key=natural_key), ["file 1", "File 2", "file 10"])

    def test_servers_json_matches_the_mac_app(self):
        # A servers.json written by the Mac app (Swift's JSONEncoder: dates since 2001).
        mac = {"id": "9F1E0C1A-0000-4000-8000-000000000001", "nickname": "Site", "proto": "ftpes",
               "host": "example.com", "port": 21, "username": "me", "initialPath": "/www",
               "verifyCertificate": False, "colorIndex": 3, "lastUsed": 786000000.0}
        server = ServerConfig.from_json(mac)
        self.assertEqual(server.proto, Protocol.FTPES)
        self.assertEqual(server.initial_path, "/www")
        self.assertAlmostEqual(server.last_used, 786000000 + 978307200)
        self.assertEqual(server.to_json(), mac)

    def test_filezilla_paths(self):
        self.assertEqual(ServerStore._filezilla_path("1 0 4 home 3 www", Protocol.FTP), "/home/www")
        self.assertEqual(ServerStore._filezilla_path("1 0 8 my files", Protocol.FTP), "/my files")
        self.assertEqual(ServerStore._filezilla_path("", Protocol.SFTP), "")

    def test_updater(self):
        self.assertTrue(is_newer("1.10", "1.9"))
        self.assertFalse(is_newer("1.3", "1.3.0"))
        payload = json.dumps({"tag_name": "v1.4", "html_url": "https://x/releases/v1.4", "assets": [
            {"name": "Bazuca-Transfer.zip", "size": 1, "browser_download_url": "https://x/a.zip"},
            {"name": "Bazuca-Transfer-x86_64.flatpak", "size": 2, "browser_download_url": "https://x/b.flatpak"}]})
        release = parse_release(payload, "Bazuca-Transfer-x86_64.flatpak")
        self.assertEqual((release.version, release.asset_size), ("1.4", 2))
        # A release without the file (only a .deb, say) still tells there's a new version.
        release = parse_release(payload, "Bazuca-Transfer-aarch64.flatpak")
        self.assertEqual((release.version, release.asset_url), ("1.4", None))


if __name__ == "__main__":
    unittest.main()
