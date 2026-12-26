APP := build/Sketto.app
APP_ICON := build/AppIcon.icns
APP_ICON_NAME = $(basename $(notdir $(APP_ICON)))
CONFIG ?= release
SWIFT_BUILD_FLAGS ?= -c $(CONFIG)
IDENTITY ?= -
# A fixed certificate keeps screen recording permission across builds. Without one,
# builds still work, but macOS treats each of them as a different app.
PREVIEW_IDENTITY ?= $(or $(shell security find-certificate -c "Sketto Preview Signing" -Z 2>/dev/null | sed -n 's/^SHA-1 hash: //p' | head -1),-)
RELEASE_IDENTITY = $(shell cat Scripts/ReleaseCertificate.txt 2>/dev/null)
RELEASE_ZIP = Sketto-$(shell plutil -extract CFBundleShortVersionString raw Resources/Info.plist)-arm64.zip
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

.PHONY: all app dmg release-dmg preview-identity run test test-window preview check try-app try-update try-update-now try-setup try-setup-now
all: app

app: $(APP_ICON)
	swift build $(SWIFT_BUILD_FLAGS) --product Sketto
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp "$$(swift build $(SWIFT_BUILD_FLAGS) --show-bin-path)/Sketto" $(APP)/Contents/MacOS/Sketto
	strip -S $(APP)/Contents/MacOS/Sketto # Debug information names folders on the build Mac.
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
ifneq ($(PREVIEW_VERSION),)
	plutil -replace CFBundleShortVersionString -string "$(PREVIEW_VERSION)" $(PREVIEW_APP)/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(PREVIEW_VERSION)" $(PREVIEW_APP)/Contents/Info.plist
endif
ifneq ($(PREVIEW_UPDATE),)
	plutil -replace SkettoPreviewUpdate -string "$(abspath $(PREVIEW_UPDATE))" $(PREVIEW_APP)/Contents/Info.plist
endif
	codesign --force --sign "$(PREVIEW_IDENTITY)" $(PREVIEW_APP)
	codesign --verify --strict $(PREVIEW_APP)
ifneq ($(PREVIEW_OPEN),0)
	open -n $(PREVIEW_APP) $(if $(PREVIEW_ARGS),--args $(PREVIEW_ARGS))
endif

# Open the resident preview with a newer local build waiting, to try a real in-app update.
# Two runs at once would build over each other and open two copies.
try-update:
	@mkdir -p build
	@lockf -k -s -t 0 build/try.lock $(MAKE) try-update-now || { code=$$?; [ $$code != 75 ] || echo "Another try-update or try-setup is still running."; exit $$code; }

try-update-now:
	@test "$(PREVIEW_IDENTITY)" != - || { echo "Create the preview certificate first: make preview-identity"; exit 1; }
	@! pgrep -f "$(abspath build/SkettoPreview.app)/Contents/MacOS/" >/dev/null || { echo "Quit Sketto Preview first, so only one copy is open."; exit 1; }
	mkdir -p build/next
	$(MAKE) try-app PREVIEW_PIN_SHORTCUTS=1 PREVIEW_OPEN=0 PREVIEW_VERSION=99 PREVIEW_APP=build/next/SkettoPreview.app
	ditto -c -k --norsrc --noextattr --keepParent build/next/SkettoPreview.app build/next/99.zip
	$(MAKE) try-app PREVIEW_PIN_SHORTCUTS=1 PREVIEW_UPDATE=build/next/99.zip

# Try setup as a new person would see it. This removes the resident preview's own
# screen recording permission and setup progress, and touches no other app.
try-setup:
	@mkdir -p build
	@lockf -k -s -t 0 build/try.lock $(MAKE) try-setup-now || { code=$$?; [ $$code != 75 ] || echo "Another try-update or try-setup is still running."; exit $$code; }

try-setup-now:
	@! pgrep -f "$(abspath build/SkettoPreview.app)/Contents/MacOS/" >/dev/null || { echo "Quit Sketto Preview first, so only one copy is open."; exit 1; }
	tccutil reset ScreenCapture io.github.hiroki23.Sketto.preview
	@for key in setupOpen setupAwaitingRestart setupDismissed setupReturning hadScreenAccess checkForUpdates availableUpdate seenUpdate lastUpdateCheck; do defaults delete io.github.hiroki23.Sketto.preview $$key 2>/dev/null || true; done
	$(MAKE) try-update-now

dmg: app
	sh Scripts/BuildDMG.sh

# Published builds must all satisfy the same requirement, or updates lose permissions.
release-dmg:
	@test -n "$(RELEASE_IDENTITY)" || { echo "Create the release certificate first: sh Scripts/SigningIdentity.sh release <backup.p12>"; exit 1; }
	$(MAKE) app IDENTITY=$(RELEASE_IDENTITY)
	codesign --verify --strict -R='identifier "io.github.hiroki23.Sketto" and certificate leaf = H"$(RELEASE_IDENTITY)"' $(APP)
	sh Scripts/BuildDMG.sh
	ditto -c -k --norsrc --noextattr --keepParent $(APP) build/$(RELEASE_ZIP)
	cd build && shasum -a 256 Sketto.dmg $(RELEASE_ZIP) > SHA256SUMS

preview-identity:
	sh Scripts/SigningIdentity.sh preview

build/AppIcon.icns build/PreviewIcon.icns: build/%.icns: Scripts/Icon.swift
	mkdir -p .claude/tmp/$*.iconset build
	swift Scripts/Icon.swift .claude/tmp/$*.iconset $(if $(filter PreviewIcon,$*),--preview)
	iconutil -c icns .claude/tmp/$*.iconset -o $@

test:
	swift test

test-window:
	SKETTO_TEST_WINDOW=1 swift test --no-parallel --filter captureOwnWindow

preview:
	SKETTO_PREVIEW_LANGUAGE=$(PREVIEW_LANGUAGE) SKETTO_EXPORT_PREVIEW=1 swift test --filter 'buildTutorial|buildStory'

check: test app

run: app
	open $(APP)
