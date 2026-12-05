// Deterministic vector artwork for the MacAgent app icon.
// Build-time only: no extra runtime dependencies.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error { case arguments, context, gradient, image, write }

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

func render(size: Int, to destination: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: size * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw IconError.context }
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    let background = rounded(88, 88, 848, 848, 188)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: color(0.02, 0.04, 0.10, 0.40))
    ctx.setFillColor(color(0.07, 0.12, 0.26))
    ctx.addPath(background)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(background)
    ctx.clip()
    let colors = [color(0.12, 0.30, 0.48), color(0.10, 0.17, 0.35), color(0.15, 0.10, 0.31)]
    guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.52, 1]) else {
        throw IconError.gradient
    }
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 150, y: 920), end: CGPoint(x: 850, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
    ctx.addPath(rounded(94, 94, 836, 836, 182))
    ctx.setStrokeColor(color(0.80, 0.90, 1, 0.20))
    ctx.setLineWidth(7)
    ctx.strokePath()

    // Two connected agents and the central command node.
    ctx.setStrokeColor(color(0.54, 0.80, 0.98))
    ctx.setLineWidth(48)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: 453, y: 512))
    ctx.addLine(to: CGPoint(x: 563, y: 512))
    ctx.addLine(to: CGPoint(x: 672, y: 682))
    ctx.move(to: CGPoint(x: 563, y: 512))
    ctx.addLine(to: CGPoint(x: 672, y: 342))
    ctx.strokePath()

    for y in [CGFloat(682), CGFloat(342)] {
        let outer = CGRect(x: 672 - 81, y: y - 81, width: 162, height: 162)
        ctx.setFillColor(color(0.10, 0.18, 0.35))
        ctx.fillEllipse(in: outer)
        ctx.setStrokeColor(color(0.59, 0.88, 1))
        ctx.setLineWidth(24)
        ctx.strokeEllipse(in: outer.insetBy(dx: 12, dy: 12))
        ctx.setFillColor(color(0.44, 0.91, 0.89))
        ctx.fillEllipse(in: CGRect(x: 672 - 27, y: y - 27, width: 54, height: 54))
    }

    let terminal = rounded(211, 369, 294, 286, 77)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0.02, 0.04, 0.10, 0.34))
    ctx.setFillColor(color(0.86, 0.97, 1))
    ctx.addPath(terminal)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.setStrokeColor(color(0.10, 0.22, 0.37))
    ctx.setLineWidth(34)
    ctx.move(to: CGPoint(x: 274, y: 564))
    ctx.addLine(to: CGPoint(x: 330, y: 512))
    ctx.addLine(to: CGPoint(x: 274, y: 460))
    ctx.move(to: CGPoint(x: 367, y: 460))
    ctx.addLine(to: CGPoint(x: 434, y: 460))
    ctx.strokePath()

    guard let image = ctx.makeImage() else { throw IconError.image }
    guard let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw IconError.write
    }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw IconError.write }
}

guard CommandLine.arguments.count == 2 else { throw IconError.arguments }
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 2 ? "@2x" : ""
        let name = "icon_\(base)x\(base)\(suffix).png"
        try render(size: base * multiplier, to: folder.appendingPathComponent(name))
    }
}
