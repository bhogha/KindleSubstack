#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="KindleSubstack"
APP_DISPLAY_NAME="Newsletters to Kindle"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_DISPLAY_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "Building ${APP_DISPLAY_NAME} (release)..."
mkdir -p /tmp/clang-module-cache /tmp/swiftpm-cache
CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
  swift build --package-path "${ROOT_DIR}" -c release --disable-sandbox --cache-path /tmp/swiftpm-cache

BIN_PATH="$(CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build --package-path "${ROOT_DIR}" -c release --disable-sandbox --cache-path /tmp/swiftpm-cache --show-bin-path)/${APP_NAME}"

if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Error: Built binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
printf "APPL????" > "${CONTENTS_DIR}/PkgInfo"

# Load optional local OAuth defaults from .env.local (gitignored)
if [[ -f "${ROOT_DIR}/.env.local" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "${ROOT_DIR}/.env.local"
  set +a
fi

if [[ -n "${GOOGLE_OAUTH_CLIENT_ID:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :GoogleOAuthClientID ${GOOGLE_OAUTH_CLIENT_ID}" "${CONTENTS_DIR}/Info.plist"
  echo "Injected GOOGLE_OAUTH_CLIENT_ID into Info.plist."
fi

if [[ -n "${GOOGLE_OAUTH_CLIENT_SECRET:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :GoogleOAuthClientSecret ${GOOGLE_OAUTH_CLIENT_SECRET}" "${CONTENTS_DIR}/Info.plist"
  echo "Injected GOOGLE_OAUTH_CLIENT_SECRET into Info.plist."
fi

# Generate AppIcon.icns using AppKit + iconutil
ICONSET_DIR="/tmp/${APP_NAME}.iconset"
rm -rf "${ICONSET_DIR}"
mkdir -p "${ICONSET_DIR}"
CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift - "${ICONSET_DIR}" <<'SWIFT'
import AppKit
import Foundation

let iconsetPath = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let radius = size * 0.20

    // Warm paper-to-charcoal e-ink card
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
    NSColor(red: 0.12, green: 0.13, blue: 0.15, alpha: 1).setFill()
    bgPath.fill()

    // Substack orange bookmark ribbon
    let ribbonW = size * 0.14
    let ribbonH = size * 0.34
    let ribbonX = cardRect.maxX - size * 0.22
    let ribbonY = cardRect.maxY - ribbonH
    let ribbon = NSBezierPath(rect: NSRect(x: ribbonX, y: ribbonY, width: ribbonW, height: ribbonH))
    NSColor(red: 1.0, green: 0.40, blue: 0.12, alpha: 1).setFill()
    ribbon.fill()

    // Serif "K" monogram
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let font = NSFont(name: "Georgia-Bold", size: size * 0.46) ?? NSFont.boldSystemFont(ofSize: size * 0.46)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1),
        .paragraphStyle: para
    ]
    let str = NSAttributedString(string: "K", attributes: attrs)
    str.draw(in: NSRect(x: 0, y: size * 0.22, width: size, height: size * 0.56))

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename))
    }
}
SWIFT

if command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns" || true
fi
rm -rf "${ICONSET_DIR}"

# Sign the .app bundle
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "${SIGN_IDENTITY}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/{print $2; exit}' || true)"
fi

if [[ -n "${SIGN_IDENTITY}" ]]; then
  echo "Signing with identity: ${SIGN_IDENTITY}"
  codesign --force --deep --options runtime \
    --entitlements "${ROOT_DIR}/Resources/KindleSubstack.entitlements" \
    --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
else
  echo "No Apple Developer signing identity found in current keychain; applying ad-hoc signature (-)."
  echo "To sign with your Apple Developer certificate, run:"
  echo "  CODESIGN_IDENTITY=\"Developer ID Application: Your Name (TEAMID)\" ./scripts/build-app.sh"
  codesign --force --deep --sign - "${APP_BUNDLE}"
fi

echo "Done! App bundle created at:"
echo "  ${APP_BUNDLE}"
