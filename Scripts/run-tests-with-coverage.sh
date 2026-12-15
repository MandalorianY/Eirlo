#!/bin/zsh

set -euo pipefail

project_root="${0:A:h:h}"
derived_data="${EIRLO_DERIVED_DATA_PATH:-${project_root}/.derived-coverage}"
result_directory="${EIRLO_RESULT_DIRECTORY:-${project_root}/.test-results}"
result_bundle="${result_directory}/Eirlo-$(date +%Y%m%d-%H%M%S)-$$.xcresult"

mkdir -p "${result_directory}"

xcodebuild -quiet \
  -project "${project_root}/Eirlo.xcodeproj" \
  -scheme Eirlo \
  -destination 'platform=macOS' \
  -derivedDataPath "${derived_data}" \
  -resultBundlePath "${result_bundle}" \
  -enableCodeCoverage YES \
  "$@" \
  test

xcrun swift \
  "${project_root}/Scripts/check_coverage.swift" \
  "${result_bundle}" \
  "${project_root}/Scripts/coverage-policy.json"

echo "Coverage result: ${result_bundle}"
