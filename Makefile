APP := build/Sketto.app
APP_ICON := build/AppIcon.icns
APP_ICON_NAME = $(basename $(notdir $(APP_ICON)))
CONFIG ?= release
SWIFT_BUILD_FLAGS ?= -c $(CONFIG)
IDENTITY ?= -
PREVIEW_LANGUAGE ?= en
PREVIEW_PIN_SHORTCUTS ?= 0
# Both the filename and the bundle ID participate in launcher lookups.
ifeq ($(PREVIEW_PIN_SHORTCUTS),1)
PREVIEW_APP ?= build/SkettoPreview.app
PREVIEW_NAME := Sketto Preview
PREVIEW_ID := io.github.hiroki23.Sketto.preview
else
PREVIEW_APP ?= build/SkettoSamplePreview.app
PREVIEW_NAME := Sketto Preview (Sample)
PREVIEW_ID := io.github.hiroki23.Sketto.preview.sample
endif
LOCALES := $(wildcard Sources/Sketto/Resources/*.lproj)

.PHONY: all app dmg run test test-window preview check try-app
all: app

app: $(APP_ICON)
	swift build $(SWIFT_BUILD_FLAGS) --product Sketto
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp "$$(swift build $(SWIFT_BUILD_FLAGS) --show-bin-path)/Sketto" $(APP)/Contents/MacOS/Sketto
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp $(APP_ICON) $(APP)/Contents/Resources/$(APP_ICON_NAME).icns
	plutil -replace CFBundleIconFile -string "$(APP_ICON_NAME)" $(APP)/Contents/Info.plist
	cp -R $(LOCALES) $(APP)/Contents/Resources/
	plutil -lint $(APP)/Contents/Resources/*.lproj/*.strings
	cp LICENSE $(APP)/Contents/Resources/LICENSE
	plutil -lint $(APP)/Contents/Info.plist
	codesign --force --sign "$(IDENTITY)" $(APP)
	codesign --verify --strict $(APP)

# Keep local acceptance builds independent of the installed editor.
try-app:
	$(MAKE) app APP=$(PREVIEW_APP) APP_ICON=build/PreviewIcon.icns
	plutil -replace CFBundleIdentifier -string "$(PREVIEW_ID)" $(PREVIEW_APP)/Contents/Info.plist
	plutil -replace CFBundleName -string "$(PREVIEW_NAME)" $(PREVIEW_APP)/Contents/Info.plist
	plutil -replace CFBundleDisplayName -string "$(PREVIEW_NAME)" $(PREVIEW_APP)/Contents/Info.plist
	plutil -remove NSServices $(PREVIEW_APP)/Contents/Info.plist
	plutil -remove CFBundleDocumentTypes $(PREVIEW_APP)/Contents/Info.plist
	plutil -remove UTExportedTypeDeclarations $(PREVIEW_APP)/Contents/Info.plist
ifeq ($(PREVIEW_PIN_SHORTCUTS),1)
	plutil -insert SkettoPreviewPinShortcuts -bool YES $(PREVIEW_APP)/Contents/Info.plist
endif
	codesign --force --sign - $(PREVIEW_APP)
	codesign --verify --strict $(PREVIEW_APP)
	open -n $(PREVIEW_APP) $(if $(PREVIEW_ARGS),--args $(PREVIEW_ARGS))

dmg: app
	sh Scripts/BuildDMG.sh

build/AppIcon.icns build/PreviewIcon.icns: build/%.icns: Scripts/Icon.swift
	mkdir -p .claude/tmp/$*.iconset build
	swift Scripts/Icon.swift .claude/tmp/$*.iconset $(if $(filter PreviewIcon,$*),--preview)
	iconutil -c icns .claude/tmp/$*.iconset -o $@

test:
	swift test

test-window:
	SKETTO_TEST_WINDOW=1 swift test --filter captureOwnWindow

preview:
	SKETTO_PREVIEW_LANGUAGE=$(PREVIEW_LANGUAGE) SKETTO_EXPORT_PREVIEW=1 swift test --filter buildTutorial

check: test app

run: app
	open $(APP)
