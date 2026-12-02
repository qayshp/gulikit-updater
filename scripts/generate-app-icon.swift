// Usage from the repository root:
//   swift scripts/generate-app-icon.swift Config/AppIcon.icns [preview.png]
//
// Original vector artwork: a generic IC with a downward transfer arrow.
// All artwork is drawn directly, without system symbols, fonts, or vendor art.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error {
    case usage
    case drawingFailed
    case encodingFailed(URL)
    case iconutilFailed(Int32)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [
        CGFloat((rgb >> 16) & 0xff) / 255,
        CGFloat((rgb >> 8) & 0xff) / 255,
        CGFloat(rgb & 0xff) / 255,
        alpha,
    ])!
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
           cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func render(_ pixels: Int) throws -> CGImage {
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw IconError.drawingFailed
    }
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)

    func fill(_ path: CGPath, _ value: CGColor) {
        context.setFillColor(value)
        context.addPath(path)
        context.fillPath()
    }
    func stroke(_ path: CGPath, _ value: CGColor, _ width: CGFloat) {
        context.setStrokeColor(value)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }
    func gradient(_ path: CGPath, colors: [CGColor], from start: CGPoint, to end: CGPoint) {
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    // Teal tile with an inset rim and restrained shadow. The unfilled margin
    // leaves the exterior transparent as expected for a macOS icon.
    if pixels >= 32 {
        for step in (0..<8).reversed() {
            let spread = CGFloat(step)
            fill(rounded(100 - spread, 118 - spread / 2,
                         824 + spread * 2, 824 + spread * 2, 190 + spread),
                 color(0x041419, alpha: 0.019 + (7 - spread) * 0.002))
        }
    }
    let tile = rounded(100, 100, 824, 824, 190)
    gradient(tile, colors: [color(0x367c73), color(0x1f5b5c), color(0x123642)],
             from: CGPoint(x: 190, y: 124), to: CGPoint(x: 828, y: 920))
    if pixels >= 64 {
        stroke(rounded(105, 105, 814, 814, 185), color(0xb9ead9, alpha: 0.22), 5)
    }

    let body = rounded(296, 296, 432, 432, 95)
    let pins = pixels >= 32 ? [CGFloat(390), 472, 552, 634] : [CGFloat(402), 512, 622]
    let pinWidth: CGFloat = pixels >= 32 ? 33 : 47
    let contacts = CGMutablePath()
    for pos in pins {
        let shift = pos - pinWidth / 2
        contacts.addPath(rounded(213, shift, 113, pinWidth, pinWidth / 2))
        contacts.addPath(rounded(698, shift, 113, pinWidth, pinWidth / 2))
        contacts.addPath(rounded(shift, 213, pinWidth, 113, pinWidth / 2))
        contacts.addPath(rounded(shift, 698, pinWidth, 113, pinWidth / 2))
    }
    gradient(contacts, colors: [color(0xa8e0cb), color(0x73c8b0)],
             from: CGPoint(x: 292, y: 241), to: CGPoint(x: 739, y: 810))
    if pixels >= 64 {
        fill(rounded(297, 307, 430, 434, 96), color(0x09242c, alpha: 0.46))
    }
    gradient(body, colors: [color(0x214953), color(0x102d3a)],
             from: CGPoint(x: 362, y: 300), to: CGPoint(x: 683, y: 732))
    stroke(body, color(0x0d3844), pixels >= 32 ? 9 : 14)
    if pixels >= 64 {
        stroke(rounded(317, 317, 390, 390, 76), color(0xa8e0cb, alpha: 0.25), 4)
    }

    // Deliberately large and bright enough to read in the smallest Finder size.
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 512, y: 398))
    arrow.addLine(to: CGPoint(x: 512, y: 618))
    arrow.move(to: CGPoint(x: 412, y: 523))
    arrow.addLine(to: CGPoint(x: 512, y: 623))
    arrow.addLine(to: CGPoint(x: 612, y: 523))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    stroke(arrow, color(0xe5fff2), pixels >= 32 ? 57 : 65)

    guard let image = context.makeImage() else { throw IconError.drawingFailed }
    return image
}

func writePNG(_ pixels: Int, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw IconError.encodingFailed(url)
    }
    CGImageDestinationAddImage(destination, try render(pixels), nil)
    guard CGImageDestinationFinalize(destination) else { throw IconError.encodingFailed(url) }
}

func generate() throws {
    let args = CommandLine.arguments
    guard (2...3).contains(args.count), args[1].hasSuffix(".icns"),
          args.count == 2 || args[2].hasSuffix(".png") else { throw IconError.usage }
    let fileManager = FileManager.default
    let temporary = fileManager.temporaryDirectory.appendingPathComponent("firmware-icon-\(UUID().uuidString)", isDirectory: true)
    try fileManager.createDirectory(at: temporary, withIntermediateDirectories: false)
    defer { try? fileManager.removeItem(at: temporary) }
    let iconset = temporary.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try fileManager.createDirectory(at: iconset, withIntermediateDirectories: false)
    for points in [16, 32, 128, 256, 512] {
        for factor in [1, 2] {
            let suffix = factor == 1 ? "" : "@2x"
            let filename = "icon_\(points)x\(points)\(suffix).png"
            try writePNG(points * factor, to: iconset.appendingPathComponent(filename))
        }
    }

    let built = temporary.appendingPathComponent("AppIcon.icns")
    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["--convert", "icns", "--output", built.path, iconset.path]
    try iconutil.run()
    iconutil.waitUntilExit()
    guard iconutil.terminationStatus == 0 else { throw IconError.iconutilFailed(iconutil.terminationStatus) }
    try Data(contentsOf: built).write(to: URL(filePath: args[1]), options: .atomic)
    if args.count == 3 { try writePNG(256, to: URL(filePath: args[2])) }
}

try generate()
