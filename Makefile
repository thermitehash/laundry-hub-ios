# Laundry Hub for iOS
SIM ?= iPhone 17
DEST = platform=iOS Simulator,name=$(SIM)
PROJECT = LaundryHub.xcodeproj
SCHEME = LaundryHub
DD = build/DerivedData

.PHONY: test package-test ui-test build screenshots side-by-side project icon clean archive testflight check-release bump tokens check-tokens

## make test: unit + integration tests (package, on the simulator) and the app build
test: package-test build

## Fast loop: package tests on the Mac
package-test-mac:
	cd Packages/LaundryKit && swift test

package-test:
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) -destination '$(DEST)' -derivedDataPath $(DD) \
	  -skip-testing:LaundryHubUITests -resultBundlePath build/unit.xcresult -quiet

build:
	xcodebuild build -project $(PROJECT) -scheme $(SCHEME) -destination '$(DEST)' -derivedDataPath $(DD) -quiet

ui-test:
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) -destination '$(DEST)' -derivedDataPath $(DD) \
	  -only-testing:LaundryHubUITests -resultBundlePath build/ui-$(subst $(space),-,$(SIM)).xcresult

## make screenshots: UI tests on iPhone 17 and iPhone 18 Pro, attachments exported to docs/screenshots/
screenshots:
	rm -rf build/ui-*.xcresult
	$(MAKE) ui-test SIM="iPhone 17"
	$(MAKE) ui-test SIM="iPhone 18 Pro"
	scripts/export_screenshots.sh build docs/screenshots

## make side-by-side: the app at 390×844 pt (iPhone 17e) next to the panel's mobile screenshots
side-by-side:
	rm -rf build/ui-iPhone-17e.xcresult
	$(MAKE) ui-test SIM="iPhone 17e"
	scripts/export_screenshots.sh build docs/screenshots
	swift scripts/side_by_side.swift docs/screenshots/panel-mobile docs/screenshots iPhone-17e docs/screenshots/side-by-side

## TestFlight. Needs Config/Local.xcconfig (DEVELOPMENT_TEAM) and Xcode signed in to the Apple account.
## The build number is CURRENT_PROJECT_VERSION in Config/Base.xcconfig: `make bump` before each upload.
BUILD_NUMBER := $(shell sed -n 's/^CURRENT_PROJECT_VERSION *= *//p' Config/Base.xcconfig)
VERSION := $(shell sed -n 's/^MARKETING_VERSION *= *//p' Config/Base.xcconfig)
ARCHIVE = build/LaundryHub-$(VERSION)-$(BUILD_NUMBER).xcarchive

check-release:
	@test -f Config/Local.xcconfig || { echo "Copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM"; exit 1; }
	@grep -Eq '^DEVELOPMENT_TEAM *= *[A-Z0-9]{10}' Config/Local.xcconfig || { echo "Set DEVELOPMENT_TEAM in Config/Local.xcconfig"; exit 1; }

## make archive: signed Release archive in build/
archive: check-release
	xcodebuild archive -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
	  -destination 'generic/platform=iOS' -archivePath $(ARCHIVE) -derivedDataPath build/Release \
	  -allowProvisioningUpdates

## make testflight: archive, then upload to App Store Connect
testflight: archive
	xcodebuild -exportArchive -archivePath $(ARCHIVE) -exportOptionsPlist $(if $(INTERNAL),Config/ExportOptions-internal.plist,Config/ExportOptions.plist) \
	  -exportPath build/export -allowProvisioningUpdates
	@echo "Uploaded $(VERSION) ($(BUILD_NUMBER)). It appears in App Store Connect → TestFlight after processing (5–30 min)."

## make bump: next build number (commit the change with the release)
bump:
	python3 scripts/bump_build.py


project:
	python3 scripts/gen_xcodeproj.py

## make tokens: regenerate LaundryUI/Tokens.generated.swift from design/tokens.json (the server's spec)
tokens:
	python3 scripts/gen_tokens.py

## make check-tokens: the Swift is current and design/tokens.json matches the server's (tag in design/UPSTREAM)
check-tokens:
	python3 scripts/gen_tokens.py --check --upstream

icon:
	swift scripts/make_icon.swift App/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf build Packages/LaundryKit/.build

empty :=
space := $(empty) $(empty)
