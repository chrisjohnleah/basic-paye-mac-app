#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="Basic PAYE Launcher"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
BIN_NAME="BasicPAYELauncher"
VERSION="1.0.0"
BUILD_NUM="1"
BUNDLE_ID="uk.basicpayelauncher.app"

SIGN_IDENTITY=""
MAKE_DMG=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --sign "<identity>"   Sign the .app bundle with Developer ID (hardened runtime)
  --dmg                 Also build dist/Basic-PAYE-Launcher.dmg
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --sign)
            if [[ $# -lt 2 ]]; then
                echo "Error: --sign requires a signing identity argument" >&2
                exit 1
            fi
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --dmg)
            MAKE_DMG=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

BLOOD_BIN="$(command -v blood || true)"
if [[ -z "$BLOOD_BIN" && -x "$HOME/.blood/bin/blood" ]]; then
    BLOOD_BIN="$HOME/.blood/bin/blood"
fi
if [[ -z "$BLOOD_BIN" ]]; then
    echo "Error: blood compiler not found in PATH or ~/.blood/bin/blood" >&2
    exit 1
fi

echo "==> Building native arm64 binary with $BLOOD_BIN..."
mkdir -p "$ROOT_DIR/build" "$DIST_DIR"
(cd "$ROOT_DIR" && "$BLOOD_BIN" build bpt_launcher.main -o "$ROOT_DIR/build/$BIN_NAME")

echo "==> Generating macOS AppIcon.icns..."
ICON_WORK="$(mktemp -d "${TMPDIR:-/tmp}/bpt-icon.XXXXXX")"
trap 'rm -rf "$ICON_WORK"' EXIT

ICONSET_DIR="$ICON_WORK/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

swift - "$ICON_WORK/icon_1024.png" <<'SWIFT'
import AppKit
import CoreGraphics

let outPath = CommandLine.arguments[1]
let size = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

let canvas = CGRect(x: 0, y: 0, width: size, height: size)
cg.clear(canvas)

// Standard macOS icon inset + squircle-like rounded rect
let inset: CGFloat = 86
let cardRect = canvas.insetBy(dx: inset, dy: inset)
let radius: CGFloat = 196
let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Subtle drop shadow
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor(calibratedWhite: 0.0, alpha: 0.28).cgColor)
cg.addPath(cardPath)
cg.setFillColor(NSColor(srgbRed: 0.0, green: 0.44, blue: 0.37, alpha: 1.0).cgColor)
cg.fillPath()
cg.restoreGState()

// Deep HMRC-teal vertical gradient fill
cg.saveGState()
cg.addPath(cardPath)
cg.clip()

let cs = CGColorSpaceCreateDeviceRGB()
let colors = [
    NSColor(srgbRed: 0.00, green: 0.60, blue: 0.50, alpha: 1.0).cgColor,
    NSColor(srgbRed: 0.00, green: 0.43, blue: 0.36, alpha: 1.0).cgColor,
    NSColor(srgbRed: 0.00, green: 0.31, blue: 0.27, alpha: 1.0).cgColor,
] as CFArray
let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0])!
cg.drawLinearGradient(
    grad,
    start: CGPoint(x: 512, y: cardRect.maxY),
    end: CGPoint(x: 512, y: cardRect.minY),
    options: []
)

// Subtle top glass sheen
let sheenRect = CGRect(x: cardRect.minX - 60, y: cardRect.midY + 90, width: cardRect.width + 120, height: cardRect.height * 0.65)
cg.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.09).cgColor)
cg.fillEllipse(in: sheenRect)

// Crisp inner hairline border
cg.addPath(cardPath)
cg.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor)
cg.setLineWidth(10)
cg.strokePath()
cg.restoreGState()

// Accent gold bar above text (classic UK crown/ledger accent)
let barRect = CGRect(x: 352, y: 668, width: 320, height: 18)
let barPath = CGPath(roundedRect: barRect, cornerWidth: 9, cornerHeight: 9, transform: nil)
cg.addPath(barPath)
cg.setFillColor(NSColor(srgbRed: 0.98, green: 0.82, blue: 0.34, alpha: 0.95).cgColor)
cg.fillPath()

// Bold "PAYE" mark
let titleStyle = NSMutableParagraphStyle()
titleStyle.alignment = .center
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 258, weight: .heavy),
    .foregroundColor: NSColor.white,
    .paragraphStyle: titleStyle,
    .kern: -4.0,
]
let title = NSAttributedString(string: "PAYE", attributes: titleAttrs)
title.draw(in: CGRect(x: 90, y: 360, width: 844, height: 300))

// Subtitle "LAUNCHER"
let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 72, weight: .semibold),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.86),
    .paragraphStyle: titleStyle,
    .kern: 12.0,
]
let sub = NSAttributedString(string: "LAUNCHER", attributes: subAttrs)
sub.draw(in: CGRect(x: 90, y: 238, width: 844, height: 100))

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: outPath))
SWIFT

for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$ICON_WORK/icon_1024.png" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "$sz2" "$sz2" "$ICON_WORK/icon_1024.png" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$ICON_WORK/AppIcon.icns"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$ROOT_DIR/build/$BIN_NAME" "$APP_BUNDLE/Contents/MacOS/$BIN_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$BIN_NAME"
cp "$ICON_WORK/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${BIN_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.finance</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Standalone macOS launcher for HMRC Basic PAYE Tools.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "==> Code signing with identity: $SIGN_IDENTITY (hardened runtime)..."
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        codesign --force --deep --sign - "$APP_BUNDLE"
    else
        codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
    fi
else
    echo "==> Applying ad-hoc signature for local arm64 execution..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Verifying code signature..."
codesign --deep --strict --verify --verbose=2 "$APP_BUNDLE"

if [[ "$MAKE_DMG" -eq 1 ]]; then
    DMG_PATH="$DIST_DIR/Basic-PAYE-Launcher.dmg"
    DMG_STAGE="$ICON_WORK/dmg-stage"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_BUNDLE" "$DMG_STAGE/"
    ln -s /Applications "$DMG_STAGE/Applications"
    rm -f "$DMG_PATH"
    echo "==> Creating $DMG_PATH..."
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$DMG_STAGE" \
        -ov \
        -format UDZO \
        "$DMG_PATH" >/dev/null
    echo "==> Built DMG: $DMG_PATH ($(du -sh "$DMG_PATH" | awk '{print $1}'))"
fi

echo ""
echo "==> Done!"
echo "    App:  $APP_BUNDLE ($(du -sh "$APP_BUNDLE" | awk '{print $1}'))"
echo "    Arch: $(file -b "$APP_BUNDLE/Contents/MacOS/$BIN_NAME")"
