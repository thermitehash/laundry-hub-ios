# Laundry Hub for iOS
SIM ?= iPhone 17
DEST = platform=iOS Simulator,name=$(SIM)
PROJECT = LaundryHub.xcodeproj
SCHEME = LaundryHub
DD = build/DerivedData

.PHONY: test package-test ui-test build screenshots project icon clean archive testflight check-release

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

## TestFlight. Needs Config/Local.xcconfig (DEVELOPMENT_TEAM) and Xcode signed in to the Apple account.
## The build number is a UTC timestamp, so every upload is unique without a commit.
# Evaluated once (:=), so archive and export agree even across a minute boundary.
ifndef BUILD_NUMBER
BUILD_NUMBER := $(shell date -u +%Y%m%d%H%M)
endif
ARCHIVE = build/LaundryHub-$(BUILD_NUMBER).xcarchive

check-release:
	@test -f Config/Local.xcconfig || { echo "Copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM"; exit 1; }
	@grep -Eq '^DEVELOPMENT_TEAM *= *[A-Z0-9]{10}' Config/Local.xcconfig || { echo "Set DEVELOPMENT_TEAM in Config/Local.xcconfig"; exit 1; }

## make archive: signed Release archive in build/
archive: check-release
	xcodebuild archive -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
	  -destination 'generic/platform=iOS' -archivePath $(ARCHIVE) -derivedDataPath build/Release \
	  -allowProvisioningUpdates CURRENT_PROJECT_VERSION=$(BUILD_NUMBER)

## make testflight: archive, then upload to App Store Connect
testflight: archive
	xcodebuild -exportArchive -archivePath $(ARCHIVE) -exportOptionsPlist Config/ExportOptions.plist \
	  -exportPath build/export -allowProvisioningUpdates
	@echo "Uploaded build $(BUILD_NUMBER). It appears in App Store Connect → TestFlight after processing (5–30 min)."

project:
	python3 scripts/gen_xcodeproj.py

icon:
	swift scripts/make_icon.swift App/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf build Packages/LaundryKit/.build

empty :=
space := $(empty) $(empty)
