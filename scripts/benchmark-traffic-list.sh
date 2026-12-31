#!/bin/zsh

set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
result_path="${TMPDIR:-/tmp}/lens-traffic-list-benchmark-$(date +%s).xcresult"

cd "$project_root"

LENS_LIST_BENCHMARK=1 swift test \
  --package-path ProxyEngine \
  -c release \
  --filter TrafficMirrorBenchmarkTests 2>&1 |
  rg "^TRAFFIC_LIST_BENCHMARK"

TEST_RUNNER_LENS_LIST_BENCHMARK=1 xcodebuild -quiet test \
  -workspace Lens.xcworkspace \
  -scheme TrafficFeature \
  -configuration Release \
  -destination "platform=macOS,arch=arm64" \
  -parallel-testing-enabled NO \
  -only-testing:TrafficFeatureTests/TrafficListProjectionTests \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  ENABLE_TESTABILITY=YES \
  -resultBundlePath "$result_path"

log_id="$(
  xcrun xcresulttool get object \
    --legacy \
    --path "$result_path" \
    --format json |
    jq -r ".actions._values[0].actionResult.logRef.id._value"
)"

xcrun xcresulttool get object \
  --legacy \
  --path "$result_path" \
  --id "$log_id" \
  --format json |
  jq -r ".. | objects | ._value? // empty" |
  rg "^TRAFFIC_LIST_BENCHMARK" |
  sort -u

echo "Result bundle: $result_path"
