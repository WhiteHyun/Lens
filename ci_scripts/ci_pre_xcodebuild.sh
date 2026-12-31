#!/bin/sh
set -e

REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"

echo "=== Lens CI: Pre Xcodebuild ==="
echo "Workflow:    $CI_WORKFLOW"
echo "Branch:      $CI_BRANCH"
echo "Commit:      $CI_COMMIT"
echo "Xcode Action: $CI_XCODEBUILD_ACTION"
echo "Repo root:   $REPO_ROOT"
echo "Contents:    $(ls "$REPO_ROOT")"

# Xcode Cloud: runs this before each action.
if [ -d "$REPO_ROOT/ProxyEngine" ]; then
    echo "Running ProxyEngine unit tests..."
    cd "$REPO_ROOT/ProxyEngine"
    swift test
    echo "ProxyEngine tests passed."
else
    echo "ProxyEngine directory not found at $REPO_ROOT/ProxyEngine — skipping tests."
fi

echo "=== Pre Xcodebuild Complete ==="
