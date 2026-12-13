"""The window's logic (AppModel) against a real SFTP server, on the GLib main loop, without widgets."""
import os
import shutil
import tempfile
import unittest

from tests import support  # noqa: F401

from gi.repository import GLib

from bazuca_transfer.aio import sleep, spawn
from bazuca_transfer.app_model import CANCEL, CONFIRM, AppModel, DialogAnswer
from bazuca_transfer.models import Protocol, ServerConfig
from bazuca_transfer.net.sftp import KnownHosts
from bazuca_transfer.net import UnknownHost
from bazuca_transfer.sources import RemoteSession
from bazuca_transfer.transfers import TransferManager

from tests import servers


def run(coro, timeout=30):
    """Runs a coroutine on a GLib main loop until it finishes."""
    loop = GLib.MainLoop()
    outcome = {}

    def done(task):
        try:
            outcome["value"] = task.result()
        except BaseException as error:  # noqa: BLE001
            outcome["error"] = error
        loop.quit()
    spawn(coro).add_done_callback(done)
    GLib.timeout_add_seconds(timeout, lambda: (outcome.setdefault("error", TimeoutError()), loop.quit()))
    loop.run()
    if "error" in outcome:
        raise outcome["error"]
    return outcome.get("value")


async def until(condition, timeout=20):
    waited = 0.0
    while not condition():
        await sleep(0.05)
        waited += 0.05
        if waited > timeout:
            raise TimeoutError("condition not met")


class AppModelTests(unittest.TestCase):
    def setUp(self):
        self.remote = tempfile.mkdtemp()
        self.local = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.remote, "www"))
        with open(os.path.join(self.remote, "www", "index.html"), "w") as f:
            f.write("remote")
        os.makedirs(os.path.join(self.local, "site", "css"))
        for name, text in (("index.html", "local"), ("about.html", "about"), ("css/site.css", "body{}")):
            with open(os.path.join(self.local, "site", name), "w") as f:
                f.write(text)
        self.stop, port, _ = servers.start_sftp(self.remote)
        self.server = ServerConfig(nickname="Test", host="127.0.0.1", port=port, username=servers.USER,
                                   proto=Protocol.SFTP, initial_path="")
        self.app = AppModel()
        self.app.left.set_source(self.app.local, self.local)

    def tearDown(self):
        self.app.close()
        self.stop()
        shutil.rmtree(self.remote, ignore_errors=True)
        shutil.rmtree(self.local, ignore_errors=True)

    async def connect(self):
        session = RemoteSession(self.server, servers.PASSWORD)
        try:
            await session.connect()
        except UnknownHost as error:
            KnownHosts.trust(error.info)
            await session.connect()
        self.app.right.set_source(session, "/www")
        await until(lambda: self.app.right.items)
        return session

    def answer_dialogs(self, choice, checked=False):
        """Answers every question the app asks, as the user would."""
        def check():
            for dialog in list(self.app.dialogs):
                self.app.answer(dialog, DialogAnswer(choice, checked))
            return True
        return GLib.timeout_add(50, check)

    def test_upload_replace_download_and_file_operations(self):
        async def flow():
            app, right = self.app, self.app.right
            await self.connect()
            # Upload two files and a folder; index.html is already there: Replace.
            source = os.path.join(self.local, "site")
            watcher = self.answer_dialogs(CONFIRM)
            app.upload([os.path.join(source, n) for n in ("index.html", "about.html", "css")], right)
            await until(lambda: len(TransferManager.shared.tasks) >= 3 and TransferManager.shared.active_count == 0)
            GLib.source_remove(watcher)
            with open(os.path.join(self.remote, "www", "index.html")) as f:
                self.assertEqual(f.read(), "local")
            self.assertTrue(os.path.exists(os.path.join(self.remote, "www", "css", "site.css")))
            await until(lambda: {"about.html", "css"} <= {i.name for i in right.items})

            # Download the folder into the left pane.
            target = tempfile.mkdtemp(dir=self.local)
            css = next(i for i in right.items if i.name == "css")
            app.download([css], right.remote, target)
            await until(lambda: os.path.exists(os.path.join(target, "css", "site.css")))

            # Stop at the question: nothing is uploaded.
            watcher = self.answer_dialogs(CANCEL)
            before = len(TransferManager.shared.tasks)
            app.upload([os.path.join(source, "index.html")], right)
            await sleep(1)
            GLib.source_remove(watcher)
            self.assertEqual(len(TransferManager.shared.tasks), before)

            # New folder, rename, move, delete.
            app.create_folder(right)
            await until(lambda: os.path.isdir(os.path.join(self.remote, "www", "untitled folder")))
            await until(lambda: right.renaming_path == "/www/untitled folder")
            right.set(renaming_path=None)
            folder = next(i for i in right.items if i.name == "untitled folder")
            app.rename(folder, "pages", right)
            self.assertIn("pages", {i.name for i in right.items})  # shown at once
            await until(lambda: os.path.isdir(os.path.join(self.remote, "www", "pages")))
            about = next(i for i in right.items if i.name == "about.html")
            app.move([about], "/www/pages", right)
            await until(lambda: os.path.exists(os.path.join(self.remote, "www", "pages", "about.html")))
            await until(lambda: "about.html" not in {i.name for i in right.items})
            pages = next(i for i in right.items if i.name == "pages")
            watcher = self.answer_dialogs(CONFIRM)
            app.delete([pages], right)
            await until(lambda: not os.path.exists(os.path.join(self.remote, "www", "pages")))
            GLib.source_remove(watcher)
            await until(lambda: app.toast is not None)
        run(flow(), timeout=60)

    def test_wrong_password_asks_again(self):
        async def flow():
            self.app.connect(self.server, self.app.right, "wrong")
            await until(lambda: self.app.password_request is not None or self.app.dialogs, timeout=20)
            if self.app.dialogs and "Trust" in self.app.dialogs[0].title:
                self.app.answer(self.app.dialogs[0], DialogAnswer(CONFIRM))
                await until(lambda: self.app.password_request is not None)
            self.assertIsNotNone(self.app.password_request.hint)
            self.assertTrue(self.app.right.is_servers)
        run(flow())


if __name__ == "__main__":
    unittest.main()
