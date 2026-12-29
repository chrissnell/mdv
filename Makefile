APP      := build/mdv.app
BIN      := .build/release
APPDIR   ?= /Applications
BINDIR   ?= /opt/homebrew/bin

.PHONY: app install uninstall test clean

app: build/mdv.icns
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources/bin
	cp $(BIN)/mdv-app $(APP)/Contents/MacOS/
	cp $(BIN)/mdv $(APP)/Contents/Resources/bin/
	cp -R Resources/themes build/mdv.icns $(APP)/Contents/Resources/
	cp Resources/Info.plist $(APP)/Contents/
	strip -x $(APP)/Contents/MacOS/mdv-app $(APP)/Contents/Resources/bin/mdv
	codesign --force --sign - $(APP)/Contents/Resources/bin/mdv
	codesign --force --sign - $(APP)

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
