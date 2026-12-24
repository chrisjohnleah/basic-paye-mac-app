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
    "$SOURCES_DIR/CompanyProfileStore.swift" \
    "$SOURCES_DIR/AppViews.swift" \
    "$SOURCES_DIR/MainApp.swift" \
    -o "$WORK_DIR/$BIN_NAME"

echo "==> Generating Apple-exact squircle AppIcon.icns..."
swift -module-cache-path "$MODULE_CACHE" - "$WORK_DIR/AppIcon.icns" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let outPath = CommandLine.arguments[1]

func makeSquirclePath(in rect: CGRect) -> CGPath {
    // Apple macOS continuous-curvature squircle (straight mid-edges + G2-smooth corners, r ≈ 22.5% of side)
    let w = rect.width
    let h = rect.height
    let x0 = rect.minX
    let y0 = rect.minY
    let x1 = rect.maxX
    let y1 = rect.maxY

    // Continuous corner parameters matching macOS icon template (824x824, r = 185.4)
    let c = min(w, h) * 0.285
    let k1 = c * 0.44
    let k2 = c * 0.14

    let p = CGMutablePath()
    // Start top-left after corner, go clockwise
    p.move(to: CGPoint(x: x0 + c, y: y1))
    // Top edge
    p.addLine(to: CGPoint(x: x1 - c, y: y1))
    // Top-right continuous corner
    p.addCurve(
        to: CGPoint(x: x1, y: y1 - c),
        control1: CGPoint(x: x1 - k1, y: y1),
        control2: CGPoint(x: x1, y: y1 - k1)
    )
    // Right edge
    p.addLine(to: CGPoint(x: x1, y: y0 + c))
    // Bottom-right continuous corner
    p.addCurve(
        to: CGPoint(x: x1 - c, y: y0),
        control1: CGPoint(x: x1, y: y0 + k1),
        control2: CGPoint(x: x1 - k1, y: y0)
    )
    // Bottom edge
    p.addLine(to: CGPoint(x: x0 + c, y: y0))
    // Bottom-left continuous corner
    p.addCurve(
        to: CGPoint(x: x0, y: y0 + c),
        control1: CGPoint(x: x0 + k1, y: y0),
        control2: CGPoint(x: x0, y: y0 + k1)
    )
    // Left edge
    p.addLine(to: CGPoint(x: x0, y: y1 - c))
    // Top-left continuous corner
    p.addCurve(
        to: CGPoint(x: x0 + c, y: y1),
        control1: CGPoint(x: x0, y: y1 - k1),
        control2: CGPoint(x: x0 + k1, y: y1)
    )
    _ = k2
    p.closeSubpath()
    return p
}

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

    // Apple macOS 1024x1024 grid: 824x824 continuous-curvature squircle (inset: 100)
    let inset: CGFloat = 100
    let cardRect = canvas.insetBy(dx: inset, dy: inset)
    let cardPath = makeSquirclePath(in: cardRect)

    // Grounded macOS icon shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -14),
        blur: 28,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.28).cgColor
    )
    cg.addPath(cardPath)
    cg.setFillColor(NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Interior clipped to squircle
    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    let cs = CGColorSpaceCreateDeviceRGB()

    // Deep British Slate -> Trust Navy vertical gradient
    let bgColors = [
        NSColor(srgbRed: 0.125, green: 0.215, blue: 0.425, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.078, green: 0.141, blue: 0.278, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.047, green: 0.078, blue: 0.149, alpha: 1.0).cgColor,
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    cg.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512, y: cardRect.maxY),
        end: CGPoint(x: 512, y: cardRect.minY),
        options: []
    )

    // Three subtle recessed ledger hairlines across the background
    let ledgerYPositions: [CGFloat] = [322, 482, 642]
    for y in ledgerYPositions {
        cg.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.075).cgColor)
        cg.fill(CGRect(x: cardRect.minX + 104, y: y, width: cardRect.width - 208, height: 3.5))
        cg.setFillColor(NSColor(calibratedWhite: 0.0, alpha: 0.18).cgColor)
        cg.fill(CGRect(x: cardRect.minX + 104, y: y - 3.5, width: cardRect.width - 208, height: 2.5))
    }

    // Thin refined-brass top rule
    let brassRect = CGRect(x: cardRect.minX + 168, y: cardRect.maxY - 122, width: cardRect.width - 336, height: 10)
    let brassPath = CGPath(roundedRect: brassRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
    cg.saveGState()
    cg.addPath(brassPath)
    cg.clip()
    let brassColors = [
        NSColor(srgbRed: 0.91, green: 0.77, blue: 0.41, alpha: 0.96).cgColor,
        NSColor(srgbRed: 0.77, green: 0.60, blue: 0.23, alpha: 0.96).cgColor,
    ] as CFArray
    let brassGrad = CGGradient(colorsSpace: cs, colors: brassColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        brassGrad,
        start: CGPoint(x: brassRect.minX, y: brassRect.maxY),
        end: CGPoint(x: brassRect.maxX, y: brassRect.minY),
        options: []
    )
    cg.restoreGState()

    // Timeless vector British £ monogram (optically centered via CoreText glyph bounds)
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let poundFont = NSFont.systemFont(ofSize: 472, weight: .medium)
    let poundAttrs: [NSAttributedString.Key: Any] = [
        .font: poundFont,
        .foregroundColor: NSColor(calibratedWhite: 0.985, alpha: 1.0),
        .paragraphStyle: para,
    ]
    let poundStr = NSAttributedString(string: "£", attributes: poundAttrs)
    let glyphSize = poundStr.size()
    let glyphRect = CGRect(
        x: (1024 - glyphSize.width) * 0.5,
        y: (1024 - glyphSize.height) * 0.5 + 10,
        width: glyphSize.width,
        height: glyphSize.height
    )

    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -10),
        blur: 18,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.32).cgColor
    )
    poundStr.draw(in: glyphRect)
    cg.restoreGState()

    // Directional top-to-bottom inner rim gradient (white 0.28 -> 0.04)
    let rimRect = cardRect.insetBy(dx: 3.5, dy: 3.5)
    let rimPath = makeSquirclePath(in: rimRect)
    cg.saveGState()
    cg.addPath(rimPath)
    cg.setLineWidth(7.0)
    cg.replacePathWithStrokedPath()
    cg.clip()
    let rimColors = [
        NSColor(calibratedWhite: 1.0, alpha: 0.28).cgColor,
        NSColor(calibratedWhite: 1.0, alpha: 0.04).cgColor,
    ] as CFArray
    let rimGrad = CGGradient(colorsSpace: cs, colors: rimColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        rimGrad,
        start: CGPoint(x: 512, y: cardRect.maxY),
        end: CGPoint(x: 512, y: cardRect.minY),
        options: []
    )
    cg.restoreGState()

    cg.restoreGState()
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
