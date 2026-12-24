#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCES_DIR="$SCRIPT_DIR/Sources"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="Basic PAYE Native"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
BIN_NAME="BasicPAYENative"
BUNDLE_ID="uk.happywebs.basicpayenative"
VERSION="1.0.0"
BUILD_NUM="1"

SIGN_IDENTITY=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --sign "<identity>"   Sign dist/Basic PAYE Native.app with a Developer ID identity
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

WORK_DIR="$(mktemp -d "/tmp/paye-mac-build.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
MODULE_CACHE="$WORK_DIR/module-cache"
mkdir -p "$MODULE_CACHE"

echo "==> Compiling Basic PAYE Native (SwiftUI, arm64 macOS 14+)..."
swiftc \
    -O \
    -parse-as-library \
    -target arm64-apple-macosx14.0 \
    -swift-version 6 \
    -module-cache-path "$MODULE_CACHE" \
    -framework SwiftUI \
    -framework AppKit \
    -framework UniformTypeIdentifiers \
    -lsqlite3 \
    "$SOURCES_DIR/PayrollEngine.swift" \
    "$SOURCES_DIR/HmrcImporter.swift" \
    "$SOURCES_DIR/RtiXmlGenerator.swift" \
    "$SOURCES_DIR/AppViews.swift" \
    "$SOURCES_DIR/MainApp.swift" \
    -o "$WORK_DIR/$BIN_NAME"

echo "==> Generating Swiss-minimalist AppIcon.icns..."
swift -module-cache-path "$MODULE_CACHE" - "$WORK_DIR/AppIcon.icns" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let outPath = CommandLine.arguments[1]

func renderIconPng(size: Int) -> Data {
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

    let scale = CGFloat(size) / 1024.0
    cg.scaleBy(x: scale, y: scale)

    let canvas = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    cg.clear(canvas)

    let inset: CGFloat = 86
    let cardRect = canvas.insetBy(dx: inset, dy: inset)
    let radius: CGFloat = 196
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Subtle outer shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: NSColor(calibratedWhite: 0.0, alpha: 0.30).cgColor)
    cg.addPath(cardPath)
    cg.setFillColor(NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Trust Navy -> Royal Blue vertical gradient
    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(srgbRed: 0.12, green: 0.23, blue: 0.54, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.08, green: 0.15, blue: 0.34, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 1.0).cgColor,
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0])!
    cg.drawLinearGradient(
        grad,
        start: CGPoint(x: 512, y: cardRect.maxY),
        end: CGPoint(x: 512, y: cardRect.minY),
        options: []
    )

    // Subtle Swiss top highlight
    let sheenRect = CGRect(x: cardRect.minX - 60, y: cardRect.midY + 110, width: cardRect.width + 120, height: cardRect.height * 0.62)
    cg.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.07).cgColor)
    cg.fillEllipse(in: sheenRect)

    // Crisp inner hairline border
    cg.addPath(cardPath)
    cg.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.20).cgColor)
    cg.setLineWidth(8)
    cg.strokePath()
    cg.restoreGState()

    // Refined Gold horizontal accent bar
    let barRect = CGRect(x: 342, y: 696, width: 340, height: 14)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
    cg.addPath(barPath)
    cg.setFillColor(NSColor(srgbRed: 0.92, green: 0.72, blue: 0.22, alpha: 0.95).cgColor)
    cg.fillPath()

    // Crisp "PAYE" + "2026–27" typography
    let style = NSMutableParagraphStyle()
    style.alignment = .center

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 244, weight: .bold),
        .foregroundColor: NSColor.white,
        .paragraphStyle: style,
        .kern: -4.0,
    ]
    NSAttributedString(string: "PAYE", attributes: titleAttrs)
        .draw(in: CGRect(x: 90, y: 378, width: 844, height: 290))

    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 66, weight: .semibold),
        .foregroundColor: NSColor(srgbRed: 0.75, green: 0.86, blue: 0.98, alpha: 0.92),
        .paragraphStyle: style,
        .kern: 8.0,
    ]
    NSAttributedString(string: "2026–27", attributes: subAttrs)
        .draw(in: CGRect(x: 90, y: 248, width: 844, height: 96))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// Standard Apple ICNS PNG chunks (16px through 1024px @1x and @2x)
let specs: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512),
]

var pngCache: [Int: Data] = [:]
var body = Data()
for (tag, px) in specs {
    let png = pngCache[px] ?? {
        let d = renderIconPng(size: px)
        pngCache[px] = d
        return d
    }()
    body.append(contentsOf: tag.utf8)
    var chunkLen = UInt32(8 + png.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outPath))
SWIFT

echo "==> Assembling $APP_BUNDLE..."
mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$WORK_DIR/$BIN_NAME" "$APP_BUNDLE/Contents/MacOS/$BIN_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$BIN_NAME"
cp "$WORK_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en_GB</string>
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
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Basic PAYE Native — 2026-27 UK Payroll for macOS.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "==> Code signing with identity: $SIGN_IDENTITY..."
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        codesign --force --deep --sign - "$APP_BUNDLE"
    else
        codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
    fi
else
    echo "==> Applying ad-hoc signature..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Verifying code signature..."
codesign --deep --strict --verify --verbose=2 "$APP_BUNDLE"

echo "==> Running built-in --self-test..."
"$APP_BUNDLE/Contents/MacOS/$BIN_NAME" --self-test

echo ""
echo "==> Done!"
echo "    App:  $APP_BUNDLE ($(du -sh "$APP_BUNDLE" | awk '{print $1}'))"
echo "    Arch: $(file -b "$APP_BUNDLE/Contents/MacOS/$BIN_NAME")"
