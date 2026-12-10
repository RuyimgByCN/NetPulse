#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "[1/5] Generating AppIcon.icns..."
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
ICON_PATH="$WORK_DIR/AppIcon.icns"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICON_PATH"

echo "[2/5] Building Universal NetPulseLite release binary (arm64 + x86_64)..."
swift build -c release --product NetPulseLite --arch arm64 --arch x86_64

UNIVERSAL_BIN="$(swift build -c release --product NetPulseLite --arch arm64 --arch x86_64 --show-bin-path)/NetPulseLite"
if [[ ! -x "$UNIVERSAL_BIN" ]]; then
    echo "Error: built binary not found at $UNIVERSAL_BIN" >&2
    exit 1
fi

ARM64_BIN="$WORK_DIR/NetPulseLite-arm64"
X86_64_BIN="$WORK_DIR/NetPulseLite-x86_64"

echo "[3/5] Extracting arm64 and x86_64 slices..."
lipo "$UNIVERSAL_BIN" -thin arm64 -output "$ARM64_BIN"
lipo "$UNIVERSAL_BIN" -thin x86_64 -output "$X86_64_BIN"

DIST_DIR="$ROOT_DIR/dist"
mkdir -p "$DIST_DIR"
rm -rf \
    "$DIST_DIR/NetPulse Lite.app" \
    "$DIST_DIR/NetPulseLite.app" \
    "$DIST_DIR/NetPulseLite-universal.dmg" \
    "$DIST_DIR/NetPulseLite-arm64.dmg" \
    "$DIST_DIR/NetPulseLite-x86_64.dmg"

package_dmg() {
    local bin_path="$1"
    local output_dmg="$2"
    local stage_dir
    stage_dir="$(mktemp -d "$WORK_DIR/stage.XXXXXX")"

    local app_dir="$stage_dir/NetPulse Lite.app"
    local contents_dir="$app_dir/Contents"
    local macos_dir="$contents_dir/MacOS"
    local res_dir="$contents_dir/Resources"

    mkdir -p "$macos_dir" "$res_dir"
    cp "$bin_path" "$macos_dir/NetPulseLite"
    chmod +x "$macos_dir/NetPulseLite"
    cp "$ICON_PATH" "$res_dir/AppIcon.icns"

    cat > "$contents_dir/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh_CN</string>
        <string>en</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>NetPulseLite</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.netpulse.lite</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NetPulse Lite</string>
    <key>CFBundleDisplayName</key>
    <string>NetPulse Lite</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

    codesign --force --deep --sign - "$app_dir"
    ln -s /Applications "$stage_dir/Applications"
    cp "$ICON_PATH" "$stage_dir/.VolumeIcon.icns"
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a C "$stage_dir" || true
    fi
    hdiutil create -volname "NetPulse Lite" -srcfolder "$stage_dir" -ov -format UDZO "$output_dmg" >/dev/null
}

echo "[4/5] Packaging Universal, arm64, and x86_64 Lite DMGs..."
package_dmg "$UNIVERSAL_BIN" "$DIST_DIR/NetPulseLite-universal.dmg"
package_dmg "$ARM64_BIN" "$DIST_DIR/NetPulseLite-arm64.dmg"
package_dmg "$X86_64_BIN" "$DIST_DIR/NetPulseLite-x86_64.dmg"

echo "[5/5] Done:"
ls -lh "$DIST_DIR"/NetPulseLite-*.dmg
