# Builds "Bazuca Transfer.app" (release, Apple silicon, macOS 26+) and installs it in /Applications: make
# `make zip` makes Bazuca-Transfer.zip for a GitHub release instead.
# Needs Xcode (actool for the icon) and Homebrew's openssl@3 (linked statically, so the app has no dependencies).
# The bundle is put together in build.noindex (".noindex" keeps Spotlight from listing the build copy) and moved
# into place: rewriting the binary in place makes the kernel kill the next launch (OS_REASON_CODESIGNING).
# Personal settings go in local.mk (not in git), for example:
#   SIGN = Apple Development    sign with your certificate (Xcode › Settings › Apple Accounts); default: ad-hoc
EXE = Bazuca Transfer
APP = /Applications/Bazuca Transfer.app
TMP = build.noindex/$(EXE).app
ZIP = Bazuca-Transfer.zip
SIGN = -
OPENSSL = /opt/homebrew/opt/openssl@3
# Fonts and their licences come from the bazuca-kit package (Pólvora).
KIT = $$(swift package describe --type json | python3 -c 'import json,sys; print(next(d["path"] for d in json.load(sys.stdin)["dependencies"] if d["identity"] == "bazuca-kit"))' 2>/dev/null || echo .build/checkouts/bazuca-kit)
-include local.mk

install: bundle
	rm -rf "$(APP)" && mv "$(TMP)" "$(APP)"

# The app for a GitHub release, always ad-hoc signed: $(ZIP)
zip:
	$(MAKE) bundle SIGN=-
	ditto -c -k --keepParent "$(TMP)" $(ZIP)
	rm -rf build.noindex

# actool resolves relative paths against the folder it first ran in, hence $(CURDIR).
bundle: AppIcon.icon
	swift build -c release
	rm -rf build.noindex && mkdir -p "$(TMP)/Contents/MacOS" "$(TMP)/Contents/Resources"
	cp "$$(swift build -c release --show-bin-path)/BazucaTransfer" "$(TMP)/Contents/MacOS/$(EXE)"
	cp Resources/Info.plist "$(TMP)/Contents/"
	cp LICENSE "$(TMP)/Contents/Resources/"
	cp Sources/CSSH2/libssh2/COPYING "$(TMP)/Contents/Resources/libssh2-LICENSE"
	K="$(KIT)" && mkdir "$(TMP)/Contents/Resources/Fonts" && cp "$$K"/Polvora/Fonts/*.ttf "$(TMP)/Contents/Resources/Fonts/" && \
		cp "$$K"/Polvora/Fonts/*-OFL.txt "$(TMP)/Contents/Resources/"
	cp $(OPENSSL)/LICENSE.txt "$(TMP)/Contents/Resources/OpenSSL-LICENSE"
	xcrun actool "$(CURDIR)/AppIcon.icon" --compile "$(CURDIR)/$(TMP)/Contents/Resources" --platform macosx --minimum-deployment-target 26.0 \
		--app-icon AppIcon --output-partial-info-plist "$(CURDIR)/build.noindex/icon.plist" >/dev/null && rm build.noindex/icon.plist
	codesign -s "$(SIGN)" -f "$(TMP)"

AppIcon.icon: scripts/make-icon.swift
	swift scripts/make-icon.swift $@

test:
	swift test

clean:
	rm -rf .build build.noindex

# Publishes v$(VERSION) on GitHub with $(ZIP) (needs gh with push access): change CFBundleShortVersionString in
# Resources/Info.plist and commit first. The notes list the commits since the previous release.
VERSION = $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
release:
	@[ -z "$$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
	@! gh release view v$(VERSION) >/dev/null 2>&1 || { echo "v$(VERSION) exists: change CFBundleShortVersionString in Resources/Info.plist."; exit 1; }
	git push -q
	$(MAKE) zip
	git fetch -q --tags
	N=$$(mktemp) && PREV=$$(git describe --tags --abbrev=0 2>/dev/null || true) && \
		{ git log --format='- %s' $${PREV:+$$PREV..}HEAD; printf '\nInstall and requirements: see the README.\n'; } > $$N && \
		gh release create v$(VERSION) $(ZIP) --title "$(EXE) $(VERSION)" --notes-file $$N; rm -f $$N
	rm -f $(ZIP)

.PHONY: install release zip bundle test clean
