.PHONY: help setup generate check-project check lint build test test-unit test-unit-coverage test-disasters test-real coverage package dmg package-release package-community reinstall check-lines clean clean-generated

PACKAGE_DIR := .derived-package
PACKAGE_APP := $(PACKAGE_DIR)/Build/Products/Release/Eirlo.app
HELPER_PLIST := io.pelagia.eirlo.smcfanhelper.plist
UNIT_RESULT := .test-results/Unit-$(shell date +%Y%m%d-%H%M%S-$$$$).xcresult
# CI reuses dependency downloads across the three isolated build directories.
PACKAGE_FLAGS := -disableAutomaticPackageResolution $(if $(EIRLO_SPM_DIR),-clonedSourcePackagesDirPath "$(EIRLO_SPM_DIR)")

help:
	@printf '%s\n' \
		'make setup           Enable local pre-push checks' \
		'make build           Build the Debug app' \
		'make test-unit       Run simulated XCTest cases without UI automation' \
		'make test-unit-coverage  Run simulated unit tests and enforce file coverage' \
		'make test-disasters  Exercise helper crashes and hangs with fake SMC' \
		'make test            Run the full simulated suite and check coverage' \
		'make test-real       Run the opt-in read-only physical hardware probe' \
		'make check-lines     Check production Swift files stay under 400 lines' \
		'make check           Run local lint, docs, SwiftLint and simulated unit coverage' \
		'make lint            Check GitHub Actions and scripts (actionlint, shellcheck, zsh)' \
		'make check-project   Check that the generated Xcode project matches Git' \
		'make package         Build and verify an ad hoc ARM64 preview ZIP' \
		'make dmg             Create a verified local DMG (no Developer ID, no notarization)' \
		'make reinstall       Rebuild, quit, and replace the installed local preview and helper' \
		'make package-community Stage a self-signed community DMG and ZIP' \
		'make package-release Stage the notarized DMG and ZIP (see docs/development/releasing.md)' \
		'make clean-generated Remove local build and test output'

generate:
	xcodegen generate

check-project: generate
	git diff --exit-code -- Eirlo.xcodeproj
	plutil -lint Dashboard-Info.plist Eirlo/Info.plist FanHelper/*.plist
	xmllint --noout --nonet docs/appcast.xml Eirlo.xcodeproj/xcshareddata/xcschemes/*.xcscheme

setup:
	@test -x .githooks/pre-push
	@set -e; hooks=$$(git config --get core.hooksPath || :); \
	if [ "$$hooks" != .githooks ]; then \
		if git config --get core.hooksPath >/dev/null || [ -n "$$(find "$$(git rev-parse --git-path hooks)" ! -type d ! -name '*.sample' -print 2>/dev/null)" ]; then \
			echo "Existing Git hooks detected; integrate .githooks/pre-push manually." >&2; exit 1; \
		fi; \
		git config --local core.hooksPath .githooks; \
	fi
	@echo "Eirlo pre-push checks enabled."

check: lint
	ruby Scripts/check-docs.rb
	bash Scripts/install-ci-tools.sh .derived-ci-tools
	.derived-ci-tools/swiftlint-bin/swiftlint lint --strict --no-cache
	PATH="$(CURDIR)/.derived-ci-tools/xcodegen/bin:$$PATH" $(MAKE) test-unit-coverage

lint: check-lines
	actionlint
	python3 -m py_compile Scripts/*.py
	python3 -m unittest discover -s Scripts -p 'test_*.py'
	python3 Scripts/check-localizations.py
	@set -e; for script in .githooks/pre-push Scripts/*.sh; do \
		case "$$(head -n 1 "$$script")" in \
			*'/bash') bash -n "$$script"; shellcheck "$$script" ;; \
			*'/zsh') zsh -n "$$script" ;; \
			*) echo "Unknown script interpreter: $$script" >&2; exit 1 ;; \
		esac; \
	done

build: generate
	xcodebuild -project Eirlo.xcodeproj -scheme Eirlo -configuration Debug -derivedDataPath .derived build

test: generate
	./Scripts/run-tests-with-coverage.sh

test-unit: generate
	mkdir -p .test-results
	EIRLO_REAL_HARDWARE_TESTS=0 xcodebuild -quiet -project Eirlo.xcodeproj -scheme Eirlo \
		-destination 'platform=macOS' -derivedDataPath .derived-unit-tests \
		$(PACKAGE_FLAGS) -only-testing:EirloTests -enableCodeCoverage YES \
		-resultBundlePath "$(UNIT_RESULT)" test

test-unit-coverage: test-unit
	python3 Scripts/report-tests.py unit "$(UNIT_RESULT)"
	python3 Scripts/check-localizations.py .derived-unit-tests
	xcrun swift Scripts/check_coverage.swift "$(UNIT_RESULT)" Scripts/coverage-policy.json --unit

test-disasters: generate
	xcodebuild -quiet -project Eirlo.xcodeproj -scheme HelperRecoveryFixture -configuration Debug \
		-derivedDataPath .derived $(PACKAGE_FLAGS) build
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
		$(PACKAGE_FLAGS) ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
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

dmg: package
	./Scripts/package-dmg.sh "$(PACKAGE_APP)" "$(PACKAGE_DIR)"

package-community:
	./Scripts/package-release.sh --community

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
