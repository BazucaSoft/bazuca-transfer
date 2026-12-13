"""Keeps the tests away from the user's own settings, servers and logs."""
import os
import tempfile

_home = tempfile.mkdtemp(prefix="bazuca-transfer-tests-")
for name in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"):
    os.environ[name] = os.path.join(_home, name.lower())

import gi  # noqa: E402

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
gi.require_version("Gdk", "4.0")
