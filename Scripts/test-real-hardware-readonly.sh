#!/bin/zsh

set -euo pipefail

project_root="${0:A:h:h}"
derived_data="${EIRLO_REAL_TEST_DERIVED_DATA_PATH:-${project_root}/.derived-real-tests}"

xcodebuild -quiet \
  -project "${project_root}/Eirlo.xcodeproj" \
  -scheme EirloRealHardware \
  -destination 'platform=macOS' \
  -derivedDataPath "${derived_data}" \
  -only-testing:EirloTests/RealHardwareIntegrationTests \
  test
