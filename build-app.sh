#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
set -e

echo "Building ntfy-macos app bundle..."

# Build the executable. UNIVERSAL=1 builds for both Apple Silicon and Intel,
# as the release archive installed by Homebrew must run on either.
SWIFT_BUILD_ARGS=(-c release)
if [ -n "$UNIVERSAL" ]; then
    SWIFT_BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi
swift build "${SWIFT_BUILD_ARGS[@]}"
BIN_DIR="$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)"

# Create app bundle structure
APP_NAME="ntfy-macos"
APP_BUNDLE="$APP_NAME.app"
BUILD_DIR=".build/release"

rm -rf "$BUILD_DIR/$APP_BUNDLE"
mkdir -p "$BUILD_DIR/$APP_BUNDLE/Contents/MacOS"
mkdir -p "$BUILD_DIR/$APP_BUNDLE/Contents/Resources"

# Copy executable
cp "$BIN_DIR/$APP_NAME" "$BUILD_DIR/$APP_BUNDLE/Contents/MacOS/"

# Copy Info.plist
cp "Resources/Info.plist" "$BUILD_DIR/$APP_BUNDLE/Contents/"

# Copy icon
cp "Resources/ntfy-macos.icns" "$BUILD_DIR/$APP_BUNDLE/Contents/Resources/"

# UserNotifications only loads custom sounds from the app bundle or its container.
# They are copied from this Mac. Release archives must not redistribute Apple's sounds:
# they are built with WITHOUT_SOUNDS=1, and the Homebrew formula copies them on install.
if [ -z "$WITHOUT_SOUNDS" ]; then
    ./scripts/copy-notification-sounds.sh "$BUILD_DIR/$APP_BUNDLE/Contents/Resources"
fi

# Licenses of the app and of the library linked into it. They go inside the bundle:
# the Homebrew formula relies on the archive holding nothing but the .app
cp LICENSE "$BUILD_DIR/$APP_BUNDLE/Contents/Resources/LICENSE"
cp .build/checkouts/Yams/LICENSE "$BUILD_DIR/$APP_BUNDLE/Contents/Resources/LICENSE-Yams"

# Ad-hoc sign the app bundle (required for notifications to work)
echo "Signing app bundle..."
codesign --force --deep --sign - "$BUILD_DIR/$APP_BUNDLE"

echo "✅ App bundle created at: $BUILD_DIR/$APP_BUNDLE"
echo ""
echo "To install:"
echo "  sudo cp -r $BUILD_DIR/$APP_BUNDLE /Applications/"
echo ""
echo "To run:"
echo "  $BUILD_DIR/$APP_BUNDLE/Contents/MacOS/$APP_NAME serve"
