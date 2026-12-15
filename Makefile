.PHONY: help generate check-project build test test-unit test-disasters test-real coverage package package-release reinstall check-lines clean clean-generated

PACKAGE_DIR := .derived-package
PACKAGE_APP := $(PACKAGE_DIR)/Build/Products/Release/Eirlo.app
HELPER_PLIST := io.pelagia.eirlo.smcfanhelper.plist

help:
	@printf '%s\n' \
		'make build           Build the Debug app' \
		'make test-unit       Run simulated XCTest cases without UI automation' \
		'make test-disasters  Exercise helper crashes and hangs with fake SMC' \
		'make test            Run the full simulated suite and check coverage' \
		'make test-real       Run the opt-in read-only physical hardware probe' \
		'make check-lines     Check production Swift files stay under 400 lines' \
		'make check-project   Check that the generated Xcode project matches Git' \
		'make package         Build and verify an ad hoc ARM64 preview ZIP' \
		'make reinstall       Rebuild, quit, and replace the installed local preview and helper' \
		'make package-release Stage the signed, notarized release (see RELEASING.md)' \
		'make clean-generated Remove local build and test output'

generate:
	xcodegen generate

check-project: generate
	git diff --exit-code -- Eirlo.xcodeproj

build: generate
	xcodebuild -project Eirlo.xcodeproj -scheme Eirlo -configuration Debug -derivedDataPath .derived build

test: generate
	./Scripts/run-tests-with-coverage.sh

test-unit: generate
	mkdir -p .test-results
	EIRLO_REAL_HARDWARE_TESTS=0 xcodebuild -quiet -project Eirlo.xcodeproj -scheme Eirlo \
		-destination 'platform=macOS' -derivedDataPath .derived-unit-tests \
		-disableAutomaticPackageResolution -only-testing:EirloTests \
		-resultBundlePath ".test-results/Unit-$$(date +%Y%m%d-%H%M%S)-$$$$.xcresult" test

test-disasters: generate
	xcodebuild -quiet -project Eirlo.xcodeproj -scheme HelperRecoveryFixture -configuration Debug \
		-derivedDataPath .derived -disableAutomaticPackageResolution build
	python3 Scripts/test-helper-disasters.py

test-real: generate
	./Scripts/test-real-hardware-readonly.sh

coverage:
	@test -n "$(RESULT)" || (echo "Usage: make coverage RESULT=path/to/result.xcresult" && exit 1)
	xcrun swift Scripts/check_coverage.swift "$(RESULT)" Scripts/coverage-policy.json

# Library validation rejects Sparkle in the ad hoc preview.
package: generate
	xcodebuild -quiet -project Eirlo.xcodeproj -scheme Eirlo -configuration Release \
		-destination 'generic/platform=macOS' -derivedDataPath "$(PACKAGE_DIR)" \
		-disableAutomaticPackageResolution ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
		CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- EIRLO_APP_HARDENED_RUNTIME=NO build
	codesign --verify --deep --strict "$(PACKAGE_APP)"
	test "$$(lipo -archs "$(PACKAGE_APP)/Contents/MacOS/Eirlo")" = arm64
	test "$$(lipo -archs "$(PACKAGE_APP)/Contents/MacOS/EirloFanHelper")" = arm64
	test "$$(lipo -archs "$(PACKAGE_APP)/Contents/MacOS/EirloWatchdog")" = arm64
	plutil -lint "$(PACKAGE_APP)/Contents/Library/LaunchDaemons/$(HELPER_PLIST)"
	test -f "$(PACKAGE_APP)/Contents/Resources/AppIcon.icns"
	test -f "$(PACKAGE_APP)/Contents/Resources/LICENSE"
	test -f "$(PACKAGE_APP)/Contents/Resources/ThirdPartyNotices.txt"
	./Scripts/package-preview.sh "$(PACKAGE_APP)" "$(PACKAGE_DIR)"

package-release:
	./Scripts/package-release.sh

reinstall:
	./Scripts/reinstall-local.sh

check-lines:
	@find Eirlo FanHelper FanWatchdog SharedSMC Scripts -name '*.swift' -print0 | xargs -0 wc -l | awk '$$2 != "total" && $$1 >= 400 { print; failed=1 } END { exit failed }'

clean:
	xcodebuild -project Eirlo.xcodeproj -scheme Eirlo -derivedDataPath .derived clean

clean-generated:
	./Scripts/clean-generated-artifacts.sh
