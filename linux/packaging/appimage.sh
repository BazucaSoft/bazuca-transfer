#!/bin/sh
# Builds build/Bazuca-Transfer-<arch>.AppImage. Runs as root in a clean Ubuntu 24.04 (`make appimage` starts one in
# Docker, from the repository's root): GTK 4, libadwaita, Python and paramiko come from Ubuntu's own packages, and
# what they install goes into the AppImage, except what has to come from the computer it runs on (the C library,
# graphics drivers, X11, fonts). Ubuntu 24.04's glibc (2.39) is the oldest it runs on: Ubuntu 24.04, Debian 13,
# Fedora 40, openSUSE Tumbleweed, Arch and later.
set -eu

ARCH=$(uname -m)
TRIPLET=$(gcc -dumpmachine 2>/dev/null || echo "$ARCH-linux-gnu")
APPDIR=linux/build/AppDir
OUT=linux/build/Bazuca-Transfer-$ARCH.AppImage
PACKAGES="python3 python3-gi python3-gi-cairo gir1.2-gtk-4.0 gir1.2-adw-1 gir1.2-secret-1 python3-paramiko
    librsvg2-common libglib2.0-bin adwaita-icon-theme"
# Never bundled: the computer's own copies must be used. The graphics stack has to match its drivers and kernel, and
# the computer's graphics drivers load the Wayland and X11 libraries (an older copy here would break them); the rest
# is part of every desktop and has to match its configuration.
EXCLUDE='^(libc6|libc-bin|libgcc-s1|libstdc\+\+6|zlib1g|libgl1|libgl1-.*|libegl1|libegl-.*|libgles2|libglx.*|libglvnd0|libgbm1|libdrm.*|mesa-.*|libllvm.*|libvulkan1|libwayland-.*|libx11-.*|libx11-6|libxcb.*|libxext6|libxrender1|libxfixes3|libxi6|libxrandr2|libxcursor1|libxdamage1|libxinerama1|libxau6|libxdmcp6|libxshmfence1|libxxf86vm1|libxkbcommon.*|libzstd1|libelf1.*|libsensors.*|libpciaccess0|libfontconfig1|fontconfig.*|libfreetype6|libharfbuzz0b|libasound2.*|libsystemd0|libudev1|libdbus-1-3|dbus.*|libselinux1|libexpat1|libuuid1|libblkid1|libmount1)$'

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
dpkg-query -W -f='${Package}\n' | sort > /tmp/base
apt-get install -y -qq --no-install-recommends $PACKAGES >/dev/null
dpkg-query -W -f='${Package}\n' | sort > /tmp/all
# The build's own tools, after the list above so that what they bring in isn't mistaken for the base system.
apt-get install -y -qq --no-install-recommends make git ca-certificates wget file librsvg2-bin >/dev/null

# The packages $PACKAGES brought in, and what they install (no docs or man pages).
rm -rf "$APPDIR" && mkdir -p "$APPDIR"
for pkg in $(comm -13 /tmp/base /tmp/all | sed 's/:.*//' | grep -Ev "$EXCLUDE"); do
    dpkg -L "$pkg" | while read -r f; do
        case "$f" in /usr/share/doc/*|/usr/share/man/*|/usr/share/lintian/*|/usr/share/bug/*) continue ;; esac
        [ -L "$f" ] && [ -d "$f" ] && continue  # /lib, /lib64…: links to /usr on Ubuntu, not content
        [ -f "$f" ] || [ -L "$f" ] || continue
        mkdir -p "$APPDIR$(dirname "$f")"
        cp -a "$f" "$APPDIR$f"
    done
done
# Debian puts a few libraries in /lib (a link to /usr/lib on Ubuntu): keep everything under usr.
if [ -d "$APPDIR/lib" ]; then cp -a "$APPDIR/lib/." "$APPDIR/usr/lib/" && rm -rf "$APPDIR/lib"; fi

# The app itself, updating itself from the GitHub releases like the Mac app.
make -C linux install DESTDIR="$PWD/$APPDIR" PREFIX=/usr CHANNEL=appimage >/dev/null
glib-compile-schemas "$APPDIR/usr/share/glib-2.0/schemas"
gtk4-update-icon-cache -q -t -f "$APPDIR/usr/share/icons/hicolor" 2>/dev/null || true

PY=$(cd "$APPDIR/usr/bin" && ls python3.* | grep -E '^python3\.[0-9]+$' | head -1)
cat > "$APPDIR/AppRun" <<EOF
#!/bin/sh
# Bazuca Transfer's AppImage: everything it needs from \$APPDIR, the rest from the computer.
HERE=\$(dirname "\$(readlink -f "\$0")")
LIB=\$HERE/usr/lib/$TRIPLET
export LD_LIBRARY_PATH="\$LIB:\$HERE/usr/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export PYTHONHOME="\$HERE/usr" PYTHONPATH="\$HERE/usr/lib/bazuca-transfer:\$HERE/usr/lib/python3/dist-packages"
export PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
export GI_TYPELIB_PATH="\$LIB/girepository-1.0"
export GSETTINGS_SCHEMA_DIR="\$HERE/usr/share/glib-2.0/schemas"
export GIO_MODULE_DIR="\$LIB/gio/modules"
export GTK_PATH="\$LIB/gtk-4.0"
export XDG_DATA_DIRS="\$HERE/usr/share:\${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
# The app has its own look (Pólvora): the desktop's GTK theme, written for its newer GTK, isn't needed (Ubuntu's Yaru
# fills the log with warnings this GTK can't parse).
export GTK_THEME="\${GTK_THEME:-Adwaita}"
# The image loaders (SVG icons), with this mount's paths: the list is made again at each start.
export GDK_PIXBUF_MODULEDIR="\$LIB/gdk-pixbuf-2.0/2.10.0/loaders"
CACHE=\${XDG_RUNTIME_DIR:-/tmp}/bazuca-transfer-pixbuf-\$(id -u).cache
"\$LIB/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders" > "\$CACHE" 2>/dev/null && export GDK_PIXBUF_MODULE_FILE="\$CACHE"
# FTPS checks certificates against the computer's own list, wherever its distribution keeps it.
for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem /etc/ssl/cert.pem; do
    [ -f "\$f" ] && export SSL_CERT_FILE="\$f" && break
done
exec "\$HERE/usr/bin/$PY" -s -m bazuca_transfer "\$@"
EOF
chmod 755 "$APPDIR/AppRun"
cp linux/data/com.bazucasoft.Transfer.desktop linux/data/com.bazucasoft.Transfer.svg "$APPDIR/"
rsvg-convert -w 256 -h 256 linux/data/com.bazucasoft.Transfer.svg -o "$APPDIR/.DirIcon"

# appimagetool with the static runtime, which only needs fusermount (FUSE 3 or 2) on the computer.
TOOL=/tmp/appimagetool
wget -q -O "$TOOL" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage"
chmod 755 "$TOOL"
rm -f "$OUT"
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=$ARCH "$TOOL" --no-appstream "$APPDIR" "$OUT" >/dev/null
[ -n "${OWNER:-}" ] && chown -R "$OWNER" linux/build
ls -l "$OUT"
