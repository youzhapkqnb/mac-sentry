#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="Mac Sentry.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cache="${SWIFT_MODULECACHE_PATH:-${TMPDIR:-/tmp}/mac-sentry-build-cache}"
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" -module-cache-path "$cache" Sources/*.swift -o "$app/MacOS/MacSentry"
cp Resources/Info.plist "$app/Info.plist"
cp Resources/AppIcon.icns Resources/viewer.html "$app/Resources/"
codesign --force --sign - --identifier local.macsentry.monitor "Mac Sentry.app"
codesign --verify --strict "Mac Sentry.app"
