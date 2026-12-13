# Bazuca Transfer

A native two-pane FTP, FTPS and SFTP client for macOS and Linux.

![Bazuca Transfer: this Mac on the left, the saved servers on the right](screenshots/01-two-panes.webp)

## Features

- **FTP, FTPS and SFTP**, with passwords in the macOS Keychain (on Linux, the desktop keyring).
- **Two panes**: local and remote side by side, or one pane only (⌥⌘1 / ⌥⌘2 / ⌥⌘3).
- Views **as list, columns or icons** (⌘1 / ⌘2 / ⌘3), hidden files on demand (⇧⌘.), inspector (⌥⌘I).
- **Drag and drop** between panes and with Finder; transfers queue in the Activity panel (⌥⌘A).
- Open, rename, new folder, go to folder, back/forward — the Finder shortcuts you already know.
- **Imports Cyberduck bookmarks** (and their saved passwords).
- Light and dark appearance (or follow the system), custom server icons, and a protocol log per server for troubleshooting.
- SSH host keys are checked against `~/.ssh/known_hosts` and its own list.
- **Updates itself**: it checks once a day (or **Bazuca Transfer › Check for Updates…**) and installs a new version with one click.

## Requirements

- **macOS**: macOS 26 or later, Apple silicon.
- **Linux**: x86_64 or ARM64. The .deb: Ubuntu 24.04, Debian 13 or later and the distributions based on them (Linux
  Mint 22, Pop!_OS, Zorin, elementary…); the .rpm: Fedora 40 or later; the AppImage: any distribution from 2024 on (glibc
  2.39 or later); the Flatpak: any distribution with [Flatpak](https://flatpak.org/setup/).

## Install

1. Download `Bazuca-Transfer.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Bazuca Transfer.app** to **Applications** and open it.
3. macOS will say it can't verify the developer: Bazuca Soft apps are free and not notarized by Apple. Open
**System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to "Bazuca Transfer" (only the first time).

## Install on Linux

![Bazuca Transfer on Ubuntu](screenshots/linux-01-two-panes.png)

From the [latest release](../../releases/latest), the one that suits your distribution:

- **Ubuntu, Debian, Linux Mint, Pop!_OS…: `bazuca-transfer_<version>_all.deb`.** Open it: on Ubuntu the App Center opens it,
  click **Install**. Or in a terminal: `sudo apt install ./bazuca-transfer_*_all.deb`
- **Fedora: `bazuca-transfer-<version>.noarch.rpm`.** Open it in Software, or `sudo dnf install ./bazuca-transfer-*.rpm`
- **Any distribution, AppImage: `Bazuca-Transfer-x86_64.AppImage`** (`aarch64` on ARM). Nothing to install: make it
  executable (**Properties › Executable as Program**, or `chmod +x Bazuca-Transfer-*.AppImage`) and open it.
- **Any distribution, Flatpak: `Bazuca-Transfer-x86_64.flatpak`** (`aarch64` on ARM). Where the software center knows Flatpak
  (Fedora, Mint, Pop!_OS, KDE…) open it and click **Install**; elsewhere set up Flatpak and Flathub first
  ([flathub.org/setup](https://flathub.org/setup)), then `flatpak install --user Bazuca-Transfer-x86_64.flatpak`. The first
  time it also downloads the GNOME runtime it runs on.

The AppImage and the Flatpak update themselves like the Mac app; with the .deb or the .rpm, the app says when there's a new
version and opens its release page. Bazuca Transfer is also on its way to [Flathub](https://flathub.org).

### What's different on Linux

The same app, with the same Pólvora design, light and dark. Where Linux has its own way, it follows it:

- Shortcuts use **Ctrl** instead of ⌘ (Ctrl+Alt instead of ⌥⌘). Like the file manager, **Enter** opens, **F2** renames and
  **Delete** moves to the Trash (or deletes on the server); Alt+←/→ go back and forward, Ctrl+L goes to a folder, Ctrl+H shows
  hidden files.
- Passwords go in the desktop keyring (GNOME Keyring or KWallet; inside Flatpak, through its Secret portal).
- It imports **FileZilla** sites (and their saved passwords) instead of Cyberduck bookmarks.
- Your servers can come from the Mac: copy `~/Library/Application Support/Bazuca Transfer/servers.json` to
  `~/.local/share/bazuca-transfer/` (Flatpak: `~/.var/app/com.bazucasoft.Transfer/data/bazuca-transfer/`); passwords are
  asked again the first time.
- Running transfers show on the launcher icon in docks that support it (Ubuntu Dock, Dash to Dock, KDE Plasma).

## Build from source

Requires Xcode (for `actool`) and Homebrew's OpenSSL, which is linked statically so the app has no dependencies:

```sh
brew install openssl@3
make            # builds and installs /Applications/Bazuca Transfer.app
make test       # unit tests (the server tests run when BT_FTP_PORT / BT_SFTP_PORT point to local test servers)
```

Optional `local.mk` (ignored by git), for example `SIGN = Apple Development` to sign with your certificate.

The Linux app is in [`linux/`](linux) (Python, GTK 4 and libadwaita; it takes Pólvora from bazuca-kit):

```sh
sudo apt install python3-gi python3-gi-cairo gir1.2-gtk-4.0 gir1.2-adw-1 gir1.2-secret-1 python3-paramiko   # or dnf: python3-gobject gtk4 libadwaita libsecret python3-paramiko
make -C linux run       # runs from the source tree
make -C linux test      # unit tests, and every operation against local FTP, FTPS and SFTP servers (pip install pyftpdlib pyopenssl)
make -C linux deb       # the .deb; also `rpm`, `flatpak` (flatpak-builder) and `appimage` (Docker)
```

GitHub Actions run the tests, build the .deb, .rpm, Flatpak and AppImage, and attach them to each release that
`make release` publishes.

**Flathub.** The Flathub build comes from the release tag and is updated by Flathub (it has no updater of its own and
asks for no permissions beyond the files and the network). After `make release`, `make -C linux flathub` writes the
manifest for that release into `linux/build/flathub/`, for the `flathub/com.bazucasoft.Transfer` repository (the first
time, a pull request against the `new-pr` branch of `flathub/flathub`). `make -C linux lint` checks the AppStream
metadata and the `.desktop` file that Flathub and the software centers read.

## License

MIT — see [LICENSE](LICENSE). © 2026 Francisco Pedroso (Bazuca Soft).

Includes [libssh2](https://libssh2.org) 1.11.1 (BSD, see `Sources/CSSH2/libssh2/COPYING`); release builds link
[OpenSSL](https://www.openssl.org) (Apache License 2.0) and the system curl. The interface follows Pólvora, the Bazuca Soft
design system, from [bazuca-kit](https://github.com/BazucaSoft/bazuca-kit) (MIT), which also brings the updater and the fonts
[Bricolage Grotesque](https://github.com/ateliertriay/bricolage) and [Silkscreen](https://github.com/googlefonts/silkscreen)
(SIL Open Font License). The Linux app uses [paramiko](https://www.paramiko.org) (LGPL 2.1) for SFTP and icons from
[Lucide](https://lucide.dev) (ISC).
