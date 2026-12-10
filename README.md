# Bazuca Transfer

A native two-pane FTP, FTPS and SFTP client for macOS.

![Bazuca Transfer: this Mac on the left, the saved servers on the right](screenshots/01-two-panes.webp)

## Features

- **FTP, FTPS and SFTP**, with passwords in the macOS Keychain.
- **Two panes**: local and remote side by side, or one pane only (⌥⌘1 / ⌥⌘2 / ⌥⌘3).
- Views **as list, columns or icons** (⌘1 / ⌘2 / ⌘3), hidden files on demand (⇧⌘.), inspector (⌥⌘I).
- **Drag and drop** between panes and with Finder; transfers queue in the Activity panel (⌥⌘A).
- Open, rename, new folder, go to folder, back/forward — the Finder shortcuts you already know.
- **Imports Cyberduck bookmarks** (and their saved passwords).
- Light and dark appearance (or follow the system), custom server icons, and a protocol log per server for troubleshooting.
- SSH host keys are checked against `~/.ssh/known_hosts` and its own list.
- **Updates itself**: it checks once a day (or **Bazuca Transfer › Check for Updates…**) and installs a new version with one click.

## Requirements

macOS 26 or later, Apple silicon.

## Install

1. Download `Bazuca-Transfer.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Bazuca Transfer.app** to **Applications** and open it.
3. macOS will say it can't verify the developer: Bazuca Soft apps are free and not notarized by Apple. Open
**System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to "Bazuca Transfer" (only the first time).

## Build from source

Requires Xcode (for `actool`) and Homebrew's OpenSSL, which is linked statically so the app has no dependencies:

```sh
brew install openssl@3
make            # builds and installs /Applications/Bazuca Transfer.app
make test       # unit tests (the server tests run when BT_FTP_PORT / BT_SFTP_PORT point to local test servers)
```

Optional `local.mk` (ignored by git), for example `SIGN = Apple Development` to sign with your certificate.

## License

MIT — see [LICENSE](LICENSE). © 2026 Francisco Pedroso (Bazuca Soft).

Includes [libssh2](https://libssh2.org) 1.11.1 (BSD, see `Sources/CSSH2/libssh2/COPYING`); release builds link
[OpenSSL](https://www.openssl.org) (Apache License 2.0) and the system curl. The interface follows Pólvora, the Bazuca Soft
design system, from [bazuca-kit](https://github.com/BazucaSoft/bazuca-kit) (MIT), which also brings the updater and the fonts
[Bricolage Grotesque](https://github.com/ateliertriay/bricolage) and [Silkscreen](https://github.com/googlefonts/silkscreen)
(SIL Open Font License).
