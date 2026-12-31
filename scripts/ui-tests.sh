#!/usr/bin/env bash
# macOS: needs an unlocked screen and automation mode (automationmodetool enable-automationmode-without-authentication).
# macOS: kills an unsigned test runner, so everything is signed ad hoc.
# macOS: with Korean 2-Set selected, typing "m" minimizes the window, so switch to ABC first.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${LENS_UI_TESTS_DERIVED_DATA:-build/ui-tests}"
selectors=("$@")
if [ ${#selectors[@]} -eq 0 ]; then
  selectors=(-only-testing:LensUITests)
fi
xcodebuild test \
  -workspace Lens.xcworkspace \
  -scheme Lens-Development \
  -destination 'platform=macOS' \
  -derivedDataPath "$derived" \
  -skipMacroValidation -skipPackagePluginValidation \
  -parallel-testing-enabled NO \
  LENS_APP_BUNDLE_ID=com.whitehyun.Lens.IntroQA \
  ENABLE_APP_SANDBOX=NO \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  CODE_SIGN_ENTITLEMENTS="$PWD/LensUITests/LensUITestHost.entitlements" \
  "${selectors[@]}"
