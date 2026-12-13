# Bazuca Transfer for Linux (GTK 4 + libadwaita, Python).
#   make run         run from the source tree (needs python3-gi, GTK 4, libadwaita ≥ 1.5, paramiko)
#   make test        unit tests (the server tests start local FTP/SFTP servers: pip install pyftpdlib pyopenssl)
#   make install     install under $(PREFIX) (DESTDIR for packaging)
#   make deb / rpm   native packages for recent distributions (deb: Ubuntu 24.04+, Debian 13+; rpm: Fedora 40+)
#   make flatpak     the Flatpak bundle, which runs on practically every distribution (needs flatpak-builder)
#   make appimage    the AppImage, for distributions with glibc 2.39+ (built in an Ubuntu 24.04 container: Docker)
#   make flathub     the files for the app's Flathub repository, for the release v$(VERSION) (tag it and push first)
#   make lint        checks the AppStream metadata and the .desktop file (appstreamcli, desktop-file-validate)
# The version comes from ../Resources/Info.plist, like the Mac app's; Pólvora (tokens and fonts) from bazuca-kit.
PYTHON ?= python3
PREFIX ?= /usr/local
KIT_TAG = 1.0.1
KIT_URL = https://github.com/BazucaSoft/bazuca-kit.git
KIT ?= build/bazuca-kit
# Not share/bazuca-transfer: installed in ~/.local, that is where the app keeps the user's servers.
SHARE = build/share/$(APP_ID)
APP_ID = com.bazucasoft.Transfer
PLIST = ../Resources/Info.plist
VERSION := $(shell $(PYTHON) -c 'import plistlib; print(plistlib.load(open("$(PLIST)", "rb"))["CFBundleShortVersionString"])')
BUILD := $(shell $(PYTHON) -c 'import plistlib; print(plistlib.load(open("$(PLIST)", "rb"))["CFBundleVersion"])')
ARCH ?= $(shell uname -m)
# How the installed copy updates: package (says so, opens the release page), flatpak or appimage (the GitHub release's
# bundle or AppImage replaces it) or flathub (Flathub updates it). See src/bazuca_transfer/updater.py.
CHANNEL ?= package

run: data
	PYTHONPATH=src $(PYTHON) -m bazuca_transfer

test: data
	PYTHONPATH=src $(PYTHON) -m unittest discover -s tests -t . -v

$(KIT)/Polvora/tokens.json:
	rm -rf $(KIT) && git clone -q --depth 1 --branch $(KIT_TAG) $(KIT_URL) $(KIT)

# The app's data as it is installed, so `make run` finds it in build/share.
data: $(KIT)/Polvora/tokens.json
	rm -rf $(SHARE) && mkdir -p $(SHARE)/polvora/Fonts $(SHARE)/licenses
	cp -R data/icons $(SHARE)/icons
	cp data/$(APP_ID).svg $(SHARE)/
	cp $(KIT)/Polvora/tokens.json $(SHARE)/polvora/
	cp $(KIT)/Polvora/Fonts/*.ttf $(SHARE)/polvora/Fonts/
	cp ../LICENSE $(SHARE)/licenses/LICENSE
	cp $(KIT)/Polvora/Fonts/*-OFL.txt data/icons/LICENSE-lucide.txt $(SHARE)/licenses/

install: data
	rm -rf $(DESTDIR)$(PREFIX)/lib/bazuca-transfer $(DESTDIR)$(PREFIX)/share/$(APP_ID)
	mkdir -p $(DESTDIR)$(PREFIX)/lib/bazuca-transfer $(DESTDIR)$(PREFIX)/bin $(DESTDIR)$(PREFIX)/share
	cp -R src/bazuca_transfer $(DESTDIR)$(PREFIX)/lib/bazuca-transfer/
	find $(DESTDIR)$(PREFIX)/lib/bazuca-transfer -name __pycache__ -prune -exec rm -rf {} +
	printf 'VERSION = "%s"\nBUILD = "%s"\nCHANNEL = "%s"\n' "$(VERSION)" "$(BUILD)" "$(CHANNEL)" \
		> $(DESTDIR)$(PREFIX)/lib/bazuca-transfer/bazuca_transfer/_version.py
	cp -R $(SHARE) $(DESTDIR)$(PREFIX)/share/
	printf '#!/usr/bin/env python3\nimport sys\nsys.path.insert(0, "%s/lib/bazuca-transfer")\nfrom bazuca_transfer.main import main\nsys.exit(main())\n' \
		"$(PREFIX)" > $(DESTDIR)$(PREFIX)/bin/bazuca-transfer
	chmod 755 $(DESTDIR)$(PREFIX)/bin/bazuca-transfer
	mkdir -p $(DESTDIR)$(PREFIX)/share/applications $(DESTDIR)$(PREFIX)/share/metainfo \
		$(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps
	cp data/$(APP_ID).desktop $(DESTDIR)$(PREFIX)/share/applications/
	cp data/$(APP_ID).metainfo.xml $(DESTDIR)$(PREFIX)/share/metainfo/
	cp data/$(APP_ID).svg $(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/

# Native packages: the dependencies come from the distribution.
DEB = build/bazuca-transfer_$(VERSION)-1_all.deb
deb:
	rm -rf build/deb && $(MAKE) install DESTDIR=build/deb PREFIX=/usr
	mkdir -p build/deb/DEBIAN
	sed -e 's/@VERSION@/$(VERSION)/' packaging/debian-control > build/deb/DEBIAN/control
	dpkg-deb --root-owner-group --build build/deb $(DEB)

rpm:
	rm -rf build/rpm && mkdir -p build/rpm/SOURCES
	$(MAKE) install DESTDIR=$(CURDIR)/build/rpm/root PREFIX=/usr
	rpmbuild -bb --define "_topdir $(CURDIR)/build/rpm" --define "root $(CURDIR)/build/rpm/root" \
		--define "version $(VERSION)" packaging/bazuca-transfer.spec
	cp build/rpm/RPMS/noarch/*.rpm build/

# The AppImage (any distribution with glibc 2.39 or later), built in a clean Ubuntu 24.04: needs Docker.
appimage:
	docker run --rm -v "$(CURDIR)/..:/src" -w /src -e OWNER=$$(id -u):$$(id -g) ubuntu:24.04 sh linux/packaging/appimage.sh

# The Flatpak bundle (what the GitHub release carries and the app updates itself from).
flatpak:
	flatpak-builder --force-clean --user --install-deps-from=flathub --repo=build/repo build/flatpak packaging/$(APP_ID).yml
	flatpak build-bundle build/repo build/Bazuca-Transfer-$(ARCH).flatpak $(APP_ID) --runtime-repo=https://flathub.org/repo/flathub.flatpakrepo

lint:
	appstreamcli validate --no-net --explain data/$(APP_ID).metainfo.xml
	desktop-file-validate data/$(APP_ID).desktop

# Flathub builds from the release tag: this writes its manifest with the tag's commit, and checks that the metainfo
# describes this release. Then copy build/flathub/* to github.com/flathub/com.bazucasoft.Transfer (or, the first
# time, to a pull request against flathub/flathub's new-pr branch).
flathub: lint
	@git rev-parse -q --verify "refs/tags/v$(VERSION)" >/dev/null || { echo "Tag v$(VERSION) first (make release on the Mac)."; exit 1; }
	@grep -q 'release version="$(VERSION)"' data/$(APP_ID).metainfo.xml || { echo "Add release $(VERSION) to the metainfo first."; exit 1; }
	rm -rf build/flathub && mkdir -p build/flathub
	COMMIT=$$(git rev-list -n 1 "v$(VERSION)") && \
	KIT_COMMIT=$$(git ls-remote $(KIT_URL) "refs/tags/$(KIT_TAG)^{}" "refs/tags/$(KIT_TAG)" | tail -1 | cut -f1) && \
	sed -e "s/@TAG@/v$(VERSION)/" -e "s/@COMMIT@/$$COMMIT/" -e "s/@KIT_TAG@/$(KIT_TAG)/" -e "s/@KIT_COMMIT@/$$KIT_COMMIT/" \
		packaging/flathub/$(APP_ID).yml.in > build/flathub/$(APP_ID).yml
	cp packaging/python3-deps.json packaging/flathub/flathub.json build/flathub/
	@echo "build/flathub is ready for the Flathub repository."

clean:
	rm -rf build

.PHONY: run test data install deb rpm appimage flatpak flathub lint clean
