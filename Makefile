APP := build/Sketto.app
CONFIG ?= release
SWIFT_BUILD_FLAGS ?= -c $(CONFIG)
IDENTITY ?= -
PREVIEW_LANGUAGE ?= en
LOCALES := $(wildcard Sources/Sketto/Resources/*.lproj)

.PHONY: all app dmg run test test-window preview check
all: app

app: build/AppIcon.icns
	swift build $(SWIFT_BUILD_FLAGS) --product Sketto
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp "$$(swift build $(SWIFT_BUILD_FLAGS) --show-bin-path)/Sketto" $(APP)/Contents/MacOS/Sketto
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp build/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	cp -R $(LOCALES) $(APP)/Contents/Resources/
	plutil -lint $(APP)/Contents/Resources/*.lproj/*.strings
	cp LICENSE $(APP)/Contents/Resources/LICENSE
	plutil -lint $(APP)/Contents/Info.plist
	codesign --force --sign "$(IDENTITY)" $(APP)
	codesign --verify --strict $(APP)

dmg: app
	sh Scripts/BuildDMG.sh

build/AppIcon.icns: Scripts/Icon.swift
	mkdir -p .claude/tmp/AppIcon.iconset build
	swift Scripts/Icon.swift .claude/tmp/AppIcon.iconset
	iconutil -c icns .claude/tmp/AppIcon.iconset -o $@

test:
	swift test

test-window:
	SKETTO_TEST_WINDOW=1 swift test --filter captureOwnWindow

preview:
	SKETTO_PREVIEW_LANGUAGE=$(PREVIEW_LANGUAGE) SKETTO_EXPORT_PREVIEW=1 swift test --filter buildTutorial

check: test app

run: app
	open $(APP)
