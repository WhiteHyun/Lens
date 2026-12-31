#!/bin/bash
set -e

LABEL="com.whitehyun.Lens.HelperTool"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData"

APP_PATH="${LENS_APP_PATH:-}"
if [ -z "$APP_PATH" ]; then
    NEWEST_MTIME=0
    SKIPPED_NO_HELPER=""
    for BUILD_DIR in "$DERIVED_DATA"/*/; do
        BUILD_DIR=${BUILD_DIR%/}
        INFO_PLIST="$BUILD_DIR/info.plist"
        [ -f "$INFO_PLIST" ] || continue

        WORKSPACE=$(/usr/libexec/PlistBuddy -c "Print :WorkspacePath" "$INFO_PLIST" 2>/dev/null) || continue
        case "$WORKSPACE" in
            "$REPO_ROOT/Lens.xcworkspace" | "$REPO_ROOT/Lens.xcodeproj") ;;
            *) continue ;;
        esac

        CANDIDATE="$BUILD_DIR/Build/Products/Debug/Lens.app"
        [ -d "$CANDIDATE" ] || continue

        if [ ! -f "$CANDIDATE/Contents/Library/HelperTools/LensHelper" ]; then
            SKIPPED_NO_HELPER="$SKIPPED_NO_HELPER  $CANDIDATE"$'\n'
            continue
        fi

        MTIME=$(stat -f %m "$CANDIDATE/Contents/Library/HelperTools/LensHelper")
        if [ "$MTIME" -gt "$NEWEST_MTIME" ]; then
            NEWEST_MTIME=$MTIME
            APP_PATH=$CANDIDATE
        fi
    done
fi

if [ -z "$APP_PATH" ]; then
    echo "Error: no Debug Lens.app with a built helper found for $REPO_ROOT" >&2
    if [ -n "$SKIPPED_NO_HELPER" ]; then
        echo "Builds found without Contents/Library/HelperTools/LensHelper:" >&2
        printf '%s' "$SKIPPED_NO_HELPER" >&2
        echo "Build the LensHelper target (it is a dependency of the Lens app target)." >&2
    else
        echo "Build the Lens scheme in Xcode first." >&2
    fi
    echo "Set LENS_APP_PATH=/path/to/Lens.app to override the search." >&2
    exit 1
fi

HELPER="$APP_PATH/Contents/Library/HelperTools/LensHelper"

if [ ! -f "$HELPER" ]; then
    echo "Error: Helper not found at $HELPER" >&2
    echo "Ensure the LensHelper target is built." >&2
    exit 1
fi

# macOS: BTM restores the SMAppService record after a bootout, and a helper loaded over it dies on the next registration.
if [ -z "$LENS_HELPER_FORCE" ] &&
    launchctl print "system/$LABEL" 2>/dev/null | grep -q "com.apple.xpc.ServiceManagement"; then
    cat >&2 <<EOF
Error: $LABEL is already registered through SMAppService.

A Developer ID build (e.g. /Applications/Lens.app) registered the daemon, and
that record resolves the helper relative to whichever com.whitehyun.Lens bundle
macOS picks — which may be this Debug build, whose Apple Development signature
the record's code requirement rejects. launchd then fails every spawn with
EX_CONFIG and XPC calls time out.

Remove the registration before loading a manual helper:
  1. Quit every copy of Lens.
  2. System Settings > General > Login Items & Extensions > Allow in the
     Background, and remove the Lens entry.
     (Or launch /Applications/Lens.app and uninstall the helper from Settings.)
  3. sudo launchctl bootout system/$LABEL
  4. launchctl print system/$LABEL   # must report "Could not find service"

Then run this script again. Set LENS_HELPER_FORCE=1 to bypass this check.
EOF
    exit 1
fi

echo "Using: $APP_PATH"

sudo launchctl bootout "system/$LABEL" 2>/dev/null || true

# macOS: ASP blocks Apple Development signing here, so the copy is signed ad hoc.
sudo mkdir -p /Library/PrivilegedHelperTools
sudo cp "$HELPER" /Library/PrivilegedHelperTools/LensHelper
sudo codesign --force --sign - /Library/PrivilegedHelperTools/LensHelper

# launchd: BundleProgram is for SMAppService only.
sudo tee "/Library/LaunchDaemons/$LABEL.plist" > /dev/null << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>com.whitehyun.Lens.HelperTool</string>
	<key>Program</key>
	<string>/Library/PrivilegedHelperTools/LensHelper</string>
	<key>MachServices</key>
	<dict>
		<key>com.whitehyun.Lens.HelperTool</key>
		<true/>
	</dict>
	<key>AssociatedBundleIdentifiers</key>
	<array>
		<string>com.whitehyun.Lens</string>
	</array>
</dict>
</plist>
EOF

# macOS: AMFI blocks the on-demand launch of ad hoc signed binaries, so it is started here.
sudo launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist"
sudo launchctl kickstart -kp "system/$LABEL"

echo "Helper daemon loaded successfully!"
sudo launchctl print "system/$LABEL" | head -5
