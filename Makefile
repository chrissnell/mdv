APP      := build/mdv.app
APPDIR   ?= /Applications
BINDIR   ?= /opt/homebrew/bin

# `make release` overrides these; a plain build is ad-hoc signed for this Mac only.
SIGN     ?= -
SIGNOPTS ?=
VERSION  := $(shell /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
ZIP      := build/mdv-$(VERSION).zip
# Credentials saved with `xcrun notarytool store-credentials mdv`.
PROFILE  ?= mdv

.PHONY: app signed release install uninstall test clean

app: build/mdv.icns
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources/bin
	bin=$$(swift build -c release --show-bin-path) && \
	cp $$bin/mdv-app $$bin/mdv-mermaid $(APP)/Contents/MacOS/ && \
	cp $$bin/mdv $(APP)/Contents/Resources/bin/
	cp -R Resources/themes build/mdv.icns $(APP)/Contents/Resources/
	cp Resources/Info.plist $(APP)/Contents/
	strip -x $(APP)/Contents/MacOS/mdv-app $(APP)/Contents/MacOS/mdv-mermaid $(APP)/Contents/Resources/bin/mdv
	codesign --force --sign "$(SIGN)" $(SIGNOPTS) --identifier dev.mdv.cli $(APP)/Contents/Resources/bin/mdv
	codesign --force --sign "$(SIGN)" $(SIGNOPTS) --identifier dev.mdv.mermaid $(APP)/Contents/MacOS/mdv-mermaid
	codesign --force --sign "$(SIGN)" $(SIGNOPTS) $(APP)

# Signed for distribution.
signed:
	$(MAKE) app SIGN="Developer ID Application" SIGNOPTS="--options runtime --timestamp"
	codesign --verify --strict --deep $(APP)

# Signed, notarized and stapled, ready to upload.
release: signed
	ditto -c -k --keepParent $(APP) $(ZIP)
	xcrun notarytool submit $(ZIP) --keychain-profile $(PROFILE) --wait
	xcrun stapler staple $(APP)
	rm $(ZIP)
	ditto -c -k --keepParent $(APP) $(ZIP)
	spctl --assess --type execute --verbose $(APP)
	shasum -a 256 $(ZIP)

build/mdv.icns: scripts/icon.swift
	mkdir -p build
	swift scripts/icon.swift build/mdv.iconset
	iconutil -c icns build/mdv.iconset -o $@

install: app
	-@pkill -x mdv-app   # a running copy would keep serving the old build
	rm -rf $(APPDIR)/mdv.app
	cp -R $(APP) $(APPDIR)/
	ln -sf $(APPDIR)/mdv.app/Contents/Resources/bin/mdv $(BINDIR)/mdv
	/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f $(APPDIR)/mdv.app
	$(BINDIR)/mdv --set-default

uninstall:
	rm -rf $(APPDIR)/mdv.app $(BINDIR)/mdv

test:
	swift test

clean:
	rm -rf .build build
