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

.PHONY: install zip bundle test clean
