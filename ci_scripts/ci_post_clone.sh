#!/bin/sh
set -e

echo "=== Lens CI: Post Clone ==="
echo "Xcode: $(xcodebuild -version | head -1)"
echo "Swift: $(swift --version | head -1)"

echo "Resolving ProxyEngine SPM dependencies..."
cd "$CI_PRIMARY_REPOSITORY_PATH/ProxyEngine"
swift package resolve

echo "=== Post Clone Complete ==="
