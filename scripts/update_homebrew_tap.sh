#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
    VERSION="$(grep '^VERSION=' "$ROOT_DIR/scripts/build_app.sh" | head -n 1 | cut -d'"' -f2)"
fi
VERSION="${VERSION#v}"

FULL_ARM_DMG="$DIST_DIR/NetPulse-v${VERSION}-arm64.dmg"
FULL_X64_DMG="$DIST_DIR/NetPulse-v${VERSION}-x86_64.dmg"
LITE_ARM_DMG="$DIST_DIR/NetPulseLite-v${VERSION}-arm64.dmg"
LITE_X64_DMG="$DIST_DIR/NetPulseLite-v${VERSION}-x86_64.dmg"

for f in "$FULL_ARM_DMG" "$FULL_X64_DMG" "$LITE_ARM_DMG" "$LITE_X64_DMG"; do
    if [[ ! -f "$f" ]]; then
        echo "Missing DMG: $f" >&2
        exit 1
    fi
done

FULL_ARM_SHA="$(shasum -a 256 "$FULL_ARM_DMG" | awk '{print $1}')"
FULL_X64_SHA="$(shasum -a 256 "$FULL_X64_DMG" | awk '{print $1}')"
LITE_ARM_SHA="$(shasum -a 256 "$LITE_ARM_DMG" | awk '{print $1}')"
LITE_X64_SHA="$(shasum -a 256 "$LITE_X64_DMG" | awk '{print $1}')"

TMP_TAP="$(mktemp -d)"
trap 'rm -rf "$TMP_TAP"' EXIT
git clone --depth 1 git@github.com:RuyimgByCN/homebrew-tap.git "$TMP_TAP"
mkdir -p "$TMP_TAP/Casks"

cat > "$TMP_TAP/Casks/netpulse.rb" <<EOF
cask "netpulse" do
  arch arm: "arm64", intel: "x86_64"

  version "${VERSION}"
  sha256 arm:   "${FULL_ARM_SHA}",
         intel: "${FULL_X64_SHA}"

  url "https://github.com/RuyimgByCN/NetPulse/releases/download/v#{version}/NetPulse-v#{version}-#{arch}.dmg"
  name "NetPulse"
  desc "Ultra-lightweight native macOS menu bar network speed & traffic monitor"
  homepage "https://github.com/RuyimgByCN/NetPulse"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :ventura"

  app "NetPulse.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-cr", "#{appdir}/NetPulse.app"]
  end

  zap trash: [
    "~/Library/Application Support/NetPulse",
    "~/Library/Preferences/com.netpulse.monitor.plist",
  ]
end
EOF

cat > "$TMP_TAP/Casks/netpulse-lite.rb" <<EOF
cask "netpulse-lite" do
  arch arm: "arm64", intel: "x86_64"

  version "${VERSION}"
  sha256 arm:   "${LITE_ARM_SHA}",
         intel: "${LITE_X64_SHA}"

  url "https://github.com/RuyimgByCN/NetPulse/releases/download/v#{version}/NetPulseLite-v#{version}-#{arch}.dmg"
  name "NetPulse Lite"
  desc "Minimal native macOS menu bar network speed monitor"
  homepage "https://github.com/RuyimgByCN/NetPulse"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :ventura"

  app "NetPulse Lite.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-cr", "#{appdir}/NetPulse Lite.app"]
  end

  zap trash: [
    "~/Library/Preferences/com.netpulse.lite.plist",
  ]
end
EOF

ruby -c "$TMP_TAP/Casks/netpulse.rb"
ruby -c "$TMP_TAP/Casks/netpulse-lite.rb"

if git -C "$TMP_TAP" diff --quiet; then
    echo "homebrew-tap is already up to date for v${VERSION}"
    exit 0
fi

git -C "$TMP_TAP" add Casks/netpulse.rb Casks/netpulse-lite.rb
git -C "$TMP_TAP" commit -m "chore: update casks to v${VERSION}"
git -C "$TMP_TAP" push origin main
echo "Updated RuyimgByCN/homebrew-tap to v${VERSION}"
