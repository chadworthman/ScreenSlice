#!/bin/bash
set -euo pipefail

APP_NAME="ScreenSlice"
BUILD_DIR=".build/release"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"

echo "Building $APP_NAME..."
swift build -c release

echo "Creating app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Copy binary
cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Copy Info.plist, stamped with VERSION (default: highest vX.Y.Z git tag, minus the "v")
cp "ScreenSlice/Sources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
VERSION="${VERSION:-$(git tag --list "v*" --sort=-v:refname 2>/dev/null | head -1 | sed "s/^v//")}"
if [ -n "$VERSION" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" \
                          -c "Set :CFBundleVersion $VERSION" "$APP_BUNDLE/Contents/Info.plist"
  echo "Version: $VERSION"
fi

# Create PkgInfo
echo -n "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

# Codesign the bundle (proper ad-hoc, not linker-signed)
echo "Codesigning..."
codesign --force --sign - --deep --entitlements /dev/stdin "$APP_BUNDLE" <<ENTITLEMENTS
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
ENTITLEMENTS

echo "App bundle created at: $APP_BUNDLE"
echo "To install: cp -r \"$APP_BUNDLE\" /Applications/"
